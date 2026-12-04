import CoreAudio
import DirigibleCore
import Foundation
import os

/// What a Listener tells its owner (decision 0044): it plays, or it plays no sound (the device is
/// absent, the output failed, a stop or a detach failed, the keep limit, or a failed transport
/// read).
enum ListenReport: Sendable, Equatable {
    case playing, quiet
    /// Playing zeros: the output holds a loopback device of the input.
    case loopback
}

/// The record monitor of one device (decision 0044). It attaches a listen IOProc to the device
/// and starts an output unit that plays the ring of that appearance. While the device is absent
/// or the output fails, it tries again each `retryInterval`. No take step touches it. Its control
/// state is confined to its serial queue, so it is `@unchecked Sendable`.
///
/// It holds a small IO buffer of its input device and of the output device of its unit
/// (`IOBufferRequests`) while an appearance plays. A failed try releases both holds, and the
/// retries after it make no request: a hold with no IO of the Listener is not kept (probe P8).
/// The first try after `start()`, and after a playing appearance ends, requests again.
final class Listener: @unchecked Sendable {
    enum Event: Sendable {
        case rate(Double)
        case alive(Bool)
        /// The active subdevices of an aggregate input changed.
        case subdevices
    }

    /// The appearances that the Listener gave up (kept for the process life), the rings of them
    /// whose bytes it freed, and the retries that it scheduled.
    struct Counts: Equatable, Sendable {
        var kept = 0
        var freed = 0
        var retries = 0
    }

    /// The kept appearances of one Listener (decision 0015): about 200 bytes each after a clean
    /// stop and detach. A failed one keeps the ring bytes (256 KB) and the mix storage (about
    /// 260 KB, mostly the coefficient slots), so about 0.5 MB each and 33 MB at the limit.
    static let keepLimit = 64

    /// The state that `mute` and `setMix` change from any thread: the mix, the mute, the ring of
    /// the current appearance, the rate of that ring, and the last cascade design of each track. A
    /// new ring takes the mix and the mute.
    private struct Shared {
        var tracks: [ListenTrack]
        var muted = false
        var ring: ListenRing?
        var rate: Double?
        var designs: [TrackID: Design] = [:]

        /// The cascade of each track whose match plays: its design at `rate`, the design of an older
        /// match while the new one waits. A match with no design at `rate` plays dry.
        func cascades() -> [TrackID: MatchCascade] {
            var cascades: [TrackID: MatchCascade] = [:]
            for track in tracks where track.match != nil {
                guard let design = designs[track.id], design.rate == rate else { continue }
                cascades[track.id] = design.cascade
            }
            return cascades
        }

        /// The band gains of each track with no design of them at `rate`.
        func waiting(at rate: Double) -> [(TrackID, ThirdOctave.Gains)] {
            tracks.compactMap { track in
                guard let gains = track.match else { return nil }
                let design = designs[track.id]
                return design?.gains == gains && design?.rate == rate ? nil : (track.id, gains)
            }
        }

        func writeMix() { ring?.setMix(tracks, cascades: cascades()) }
    }

    private struct Design {
        let gains: ThirdOctave.Gains
        let rate: Double
        let cascade: MatchCascade
    }

    /// One appearance that plays: its input, the detach of its IOProc, the stop of its unit.
    private struct Appearance {
        let input: ListenInput
        let detach: Detach
        var stop: Detach
        let inputBlock: Int
    }

    private enum Phase { case waiting, playing, off }

    private let uid: String
    private let hal: DeviceHAL
    private let output: ListenOutput
    private let buffers: IOBufferRequests
    private let report: @Sendable (ListenReport) -> Void
    private let retryInterval: Duration
    private let keepLimit: Int
    private let queue: DispatchQueue
    private let shared: OSAllocatedUnfairLock<Shared>
    private let designCascade: @Sendable (ThirdOctave.Gains, Double) -> MatchCascade
    private var phase = Phase.waiting
    private var current: Appearance?
    private var inputHold: IOBufferHold?
    private var outputHold: IOBufferHold?
    private var requestsBuffers = true
    private var counts = Counts()
    private var reported: ListenReport?

    init(
        uid: String, tracks: [ListenTrack], hal: DeviceHAL, output: ListenOutput, buffers: IOBufferRequests,
        report: @escaping @Sendable (ListenReport) -> Void, retryInterval: Duration = .seconds(1),
        keepLimit: Int = Listener.keepLimit,
        design: @escaping @Sendable (ThirdOctave.Gains, Double) -> MatchCascade = {
            MatchCascade(gains: $0, sampleRate: $1)
        }
    ) {
        self.uid = uid
        self.hal = hal
        self.output = output
        self.buffers = buffers
        self.report = report
        self.retryInterval = retryInterval
        self.keepLimit = keepLimit
        designCascade = design
        shared = OSAllocatedUnfairLock(initialState: Shared(tracks: tracks))
        queue = DispatchQueue(label: "Dirigible.Listener")
    }

    /// The first attach try. A device that is absent waits.
    func start() { queue.async { [self] in tryStart() } }

    /// The next push of the current ring and each new ring uses `tracks`, with no restart, on any
    /// thread. The lock makes the calls of the ring one at a time. It designs no cascade: a
    /// changed match plays the earlier design of its track until the queue designs the new one. A
    /// track with no match loses its design, so a later match of it plays dry until its design.
    func setMix(_ tracks: [ListenTrack]) {
        let waits = shared.withLock { shared in
            shared.tracks = tracks
            let matched = Set(tracks.compactMap { $0.match == nil ? nil : $0.id })
            shared.designs = shared.designs.filter { matched.contains($0.key) }
            shared.writeMix()
            return shared.rate.map { !shared.waiting(at: $0).isEmpty } ?? false
        }
        if waits { queue.async { [self] in design() } }
    }

    /// Zeros from the next render, on any thread, also for the ring of a later retry.
    func mute() {
        shared.withLock {
            $0.muted = true
            $0.ring?.mute()
        }
    }

    /// Mutes, then on the queue stops the unit, detaches, and removes the speaker listeners. No
    /// report and no retry comes after it. A second call does nothing.
    func off() async {
        mute()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                if phase != .off {
                    end(stopped: current?.stop() ?? true)
                    phase = .off
                }
                done.resume()
            }
        }
    }

    /// A device listener passes its own input. An event of an input that is not the current one
    /// does nothing. A subdevice change with a new loopback set mutes the ring at once (fail
    /// closed). The read runs on the thread of the HAL notification, not a real-time thread.
    func post(_ event: Event, from sender: ListenInput) {
        var stale = false
        if case .subdevices = event, hal.loopback(sender.id) != sender.ring.loopback {
            stale = true
            sender.ring.mute()
        }
        queue.async { [self, stale] in
            guard phase == .playing, let current, current.input === sender else { return }
            switch event {
            case .rate(let rate): restart(rate: rate)
            case .alive(false):
                end(stopped: current.stop())
                wait()
            case .alive(true): break
            case .subdevices:
                // A new appearance reads the loopback set again. Each one keeps a ring, so a list
                // that changes again and again ends at the keep limit.
                guard stale else { return }
                end(stopped: current.stop())
                phase = .waiting
                tryStart()
            }
        }
    }

    func counts() async -> Counts {
        await withCheckedContinuation { done in queue.async { [self] in done.resume(returning: counts) } }
    }

    /// A new appearance with a new ring: attach, then the output. At the keep limit, it reports
    /// quiet and tries no more until the next on.
    private func tryStart() {
        guard phase == .waiting else { return }
        guard counts.kept < keepLimit else { return send(.quiet) }
        guard let found = hal.lookUp(uid) else { return wait() }
        let rate = found.device.nominalRate
        let requests = requestsBuffers
        if requests { inputHold = buffers.request(found.id, rate: rate) }
        requestsBuffers = false
        design(at: rate)
        // The transports are read once here, so a refresh does no extra HAL read.
        // Weak: a kept ring lives for the process life.
        let ring = ListenRing(rate: rate, inputBlock: 512, pull: 512, loopback: hal.loopback(found.id)) {
            [weak self] in
            guard let self else { return }
            queue.async { self.refreshed() }
        }
        shared.withLock {
            $0.ring = ring
            $0.writeMix()
            if $0.muted { ring.mute() }
        }
        let input = ListenInput(id: found.id, ring: ring, listener: self)
        let attached: (inputBlock: Int, rate: Double, detach: Detach)
        do throws(HALError) {
            attached = try hal.attachListen(input)
        } catch .undone {
            keep(input, clean: true)
            return failTry()
        } catch .undoFailed {
            keep(input, clean: false)
            return failTry()
        } catch {
            // No IOProc and no listener exist, so no call can reach the ring.
            shared.withLock { $0.ring = nil }
            ring.deallocate()
            return failTry()
        }
        do throws(HALError) {
            // A failed speaker listener add takes the path of a failed start: quiet, then a retry.
            // So does a loopback set that changed before the subdevice listener add, which no
            // listener call reports: the retry reads the new set.
            guard hal.loopback(found.id) == ring.loopback, output.watch(ring) else {
                throw .status(kAudioHardwareUnspecifiedError)
            }
            if attached.rate != rate { design(at: attached.rate) }
            let started = try output.start(ring, attached.rate, attached.inputBlock, requests ? buffers : nil)
            outputHold = started.hold
            current = Appearance(
                input: input, detach: attached.detach, stop: started.stop, inputBlock: attached.inputBlock)
            phase = .playing
            reportLoopback()
        } catch {
            output.unwatch(ring)
            keep(input, clean: attached.detach())
            failTry()
        }
    }

    private func failTry() {
        releaseHolds()
        wait()
    }

    /// A5: a clean stop is a barrier (probe P9), so the next start flushes the ring and makes a
    /// new rule at the new rate. A failed stop keeps the unit and the ring with their frames. The
    /// old output hold is released after the new start, so the hold count of an output device that
    /// both units use stays 1 or more, and the restart writes no size to it. A unit with no hold
    /// (started at a retry) makes no request.
    private func restart(rate: Double) {
        guard var playing = current else { return }
        design(at: rate)
        let stopped = playing.stop()
        if stopped {
            do throws(HALError) {
                let started = try output.start(
                    playing.input.ring, rate, playing.inputBlock, outputHold == nil ? nil : buffers)
                if let old = outputHold { buffers.release(old) }
                outputHold = started.hold
                playing.stop = started.stop
                current = playing
                return
            } catch {}
        }
        end(stopped: stopped)
        wait()
    }

    /// On the queue: designs at `newRate`, else at the current rate, each match of the stored
    /// tracks with no design there, outside the lock. Then, under the lock, it sets the current
    /// rate, installs each design whose band gains still match the stored track, and writes the
    /// mix from the stored tracks: a `setMix` during the design keeps its gains, channels, and
    /// mute. A `setMix` during the design can queue no job
    /// (before the first design the rate is nil), so a match that it sent gets a new job here.
    private func design(at newRate: Double? = nil) {
        let (rate, wanted) = shared.withLock { shared in
            let rate = newRate ?? shared.rate
            return (rate, rate.map { shared.waiting(at: $0) } ?? [])
        }
        guard let rate, newRate != nil || !wanted.isEmpty else { return }
        let made = wanted.map { id, gains in
            (id, Design(gains: gains, rate: rate, cascade: designCascade(gains, rate)))
        }
        let sent = shared.withLock { shared in
            shared.rate = rate
            for (id, design) in made where shared.tracks.first(where: { $0.id == id })?.match == design.gains {
                shared.designs[id] = design
            }
            shared.writeMix()
            // Only a match that this job did not design: the second track of a duplicate ID never
            // installs, so it would queue a job again and again.
            return shared.waiting(at: rate).contains { waiting in !wanted.contains { $0 == waiting } }
        }
        if sent { queue.async { [self] in design() } }
    }

    /// Detaches the current appearance, removes its speaker listeners, keeps it, and releases its
    /// IO buffer holds. `stopped` is the result of its unit stop.
    private func end(stopped: Bool) {
        guard let playing = current else { return }
        let detached = playing.detach()
        output.unwatch(playing.input.ring)
        keep(playing.input, clean: stopped && detached)
        current = nil
        releaseHolds()
        requestsBuffers = true
    }

    private func releaseHolds() {
        for case let hold? in [inputHold, outputHold] { buffers.release(hold) }
        inputHold = nil
        outputHold = nil
    }

    /// Keeps `input` and its ring context for the process life (decision 0013 Detach): a listener
    /// call can still be in progress. Only with no IOProc call and no render left are the ring
    /// bytes freed. The ring plays zeros for good, so a unit that did not stop plays no sound.
    /// A `setMix` writes the ring under the lock, so the ring leaves the lock before its bytes go.
    private func keep(_ input: ListenInput, clean: Bool) {
        input.ring.mute()
        _ = Unmanaged.passRetained(input)
        counts.kept += 1
        shared.withLock { $0.ring = nil }
        guard clean else { return }
        input.ring.deallocateBytes()
        counts.freed += 1
    }

    private func wait() {
        phase = .waiting
        send(.quiet)
        // At the keep limit, no retry: the next on makes a new Listener.
        guard counts.kept < keepLimit else { return }
        counts.retries += 1
        queue.asyncAfter(deadline: .now() + retryInterval / .seconds(1)) { [weak self] in self?.tryStart() }
    }

    /// After a refresh of the speaker guard (a default output change among them): the output hold
    /// ends when the unit left its device, so no hold stays on a device with no IO of the Listener.
    private func refreshed() {
        if let hold = outputHold, output.device() != hold.device {
            buffers.release(hold)
            outputHold = nil
        }
        reportLoopback()
    }

    /// The loopback flag of the current ring. An unknown set reports quiet, because a toggle reads
    /// the set again.
    private func reportLoopback() {
        guard phase == .playing, let current else { return }
        let ring = current.input.ring
        send(!ring.feedsItself ? .playing : ring.loopback == .unknown ? .quiet : .loopback)
    }

    private func send(_ value: ListenReport) {
        guard value != reported else { return }
        reported = value
        report(value)
    }
}
