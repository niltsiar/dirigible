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

    /// Yields until `condition` holds, up to the hang bound of the run (`DIRIGIBLE_WAIT_LIMIT`
    /// seconds, else 600). True when it holds.
    static func until(_ condition: () async -> Bool) async -> Bool {
        let end = Date.now.addingTimeInterval(
            TimeInterval(ProcessInfo.processInfo.environment["DIRIGIBLE_WAIT_LIMIT"].flatMap { Int($0) } ?? 600))
        while !(await condition()) {
            guard Date.now < end else { return false }
            await Task.yield()
        }
        return true
    }

    /// C15, plan gate 2 item 2: two Preview windows of one key run one analysis. The near input: a
    /// window of another key (the clip over 20 s of the take file) runs a second one.
    @Test func oneAnalysisServesEachWindow() async throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let session = fixture.session
        let short = try Self.short(session)
        let windows = try [Frames.zero, Frames(50 * Level.rate)].map {
            try Self.window(session, in: package, playhead: $0)
        }
        let preview = Self.preview(package)

        for (index, window) in windows.enumerated() {
            preview.supersede(index + 1)
            #expect(try await preview.play(window, of: session, listen: .result, number: index + 1))
        }
        let one = await preview.analyses
        preview.supersede(3)
        #expect(try await preview.play(Self.window(short, in: package), of: short, listen: .result, number: 3))

        #expect(one == 1 && windows[0] != windows[1] && windows[0].debleed?.key == windows[1].debleed?.key)
        let (two, windowCount) = (await preview.analyses, await preview.windows)
        #expect(two == 2 && windowCount == 3)
    }

    /// C15: a Strength change runs no analysis, and the window plays the suppressor at the new
    /// Strength: the loop changes.
    @Test func strengthChangeRunsOnlySuppressor() async throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let session = fixture.session
        let preview = Self.preview(package)
        var loops: [[Float]] = []

        for (index, decibels) in [10, 20].enumerated() {
            preview.supersede(index + 1)
            let window = try Self.window(session, in: package, decibels: decibels)
            #expect(try await preview.play(window, of: session, listen: .result, number: index + 1))
            loops.append(await preview.renderOffline(frames: 480_000)[0])
        }

        #expect(await preview.analyses == 1)
        #expect(maxError(loops[0], loops[1]) > Level.step, "the Strength changed nothing")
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
        #expect(await Self.until { await preview.analyses == 1 })
        preview.supersede(2)
        async let second = preview.play(twelve, of: session, listen: .result, number: 2)
        let (dropped, shown) = try await (first, second)

        #expect(!dropped && shown)
        #expect(await preview.analyses == 1)
    }

    /// C14, plan gate 2 item 2: a render that takes the analysis of a Preview of its key runs no
    /// analysis, writes the same samples as a render with no analysis, and removes the folder of
    /// the analysis. The near input: the analysis of another input (the clip over 20 s of the take
    /// file) has another key, so the render runs its own analysis and still removes the given folder.
    @Test func renderReusesPreviewAnalysis() async throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let session = fixture.session
        let short = try Self.short(session)

        let plain = try Self.rendered(session, in: package, analysis: nil)
        let same = try await Self.analysis(Self.preview(package), Self.window(session, in: package), of: session)
        let reused = try Self.rendered(session, in: package, analysis: same)
        let another = try await Self.analysis(Self.preview(package), Self.window(short, in: package), of: short)
        let other = try Self.rendered(session, in: package, analysis: another)

        #expect(plain.analyses == 1 && reused.analyses == 0 && other.analyses == 1)
        #expect(reused.samples == plain.samples && other.samples == plain.samples)
        #expect(try Level.scratchFolders(package).isEmpty)
    }

    /// C19, code gate 1 item 4: the Preview of a clip that the analysis skips refuses with the skip
    /// and its reason, as the render counts it: a clip of a take with no guest speech, and a pasted
    /// copy on a declip level that overlaps its original. Fail: the window plays a debleed level with
    /// no run output and throws `effectUnavailable`.
    @Test func previewOfSkippedClipShowsItsReason() async throws {
        let noGuest = try Level.package([
            (Level.bleed.mic, Level.bleed.reference), (Level.bleed.host, Level.bleed.reference),
        ])
        let made = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        var overlap = made.fixture.session
        let seconds = { (count: Int) in Frames(count * Level.rate) }
        let declip = vDSP.multiply(0.5, Array(Level.bleed.mic[10 * Level.rate..<40 * Level.rate]))
        try Level.addDeclip("mic DC", offset: 10 * Level.rate, declip, to: &overlap, in: made.package)
        try overlap.removeClips(["take1-1-1"])
        try overlap.place(Clip(id: "take1-1-1", file: "take1-1-1", start: 0, offset: 0, length: seconds(60)), on: "mic")
        try overlap.place(
            Clip(id: "copy", file: "mic DC", start: seconds(70), offset: seconds(5), length: seconds(20)), on: "mic")
        let cases: [(session: Session, package: URL, clip: ClipID, clips: [ClipID], reason: DebleedSkip)] = [
            (noGuest.fixture.session, noGuest.package, "take2-1-1", ["take1-1-1", "take2-1-1"], .noPair),
            (overlap, made.package, "copy", ["copy", "take1-1-1"], .overlap),
        ]

        for item in cases {
            let request = try Level.request().resolved(item.clips, in: item.session, package: item.package)
            let window = try previewWindow(
                of: item.clip, among: item.clips, request: request, playhead: .zero, in: item.session)
            let preview = Self.preview(item.package)
            preview.supersede(1)
            let skipped = StudioError.clipRender(.debleed(.skipped(clip: item.clip, reason: item.reason)))
            await #expect(throws: skipped, "\(item.reason)") {
                try await preview.play(window, of: item.session, listen: .result, number: 1)
            }
            await preview.removeAnalysis(1)
        }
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
