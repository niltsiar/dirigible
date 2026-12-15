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
    /// The frames before the piece start `start` from which the detector runs: from the first grid
    /// frame of the M + G frames before it (0084 D3). The grid is on session frames, so a frame gets
    /// the same grid phase in each read.
    func detectorLead(before start: Int) -> Int {
        let (low, grid) = (start - memory, CompressorDetector.grid)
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

    /// Sets `post` to the factor after the compressor: the fade-weighted mean of the layer factors of
    /// the clips at a frame, or 1 where the fade weights sum to 0, times `trackGain`.
    func finishPost(count: Int, trackGain: Gain) {
        let gain = Float(pow(10, trackGain.dB / 20))
        for frame in 0..<count {
            let weight = gains[frame]
            post[frame] = (weight > 0 ? post[frame] / weight : 1) * gain
        }
    }

    /// The compressor pass: runs the detector over the `lead` + `count` frames of `left` and `right`
    /// from a cold start, with no gain in the `lead` frames, and adds the piece frames times their
    /// gain and `post` to `out[0]` and `out[1]` from `target`. Returns the largest e of the piece
    /// frames, not of the `lead` frames (0084 D8).
    func compress(
        _ left: UnsafePointer<Float>, _ right: UnsafePointer<Float>, with parameters: CompressorDetector.Parameters,
        lead: Int, count: Int, into out: UnsafePointer<UnsafeMutablePointer<Float>>, at target: Int
    ) -> Float {
        var detector = CompressorDetector(parameters: parameters, scratch: detectorScratch)
        detector.run(left, right, count: lead, gains: nil)
        let largest = detector.run(left + lead, right + lead, count: count, gains: gains)
        let frames = vDSP_Length(count)
        vDSP_vmul(gains, 1, post, 1, gains, 1, frames)
        vDSP_vma(left + lead, 1, gains, 1, out[0] + target, 1, out[0] + target, 1, frames)
        vDSP_vma(right + lead, 1, gains, 1, out[1] + target, 1, out[1] + target, 1, frames)
        return largest
    }
}
