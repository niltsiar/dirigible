import Atomics
import AudioToolbox
import CoreAudio
import DirigibleCore
import os

/// The stereo frame ring of one listened device (decision 0044). The input IOProc of the device
/// pushes, and the render of its output unit pulls. A copy is the same ring. `Storage` holds
/// pointers and `UnsafeAtomic` values, as `CaptureRing`, and two ARC values for the speaker guard:
/// `loopback` and `wake`. So no IO path copies `storage.pointee` whole: it reads one field.
///
/// `head` and `tail` are monotonic frame counts. The push loads `tail` acquiring and stores `head`
/// releasing. The pull loads `head` acquiring and stores `tail` releasing.
struct ListenRing: @unchecked Sendable {
    /// Frames per side: 0.68 s at 48 kHz.
    static let capacity = 1 << 15

    struct Storage {
        let left: UnsafeMutablePointer<Float>
        let right: UnsafeMutablePointer<Float>
        let head: UnsafeAtomic<Int>
        let tail: UnsafeAtomic<Int>
        /// The middle slot and the fresh bit of the mix (`ListenMix`). It stays with the context.
        let mixState: UnsafeAtomic<Int>
        /// The gain ramp in frames: 5 ms at the rate of the ring.
        let rampFrames: UnsafeAtomic<Int>
        /// The writer side of the mix, until `deallocateBytes`. Only `setMix` reaches it.
        var mix: UnsafeMutablePointer<ListenMix>?
        /// The push side of the mix, until `deallocateBytes`. Only the push reaches it.
        var mixReader: UnsafeMutablePointer<ListenMixReader>?
        /// The frame count of the last push. The render reads it to grow its rule.
        let lastPush: UnsafeAtomic<Int>
        /// The pushes that found no room.
        let dropped: UnsafeAtomic<Int>
        /// The speaker flag in bit 0, the loopback flag in bit 1, and the ticket of their store
        /// above them.
        let speakers: UnsafeAtomic<UInt64>
        /// The last ticket that a refresh took (fetch-and-add).
        let tickets: UnsafeAtomic<UInt64>
        /// The control state of the speaker guard. A pointer, so a copy of the storage on an IO
        /// thread does no retain. No IO callback takes the lock.
        let watchState: UnsafeMutablePointer<OSAllocatedUnfairLock<WatchState>>
        /// The loopback devices of the listened input. An output that contains one feeds the
        /// monitor into its own input.
        let loopback: Loopback
        /// Called after each refresh of the speaker guard, on the thread of the refresh.
        let wake: @Sendable () -> Void
        /// Only the render reads or writes it.
        var rule: DriftRule
    }

    private let storage: UnsafeMutablePointer<Storage>

    /// The length of a gain ramp: 5 ms.
    static func rampFrames(rate: Double) -> Int { max(1, Int((rate * 0.005).rounded())) }

    /// Writes zeros to every frame, so the IO threads never touch a new page first. The speaker
    /// flag starts true: the render plays zeros until the first read of the default output.
    init(
        rate: Double, inputBlock: Int, pull: Int, loopback: Loopback = .devices([]),
        wake: @escaping @Sendable () -> Void = {}
    ) {
        let left = UnsafeMutablePointer<Float>.allocate(capacity: Self.capacity)
        let right = UnsafeMutablePointer<Float>.allocate(capacity: Self.capacity)
        left.initialize(repeating: 0, count: Self.capacity)
        right.initialize(repeating: 0, count: Self.capacity)
        let watchState = UnsafeMutablePointer<OSAllocatedUnfairLock<WatchState>>.allocate(capacity: 1)
        watchState.initialize(to: OSAllocatedUnfairLock(initialState: WatchState()))
        let (mix, reader) = ListenMix.allocate()
        storage = .allocate(capacity: 1)
        storage.initialize(
            to: Storage(
                left: left, right: right, head: .create(0), tail: .create(0), mixState: .create(1),
                rampFrames: .create(Self.rampFrames(rate: rate)), mix: mix, mixReader: reader, lastPush: .create(0),
                dropped: .create(0), speakers: .create(1), tickets: .create(0), watchState: watchState,
                loopback: loopback, wake: wake, rule: DriftRule(inputBlock: inputBlock, pull: pull, rate: rate)))
    }

    /// Frees the frames and the mix after a clean detach and a clean unit stop: no IO call can
    /// come. The caller makes sure first that no `setMix` can come.
    func deallocateBytes() {
        storage.pointee.left.deallocate()
        storage.pointee.right.deallocate()
        ListenMix.deallocate(storage.pointee.mix!, storage.pointee.mixReader!)
        storage.pointee.mix = nil
        storage.pointee.mixReader = nil
    }

    /// True until `deallocateBytes` frees the mix. For tests.
    var holdsMixSlots: Bool { storage.pointee.mix != nil }

    /// The allocations of the coefficients, the played coefficients, the section states, and the
    /// scratch, until `deallocateBytes` frees them. For tests.
    var cascadeStorage: [UnsafeRawPointer] {
        let reader = storage.pointee.mixReader!.pointee
        return [
            UnsafeRawPointer(reader.coefficients), UnsafeRawPointer(reader.played), UnsafeRawPointer(reader.states),
            UnsafeRawPointer(reader.scratch),
        ]
    }

    /// Frees the frames and the atomics. Only for a ring that no IO call or listener reached.
    func deallocate() {
        deallocateBytes()
        let ring = storage.pointee
        for atomic in [ring.head, ring.tail, ring.mixState, ring.rampFrames, ring.lastPush, ring.dropped] {
            atomic.destroy()
        }
        for atomic in [ring.speakers, ring.tickets] { atomic.destroy() }
        ring.watchState.deinitialize(count: 1)
        ring.watchState.deallocate()
        storage.deinitialize(count: 1)
        storage.deallocate()
    }

    /// The client data of the IOProc, the render, and the speaker listeners.
    var context: UnsafeMutableRawPointer { UnsafeMutableRawPointer(storage) }

    /// The ring of a client data pointer.
    init(context: UnsafeMutableRawPointer) { storage = context.assumingMemoryBound(to: Storage.self) }

    /// The next push uses `tracks`, each with its match cascade in `cascades`, its EQ sections in
    /// `eqs`, its detector parameters in `compressors`, and its de-ess parameters in `deesses`, or
    /// dry. The frames in the ring keep the mix of their push. One caller at a time, and none after
    /// `deallocateBytes`.
    func setMix(
        _ tracks: [ListenTrack], cascades: [TrackID: MatchCascade] = [:], eqs: [TrackID: EQSections] = [:],
        compressors: [TrackID: CompressorDetector.Parameters] = [:],
        deesses: [TrackID: DeEssDetector.Parameters] = [:]
    ) {
        storage.pointee.mix!.pointee.write(
            tracks, cascades: cascades, eqs: eqs, compressors: compressors, deesses: deesses,
            state: storage.pointee.mixState)
    }

    /// The largest reduction e in dB of each compressed track of the mix over the last push (decision
    /// 0084 D8). One caller at a time with `setMix`, and none after `deallocateBytes`.
    var reductions: [TrackID: Float] {
        storage.pointee.mix!.pointee.reductions(in: storage.pointee.mixReader!.pointee.meters)
    }

    /// The largest de-ess cut in dB of each de-essed track of the mix over the last push (decision
    /// 0086). The same rules as `reductions`.
    var deessReductions: [TrackID: Float] {
        storage.pointee.mix!.pointee.reductions(in: storage.pointee.mixReader!.pointee.deessMeters)
    }

    /// The largest noise gate cut in dB of each gated track of the mix over the last push (decision
    /// 0088). The same rules as `reductions`.
    var gateReductions: [TrackID: Float] {
        storage.pointee.mix!.pointee.reductions(in: storage.pointee.mixReader!.pointee.gateMeters)
    }

    /// The 16 split state values of the de-ess of `track`, or none when the track does not play.
    /// For tests, while no push runs.
    func deessSplit(of track: TrackID) -> [Double] {
        guard let index = storage.pointee.mix!.pointee.index(of: track) else { return [] }
        let split = storage.pointee.mixReader!.pointee.deessScratch[index].split
        return Array(UnsafeBufferPointer(start: split, count: 16))
    }

    var droppedPushes: Int { storage.pointee.dropped.load(ordering: .relaxed) }

    /// The frames in the ring. For tests.
    var available: Int {
        storage.pointee.head.load(ordering: .acquiring) - storage.pointee.tail.load(ordering: .relaxed)
    }

    /// Empties the ring and makes a new drift rule. Call it only while no render runs: before
    /// the first unit start, or after a clean unit stop (probe P9: no render after the stop
    /// returns). The IOProc can still push.
    func prepare(rate: Double, inputBlock: Int, pull: Int) {
        storage.pointee.rule = DriftRule(inputBlock: inputBlock, pull: pull, rate: rate)
        storage.pointee.rampFrames.store(Self.rampFrames(rate: rate), ordering: .relaxed)
        storage.pointee.tail.store(storage.pointee.head.load(ordering: .acquiring), ordering: .releasing)
    }

    /// Zeros for good: a ticket that no refresh reaches. It keeps the loopback flag, so a wake
    /// after it does not report a play.
    func mute() { storeSpeakers(true, loopback: feedsItself, ticket: UInt64.max >> 2) }

    /// True while the render must play zeros: the default output is the built-in speakers.
    var speakers: Bool { storage.pointee.speakers.load(ordering: .relaxed) & 1 == 1 }

    /// True when the last refresh found a loopback device of the input in the output.
    var feedsItself: Bool { storage.pointee.speakers.load(ordering: .relaxed) & 2 == 2 }

    /// A new ticket, larger than each ticket before it, also on another thread.
    func nextTicket() -> UInt64 { storage.pointee.tickets.wrappingIncrementThenLoad(ordering: .relaxed) }

    /// Stores the flags only when no newer ticket stored first.
    func storeSpeakers(_ speakers: Bool, loopback: Bool = false, ticket: UInt64) {
        let word = ticket << 2 | (loopback ? 2 : 0) | (speakers ? 1 : 0)
        var stored = storage.pointee.speakers.load(ordering: .relaxed)
        while stored >> 2 < ticket {
            let (exchanged, original) = storage.pointee.speakers.compareExchange(
                expected: stored, desired: word, ordering: .relaxed)
            if exchanged { return }
            stored = original
        }
    }

    var watchState: OSAllocatedUnfairLock<WatchState> { storage.pointee.watchState.pointee }

    var loopback: Loopback { storage.pointee.loopback }

    /// Tells the owner that a refresh stored the flags.
    func woke() { storage.pointee.wake() }

    /// The IOProc side.
    func push(_ input: UnsafePointer<AudioBufferList>) { Self.push(storage, input) }

    /// The listen IOProc (decision 0013 Callbacks): its client data is the ring context.
    static let ioProc: AudioDeviceIOProc = { _, _, input, _, _, _, context in
        guard let context else { return noErr }
        push(context.assumingMemoryBound(to: Storage.self), input)
        return noErr
    }

    /// The render of the output unit: 2 non-interleaved Float32 channels at the input rate.
    static let render: AURenderCallback = { context, _, _, _, frames, data in
        guard let data, data.pointee.mNumberBuffers >= 2 else { return noErr }
        let buffers = UnsafeMutableAudioBufferListPointer(data)
        guard let left = buffers[0].mData, let right = buffers[1].mData else { return noErr }
        pull(
            context.assumingMemoryBound(to: Storage.self), frames: Int(frames),
            left: left.assumingMemoryBound(to: Float.self), right: right.assumingMemoryBound(to: Float.self))
        return noErr
    }

    /// The render side: `frames` frames into `left` and `right`.
    func pull(frames: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
        Self.pull(storage, frames: frames, left: left, right: right)
    }

    // MARK: Real-time path: pointer math, memcpy, adds, and atomic loads and stores only.

    /// Asks the rule what to do, copies the frames, and moves `tail`. A drop reads one frame more
    /// than the call, and a repeat reads one less and plays its last frame two times. While the
    /// speaker flag is true, the render still pops, so the delay stays at the target, and writes
    /// zeros.
    private static func pull(
        _ storage: UnsafeMutablePointer<Storage>, frames: Int, left: UnsafeMutablePointer<Float>,
        right: UnsafeMutablePointer<Float>
    ) {
        let head = storage.pointee.head.load(ordering: .acquiring)
        let tail = storage.pointee.tail.load(ordering: .relaxed)
        let pushed = storage.pointee.lastPush.load(ordering: .relaxed)
        let silent = storage.pointee.speakers.load(ordering: .relaxed) & 1 == 1
        guard
            case .play(let skip, let read) = storage.pointee.rule.pull(
                frames: frames, available: head - tail, pushed: pushed)
        else {
            left.update(repeating: 0, count: frames)
            right.update(repeating: 0, count: frames)
            return
        }
        let start = tail + skip
        let copied = min(read, frames)
        copy(from: storage.pointee.left, at: start, to: left, count: copied)
        copy(from: storage.pointee.right, at: start, to: right, count: copied)
        for frame in copied..<frames {
            left[frame] = copied > 0 ? left[copied - 1] : 0
            right[frame] = copied > 0 ? right[copied - 1] : 0
        }
        storage.pointee.tail.store(start + read, ordering: .releasing)
        if silent {
            left.update(repeating: 0, count: frames)
            right.update(repeating: 0, count: frames)
        }
    }

    /// Copies `count` frames of one side out of the ring at the frame count `position`, in two
    /// parts when they cross the end.
    private static func copy(
        from side: UnsafeMutablePointer<Float>, at position: Int, to target: UnsafeMutablePointer<Float>, count: Int
    ) {
        let index = position & (capacity - 1)
        let first = min(count, capacity - index)
        target.update(from: side + index, count: first)
        (target + first).update(from: side, count: count - first)
    }
}
