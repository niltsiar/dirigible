import Accelerate
import DirigibleCore
import Foundation

/// The factors after the compressor of a piece (decision 0084 D3): `MixReader.add` adds the fade
/// weight of each clip frame in `piece` to `weights`, and the weight times the factor of the gain
/// layers of the clip to `layers`.
struct PostFactors {
    let weights: UnsafeMutablePointer<Float>
    let layers: UnsafeMutablePointer<Float>
    let piece: Range<Frames>
}

extension TrackStage {
    /// The frames before the piece start `start` from which the detectors run: from the first grid
    /// frame of the `memory` frames before it, M + G by default (0084 D3). The grid is on session
    /// frames, so a frame gets the same grid phase in each read.
    func detectorLead(before start: Int, memory: Int? = nil) -> Int {
        let (low, grid) = (start - (memory ?? self.memory), CompressorDetector.grid)
        let first = low >= 0 ? (low + grid - 1) / grid * grid : -(-low / grid * grid)
        return start - first
    }

    /// Zeros `gains` and `post` over `piece`, for the weights and the weighted layer factors.
    func postFactors(_ piece: Range<Frames>) -> PostFactors {
        let count = piece.upperBound.count - piece.lowerBound.count
        gains.update(repeating: 0, count: count)
        post.update(repeating: 0, count: count)
        return PostFactors(weights: gains, layers: post, piece: piece)
    }

    /// Sets `post` to the factor after the compressor over the piece of `factors`, times `trackGain`:
    /// the fade-weighted mean of the layer factors of the clips at a frame. Where the fade weights
    /// sum to 0 (an EQ ring, a match ramp, the first frame of a fade-in), the factor is the layer
    /// factor of the nearest frame of `clips`, so that sound plays under the envelope and the ride
    /// of its clip (0084 D3). `clips` holds each clip within the ring and the ramps of the piece.
    func finishPost(_ factors: PostFactors, clips: [SoundingClip], trackGain: Gain) {
        let gain = Float(pow(10, trackGain.dB / 20))
        let start = factors.piece.lowerBound.count
        var nearest: (clip: Int, frame: Int, factor: Float)?
        for frame in 0..<(factors.piece.upperBound.count - start) {
            let weight = gains[frame]
            if weight > 0 {
                post[frame] = post[frame] / weight * gain
                continue
            }
            let (clip, at) = nearestFrame(in: clips, to: start + frame)
            if nearest?.clip != clip || nearest?.frame != at {
                nearest = (clip, at, layerFactor(of: clips[clip].clip, at: at))
            }
            post[frame] = nearest!.factor * gain
        }
    }

    /// The index in `clips` and the clip frame of the clip frame nearest to the session frame
    /// `frame`; the earlier clip at a tie.
    private func nearestFrame(in clips: [SoundingClip], to frame: Int) -> (index: Int, frame: Int) {
        var best = (index: 0, frame: 0, distance: Int.max)
        for (index, sounding) in clips.enumerated() {
            let (first, end) = (sounding.clip.start.count, sounding.clip.end.count)
            let at = min(max(frame, first), end - 1)
            if abs(frame - at) < best.distance { best = (index, at - first, abs(frame - at)) }
        }
        return (best.index, best.frame)
    }

    /// The factor of the envelope and the ride of `clip` at the clip frame `frame`.
    private func layerFactor(of clip: Clip, at frame: Int) -> Float {
        guard clip.hasLayers else { return 1 }
        var (factor, scratch) = (Float(0), Float(0))
        withUnsafeMutablePointer(to: &factor) { factor in
            withUnsafeMutablePointer(to: &scratch) { scratch in
                envelopeFactors(
                    [clip.envelope, clip.ride], from: clip.offset + Frames(frame), decibels: 0,
                    into: UnsafeMutableBufferPointer(start: factor, count: 1),
                    scratch: UnsafeMutableBufferPointer(start: scratch, count: 1))
            }
        }
        return factor
    }

    /// The pass of the compressor and the noise gate: runs the detector over the `lead` + `count`
    /// frames of `left` and `right` from a cold start, with no gain in the `lead` frames, and sets
    /// `gains` to the gain of each piece frame times `post`. Returns the largest e and the largest
    /// e_g of the piece frames, not of the `lead` frames (0084 D8, 0088).
    func compress(
        _ left: UnsafePointer<Float>, _ right: UnsafePointer<Float>, with parameters: CompressorDetector.Parameters,
        lead: Int, count: Int
    ) -> CompressorDetector.Largest {
        var detector = CompressorDetector(parameters: parameters, scratch: detectorScratch)
        detector.run(left, right, count: lead, gains: nil)
        let largest = detector.run(left + lead, right + lead, count: count, gains: gains)
        vDSP_vmul(gains, 1, post, 1, gains, 1, vDSP_Length(count))
        return largest
    }

    /// Adds the `count` frames of `left` and `right` times their factor and the factor of its side
    /// of `pan` to `out[0]` and `out[1]` from `target`. The factor is `gains` (the detector gain
    /// times `post`) when `compressed`, else `post`.
    func addPost(
        _ left: UnsafePointer<Float>, _ right: UnsafePointer<Float>, compressed: Bool, count: Int,
        pan: (left: Double, right: Double)?, into out: UnsafePointer<UnsafeMutablePointer<Float>>, at target: Int
    ) {
        let frames = vDSP_Length(count)
        let (factors, scratch) = compressed ? (gains, post) : (post, gains)
        /// With a pan factor, `scratch` holds the factors times that factor.
        func addSide(_ source: UnsafePointer<Float>, side: Double?, to channel: Int) {
            var weights = factors
            if let side {
                var factor = Float(side)
                vDSP_vsmul(factors, 1, &factor, scratch, 1, frames)
                weights = scratch
            }
            vDSP_vma(source, 1, weights, 1, out[channel] + target, 1, out[channel] + target, 1, frames)
        }
        addSide(left, side: pan?.left, to: 0)
        addSide(right, side: pan?.right, to: 1)
    }
}
