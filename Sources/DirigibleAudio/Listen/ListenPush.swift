import AudioToolbox
import CoreAudio

/// The push state of one mix entry index: the applied gain, its ramp, and the generation of the
/// track that the state belongs to. Only the push reads or writes it. Frame `k` of a ramp plays
/// `start + step * k`, so no rounding error adds up over the ramp.
struct ListenPushEntry {
    var applied: Float = 0
    var target: Float = 0
    var start: Float = 0
    var step: Float = 0
    var elapsed = 0
    var length = 0
    var generation: UInt32 = 0
}

/// One device channel of the buffer list of a push: its first sample and the distance between its
/// samples. No samples: the list of the push does not have the channel.
struct ListenSource {
    var samples: UnsafePointer<Float>?
    var stride: Int
}

// MARK: Real-time path: pointer math, adds, and atomic loads and stores only.

extension ListenRing {
    /// Adds each track of the mix to the left and the right sum at its gain, then clips each frame
    /// of the sum to [-1, 1] (decision 0044). The
    /// push reads the input buffer list and never writes it, because the take writer IOProc copies
    /// the same list. It reads no channel by a track channel number: it finds the channels of the
    /// list of this call, buffer by buffer, so a track channel that the list does not have adds
    /// nothing, and a device channel over 64 adds nothing. Each track adds its own samples, so two
    /// tracks on one channel play it twice. A full ring drops the whole push.
    static func push(_ storage: UnsafeMutablePointer<Storage>, _ input: UnsafePointer<AudioBufferList>) {
        let count = Int(input.pointee.mNumberBuffers)
        // The buffers start one AudioBuffer before the end of the list type, as in
        // UnsafeMutableAudioBufferListPointer, but with no bounds check: the count is the HAL's.
        let buffers = UnsafeRawPointer(input + 1).assumingMemoryBound(to: AudioBuffer.self) - 1
        var frames = Int.max
        for index in 0..<count where buffers[index].mData != nil && buffers[index].mNumberChannels > 0 {
            frames = min(frames, Int(buffers[index].mDataByteSize) / (4 * Int(buffers[index].mNumberChannels)))
        }
        guard frames != .max, frames > 0 else { return }
        // One field at a time: a copy of `storage.pointee` reads `rule`, which the render writes.
        storage.pointee.lastPush.store(frames, ordering: .relaxed)
        let head = storage.pointee.head.load(ordering: .relaxed)
        guard frames <= capacity - (head - storage.pointee.tail.load(ordering: .acquiring)) else {
            storage.pointee.dropped.wrappingIncrement(ordering: .relaxed)
            return
        }
        let (left, right) = (storage.pointee.left, storage.pointee.right)
        let mask = capacity - 1
        for frame in 0..<frames {
            left[(head + frame) & mask] = 0
            right[(head + frame) & mask] = 0
        }
        let reader = storage.pointee.mixReader!
        let sources = reader.pointee.sources
        findSources(of: buffers, count: count, into: sources)
        let entries = ListenMixReader.front(of: reader, state: storage.pointee.mixState)
        let ramp = storage.pointee.rampFrames.load(ordering: .relaxed)
        for index in 0..<ListenMix.capacity where entries[index].generation != 0 {
            let entry = entries[index]
            let track = reader.pointee.pushed + index
            if track.pointee.generation != entry.generation {
                track.pointee = ListenPushEntry(generation: entry.generation)
            }
            if track.pointee.target != entry.gain {
                track.pointee.target = entry.gain
                track.pointee.start = track.pointee.applied
                track.pointee.step = (entry.gain - track.pointee.applied) / Float(ramp)
                track.pointee.elapsed = 0
                track.pointee.length = ramp
            }
            let sides = Sides(
                left: sources[Int(entry.left)], right: sources[Int(entry.right)], leftSum: left, rightSum: right,
                head: head)
            add(track, sides, frames: frames)
        }
        // Gains up to the fader top and tracks that add up can pass full scale: the headphones
        // get at most full scale.
        for frame in 0..<frames {
            let index = (head + frame) & mask
            left[index] = min(max(left[index], -1), 1)
            right[index] = min(max(right[index], -1), 1)
        }
        storage.pointee.head.store(head + frames, ordering: .releasing)
    }

    /// The source channel and the ring frames of each side of one track in one push.
    private struct Sides {
        let left: ListenSource
        let right: ListenSource
        let leftSum: UnsafeMutablePointer<Float>
        let rightSum: UnsafeMutablePointer<Float>
        let head: Int

        @inline(__always) func add(frame: Int, gain: Float) {
            let index = (head + frame) & (ListenRing.capacity - 1)
            if let samples = left.samples { leftSum[index] += gain * samples[frame * left.stride] }
            if let samples = right.samples { rightSum[index] += gain * samples[frame * right.stride] }
        }
    }

    /// Adds one track. In a ramp, the applied gain moves one step per frame and ends at the target.
    private static func add(_ track: UnsafeMutablePointer<ListenPushEntry>, _ sides: Sides, frames: Int) {
        let ramped = min(frames, track.pointee.length - track.pointee.elapsed)
        for frame in 0..<ramped {
            track.pointee.elapsed += 1
            track.pointee.applied =
                track.pointee.elapsed == track.pointee.length
                ? track.pointee.target : track.pointee.start + track.pointee.step * Float(track.pointee.elapsed)
            sides.add(frame: frame, gain: track.pointee.applied)
        }
        let gain = track.pointee.applied
        guard gain != 0 else { return }
        for frame in ramped..<frames { sides.add(frame: frame, gain: gain) }
    }

    /// The source of each device channel under 64 in the list of this call.
    private static func findSources(
        of buffers: UnsafePointer<AudioBuffer>, count: Int, into sources: UnsafeMutablePointer<ListenSource>
    ) {
        sources.update(repeating: ListenSource(samples: nil, stride: 0), count: ListenMix.channelLimit)
        var channel = 0
        for index in 0..<count {
            let buffer = buffers[index]
            let width = Int(buffer.mNumberChannels)
            defer { channel += width }
            guard let data = buffer.mData else { continue }
            let samples = UnsafePointer<Float>(data.assumingMemoryBound(to: Float.self))
            for offset in 0..<width where channel + offset < ListenMix.channelLimit {
                sources[channel + offset] = ListenSource(samples: samples + offset, stride: width)
            }
        }
    }
}
