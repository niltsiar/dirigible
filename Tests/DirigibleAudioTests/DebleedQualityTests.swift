import Testing

@testable import DirigibleAudio

/// One direction of the bleed canceller (decision 0087 D5) on the speech-shaped noise of
/// `BleedFixture`. The bars are the C1, C4, and C7 bars of the run that the probe of the fixture set.
struct DebleedQualityTests {
    static let linear = BleedFixture()
    static let linearOutput = twoPass(linear)

    static func twoPass(_ fixture: BleedFixture) -> [Float] {
        var output: [Float] = []
        let reference = BleedArraySource(fixture.reference)
        let parameters = BleedCanceller.Parameters(sampleRate: BleedFixture.rate)
        BleedCanceller.run(
            mic: BleedArraySource(fixture.mic), reference: reference, parameters: parameters,
            speech: BleedCanceller.speechBlocks(reference, parameters),
            output: { error, _ in output.append(contentsOf: error) })
        return output
    }

    @Test func linearSetMeetsBars() {
        let erle = Self.linear.erle(Self.linearOutput)
        let doubleTalk = Self.linear.hostSISDR(Self.linearOutput, in: BleedFixture.doubleTalk)
        #expect(erle >= 25, "ERLE \(erle) dB")
        #expect(doubleTalk >= 50, "double-talk SI-SDR \(doubleTalk) dB")
    }

    @Test func silentReferenceKeepsMicExactly() {
        let null = Self.linear.nullDecibels(Self.linearOutput)
        #expect(Self.linear.erle(Self.linearOutput) >= 25, "the same output cuts the bleed")
        #expect(null <= -200, "host-only output against the mic \(null) dB")
    }

    @Test func softClipBeatsInput() {
        let fixture = BleedFixture(softClip: true)
        let output = Self.twoPass(fixture)
        let gain =
            fixture.hostSISDR(output, in: BleedFixture.doubleTalk)
            - fixture.hostSISDR(fixture.mic, in: BleedFixture.doubleTalk)
        #expect(fixture.erle(output) >= 12, "ERLE \(fixture.erle(output)) dB")
        #expect(gain >= 10, "double-talk SI-SDR over the input \(gain) dB")
    }
}
