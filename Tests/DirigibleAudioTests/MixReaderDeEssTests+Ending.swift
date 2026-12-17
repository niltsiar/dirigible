import Foundation
import Testing

@testable import DirigibleAudio

extension MixReaderDeEssTests {
    /// C5 ending rule: the de-ess pass of the stage gives the bits and the largest cut of the pass
    /// that tests each frame for the rule. The input has zero runs in one channel or both, from a
    /// block start and inside blocks, a 0 and a -0 alone, a NaN, and zeros at the end of the lead.
    @Test func theDeEssPassGivesTheBitsOfTheFrameRule() throws {
        let rate = 48_000
        let parameters = try #require(DeEssDetector.Parameters(hertz: 2_000, decibels: 40, sampleRate: rate))
        let count = rate / 10 + 1
        let stage = TrackStage(sampleRate: rate, span: count)
        let block = ListenEQ.chunkLimit
        for (number, lead) in [0, 700, stage.deessMemory + 13].enumerated() {
            let frames = lead + count
            var left = MixReaderMatchTests.noise(frames, seed: UInt64(10 + number)).map { $0 * 0.3 }
            var right = MixReaderMatchTests.noise(frames, seed: UInt64(20 + number)).map { $0 * 0.3 }
            for frame in max(0, lead - 50)..<lead { (left[frame], right[frame]) = (0, 0) }
            for frame in (lead + block)..<(lead + block + 200) { left[frame] = 0 }
            for frame in (lead + 3 * block)..<(lead + 3 * block + parameters.ending + 1) { right[frame] = 0 }
            for frame in (lead + 2_900)..<(lead + 3_900) { (left[frame], right[frame]) = (0, 0) }
            (left[lead + 1_300], right[lead + 1_301], left[lead + 4_000]) = (0, -0.0, .nan)
            var (expected, played) = ((left, right), (left, right))
            let oracle = expected.0.withUnsafeMutableBufferPointer { l in
                expected.1.withUnsafeMutableBufferPointer { r in
                    frameRuleDeEss(
                        l.baseAddress!, r.baseAddress!, with: parameters, memory: stage.deessMemory, lead: lead,
                        count: count)
                }
            }
            let largest = played.0.withUnsafeMutableBufferPointer { l in
                played.1.withUnsafeMutableBufferPointer { r in
                    stage.deEss(l.baseAddress!, r.baseAddress!, with: parameters, lead: lead, count: count)
                }
            }
            #expect(oracle > 0 && largest.bitPattern == oracle.bitPattern, "lead \(lead): largest cut \(largest)")
            let differing = (0..<frames).filter {
                played.0[$0].bitPattern != expected.0[$0].bitPattern
                    || played.1[$0].bitPattern != expected.1[$0].bitPattern
            }
            #expect(differing.isEmpty, "lead \(lead): frames with other bits, the first: \(differing.prefix(5))")
        }
    }
}

/// `TrackStage.deEss` with the ending rule tested on each piece frame, and its own scratch: the
/// oracle of the stage pass.
private func frameRuleDeEss(
    _ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>,
    with parameters: DeEssDetector.Parameters, memory: Int, lead: Int, count: Int
) -> Float {
    let (block, ending, grid) = (ListenEQ.chunkLimit, parameters.ending, DeEssDetector.grid)
    let (scratch, gains) = (DeEssDetector.Scratch.allocate(sampleRate: 48_000), [Float](repeating: 0, count: block))
    defer { scratch.deallocate() }
    var (detector, copy, played) = (DeEssDetector(parameters: parameters, scratch: scratch), gains + gains, gains)
    var done = max(0, lead - memory + grid - 1) / grid * grid
    while done < lead {
        let frames = min(block, lead - done)
        detector.run(left + done, right + done, count: frames, gains: nil)
        done += frames
    }
    func lastSounding(_ samples: UnsafePointer<Float>) -> Int {
        var frame = lead - 1
        while frame >= max(0, lead - ending), samples[frame] == 0 { frame -= 1 }
        return frame >= max(0, lead - ending) ? frame : lead - ending - 1
    }
    var (lastLeft, lastRight, largest) = (lastSounding(left), lastSounding(right), Float(0))
    while done < lead + count {
        let frames = min(block, lead + count - done)
        for frame in 0..<frames { (copy[frame], copy[block + frame]) = (left[done + frame], right[done + frame]) }
        let cut = played.withUnsafeMutableBufferPointer {
            detector.run(left + done, right + done, count: frames, gains: $0.baseAddress!)
        }
        largest = max(largest, cut)
        for frame in 0..<frames {
            let at = done + frame
            if copy[frame] != 0 { lastLeft = at }
            if copy[block + frame] != 0 { lastRight = at }
            if at - lastLeft >= ending { left[at] = 0 }
            if at - lastRight >= ending { right[at] = 0 }
        }
        done += frames
    }
    return largest
}
