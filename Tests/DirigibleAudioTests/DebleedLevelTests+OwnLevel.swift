import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// A repair on a clip whose stored debleed level has no reference but its own recording (decision
/// 0087 D4): the clip is a skip, and the other clips render. Criterion C1 m, o, and the Preview of n
/// of run 2026-12-23-release-9-hardening.
extension DebleedLevelTests {
    /// Two takes, the first with the mic `first`, on stored levels: take 1 names `files`, and take 2
    /// names the call of both takes.
    static func damaged(_ files: [FileID], first: [Float] = bleed.mic) throws -> (session: Session, package: URL) {
        let made = try package([(first, bleed.reference), (bleed.mic, bleed.reference)])
        var session = made.fixture.session
        try store(files, on: "take1-1-1", in: &session)
        try store(["take1-2-1", "take2-2-1"], on: "take2-1-1", in: &session)
        return (session, made.package)
    }

    static func declipRender(
        _ clips: [ClipID], of session: Session, in package: URL
    ) throws(ClipRenderError) -> ClipRenderOutcome {
        try renderRequest(
            clips, request: declip, of: session, in: package, freeBytes: { .max }, isDownloaded: { _ in true })
    }

    /// C1 m: the level of the first clip names only its own recording. The near input: the first clip
    /// alone gives the input session and no file.
    @Test func aDeclipKeepsAClipWhoseLevelNamesOnlyItself() throws {
        let (session, package) = try Self.damaged(["take1-1-1"])

        let outcome = try Self.declipRender(["take1-1-1", "take2-1-1"], of: session, in: package)
        let alone = try Self.declipRender(["take1-1-1"], of: session, in: package)

        #expect(outcome.skipped == ["take1-1-1": .noPair] && outcome.clips.map(\.clip) == ["take2-1-1"])
        #expect(outcome.session.clip("take1-1-1")?.clip == session.clip("take1-1-1")?.clip)
        #expect(Self.storedFiles("take2-1-1", outcome.session) == ["take1-2-1", "take2-2-1"])
        let same = alone.session == session
        #expect(same && alone.made.isEmpty && alone.clips.isEmpty && alone.skipped == ["take1-1-1": .noPair])
    }

    /// C1 o: without its own recording, no pair of the level of the first clip renders: its mic holds
    /// no guest, or the other file is of another take. The near input: a new Reduce Bleed on the first
    /// clip refuses with the no-bleed finding.
    @Test func aDeclipKeepsAClipWhoseLevelHasNoPairLeft() throws {
        for files in [["take1-1-1", "take1-2-1"], ["take1-1-1", "take2-2-1"]] as [[FileID]] {
            let (session, package) = try Self.damaged(files, first: Self.bleed.host)

            let outcome = try Self.declipRender(["take1-1-1", "take2-1-1"], of: session, in: package)

            #expect(
                outcome.skipped == ["take1-1-1": .noPair] && outcome.clips.map(\.clip) == ["take2-1-1"], "\(files)")
            #expect(outcome.session.clip("take1-1-1")?.clip == session.clip("take1-1-1")?.clip, "\(files)")
            #expect(Set(outcome.repairs.keys) == ["take2-1-1"], "\(files)")
            #expect(throws: ClipRenderError.debleed(.noBleed)) {
                try Self.render(["take1-1-1"], of: session, in: package)
            }
        }
    }

    /// C1 n: the Preview of a repair on such a clip refuses with the skip, and no analysis runs.
    @Test func thePreviewOfALevelOfItselfRunsNoAnalysis() async throws {
        let (session, package) = try Self.damaged(["take1-1-1"])
        let window = try previewWindow(
            of: "take1-1-1", among: ["take1-1-1", "take2-1-1"], request: Self.declip, playhead: .zero, in: session)
        let preview = EffectPreviewTests.preview(package)
        preview.supersede(1)

        await #expect(throws: StudioError.clipRender(.debleed(.skipped(clip: "take1-1-1", reason: .noPair)))) {
            try await preview.play(window, of: session, listen: .result, number: 1)
        }

        #expect(await preview.analyses == 0)
        await preview.removeAnalysis(1)
    }

    /// C1 p: the Preview of a repair on a clip whose stored level has no pair left gives the skip that the
    /// render gives. The near input: the Preview of a new Reduce Bleed keeps the no-bleed finding. Fail:
    /// "No bleed found" for a repair.
    @Test func thePreviewOfALevelWithNoPairLeftGivesTheSkip() async throws {
        let (session, package) = try Self.damaged(["take1-1-1", "take1-2-1"], first: Self.bleed.host)
        let bleed = try Self.request().resolved(["take1-1-1"], in: session, package: package)
        let cases: [(ClipRenderRequest, DebleedRefusal)] = [
            (Self.declip, .skipped(clip: "take1-1-1", reason: .noPair)), (bleed, .noBleed),
        ]
        let preview = EffectPreviewTests.preview(package)

        for (index, (request, refusal)) in cases.enumerated() {
            let window = try previewWindow(
                of: "take1-1-1", among: ["take1-1-1"], request: request, playhead: .zero, in: session)
            preview.supersede(index + 1)
            await #expect(throws: StudioError.clipRender(.debleed(refusal)), "request \(index)") {
                try await preview.play(window, of: session, listen: .result, number: index + 1)
            }
        }
        await preview.removeAnalysis(2)
    }
}
