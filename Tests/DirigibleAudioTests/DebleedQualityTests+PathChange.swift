import Accelerate
import Testing

@testable import DirigibleAudio

/// Both directions of the bleed canceller and the block choice (decision 0087 D5) on `BleedFixture`:
/// the C1, C2, and C6 bars of the run.
extension DebleedQualityTests {
    static let linearRun = directions(mic: linear.mic, reference: linear.reference)
    static let linearBoth = linearRun.output

    /// The output and the estimate of a run, composed as `debleedAnalysis` and `suppress` do, and the
    /// scratch of each direction. Each scratch starts with the mic as its output and 0 as its
    /// estimate, so a direction that writes nothing reads as no cut. With no `both`,
    /// `takesBothDirections` decides.
    static func directions(
        mic: [Float], reference: [Float], both: Bool? = nil
    ) -> (output: [Float], estimate: [Float], forward: BleedArrayScratch, backward: BleedArrayScratch) {
        let empty = BleedArrayScratch(error: mic, estimate: [Float](repeating: 0, count: mic.count))
        var (forward, backward, output, estimate) = (empty, empty, [Float](), [Float]())
        let (micSource, referenceSource) = (BleedArraySource(mic), BleedArraySource(reference))
        let parameters = BleedCanceller.Parameters(sampleRate: BleedFixture.rate)
        let speech = BleedCanceller.speechBlocks(referenceSource, parameters)
        let ahead = BleedCanceller.direction(
            backward: false, mic: micSource, reference: referenceSource, parameters: parameters, speech: speech,
            scratch: &forward)
        var takesBackward = [Bool](repeating: false, count: speech.count)
        if both ?? BleedCanceller.takesBothDirections(speech, parameters) {
            let behind = BleedCanceller.direction(
                backward: true, mic: micSource, reference: referenceSource, parameters: parameters, speech: speech,
                scratch: &backward)
            takesBackward = BleedCanceller.takesBackward(forward: ahead, backward: behind, parameters: parameters)
        }
        BleedCanceller.choose(
            takesBackward, forward: forward, backward: backward, frames: mic.count, parameters: parameters
        ) { error, filterEstimate in
            output.append(contentsOf: error)
            estimate.append(contentsOf: filterEstimate)
            return true
        }
        return (output, estimate, forward, backward)
    }

    /// A 28 s run of one pair with 15.6 s of reference speech, double talk from 18 s.
    static let shortPair = linear.excerpt(62..<90)

    /// The control of `pathChangeRecoversWithDriftPass`.
    @Test(arguments: BleedFixture.PathChange.allCases)
    func forwardOnlyMissesPathChange(change: BleedFixture.PathChange) {
        let fixture = BleedFixture(change: change)
        let changeSpan = fixture.erle(Self.twoPass(fixture), in: [120..<140])
        #expect(changeSpan < 15, "\(change): ERLE \(changeSpan) dB in the 20 s from the change")
    }

    /// Each reversed block reads the mic one filter span after its reference. The last guest-only
    /// span comes first in reversed time, so flags of the reference read lose it.
    @Test(arguments: [false, true])
    func backwardDirectionMatchesForward(longRoom: Bool) {
        let (fixture, run) =
            longRoom
            ? (DebleedSuppressorTests.longRoom, DebleedSuppressorTests.longRoomRun) : (Self.linear, Self.linearRun)
        for span in BleedFixture.guestOnly {
            let (forward, backward) = (
                fixture.erle(run.forward.error, in: [span]), fixture.erle(run.backward.error, in: [span])
            )
            #expect(backward >= forward - 3, "\(span) s: backward ERLE \(backward) dB, forward \(forward) dB")
        }
        let (forward, backward) = (
            fixture.hostSISDR(run.forward.error, in: BleedFixture.doubleTalk),
            fixture.hostSISDR(run.backward.error, in: BleedFixture.doubleTalk)
        )
        #expect(backward >= forward - 3, "double-talk SI-SDR: backward \(backward) dB, forward \(forward) dB")
    }

    @Test func longRoomMeetsBars() {
        let (fixture, run) = (DebleedSuppressorTests.longRoom, DebleedSuppressorTests.longRoomRun)
        let strong = fixture.erle(DebleedSuppressorTests.suppressed(fixture, run.output, run.estimate, strength: 10))
        let erle = fixture.erle(run.output)
        #expect(erle >= 25, "ERLE \(erle) dB")
        #expect(strong >= 30, "ERLE \(strong) dB at Strength 10")
    }

    @Test func twoDirectionsKeepMicExactly() {
        let null = Self.linear.nullDecibels(Self.linearBoth)
        #expect(Self.linear.erle(Self.linearBoth) >= 25, "the same output cuts the bleed")
        #expect(null <= -200, "host-only output against the mic \(null) dB")
    }

    @Test func twoDirectionsBeatSoftClipInput() {
        let fixture = BleedFixture(softClip: true)
        let output = Self.directions(mic: fixture.mic, reference: fixture.reference).output
        let gain =
            fixture.hostSISDR(output, in: BleedFixture.doubleTalk)
            - fixture.hostSISDR(fixture.mic, in: BleedFixture.doubleTalk)
        #expect(fixture.erle(output) >= 12, "ERLE \(fixture.erle(output)) dB")
        #expect(gain >= 10, "double-talk SI-SDR over the input \(gain) dB")
    }

    /// A clip reads its span from the run output, so each 20 s span meets the C1 bars. The double talk
    /// spans together do too, so the host has one level in them.
    @Test func twentySecondSpansMeetBars() {
        for span in BleedFixture.guestOnly {
            let erle = Self.linear.erle(Self.linearBoth, in: [span])
            #expect(erle >= 25, "ERLE \(erle) dB in \(span) s")
        }
        for span in BleedFixture.doubleTalk {
            let doubleTalk = Self.linear.hostSISDR(Self.linearBoth, in: [span])
            #expect(doubleTalk >= 35, "double-talk SI-SDR \(doubleTalk) dB in \(span) s")
        }
        let whole = Self.linear.hostSISDR(Self.linearBoth, in: BleedFixture.doubleTalk)
        #expect(whole >= 35, "double-talk SI-SDR \(whole) dB")
    }

    /// With a pure delay path, the backward estimate lines up with the forward estimate.
    @Test func directionsHaveNoShift() {
        let reference = Self.linear.reference
        let lag = BleedFixture.rate * 30 / 1000
        let mic = [Float](repeating: 0, count: lag) + reference.dropLast(lag)
        let run = Self.directions(mic: mic, reference: reference)
        let (forward, backward) = (run.forward.estimate, run.backward.estimate)
        for seconds in [0..<10, 170..<180] {
            let frames = seconds.lowerBound * BleedFixture.rate..<seconds.upperBound * BleedFixture.rate
            for (name, scratch) in [("forward", run.forward), ("backward", run.backward)] {
                let cut = 10 * log10(vDSP.sumOfSquares(mic[frames]) / vDSP.sumOfSquares(scratch.error[frames]))
                #expect(cut >= 20, "\(name) cut \(cut) dB in \(seconds) s")
            }
            let shifts = -4...4
            let scores = shifts.map { shift in
                let shifted = frames.lowerBound + 4 + shift..<frames.upperBound - 4 + shift
                return vDSP.dot(backward[frames.lowerBound + 4..<frames.upperBound - 4], forward[shifted])
            }
            let peak = shifts.lowerBound + scores.indices.max { scores[$0] < scores[$1] }!
            #expect(peak == 0, "the cross-correlation peaks at \(peak) frames in \(seconds) s")
        }
    }

    /// A run with under 60 s of reference speech runs the forward direction only, and its pass 2
    /// starts after half of the reference speech.
    @Test func shortPairMeetsShortBar() {
        let pair = Self.shortPair
        let output = Self.directions(mic: pair.mic, reference: pair.reference).output
        let erle = pair.erle(output, in: [0..<18])
        let doubleTalk = pair.hostSISDR(output, in: [18..<28])
        #expect(erle >= 20, "ERLE \(erle) dB")
        #expect(doubleTalk >= 45, "double-talk SI-SDR \(doubleTalk) dB")
    }

    /// In reversed time the double talk of the short pair comes first, and backward pass 1 adapts in it.
    @Test func shortPairBothDirectionsMissShortBar() {
        let pair = Self.shortPair
        let output = Self.directions(mic: pair.mic, reference: pair.reference, both: true).output
        let doubleTalk = pair.hostSISDR(output, in: [18..<28])
        #expect(doubleTalk < 45, "double-talk SI-SDR \(doubleTalk) dB")
    }
}
