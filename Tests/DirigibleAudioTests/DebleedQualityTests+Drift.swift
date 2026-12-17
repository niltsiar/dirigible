import Testing

@testable import DirigibleAudio

/// The drift pass and the filter span (decision 0087) on `BleedFixture`: the C6, C17, and C18 bars
/// of the run.
extension DebleedQualityTests {
    /// The drift loop on the fixture, then both directions on the reference resampled at the fit.
    /// Returns the outcome, the count of drift passes, the fit in ms over the run, and the output.
    static func followed(
        _ fixture: BleedFixture
    ) -> (outcome: BleedDrift.Outcome, found: [Double], milliseconds: Double, output: [Float]) {
        let (rate, frames) = (BleedFixture.rate, fixture.mic.count)
        let parameters = BleedCanceller.Parameters(sampleRate: rate)
        let milliseconds = { (drift: Double) in drift * Double(frames) / Double(rate) * 1000 }
        var found: [Double] = []
        let outcome = BleedDrift.settle(frames: frames, sampleRate: rate) { fit in
            let measure = BleedDrift.measure(
                mic: BleedArraySource(fixture.mic),
                reference: BleedArraySource(BleedDrift.resample(fixture.reference, sampleRate: rate, drift: fit)),
                parameters: parameters)
            found.append(milliseconds(measure.drift))
            return measure
        }
        guard case .fit(let fit) = outcome else { return (outcome, found, .nan, []) }
        let reference = BleedDrift.resample(fixture.reference, sampleRate: rate, drift: fit)
        return (outcome, found, milliseconds(fit), directions(mic: fixture.mic, reference: reference).output)
    }

    /// Each drift settles: a pass finds 0.025 ms or less within the cap of 3 passes.
    @Test(arguments: [2.0, 10.0, 40.0])
    func driftIsFollowed(drift: Double) {
        let fixture = BleedFixture(drift: drift)
        let run = Self.followed(fixture)
        let settled = run.found.count <= 3 && abs(run.found.last ?? .infinity) <= 0.025
        #expect(settled, "\(drift) ms: found \(run.found) ms")
        #expect(abs(run.milliseconds - drift) <= 0.05, "\(drift) ms: fit \(run.milliseconds) ms")
        let erle = run.output.isEmpty ? -Double.infinity : fixture.erle(run.output)
        #expect(erle >= 30, "\(drift) ms: ERLE \(erle) dB")
    }

    @Test func noDriftFindsZero() {
        let run = Self.followed(Self.linear)
        #expect(run.outcome == .fit(0))
        #expect(run.output == Self.linearBoth, "the output with no drift pass")
    }

    /// A 2 s guest burst 23 dB louder moves the fit of a 2 ms drift by 0.01 ms or less.
    @Test func burstKeepsDriftFit() {
        let (plain, loud) = (Self.followed(BleedFixture(drift: 2)), Self.followed(BleedFixture(drift: 2, burst: true)))
        let move = abs(plain.milliseconds - loud.milliseconds)
        #expect(move <= 0.01, "fit \(plain.milliseconds) and \(loud.milliseconds) ms")
    }

    /// The path changes of C6 with the drift pass on: a head move must not read as drift.
    @Test(arguments: BleedFixture.PathChange.allCases)
    func pathChangeRecoversWithDriftPass(change: BleedFixture.PathChange) {
        let fixture = BleedFixture(change: change)
        let run = Self.followed(fixture)
        let output = run.output.isEmpty ? fixture.mic : run.output
        let (changeSpan, nextSpan) = (fixture.erle(output, in: [120..<140]), fixture.erle(output, in: [160..<180]))
        #expect(changeSpan >= 15, "\(change): fit \(run.milliseconds) ms, ERLE \(changeSpan) dB from the change")
        #expect(nextSpan >= 18, "\(change): ERLE \(nextSpan) dB in the next guest-only span")
    }

    /// A lag found 15.3 ms after the direct path (a strong early reflection) leaves the direct
    /// path 14.7 ms into the 30 ms span before the lag. A span of 10 ms before the lag misses it:
    /// the direct path comes 5.3 ms before the first filter frame.
    @Test(arguments: [(30 - 15.3, true), (10 - 15.3, false)])
    func lateLagKeepsDirectPath(directPath: Double, inSpan: Bool) {
        let fixture = BleedFixture(directPath: directPath)
        let erle = fixture.erle(Self.directions(mic: fixture.mic, reference: fixture.reference).output)
        if inSpan {
            #expect(erle >= 25, "direct path at \(directPath) ms: ERLE \(erle) dB")
        } else {
            #expect(erle < 10, "direct path at \(directPath) ms: ERLE \(erle) dB")
        }
    }
}
