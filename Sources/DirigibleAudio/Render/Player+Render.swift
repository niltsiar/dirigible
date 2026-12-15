import AVFoundation
import Accelerate
import DirigibleCore

/// The chunk render of a feed: the mix at the shuttle rate, and the crossfade from an old session.
extension Player {
    /// Renders the next `count` output frames of the feed. Output frame k is the mix at
    /// anchor + k x rate (forward) or anchor - 1 - k x rate (reverse), by linear interpolation
    /// (tape pitch). Reverse renders its positions in forward order, then flips them.
    func render(_ feed: Feed, count: Int, into buffer: AVAudioPCMBuffer) -> Bool {
        let rate = feed.shuttle.rate.rawValue
        let forward = feed.shuttle.direction == .forward
        let anchor = Double(feed.anchor.count)
        let first =
            forward ? anchor + Double(feed.scheduled) * rate : anchor - 1 - Double(feed.scheduled + count - 1) * rate
        let low = Int(first.rounded(.down))
        let span = Int((first + Double(count - 1) * rate).rounded(.down)) - low + 2
        if source.map({ Int($0.frameCapacity) < span }) ?? true {
            source = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: AVAudioFrameCount(span))
        }
        guard let source else { return false }
        feed.mix.render(Frames(low)..<Frames(low + span), into: source)
        var start = Float(first - Double(low))
        var step = Float(rate)
        var positions = [Float](repeating: 0, count: count)
        vDSP_vramp(&start, &step, &positions, 1, vDSP_Length(count))
        buffer.frameLength = AVAudioFrameCount(count)
        for channel in 0..<2 {
            let out = buffer.floatChannelData![channel]
            vDSP_vlint(source.floatChannelData![channel], positions, 1, out, 1, vDSP_Length(count), vDSP_Length(span))
            if !forward { vDSP_vrvrs(out, 1, vDSP_Length(count)) }
        }
        return true
    }

    /// Renders the chunk again with the `old` session, and mixes it into `buffer` (the new mix)
    /// with a linear ramp in output order: frame k of n is old x (1 - k/n) + new x k/n.
    func crossfade(_ feed: Feed, from old: Session, count: Int, into buffer: AVAudioPCMBuffer) -> Bool {
        if fadeBuffer.map({ Int($0.frameCapacity) < count }) ?? true {
            fadeBuffer = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: AVAudioFrameCount(chunk))
        }
        let new = feed.mix.session
        feed.mix.session = old
        defer { feed.mix.session = new }
        guard let fadeBuffer, render(feed, count: count, into: fadeBuffer) else { return false }
        // The whole frame index, then one scale: an added step of 1/n drifts at the chunk end.
        var (zero, one, scale) = (Float(0), Float(1), 1 / Float(count))
        var ramp = [Float](repeating: 0, count: count)
        let frames = vDSP_Length(count)
        vDSP_vramp(&zero, &one, &ramp, 1, frames)
        vDSP_vsmul(ramp, 1, &scale, &ramp, 1, frames)
        for channel in 0..<2 {
            let (from, to) = (fadeBuffer.floatChannelData![channel], buffer.floatChannelData![channel])
            // to = (to - from) x ramp + from
            vDSP_vsub(from, 1, to, 1, to, 1, frames)
            vDSP_vma(to, 1, ramp, 1, from, 1, to, 1, frames)
        }
        return true
    }
}
