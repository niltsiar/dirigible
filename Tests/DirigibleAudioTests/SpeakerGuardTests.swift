import CoreAudio
import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio

/// The data source listeners of a fake HAL: `add` inserts the device, and `remove` removes it.
/// `beforeAdd` runs once, inside the first add, with no lock held.
private final class FakeListeners: @unchecked Sendable {
    private let lock = NSLock()
    private var devices: Set<AudioObjectID> = []
    private var beforeAdd: (() -> Void)?

    init(beforeAdd: (() -> Void)? = nil) { self.beforeAdd = beforeAdd }

    var listening: Set<AudioObjectID> { lock.withLock { devices } }

    func add(_ device: AudioObjectID) -> Bool {
        let hook = lock.withLock { () -> (() -> Void)? in
            defer { beforeAdd = nil }
            return beforeAdd
        }
        hook?()
        lock.withLock { _ = devices.insert(device) }
        return true
    }

    func remove(_ device: AudioObjectID) { lock.withLock { _ = devices.remove(device) } }

    /// The watch of `ring` on this HAL.
    func watch(_ ring: ListenRing) -> (AudioObjectID) -> Void {
        { SpeakerGuard.watch(ring, $0, add: self.add, remove: self.remove) }
    }
}

private let builtIn = kAudioDeviceTransportTypeBuiltIn
private let internalSpeakers: UInt32 = 0x6973_706B  // 'ispk'
private let headphones: UInt32 = 0x6864_706E  // 'hdpn'

/// A refresh of `ring` with one default output and one synthetic data source.
private func refreshOn(_ ring: ListenRing, output: AudioObjectID? = 7, dataSource: UInt32?) {
    SpeakerGuard.refresh(
        ring, output: { output }, watch: { _ in },
        speakers: { _ in isBuiltInSpeakers(transport: builtIn, dataSource: dataSource) })
}

/// Runs `body` on a thread outside the concurrency pool and returns when it ends.
private func onThread(_ body: @escaping @Sendable () -> Void) async {
    await withCheckedContinuation { done in
        Thread.detachNewThread {
            body()
            done.resume()
        }
    }
}

/// A10 core and A11: the speaker flag of a listen ring (plan slice 4).
struct SpeakerGuardTests {
    /// A Multi-Output or aggregate default output with the built-in speakers as an active
    /// subdevice silences, and the banner shows, with one read. Each device gets a watch, so a
    /// data source change of a subdevice refreshes (code gate round 1, item 1). Control in the
    /// same test: an aggregate with no speaker subdevice plays.
    @MainActor @Test func anAggregateWithTheSpeakersSilences() {
        let ring = ListenRing(rate: 48_000, inputBlock: 512, pull: 512)
        let hal = FakeListeners()
        defer {
            SpeakerGuard.close(ring, remove: hal.remove)
            ring.deallocate()
        }
        let subdevices: (AudioObjectID) -> [AudioObjectID] = { $0 == 7 ? [3, 4] : [] }
        SpeakerGuard.refresh(
            ring, output: { 7 }, subdevices: subdevices, watch: hal.watch(ring), speakers: { $0 == 4 })
        #expect(ring.speakers, "an active subdevice on the speakers silences")
        #expect(hal.listening == [3, 4, 7], "the aggregate and each subdevice get a watch")
        let banner = AudioDefaults.read(
            output: 7, inputUID: nil, subdevices: subdevices, watch: { _ in }, speakers: { $0 == 4 })
        #expect(banner.speakers, "the banner uses the same read")

        SpeakerGuard.refresh(
            ring, output: { 7 }, subdevices: subdevices, watch: hal.watch(ring), speakers: { $0 == 5 })
        #expect(!ring.speakers, "an aggregate with no speaker subdevice plays")
        let quiet = AudioDefaults.read(
            output: 7, inputUID: nil, subdevices: subdevices, watch: { _ in }, speakers: { $0 == 5 })
        #expect(!quiet.speakers, "the banner of an aggregate with no speaker subdevice is off")
    }

    /// A loopback: the default output, or one of its active subdevices, is the listened virtual
    /// device, so the monitor would feed its own input (code gate round 1, item 2). Control in
    /// the same test: another output plays.
    @Test func aLoopbackOutputSilences() {
        let ring = ListenRing(rate: 48_000, inputBlock: 512, pull: 512, loopback: .devices([9]))
        defer { ring.deallocate() }
        let subdevices: (AudioObjectID) -> [AudioObjectID] = { $0 == 7 ? [9] : [] }
        SpeakerGuard.refresh(ring, output: { 9 }, watch: { _ in }, speakers: { _ in false })
        #expect(ring.speakers, "the listened device as the output silences")
        SpeakerGuard.refresh(ring, output: { 7 }, subdevices: subdevices, watch: { _ in }, speakers: { _ in false })
        #expect(ring.speakers, "the listened device as a subdevice silences")
        SpeakerGuard.refresh(ring, output: { 5 }, subdevices: subdevices, watch: { _ in }, speakers: { _ in false })
        #expect(!ring.speakers, "another output plays")
    }

    /// No default output ID: the flag is true (the safe side), and the banner stays off.
    @Test func aFailedOutputReadSilences() {
        let ring = ListenRing(rate: 48_000, inputBlock: 512, pull: 512)
        defer { ring.deallocate() }
        refreshOn(ring, dataSource: headphones)
        #expect(!ring.speakers, "the headphones refresh stores false")
        refreshOn(ring, output: nil, dataSource: headphones)
        #expect(ring.speakers, "G7: a failed output read silences the monitor")
        let banner = AudioDefaults.read(output: nil, inputUID: nil, watch: { _ in }, speakers: { _ in true })
        #expect(!banner.speakers, "a failed output read shows no banner")
    }

    /// The output side walks nested aggregates to their leaves, and a cycle ends (code gate round
    /// 1, review 3). Device 7 holds 8, and 8 holds the virtual device 9.
    @Test func theOutputWalkReachesANestedLeaf() {
        let nested: [AudioObjectID: [AudioObjectID]] = [7: [8], 8: [9]]
        let cycle: [AudioObjectID: [AudioObjectID]] = [7: [8], 8: [7]]
        #expect(AudioDefaults.outputDevices(7, subdevices: { nested[$0] ?? [] }, watch: { _ in }) == [7, 8, 9])
        #expect(AudioDefaults.outputDevices(7, subdevices: { cycle[$0] ?? [] }, watch: { _ in }) == [7, 8])
        let ring = ListenRing(rate: 48_000, inputBlock: 512, pull: 512, loopback: .devices([9]))
        defer { ring.deallocate() }
        SpeakerGuard.refresh(
            ring, output: { 7 }, subdevices: { nested[$0] ?? [] }, watch: { _ in }, speakers: { _ in false })
        #expect(ring.speakers, "a virtual device two levels under the output silences")
    }

    @Test func theWatchComesBeforeTheRead() {
        let ring = ListenRing(rate: 48_000, inputBlock: 512, pull: 512)
        defer { ring.deallocate() }
        var calls: [String] = []
        SpeakerGuard.refresh(
            ring,
            output: {
                calls.append("output")
                return 7
            }, watch: { calls.append("watch \($0)") },
            speakers: {
                calls.append("read \($0)")
                return false
            })
        #expect(calls == ["output", "watch 7", "read 7"], "G7: the watch comes before the read")
    }

    /// A refresh with output 7, then one with output 9: both get a watch, and the flag follows 9.
    /// The test holds the main actor and never awaits, so the refresh needs no main actor turn.
    @MainActor @Test func aNewDefaultOutputGetsAWatch() {
        let ring = ListenRing(rate: 48_000, inputBlock: 512, pull: 512)
        let hal = FakeListeners()
        defer {
            SpeakerGuard.close(ring, remove: hal.remove)
            ring.deallocate()
        }
        SpeakerGuard.refresh(ring, output: { 7 }, watch: hal.watch(ring), speakers: { _ in false })
        #expect(!ring.speakers, "G17: the first refresh stores its flag")
        SpeakerGuard.refresh(ring, output: { 9 }, watch: hal.watch(ring), speakers: { $0 == 9 })
        #expect(hal.listening == [7, 9], "G19: each default output gets a data source listener")
        #expect(ring.speakers, "G17: the flag follows the new default output")
    }

    /// The live open and refresh with a fake add: a failed default-output add, and a failed
    /// add of a device listener on a subdevice, each fail closed for good (code gate round 1,
    /// item 3). The open reads the default output from the HAL, with no IO; each add is fake.
    @Test func aFailedLiveAddSilencesForGood() {
        let system = AudioObjectID(kAudioObjectSystemObject)
        let open = ListenRing(rate: 48_000, inputBlock: 512, pull: 512)
        defer { open.deallocate() }
        #expect(!SpeakerGuard.open(open, add: { object, _, _ in object != system }), "the open reports the failure")
        refreshOn(open, dataSource: headphones)
        #expect(open.speakers, "a failed default-output add silences for good")

        let device = ListenRing(rate: 48_000, inputBlock: 512, pull: 512)
        defer { device.deallocate() }
        let added = SpeakerGuard.refresh(
            device, output: { 7 }, subdevices: { _ in [8] }, speakers: { _ in false },
            add: { object, address, _ in object != 8 || address.mSelector != kAudioDevicePropertyDataSource })
        #expect(!added, "the refresh reports the failure")
        refreshOn(device, dataSource: headphones)
        #expect(device.speakers, "a failed data source add on a subdevice silences for good")
    }

    /// A refresh inside the read of another refresh is newer: its value stays.
    @Test func aStaleRefreshDoesNotWin() {
        let ring = ListenRing(rate: 48_000, inputBlock: 512, pull: 512)
        defer { ring.deallocate() }
        SpeakerGuard.refresh(
            ring, output: { 7 }, watch: { _ in },
            speakers: { _ in
                refreshOn(ring, dataSource: headphones)
                return true
            })
        #expect(!ring.speakers, "G17: the older refresh does not overwrite the newer one")
    }

    /// The live guard with no IO: `open` adds the default-output listener and refreshes, a call
    /// of the listener proc refreshes, and after `close` a call adds no watch. It counts tickets
    /// and never reads the flag of this Mac. The ring is never freed: a listener call can come
    /// after its removal (0013 Detach).
    @Test func theLiveGuardRefreshesOnAListenerCall() {
        let ring = ListenRing(rate: 48_000, inputBlock: 512, pull: 512)
        #expect(SpeakerGuard.open(ring), "open adds the default-output listener")
        let afterOpen = ring.nextTicket()
        #expect(afterOpen >= 2, "open refreshes")
        var address = propertyAddress(kAudioHardwarePropertyDefaultOutputDevice)
        _ = SpeakerGuard.proc(AudioObjectID(kAudioObjectSystemObject), 1, &address, ring.context)
        #expect(ring.nextTicket() >= afterOpen + 2, "a listener call refreshes")
        SpeakerGuard.close(ring)
        #expect(ring.watchState.withLock { $0.closed }, "close sets closed")
        let watched = ring.watchState.withLock { $0.watched }
        _ = SpeakerGuard.proc(AudioObjectID(kAudioObjectSystemObject), 1, &address, ring.context)
        #expect(ring.watchState.withLock { $0.watched } == watched, "a listener call after close adds no watch")
    }

    /// A11: a refresh from the headphones to the speakers silences the next buffer. Before it,
    /// a refresh that stays on the headphones keeps the sound.
    @Test func anUnplugSilencesAtTheNextBuffer() {
        let ring = ListenRing(rate: 48_000, inputBlock: 512, pull: 512)
        defer { ring.deallocate() }
        ring.setMix(unityTracks([.mono(1)]))
        refreshOn(ring, dataSource: headphones)
        let signal = DeviceSignal.sines(seconds: 1, layout: [1])
        var played = play(DeviceSignal(channels: [Array(signal.channels[0][..<47_104])], layout: [1]), through: ring)
        let before = played.left.count
        withPaddedList(signal, 47_104..<47_616) { ring.push($0) }
        refreshOn(ring, dataSource: headphones)
        played.pull(ring, frames: 512)
        #expect(played.left[before...].contains { $0 != 0 }, "A11: the headphones keep the sound")
        withPaddedList(signal, 47_616..<48_000) { ring.push($0) }
        refreshOn(ring, dataSource: internalSpeakers)
        played.pull(ring, frames: 512)
        #expect(played.left[(before + 512)...].allSatisfy { $0 == 0 }, "A11: the speakers silence the next buffer")
    }
}
