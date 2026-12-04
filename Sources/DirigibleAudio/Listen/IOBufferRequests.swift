import CoreAudio
import Foundation
import os

/// One holder of the IO buffer request of a device: the device and a token that the registry gives.
struct IOBufferHold: Hashable, Sendable {
    let device: AudioObjectID
    let token: Int
}

/// The IO buffer requests of the record monitor, one registry per process (decision 0044). The
/// IO buffer size is a value of each client process (probe P2): a write changes no IO of another
/// process, and the size ends with the process. The first holder of a device reads its size and
/// writes the target; the last release writes back the size read before the first write.
///
/// No write while a take start or a take writer runs (P5: a write jumps the sample time of the
/// writer). A request in a take writes nothing, and a release in a take restores after the take
/// ends, on `queue`. A Studio that is released with an unfinished writer never calls
/// `takeEnded()`, so the take count stays raised for the process life. Each write runs under the
/// lock, so `takeStarted()` returns only after a write in progress ends. No IO callback calls it.
final class IOBufferRequests: Sendable {
    private struct Entry {
        let saved: Int
        var tokens: Set<Int> = []
    }

    /// An entry with no token waits for the take end to restore.
    private struct State {
        var entries: [AudioObjectID: Entry] = [:]
        var takes = 0
        var lastToken = 0
        var lastWrite: ContinuousClock.Instant?
    }

    /// A device that starts at the small size after an idle jumps its sample time once, up to
    /// 0.592 s after the write (probe P9, one x86_64 Mac with macOS 15). 1 s adds a margin.
    static let settleLimit = Duration.seconds(1)

    static let live = IOBufferRequests(
        read: readBufferLive, write: writeBufferLive, now: { .now }, sleep: sleepLive, isLive: true)

    /// Sleeps in a task of its own, so a cancelled take start (an MCP call whose connection closed)
    /// still waits until `deadline` before its take writer starts.
    static func sleepLive(until deadline: ContinuousClock.Instant) async {
        await Task { try? await Task.sleep(until: deadline, clock: .continuous) }.value
    }

    /// A registry with no HAL call: each request returns nil. For `DIRIGIBLE_AUDIO_OUTPUT=none` and tests.
    static func inert() -> IOBufferRequests {
        IOBufferRequests(read: { _ in nil }, write: { _, _ in false }, now: { .now }, sleep: { _ in })
    }

    /// True only for `live`, as `ListenOutput.isLive`.
    let isLive: Bool
    /// The serial queue of the restores after a take. Tests hold it and drain it.
    let queue = DispatchQueue(label: "Dirigible.IOBufferRequests")
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let read: @Sendable (AudioObjectID) -> (size: Int, range: ClosedRange<Int>)?
    private let write: @Sendable (AudioObjectID, Int) -> Bool
    private let now: @Sendable () -> ContinuousClock.Instant
    private let sleep: @Sendable (ContinuousClock.Instant) async -> Void

    /// `read` gives the size and the range of a device, nil when the read fails. `write` returns
    /// false when the write fails; it runs under the lock of the registry and must not call it.
    init(
        read: @escaping @Sendable (AudioObjectID) -> (size: Int, range: ClosedRange<Int>)?,
        write: @escaping @Sendable (AudioObjectID, Int) -> Bool,
        now: @escaping @Sendable () -> ContinuousClock.Instant,
        sleep: @escaping @Sendable (ContinuousClock.Instant) async -> Void, isLive: Bool = false
    ) {
        self.read = read
        self.write = write
        self.now = now
        self.sleep = sleep
        self.isLive = isLive
    }

    /// About 2.7 ms: 128 frames at 48 kHz, scaled by the nominal rate and clamped to the range.
    static func target(rate: Double, range: ClosedRange<Int>) -> Int {
        min(max(Int((128 * rate / 48_000).rounded()), range.lowerBound), range.upperBound)
    }

    /// Nil when the registry wrote nothing and holds nothing: in a take, at a failed read or write,
    /// or when the size is the target or smaller. A held device counts the new holder.
    func request(_ device: AudioObjectID, rate: Double) -> IOBufferHold? {
        state.withLock { state in
            if state.entries[device] == nil {
                guard state.takes == 0, let current = read(device) else { return nil }
                let target = Self.target(rate: rate, range: current.range)
                guard current.size > target, write(device, target) else { return nil }
                state.lastWrite = now()
                state.entries[device] = Entry(saved: current.size)
            }
            state.lastToken += 1
            state.entries[device]?.tokens.insert(state.lastToken)
            return IOBufferHold(device: device, token: state.lastToken)
        }
    }

    /// A release of a token that the registry does not hold does nothing.
    func release(_ hold: IOBufferHold) {
        state.withLock { state in
            guard state.entries[hold.device]?.tokens.remove(hold.token) != nil,
                state.entries[hold.device]?.tokens.isEmpty == true, state.takes == 0
            else { return }
            restore(hold.device, in: &state)
        }
    }

    func takeStarted() { state.withLock { $0.takes += 1 } }

    /// Makes no HAL call: the restores run on `queue`. A restore that finds a new take waits for its end.
    func takeEnded() {
        let ended = state.withLock { state in
            state.takes -= 1
            return state.takes == 0
        }
        guard ended else { return }
        queue.async {
            self.state.withLock { state in
                guard state.takes == 0 else { return }
                for device in state.entries.filter({ $0.value.tokens.isEmpty }).keys {
                    self.restore(device, in: &state)
                }
            }
        }
    }

    /// Returns `settleLimit` after the last write that succeeded, or at once when that time is past.
    func settle() async {
        let deadline = state.withLock { $0.lastWrite.map { $0 + Self.settleLimit } }
        guard let deadline, deadline > now() else { return }
        await sleep(deadline)
    }

    /// A failed restore (a gone device) drops the entry too: a later request reads again.
    private func restore(_ device: AudioObjectID, in state: inout State) {
        guard let entry = state.entries.removeValue(forKey: device) else { return }
        if write(device, entry.saved) { state.lastWrite = now() }
    }
}

private func readBufferLive(_ device: AudioObjectID) -> (size: Int, range: ClosedRange<Int>)? {
    guard let size = try? readValue(device, kAudioDevicePropertyBufferFrameSize, as: UInt32.self),
        let range = try? readValue(device, kAudioDevicePropertyBufferFrameSizeRange, as: AudioValueRange.self),
        let low = Int(exactly: range.mMinimum), let high = Int(exactly: range.mMaximum), low >= 1, low <= high
    else { return nil }
    return (Int(size), low...high)
}

private func writeBufferLive(_ device: AudioObjectID, _ frames: Int) -> Bool {
    var address = propertyAddress(kAudioDevicePropertyBufferFrameSize)
    var value = UInt32(frames)
    return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
}
