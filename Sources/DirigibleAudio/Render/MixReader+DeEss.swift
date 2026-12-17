import DirigibleCore
import Foundation

extension TrackStage {
    /// The de-ess pass (decision 0086) over the `lead` + `count` frames of `left` and `right`, the
    /// EQ output: runs the detector from a cold start with no gain from the first grid frame of the
    /// M_d frames before the piece, and writes the de-essed piece frames in place. The `lead` starts
    /// on a grid frame, so a longer `lead` (the M + G of a compressor) changes no gain (C2). It runs
    /// in blocks of at most `ListenEQ.chunkLimit` frames, and each run flushes the split state, so a
    /// silence after a clip end does no subnormal math. An output frame whose input was exactly 0
    /// for the last K frames is 0, so the ring of the split ends in digital silence. Returns the
    /// largest cut of the piece frames, not of the `lead` frames.
    func deEss(
        _ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>,
        with parameters: DeEssDetector.Parameters, lead: Int, count: Int
    ) -> Float {
        let (block, ending) = (ListenEQ.chunkLimit, parameters.ending)
        var detector = DeEssDetector(parameters: parameters, scratch: deessScratch)
        let grid = DeEssDetector.grid
        var done = max(0, lead - deessMemory + grid - 1) / grid * grid
        while done < lead {
            let frames = min(block, lead - done)
            detector.run(left + done, right + done, count: frames, gains: nil)
            done += frames
        }
        /// The last frame before `lead` with an input that is not 0, or a frame K frames before
        /// the last K frames when they are all 0.
        func lastSounding(_ samples: UnsafePointer<Float>) -> Int {
            var frame = lead - 1
            while frame >= max(0, lead - ending), samples[frame] == 0 { frame -= 1 }
            return frame >= max(0, lead - ending) ? frame : lead - ending - 1
        }
        var (lastLeft, lastRight) = (lastSounding(left), lastSounding(right))
        var largest = Float(0)
        while done < lead + count {
            let frames = min(block, lead + count - done)
            // With no 0 input in the block, each frame is its own last sounding frame.
            guard Self.containsZero(left + done, count: frames) || Self.containsZero(right + done, count: frames)
            else {
                largest = max(largest, detector.run(left + done, right + done, count: frames, gains: deessGains))
                done += frames
                (lastLeft, lastRight) = (done - 1, done - 1)
                continue
            }
            deessInput.update(from: left + done, count: frames)
            (deessInput + block).update(from: right + done, count: frames)
            largest = max(largest, detector.run(left + done, right + done, count: frames, gains: deessGains))
            for frame in 0..<frames {
                let at = done + frame
                if deessInput[frame] != 0 { lastLeft = at }
                if deessInput[block + frame] != 0 { lastRight = at }
                if at - lastLeft >= ending { left[at] = 0 }
                if at - lastRight >= ending { right[at] = 0 }
            }
            done += frames
        }
        return largest
    }

    /// True when one of the `count` samples is 0 or -0: the smallest magnitude bits are 0.
    private static func containsZero(_ samples: UnsafePointer<Float>, count: Int) -> Bool {
        var smallest = UInt32.max
        for index in 0..<count { smallest = min(smallest, samples[index].bitPattern & 0x7fff_ffff) }
        return smallest == 0
    }
}
