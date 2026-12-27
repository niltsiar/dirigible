import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The frames of a 100 ms step at 48 kHz.
let rideStepFrames = 4_800

/// The step mean squares of `parts`: each part has its length in steps and its loudness in LUFS.
func rideSteps(_ parts: [(steps: Int, lufs: Double)]) -> [Double] {
    parts.flatMap { Array(repeating: Loudness.meanSquare($0.lufs), count: $0.steps) }
}

/// The ride curve of one measure group that holds all of `steps`.
func ride(_ steps: [Double]) throws -> [Double] {
    try #require(LevelRide.standard.gains(steps)).dB
}

/// The gated integrated loudness (BS.1770-5) of `steps` after `gains`: blocks of 4 steps, one at
/// each step.
func riddenLoudness(_ steps: [Double], _ gains: [Double]? = nil, _ range: Range<Int>? = nil) -> Double? {
    let range = range ?? steps.indices
    let ridden = range.map { steps[$0] * pow(10, (gains?[$0] ?? 0) / 10) }
    let blocks = ridden.count < 4 ? [] : (3..<ridden.count).map { ridden[$0 - 3...$0].reduce(0, +) / 4 }
    return Loudness(blocks: blocks).integrated?.value
}

/// The power mean in LUFS of `steps` after `gains`, over `range`.
func windowLoudness(_ steps: [Double], _ gains: [Double], _ range: Range<Int>) -> Double {
    Loudness.lufs(range.map { steps[$0] * pow(10, gains[$0] / 10) }.reduce(0, +) / Double(range.count))
}

/// The steps of 10 s of words at -23 LUFS with 0.4 s gaps at -50 LUFS: each word lasts `word`
/// seconds and the first starts `lead` seconds after the run start, so the steps that a word edge
/// cuts mix the two levels.
func words(_ word: Double, lead: Double) -> [Double] {
    let (loud, floor) = (Loudness.meanSquare(-23), Loudness.meanSquare(-50))
    return (0..<100).map { step in
        let (start, end) = (Double(step) / 10, Double(step + 1) / 10)
        var covered = 0.0
        var onset = lead
        while onset < end {
            covered += max(0, min(end, onset + word) - max(start, onset))
            onset += word + 0.4
        }
        let part = covered * 10
        return part * loud + (1 - part) * floor
    }
}

/// The level ride rules, on step arrays with no audio.
struct LevelRideTests {
    let c1 = rideSteps([(100, -26), (100, -18)])

    /// 10 s at -26 LUFS and 10 s at -18 LUFS come within 1 LU (8 LU with no ride).
    @Test func evensTwoLevels() throws {
        let gains = try ride(c1)
        let quiet = windowLoudness(c1, gains, 20..<80)
        let loud = windowLoudness(c1, gains, 120..<180)
        #expect(abs(loud - quiet) <= 1, "the middles differ by \(loud - quiet) LU")
        let flat = [Double](repeating: 0, count: c1.count)
        #expect(windowLoudness(c1, flat, 120..<180) - windowLoudness(c1, flat, 20..<80) >= 7.9)
    }

    /// A passage 14 LU under the reference rides as speech (+6 dB, the clamp); one 16 LU
    /// under is a pause and holds the gain of the speech before it.
    @Test func gateDepthIsFifteen() throws {
        let steps = rideSteps([(100, -20), (30, -34), (100, -20), (30, -36), (100, -20)])
        #expect(abs(try #require(riddenLoudness(steps)) + 20) <= 0.1, "the reference is -20 LUFS")
        let gains = try ride(steps)
        #expect(abs(gains[115] - 6) <= 0.1, "14 LU under: \(gains[115]) dB, not +6")
        #expect(abs(gains[245] - gains[225]) <= 0.1, "16 LU under: \(gains[245]) dB, not \(gains[225])")
    }

    /// No pause step gets more than the raw gain of the speech step before it (the paper
    /// value of each case) plus 0.5 dB.
    @Test(arguments: [
        // (b) Words with a 3 s floor in their middle: words and floor 0 dB after the offset.
        (wordsWithFloor(), 0, 64, 0),
        // (c) A decay tail of -30 and -34 LUFS before the floor: the floor holds the raw gain of
        // the -34 step, +3.61 with the window of 15 steps.
        (rideSteps([(100, -20), (40, -23), (1, -30), (1, -34), (40, -50), (100, -20)]), 3.61, 162, 3.61),
        // (d) Loud, pause, quiet: the pause holds the loud gain -2.37, with the offset of about
        // +0.08 -2.29, not the gain of the quiet phrase.
        (rideSteps([(50, -18), (20, -50), (50, -26)]), -2.37, 60, -2.29),
    ])
    func noFloorStepGetsMoreThanTheSpeechBeforeIt(
        steps: [Double], speechBefore: Double, floorStep: Int, floorGain: Double
    ) throws {
        let gains = try ride(steps)
        let gate = Loudness.meanSquare(try #require(riddenLoudness(steps)) - 15)
        let highest = steps.indices.filter { steps[$0] < gate }.map { gains[$0] }.max() ?? -.infinity
        #expect(highest <= speechBefore + 0.5, "a pause step gets \(highest) dB, over \(speechBefore) + 0.5")
        #expect(abs(gains[floorStep] - floorGain) <= 0.1, "step \(floorStep): \(gains[floorStep]) dB, not \(floorGain)")
    }

    /// Case (d): the pause holds the loud gain, the quiet phrase gets 8 dB more, and the
    /// smoothing ramps up from the first quiet step, (5 x loud + 6 x quiet) / 11, to the quiet
    /// gain 0.5 s after the onset.
    @Test func quietPhraseAfterAPauseRampsUp() throws {
        let gains = try ride(rideSteps([(50, -18), (20, -50), (50, -26)]))
        let (loud, quiet) = (gains[25], gains[95])
        #expect(abs(gains[60] - loud) <= 0.1, "pause \(gains[60]) dB, loud \(loud) dB")
        #expect(abs(quiet - loud - 8) <= 0.1, "quiet \(quiet) dB, loud \(loud) dB")
        #expect(abs(gains[70] - (5 * loud + 6 * quiet) / 11) <= 0.01, "the first quiet step: \(gains[70]) dB")
        #expect(abs(gains[75] - quiet) <= 0.01, "0.5 s after the onset: \(gains[75]) dB")
    }
}

/// Case (b): the words of the pumping test, then a 3 s floor at -50 LUFS, then the words again.
func wordsWithFloor() -> [Double] {
    let speech = words(0.3, lead: 0)
    return Array(speech[0..<49]) + rideSteps([(30, -50)]) + Array(speech[0..<49])
}
