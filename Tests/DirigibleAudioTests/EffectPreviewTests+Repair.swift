import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// The preview of the repair effects (decision 0064 D9, criteria C17, C18, and C19): one setup for
/// the render and the preview, so the preview has the scale, the tail, and the guards of the render.
extension EffectPreviewTests {
    /// The mono file "f1" of 14 s of a clipped vowel and the clip "c1" over all of it. The run of the
    /// clip is the whole file.
    func clippedFixture() throws -> (fixture: RenderFixture, source: [Float]) {
        let source = clippedVowel(level: 0.99, seconds: 14)
        let fixture = try RenderFixture()
        try fixture.add("f1", [source], track: "t1", clips: [("c1", 0, source.count)])
        return (fixture, source)
    }

    /// C17: a 10 s window whose end cuts a clipped run equals the same frames of the render to 1e-6,
    /// and its peak is under full scale. Fail: a preview with no scale (the filled run goes over full
    /// scale), and a preview with no tail (the run at the window end stays flat).
    @Test func declipPreviewMatchesTheRender() throws {
        let (fixture, source) = try clippedFixture()
        let session = fixture.package.session
        let end = try #require(
            (500_000..<600_000).first { frame in (frame - 1...frame + 1).allSatisfy { abs(source[$0]) >= 0.98 } })
        let request = ClipRenderRequest(Treatment(.declip(.standard)))

        let window = try previewWindow(
            of: "c1", among: ["c1"], request: request, playhead: Frames(end - 480_000), in: session)
        let audio = try renderPreview(window, of: session, in: fixture.package.url, readFault: nil) { false }

        let outcome = try renderClips(
            [(["c1"], Treatment(.declip(.standard)))], of: session, in: fixture.package.url, freeBytes: { .max },
            isDownloaded: { _ in true })
        let rendered = try fixture.samples(try #require(outcome.made.first).lastPathComponent)
        let expected = Array(rendered[(end - 480_000)..<end])
        #expect(window.tail == 48_000 && audio.result[0].count == 480_000)
        #expect(maxError(audio.result[0], expected) <= 1e-6, "error \(maxError(audio.result[0], expected))")
        #expect((audio.result[0].map { abs($0) }.max() ?? 2) < 1, "the preview peaks at full scale or over")
        #expect(audio.measure?.scale ?? 1 < 1, "the measure has no scale")
    }

    /// The Removed Sound of a one-level preview of `request` on c1 at the frame 0, over the mono
    /// file "f1" of `source`, with `kept` as the de-clip measure.
    func removedSound(_ source: [Float], _ request: ClipRenderRequest, kept: RepairMeasure? = nil) throws
        -> [Float]
    {
        let fixture = try RenderFixture()
        try fixture.add("f1", [source], track: "t1", clips: [("c1", 0, source.count)])
        let session = fixture.package.session
        let window = try previewWindow(of: "c1", among: ["c1"], request: request, playhead: .zero, in: session)
        return try renderPreview(window, of: session, in: fixture.package.url, readFault: nil, kept: kept) { false }
            .removed[0]
    }

    /// The root mean square of `samples`.
    func rms(_ samples: [Float]) -> Double {
        (samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(samples.count)).squareRoot()
    }
}
