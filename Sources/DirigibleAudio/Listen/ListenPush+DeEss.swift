// MARK: Real-time path: pointer math, Float conversion, and the vForce calls of the detector only.

extension ListenRing {
    /// True when both are nil, or both have the same box and the same split sections: a cut change
    /// keeps the de-ess state (decision 0086).
    static func sameSplit(_ one: DeEssDetector.Parameters?, _ other: DeEssDetector.Parameters?) -> Bool {
        guard let one, let other else { return one == nil && other == nil }
        return one.box == other.box && one.high == other.high && one.low == other.low
    }

    /// Runs the de-ess of `track` on `count` frames of the section output `left` and `right` (nil
    /// for a mono track), as the track stage does on the EQ output (decision 0086): the Float value
    /// of each frame goes to `samples`, the left side from 0 and the right side from
    /// `ListenEQ.chunkLimit`, and the detector writes the de-essed frames there in place. A mono
    /// track runs one side as both channels of the detector. The section output stays, so the
    /// compressor detector hears the track before the de-ess. Returns the largest cut in dB of the
    /// grid frames of the chunk, or nil when the track plays no de-ess.
    static func deEss(
        _ track: UnsafeMutablePointer<ListenPushEntry>, _ left: UnsafePointer<Double>,
        _ right: UnsafePointer<Double>?, count: Int, samples: UnsafeMutablePointer<Float>,
        gains: UnsafeMutablePointer<Float>
    ) -> Float? {
        guard track.pointee.deess != nil else { return nil }
        let rightSamples = right == nil ? samples : samples + ListenEQ.chunkLimit
        for frame in 0..<count { samples[frame] = Float(left[frame]) }
        if let right {
            for frame in 0..<count { rightSamples[frame] = Float(right[frame]) }
        }
        return track.pointee.deess?.run(samples, rightSamples, count: count, gains: gains)
    }
}
