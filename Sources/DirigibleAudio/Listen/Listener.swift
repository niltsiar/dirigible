import CoreAudio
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
    /// stop and detach, and about 256 KB each after a failed one, which keeps the ring bytes.
    static let keepLimit = 64

    /// The state that `mute` and `setMix` change from any thread: the mix, the mute, and the ring
    /// of the current appearance. A new ring takes the mix and the mute.
    private struct Shared {
        var tracks: [ListenTrack]
        var muted = false
        var ring: ListenRing?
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
    private let report: @Sendable (ListenReport) -> Void
    private let retryInterval: Duration
    private let keepLimit: Int
    private let queue: DispatchQueue
    private let shared: OSAllocatedUnfairLock<Shared>
    private var phase = Phase.waiting
    private var current: Appearance?
    private var counts = Counts()
    private var reported: ListenReport?

    init(
        uid: String, tracks: [ListenTrack], hal: DeviceHAL, output: ListenOutput,
        report: @escaping @Sendable (ListenReport) -> Void, retryInterval: Duration = .seconds(1),
        keepLimit: Int = Listener.keepLimit
    ) {
        self.uid = uid
        self.hal = hal
        self.output = output
        self.report = report
        self.retryInterval = retryInterval
        self.keepLimit = keepLimit
        shared = OSAllocatedUnfairLock(initialState: Shared(tracks: tracks))
        queue = DispatchQueue(label: "Dirigible.Listener")
    }

    /// The first attach try. A device that is absent waits.
    func start() { queue.async { [self] in tryStart() } }

    /// The next push of the current ring and each new ring uses `tracks`, with no restart, on any
    /// thread. The lock makes the calls of the ring one at a time.
    func setMix(_ tracks: [ListenTrack]) {
        shared.withLock {
            $0.tracks = tracks
            $0.ring?.setMix(tracks)
        }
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
        // The transports are read once here, so a refresh does no extra HAL read.
        // Weak: a kept ring lives for the process life.
        let ring = ListenRing(rate: rate, inputBlock: 512, pull: 512, loopback: hal.loopback(found.id)) {
            [weak self] in
            guard let self else { return }
            queue.async { self.reportLoopback() }
        }
        shared.withLock {
            ring.setMix($0.tracks)
            if $0.muted { ring.mute() }
            $0.ring = ring
        }
        let input = ListenInput(id: found.id, ring: ring, listener: self)
        let attached: (inputBlock: Int, rate: Double, detach: Detach)
        do throws(HALError) {
            attached = try hal.attachListen(input)
        } catch .undone {
            keep(input, clean: true)
            return wait()
        } catch .undoFailed {
            keep(input, clean: false)
            return wait()
        } catch {
            // No IOProc and no listener exist, so no call can reach the ring.
            shared.withLock { $0.ring = nil }
            ring.deallocate()
            return wait()
        }
        do throws(HALError) {
            // A failed speaker listener add takes the path of a failed start: quiet, then a retry.
            // So does a loopback set that changed before the subdevice listener add, which no
            // listener call reports: the retry reads the new set.
            guard hal.loopback(found.id) == ring.loopback, output.watch(ring) else {
                throw .status(kAudioHardwareUnspecifiedError)
            }
            let stop = try output.start(ring, attached.rate, attached.inputBlock)
            current = Appearance(input: input, detach: attached.detach, stop: stop, inputBlock: attached.inputBlock)
            phase = .playing
            reportLoopback()
        } catch {
            output.unwatch(ring)
            keep(input, clean: attached.detach())
            wait()
        }
    }

    /// A5: a clean stop is a barrier (probe P9), so the next start flushes the ring and makes a
    /// new rule at the new rate. A failed stop keeps the unit and the ring with their frames.
    private func restart(rate: Double) {
        guard var playing = current else { return }
        let stopped = playing.stop()
        if stopped {
            do throws(HALError) {
                playing.stop = try output.start(playing.input.ring, rate, playing.inputBlock)
                current = playing
                return
            } catch {}
        }
        end(stopped: stopped)
        wait()
    }

    /// Detaches the current appearance, removes its speaker listeners, and keeps it. `stopped`
    /// is the result of its unit stop.
    private func end(stopped: Bool) {
        guard let playing = current else { return }
        let detached = playing.detach()
        output.unwatch(playing.input.ring)
        keep(playing.input, clean: stopped && detached)
        current = nil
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

    /// After a refresh of the speaker guard: the loopback flag of the current ring. An unknown set
    /// reports quiet, because a toggle reads the set again.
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
