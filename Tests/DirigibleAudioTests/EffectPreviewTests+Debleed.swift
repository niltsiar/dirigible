import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// The debleed preview and its analysis (decision 0087 choice 3): one analysis of each key serves
/// the Preview windows and the render (criteria C14 and C15 of the bleed-removal run).
extension EffectPreviewTests {
    typealias Level = DebleedLevelTests

    /// The analysis of the debleed request on `clips` of `session`, in a new scratch folder of
    /// `package`, as the preview keeps it.
    static func analysis(_ clips: [ClipID], of session: Session, in package: URL) throws -> DebleedAnalysis {
        let request = try Level.request().resolved(clips, in: session, package: package)
        let folder = package.appending(path: debleedScratchName(UUID()))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return try debleedAnalysis(
            clips, try #require(request.treatment.debleed), of: session, in: package, scratch: folder,
            progress: { _ in }, isCancelled: { false })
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

    /// C14, plan gate 2 item 2: a render that gets an analysis of its key runs no analysis, writes
    /// the same samples as a render with no analysis, and removes the folder of the analysis. The
    /// near input: an analysis of another input (the clip over 20 s of the take file) has another
    /// key, so the render runs its own analysis and still removes the given folder.
    @Test func renderReusesPreviewAnalysis() throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let session = fixture.session
        var short = session
        let (offset, length) = (Frames(40 * Level.rate), Frames(20 * Level.rate))
        try short.removeClips(["take1-1-1"])
        try short.place(
            Clip(id: "take1-1-1", file: "take1-1-1", start: offset, offset: offset, length: length), on: "mic")

        let plain = try Self.rendered(session, in: package, analysis: nil)
        let reused = try Self.rendered(
            session, in: package, analysis: Self.analysis(["take1-1-1"], of: session, in: package))
        let other = try Self.rendered(
            session, in: package, analysis: Self.analysis(["take1-1-1"], of: short, in: package))

        #expect(plain.analyses == 1 && reused.analyses == 0 && other.analyses == 1)
        #expect(reused.samples == plain.samples && other.samples == plain.samples)
        #expect(try Level.scratchFolders(package).isEmpty)
    }
}
