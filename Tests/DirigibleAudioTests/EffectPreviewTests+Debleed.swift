import Accelerate
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// The debleed preview and its analysis (decision 0087 choice 3): one analysis of each key serves
/// the Preview windows and the render (criteria C14 and C15 of the bleed-removal run).
extension EffectPreviewTests {
    typealias Level = DebleedLevelTests

    /// The window of the take 1 mic clip of `session` for a debleed at `decibels`, resolved on the
    /// anchors of `package`.
    static func window(
        _ session: Session, in package: URL, decibels: Int = 10, playhead: Frames = .zero
    ) throws -> PreviewWindow {
        let request = try #require(ClipRenderRequest([.debleed(reference: nil, decibels: decibels)]))
            .resolved(["take1-1-1"], in: session, package: package)
        return try previewWindow(
            of: "take1-1-1", among: ["take1-1-1"], request: request, playhead: playhead, in: session)
    }

    static func preview(_ package: URL) -> EffectPreview {
        EffectPreview(package: { package }, output: .offline, rate: Level.rate, ended: { _ in })
    }

    /// The analysis that `preview` keeps after it loops `window` of `session` as call `number`.
    static func analysis(
        _ preview: EffectPreview, _ window: PreviewWindow, of session: Session, number: Int = 1
    ) async throws -> DebleedAnalysis {
        preview.supersede(number)
        #expect(try await preview.play(window, of: session, listen: .result, number: number))
        let source = try #require(window.debleed)
        let slot = try #require(await preview.takeAnalysis())
        #expect(slot.key == source.key)
        return try #require(slot.ready)
    }

    /// The take 1 mic clip of `session` over 20 s of its take file, from 40 s.
    static func short(_ session: Session) throws -> Session {
        var short = session
        let (offset, length) = (Frames(40 * Level.rate), Frames(20 * Level.rate))
        try short.removeClips(["take1-1-1"])
        try short.place(
            Clip(id: "take1-1-1", file: "take1-1-1", start: offset, offset: offset, length: length), on: "mic")
        return short
    }

    /// The samples of the new file of the take 1 mic clip after a render with `analysis`, and the
    /// number of analyses that the render ran.
    static func rendered(_ session: Session, in package: URL, analysis: DebleedAnalysis?) throws -> (
        samples: [Float], analyses: Int
    ) {
        let outcome = try renderRequest(
            ["take1-1-1"], request: Level.request(), of: session, in: package, freeBytes: { .max },
            isDownloaded: { _ in true }, analysis: analysis)
        let file = try #require(outcome.session.clip("take1-1-1")?.clip.file)
        return (try Level.samples(of: file, in: outcome.session, package: package), outcome.analyses)
    }

    /// C15, plan gate 2 item 4: a window call of the same key while the analysis runs, at another
    /// Strength and newer, joins the job: one analysis, and the older call ends with no change.
    @Test func windowCallDuringAnalysisJoinsIt() async throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let session = fixture.session
        let (ten, twelve) = try (
            Self.window(session, in: package), Self.window(session, in: package, decibels: 12)
        )
        let preview = Self.preview(package)

        preview.supersede(1)
        async let first = preview.play(ten, of: session, listen: .result, number: 1)
        try #require(await untilHolds("the analysis did not start") { await preview.analyses == 1 })
        preview.supersede(2)
        async let second = preview.play(twelve, of: session, listen: .result, number: 2)
        let (dropped, shown) = try await (first, second)

        #expect(!dropped && shown)
        #expect(await preview.analyses == 1)
    }

    /// C15, plan gate 1 item 17: with a stored declip level under the debleed level, the window reads
    /// the analysis of the stitched mic, and its samples equal the same span of the render within one
    /// 24-bit step. The near input: a window over the take file, with no declip level, differs.
    @Test func previewPlaysDeclipUnderDebleed() async throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        var session = fixture.session
        try Level.addDeclip("mic DC", offset: 0, vDSP.multiply(0.9, Level.bleed.mic), to: &session, in: package)
        try session.removeClips(["take1-1-1"])
        try session.place(
            Clip(id: "take1-1-1", file: "mic DC", start: 0, offset: 0, length: Frames(Level.bleed.mic.count)),
            on: "mic")
        let start = 30 * Level.rate
        let window = try Self.window(session, in: package, playhead: Frames(start))
        let raw = try Self.window(fixture.session, in: package, playhead: Frames(start))

        func result(_ window: PreviewWindow, of session: Session) async throws -> [Float] {
            let analysis = try await Self.analysis(Self.preview(package), window, of: session)
            defer { analysis.remove() }
            let outputs = try analysis.outputs(decibels: 10) { false }
            return try renderPreview(window, of: session, in: package, readFault: nil, debleeded: outputs) { false }
                .result[0]
        }
        let declipped = try await result(window, of: session)
        let undeclipped = try await result(raw, of: fixture.session)
        let rendered = try Self.rendered(session, in: package, analysis: nil).samples
        let expected = Array(rendered[start..<start + 10 * Level.rate])

        #expect(window.file == "mic DC" && declipped.count == expected.count)
        #expect(maxError(declipped, expected) <= Level.step, "error \(maxError(declipped, expected))")
        #expect(maxError(undeclipped, expected) > Level.step, "the declip level changed nothing")
    }
}
