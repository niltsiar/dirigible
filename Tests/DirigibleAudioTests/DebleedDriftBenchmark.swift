import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// The drift passes over 720 s of audio. The push runs them only for a change of the
/// signal code (`PUSH_TRIGGER` of the Makefile).
extension DebleedQualityTests {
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
        let folder = try TemporaryFolder()
        let package = try PackageFolder.$url.withValue(folder.url) {
            try fixture.package(["take1-1-1": mic, "take1-2-1": reference])
        }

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
        withExtendedLifetime(folder) {}
    }
}
