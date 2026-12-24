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
    /// factor at `layerFrame(in:at:through:)`, so that sound plays under the envelope and the ride
    /// of its clip (0084 D3). Where the sounds of two clips overlap in a gap, it is the mean of the
    /// two layer factors with the weight of `layerFrame`. `clips` holds each clip within the ring and
    /// the ramps of the piece, in start order.
    func finishPost(_ factors: PostFactors, clips: [SoundingClip], trackGain: Gain, chain: Chain) {
        let gain = Float(pow(10, trackGain.dB / 20))
        let start = factors.piece.lowerBound.count
        var layer: (clip: Int, frame: Int, factor: Float)?
        var next: (clip: Int, factor: Float)?
        for frame in 0..<(factors.piece.upperBound.count - start) {
            let weight = gains[frame]
            if weight > 0 {
                post[frame] = post[frame] / weight * gain
                continue
            }
            let (clip, at, toward) = layerFrame(in: clips, at: start + frame, through: chain)
            if layer?.clip != clip || layer?.frame != at {
                layer = (clip, at, layerFactor(of: clips[clip].clip, at: at))
            }
            var factor = layer!.factor
            if let toward {
                if next?.clip != toward.clip {
                    next = (toward.clip, layerFactor(of: clips[toward.clip].clip, at: 0))
                }
                factor += toward.weight * (next!.factor - factor)
            }
            post[frame] = factor * gain
        }
    }

    /// The index in `clips` of the clip whose sound plays at the session frame `frame`, and the
    /// nearest frame of that clip: the clip that holds the frame, else the last clip that ended, whose
    /// ring sounds there, else the next clip. With a match, the next clip sounds before its start. When
    /// its gate ramp opens after the ramp and the EQ ring of the last clip, it is the clip from there
    /// on. Else both clips sound at one frame, and `toward` is the next clip with its weight: one gate
    /// ramp from 0 to 1, over the longer ramp of the two edges in the gap, so no frame has a step. The
    /// match ring of the last clip ends at the context, so the weight is 1 there. A gate ramp of a clip
    /// before or after the two can keep the gate open, so such a frame shares too. A clip outside the
    /// read window is silent at the frame, so each read of a frame that sounds gives the same factor.
    private func layerFrame(
        in clips: [SoundingClip], at frame: Int, through chain: Chain
    ) -> (index: Int, frame: Int, toward: (clip: Int, weight: Float)?) {
        var (ended, coming): (Int?, Int?) = (nil, nil)
        for (index, sounding) in clips.enumerated() {
            let (first, end) = (sounding.clip.start.count, sounding.clip.end.count)
            if first > frame {
                coming = index
                break
            }
            if end > frame { return (index, frame - first, nil) }
            if ended.map({ clips[$0].clip.end.count <= end }) ?? true { ended = index }
        }
        guard let last = ended else { return (coming ?? 0, 0, nil) }
        let clip = clips[last].clip
        if chain.match != nil, let next = coming {
            let (end, start) = (clip.end.count, clips[next].clip.start.count)
            let (rampOut, rampIn) = (ramp(clip.fades.fadeOut), ramp(clips[next].clip.fades.fadeIn))
            let (ring, shared) = ((chain.eq?.length ?? 1) - 1, min(start, end + filter.contextFrames))
            var (low, high) = (start - rampIn, start - rampIn)
            if low < end + rampOut + ring {
                (low, high) = (max(end, start - max(rampIn, rampOut)), shared)
            } else {
                let opening = clips[next...].reduce(low) { min($0, $1.clip.start.count - ramp($1.clip.fades.fadeIn)) }
                let closing = clips[..<next].reduce(0) { max($0, $1.clip.end.count + ramp($1.clip.fades.fadeOut)) }
                if opening < low {
                    (low, high) = (max(end, opening), shared)
                } else if low < closing + ring {
                    high = min(shared, closing + ring)
                }
            }
            if frame >= max(low, high) { return (next, 0, nil) }
            if frame >= low {
                let weight = Self.rampValue(distance: high - frame, length: high - low)
                return (last, clip.length.count - 1, (clip: next, weight: weight))
            }
        }
        return (last, clip.length.count - 1, nil)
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
