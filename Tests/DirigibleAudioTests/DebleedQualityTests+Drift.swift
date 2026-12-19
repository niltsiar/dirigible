import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// The drift pass and the filter span (decision 0087) on `BleedFixture`: the C6, C17, and C18 bars
/// of the run.
extension DebleedQualityTests {
    /// The drift loop on the fixture, then both directions on the reference resampled at the fit.
    /// Returns the outcome, the count of drift passes, the fit in ms over the run, and the output.
    static func followed(
        _ fixture: BleedFixture
    ) throws -> (outcome: BleedDrift.Outcome, found: [Double], milliseconds: Double, output: [Float]) {
        let (rate, frames) = (BleedFixture.rate, fixture.mic.count)
        let parameters = BleedCanceller.Parameters(sampleRate: rate)
        let scratch = TestTemp.root.appending(path: "drift-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let (mic, original) = (BleedArraySource(fixture.mic), BleedArraySource(fixture.reference))
        let milliseconds = { (drift: Double) in drift * Double(frames) / Double(rate) * 1000 }
        var found: [Double] = []
        var resampled: [Double: BleedScratchFile] = [:]
        let outcome = try BleedDrift.settle(frames: frames, sampleRate: rate) { fit throws(BleedScratchFault) in
            let measure: BleedDrift.Measure
            if fit == 0 {
                measure = try BleedDrift.measure(
                    mic: mic, reference: original, parameters: parameters, scratch: scratch)
            } else {
                let file = try BleedDrift.resample(original, sampleRate: rate, drift: fit, scratch: scratch)
                resampled[fit] = file
                measure = try BleedDrift.measure(mic: mic, reference: file, parameters: parameters, scratch: scratch)
            }
            found.append(milliseconds(measure.drift))
            return measure
        }
        guard case .fit(let fit) = outcome else { return (outcome, found, .nan, []) }
        var reference = fixture.reference
        if let file = resampled[fit] {
            reference.withUnsafeMutableBufferPointer { file.read(0..<frames, into: $0) }
            #expect(file.readFault == nil)
        }
        resampled.removeAll()
        let left = try FileManager.default.contentsOfDirectory(atPath: scratch.path)
        #expect(left.isEmpty, "scratch files after the drift passes: \(left)")
        return (outcome, found, milliseconds(fit), directions(mic: fixture.mic, reference: reference).output)
    }

    /// 720 s with a 2 ms drift and three head moves settles in 2 passes, and its ERLE is within 1 dB
    /// of the same moves with no drift and no drift pass (37.27 against 37.44 dB). The median slope over
    /// all snapshot pairs reads the moves as drift (fit 2.317 ms) and gives 28.84 dB.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func longMovesAndDriftSettle() throws {
        let spans = BleedFixture.repeated(BleedFixture.guestOnly, blocks: 4)
        let drifted = BleedFixture(drift: 2, blocks: 4, moves: BleedFixture.longMoves)
        let run = try Self.followed(drifted)
        let erle = drifted.erle(run.output.isEmpty ? drifted.mic : run.output, in: spans)
        let still = BleedFixture(blocks: 4, moves: BleedFixture.longMoves)
        let base = still.erle(Self.directions(mic: still.mic, reference: still.reference).output, in: spans)
        #expect(run.found.count == 2, "found \(run.found) ms, fit \(run.milliseconds) ms")
        #expect(abs(erle - base) <= 1, "ERLE \(erle) dB, fit \(run.milliseconds) ms; no drift \(base) dB")
    }

    /// Each drift settles: a pass finds 0.025 ms or less within the cap of 3 passes.
    @Test(arguments: [2.0, 10.0, 40.0])
    func driftIsFollowed(drift: Double) throws {
        let fixture = BleedFixture(drift: drift)
        let run = try Self.followed(fixture)
        let settled = run.found.count <= 3 && abs(run.found.last ?? .infinity) <= 0.025
        #expect(settled, "\(drift) ms: found \(run.found) ms")
        #expect(abs(run.milliseconds - drift) <= 0.05, "\(drift) ms: fit \(run.milliseconds) ms")
        let erle = run.output.isEmpty ? -Double.infinity : fixture.erle(run.output)
        #expect(erle >= 30, "\(drift) ms: ERLE \(erle) dB")
    }

    static let driftCases = [(60.0, 3), (-80.0, 0)]

    /// The drift loop through the alignment of a request, BleedLag included, over 720 s. In the +60 ms
    /// case the guest is silent in the first 40 s of the first three 180 s blocks, so only the cell at
    /// 540 s matches, and the pair lag is 48.7 ms over the lag at frame 0. A resample that keeps frame 0
    /// in place moves the lag 18.7 ms before the filter span. The -80 ms case reads past the pair end.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"), arguments: Self.driftCases)
    func alignedDriftStaysInSpan(drift: Double, silentWarmUps: Int) throws {
        let (rate, bleed) = (BleedFixture.rate, BleedFixture(bleedDecibels: 10, drift: drift, blocks: 4))
        var (mic, reference) = (bleed.mic, bleed.reference)
        for block in 0..<silentWarmUps {
            let warmUp = block * BleedFixture.seconds * rate..<(block * BleedFixture.seconds + 40) * rate
            mic.replaceSubrange(warmUp, with: bleed.host[warmUp])
            reference.replaceSubrange(warmUp, with: repeatElement(0, count: warmUp.count))
        }
        let frames = mic.count
        var fixture = try DebleedRequestTests.Fixture()
        try fixture.add(take: 1, arm: 1, frames: frames, uid: "usb", on: "mic")
        try fixture.add(take: 1, arm: 2, frames: frames, uid: DebleedRequestTests.Fixture.tap, on: "call")
        let package = try fixture.package(["take1-1-1": mic, "take1-2-1": reference])
        defer { try? FileManager.default.removeItem(at: package) }

        let runs: [DebleedReference.Run]
        do throws(ClipRenderError) { runs = try fixture.align(package: package) } catch {
            Issue.record("align refuses: \(error)")
            return
        }

        guard case .renders(let lag, let fit) = runs.first?.pairs.first?.outcome else {
            Issue.record("outcome \(runs.map { $0.pairs.map(\.outcome) })")
            return
        }
        let stitched = DebleedRequestTests.samples(try #require(runs[0].reference), frames: frames)
        let output = Self.directions(mic: mic, reference: stitched).output
        // The guest-only spans miss the silent warm-ups, so the mic of `bleed` is `mic` there.
        let erle = bleed.erle(output, in: BleedFixture.repeated(BleedFixture.guestOnly, blocks: 4))
        let milliseconds = fit * Double(frames) / Double(rate) * 1000
        let found = "lag \(Double(lag.count) * 1000 / Double(rate)) ms, fit \(milliseconds) ms"
        #expect(abs(milliseconds - drift) <= 0.05, "\(found)")
        #expect(erle >= 30, "\(found): ERLE \(erle) dB")
    }

    @Test func noDriftFindsZero() throws {
        let run = try Self.followed(Self.linear)
        #expect(run.outcome == .fit(0))
        #expect(run.output == Self.linearBoth, "the output with no drift pass")
    }

    /// A 2 s guest burst 23 dB louder moves the fit of a 2 ms drift by 0.01 ms or less.
    @Test func burstKeepsDriftFit() throws {
        let plain = try Self.followed(BleedFixture(drift: 2))
        let loud = try Self.followed(BleedFixture(drift: 2, burst: true))
        let move = abs(plain.milliseconds - loud.milliseconds)
        #expect(move <= 0.01, "fit \(plain.milliseconds) and \(loud.milliseconds) ms")
    }

    /// The path changes of C6 with the drift pass on: a head move must not read as drift.
    @Test(arguments: BleedFixture.PathChange.allCases)
    func pathChangeRecoversWithDriftPass(change: BleedFixture.PathChange) throws {
        let fixture = BleedFixture(change: change)
        let run = try Self.followed(fixture)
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
