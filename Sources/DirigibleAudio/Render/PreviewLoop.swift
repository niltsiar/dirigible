import AVFoundation
import Atomics

/// The samples of one sound of a preview window, in two channels, in their own allocations until the
/// last owner goes.
final class LoopSound {
    let left: UnsafeMutablePointer<Float>
    let right: UnsafeMutablePointer<Float>
    let count: Int

    /// `channels` are two channels of one length, with at least one frame.
    init(_ channels: [[Float]]) {
        count = channels[0].count
        left = LoopSound.copy(channels[0])
        right = LoopSound.copy(channels[1])
    }

    deinit {
        left.deallocate()
        right.deallocate()
    }

    private static func copy(_ samples: [Float]) -> UnsafeMutablePointer<Float> {
        let memory = UnsafeMutablePointer<Float>.allocate(capacity: samples.count)
        samples.withUnsafeBufferPointer { memory.initialize(from: $0.baseAddress!, count: $0.count) }
        return memory
    }
}

/// The engine of an effect preview (decision 0054): one source node, whose render block loops one
/// sound and counts its frames. This is the writer side of the triple buffer of decision 0044
/// (`ListenMix`), and `PreviewLoopReader` is the side of the render block. One caller at a time.
final class PreviewLoop {
    let engine = AVAudioEngine()
    private let slots: UnsafeMutablePointer<PreviewLoopReader.Slot>
    private let state: UnsafeAtomic<Int>
    private let reader: UnsafeMutablePointer<PreviewLoopReader>
    private var back = 2
    /// The sound of each slot. The block can read a slot until an exchange gives it back.
    private var owners: [LoopSound?] = [nil, nil, nil]

    /// Nil when the engine takes no format at `rate`.
    init?(output: Player.Output, rate: Int) {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 2) else { return nil }
        // Before the first read of `mainMixerNode`, as the Player.
        if output != .device {
            guard (try? engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)) != nil
            else { return nil }
        }
        slots = .allocate(capacity: 3)
        slots.initialize(repeating: .empty, count: 3)
        state = .create(1)
        reader = .allocate(capacity: 1)
        reader.initialize(to: PreviewLoopReader(slots: UnsafePointer(slots), state: state))
        let node = PreviewLoopReader.node(reader, format: format)
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
    }

    deinit {
        engine.stop()
        reader.pointee.tail.deallocate()
        reader.deallocate()
        slots.deallocate()
        state.destroy()
    }

    /// The next pull with no crossfade goes over to `sound`. With the `range` of the sound before it,
    /// `sound` has the same frame count and keeps the place in the loop, else it starts at its frame 0.
    /// `range` is not 0, the range of an empty slot.
    func play(_ sound: LoopSound, range: Int) {
        slots[back] = PreviewLoopReader.Slot(
            left: UnsafePointer(sound.left), right: UnsafePointer(sound.right), count: sound.count, range: range)
        owners[back] = sound
        let middle = state.exchange(back | PreviewLoopReader.fresh, ordering: .acquiringAndReleasing)
        back = middle & PreviewLoopReader.slotMask
        owners[back] = nil
    }

    /// Drops each sound, so the next one starts at its frame 0 with no crossfade. Only after
    /// `engine.stop()`: no render runs.
    func clear() {
        slots.update(repeating: .empty, count: 3)
        reader.pointee.front = 0
        reader.pointee.place = 0
        reader.pointee.faded = PreviewLoopReader.fadeFrames
        state.store(1, ordering: .releasing)
        back = 2
        owners = [nil, nil, nil]
    }
}

/// The side of the render block of a `PreviewLoop`: the front slot, the place in its loop, and the
/// crossfade. Only the block reads or writes it while the engine runs.
struct PreviewLoopReader {
    /// One sound, or no sound: count 0 and range 0.
    struct Slot {
        let left: UnsafePointer<Float>?
        let right: UnsafePointer<Float>?
        let count: Int
        let range: Int

        static var empty: Slot { Slot(left: nil, right: nil, count: 0, range: 0) }
    }

    /// The bit over the index of the middle slot (0, 1, or 2) in the state word.
    static let fresh = 4
    static let slotMask = 3
    /// The frames of a crossfade: 5 ms at 48 kHz, as the gain ramp of the monitor.
    static let fadeFrames = 240

    let slots: UnsafePointer<Slot>
    let state: UnsafeAtomic<Int>
    /// The frames of the old sound in a crossfade: `fadeFrames` left, then `fadeFrames` right.
    let tail: UnsafeMutablePointer<Float>
    var front = 0
    var place = 0
    /// The frames of the crossfade that played: `fadeFrames` with no crossfade.
    var faded = Self.fadeFrames

    init(slots: UnsafePointer<Slot>, state: UnsafeAtomic<Int>) {
        self.slots = slots
        self.state = state
        tail = .allocate(capacity: 2 * Self.fadeFrames)
        tail.initialize(repeating: 0, count: 2 * Self.fadeFrames)
    }

    /// The source node that reads `reader`, which outlives each render of the node. A static function
    /// of a nonisolated type, so the block has no isolation (decision 0013, **Callbacks**).
    static func node(_ reader: UnsafeMutablePointer<PreviewLoopReader>, format: AVAudioFormat) -> AVAudioSourceNode {
        nonisolated(unsafe) let reader = reader
        return AVAudioSourceNode(format: format) { @Sendable (_, _, frames, output) -> OSStatus in
            PreviewLoopReader.render(reader, frames: Int(frames), to: output)
            return noErr
        }
    }

    // MARK: Real-time path: pointer math, memcpy, adds, and one atomic load or exchange only.

    /// Loops the front slot into `output`. In a crossfade, a frame is the old sound plus its share of
    /// the way to the new one.
    private static func render(
        _ reader: UnsafeMutablePointer<PreviewLoopReader>, frames: Int, to output: UnsafeMutablePointer<AudioBufferList>
    ) {
        let buffers = UnsafeMutableAudioBufferListPointer(output)
        guard output.pointee.mNumberBuffers >= 2, let leftData = buffers[0].mData, let rightData = buffers[1].mData
        else { return }
        let left = leftData.assumingMemoryBound(to: Float.self)
        let right = rightData.assumingMemoryBound(to: Float.self)
        takeFresh(reader)
        let slot = reader.pointee.slots[reader.pointee.front]
        guard slot.count > 0 else {
            left.update(repeating: 0, count: frames)
            right.update(repeating: 0, count: frames)
            return
        }
        reader.pointee.place = copy(slot, from: reader.pointee.place, to: left, right, frames: frames)
        let faded = reader.pointee.faded
        let fading = min(frames, fadeFrames - faded)
        let oldLeft = reader.pointee.tail + faded
        let oldRight = oldLeft + fadeFrames
        for frame in 0..<fading {
            let share = Float(faded + frame + 1) / Float(fadeFrames)
            left[frame] = oldLeft[frame] + (left[frame] - oldLeft[frame]) * share
            right[frame] = oldRight[frame] + (right[frame] - oldRight[frame]) * share
        }
        reader.pointee.faded = faded + fading
    }

    /// With no crossfade, takes a fresh middle slot and starts the crossfade to it. The next frames of
    /// the old sound go to `tail` before the exchange, because the writer can free that sound after it.
    /// The exchange acquires the slot and the samples of the writer, and releases the reads of the block.
    private static func takeFresh(_ reader: UnsafeMutablePointer<PreviewLoopReader>) {
        guard reader.pointee.faded == fadeFrames, reader.pointee.state.load(ordering: .relaxed) & fresh != 0
        else { return }
        let old = reader.pointee.slots[reader.pointee.front]
        if old.count > 0 {
            let tail = reader.pointee.tail
            _ = copy(old, from: reader.pointee.place, to: tail, tail + fadeFrames, frames: fadeFrames)
            reader.pointee.faded = 0
        }
        let middle = reader.pointee.state.exchange(reader.pointee.front, ordering: .acquiringAndReleasing)
        reader.pointee.front = middle & slotMask
        if reader.pointee.slots[reader.pointee.front].range != old.range { reader.pointee.place = 0 }
    }

    /// Copies `frames` frames of the loop of `slot` from its frame `place`, and gives the place after them.
    private static func copy(
        _ slot: Slot, from place: Int, to left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>,
        frames: Int
    ) -> Int {
        guard let slotLeft = slot.left, let slotRight = slot.right else { return place }
        var (place, done) = (place, 0)
        while done < frames {
            let count = min(frames - done, slot.count - place)
            (left + done).update(from: slotLeft + place, count: count)
            (right + done).update(from: slotRight + place, count: count)
            done += count
            place += count
            if place == slot.count { place = 0 }
        }
        return place
    }
}
