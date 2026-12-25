import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// The recording of a mic clip is never its own reference (decision 0087 D3 and D7): the render, the
/// Preview, and the stored level, criterion C1 d to f, i, k, and l of run 2026-12-23-release-9-hardening.
extension DebleedLevelTests {
    /// Puts `clip`, which plays its whole take file, on a stored level of `treatment`, from the take
    /// file frame `first` to its end. No WAV: a render reads the source.
    static func store(
        _ treatment: Treatment, on clip: ClipID, from first: Frames = .zero, in session: inout Session
    ) throws {
        let placed = try #require(session.clip(clip)?.clip)
        let id = FileID("\(clip.rawValue) stored")
        let origin = RenderOrigin(source: placed.file, offset: 0, treatment: treatment, addedGain: .zero)
        try session.addFile(
            AudioFile(id: id, path: "\(id.rawValue).wav", layout: .mono, length: placed.length, origin: origin))
        try session.removeClips([clip])
        try session.place(
            Clip(id: clip, file: id, start: placed.start + first, offset: first, length: placed.length - first),
            on: "mic")
    }

    /// Puts `clip` on a stored debleed level that names `files`.
    static func store(_ files: [FileID], decibels: Int = 10, on clip: ClipID, in session: inout Session) throws {
        let debleed = try #require(Debleed(reference: "call", decibels: decibels, files: files))
        try store(Treatment(.debleed(debleed)), on: clip, in: &session)
    }

    /// The reference files of the top level of `clip`, or nil when that level is no debleed.
    static func storedFiles(_ clip: ClipID, _ session: Session) -> [FileID]? {
        session.origins(of: clip).first?.treatment.debleed?.files
    }

    /// C1 e: a clip of the mic take file on the reference track changes no sample of the render. The
    /// message has the loss of the host alone, 40 to 60 s.
    @Test func aMovedMicClipChangesNoSample() throws {
        let (fixture, package) = try Self.package([(Self.bleed.mic, Self.bleed.reference)])
        var moved = fixture
        try moved.putClip(of: "take1-1-1", on: "call")
        func output(_ session: Session) throws -> [Float] {
            let session = try Self.render(["take1-1-1"], of: session, in: package).session
            let file = try #require(session.clip("take1-1-1")?.clip.file)
            return try Self.samples(of: file, in: session, package: package)
        }

        let (plain, other) = (try output(fixture.session), try output(moved.session))

        try #require(plain.count == Self.bleed.mic.count && other.count == plain.count)
        let host = 40 * Self.rate..<60 * Self.rate
        let loss = Self.cut(other, Self.bleed.mic, host) - Self.cut(plain, Self.bleed.mic, host)
        let differ = zip(plain, other).count { $0 != $1 }
        #expect(differ == 0, "\(differ) samples differ, and the host alone loses \(loss) dB")
    }

    /// C1 d: a call line on the mic track beside the mic clip. The call is the reference of the mic
    /// clip, which renders, and it is the recording of the line, which is skipped.
    @Test func aCallLineOnTheMicTrackIsSkipped() throws {
        var (fixture, package) = try Self.package([(Self.bleed.mic, Self.bleed.reference)])
        try fixture.putClip("line", of: "take1-2-1", on: "mic")

        let outcome = try Self.render(["take1-1-1", "line"], of: fixture.session, in: package)

        #expect(outcome.treatment?.debleed?.files == ["take1-2-1"])
        #expect(outcome.skipped == ["line": .noPair] && outcome.clips.map(\.clip) == ["take1-1-1"])
        #expect(outcome.session.clip("line")?.clip == fixture.session.clip("line")?.clip)
        #expect(Self.storedFiles("take1-1-1", outcome.session) == ["take1-2-1"])
    }

    /// C1 f: the Preview reads the same reference as the render, and refuses before any analysis when
    /// the reference track holds only the recording of the clip.
    @MainActor @Test func thePreviewNeverReadsTheOwnRecording() async throws {
        var (fixture, package) = try Self.package([(Self.bleed.mic, Self.bleed.reference)])
        try fixture.putClip(of: "take1-1-1", on: "call")
        let window = try EffectPreviewTests.window(fixture.session, in: package)
        try fixture.session.removeClips(["take1-2-1"])
        let studio = try await EffectPreviewTests.studio(fixture.session, package)

        await #expect(throws: StudioError.clipRender(.debleed(.ownRecording(clip: "take1-1-1")))) {
            try await studio.startEffectPreview(
                Self.request(), of: "take1-1-1", among: ["take1-1-1"], listen: .result)
        }

        let analyses = await studio.effectPreview.engine?.analyses ?? 0
        #expect(window.debleed?.debleed.files == ["take1-2-1"])
        #expect(studio.effectPreviewState == .stopped && analyses == 0)
        await studio.settle()
    }

    /// C1 i: a clip that an earlier version rendered with its own recording renders again.
    @Test func aLevelOfTheOwnRecordingRendersAgain() throws {
        var (fixture, package) = try Self.package([(Self.bleed.mic, Self.bleed.reference)])
        try fixture.putClip(of: "take1-1-1", on: "call")
        try Self.store(["take1-1-1", "take1-2-1"], on: "take1-1-1", in: &fixture.session)

        let outcome = try Self.render(["take1-1-1"], of: fixture.session, in: package)

        #expect(outcome.unchanged.isEmpty && outcome.clips.map(\.clip) == ["take1-1-1"])
        #expect(Self.storedFiles("take1-1-1", outcome.session) == ["take1-2-1"])
    }

    /// Take 1 with two mic segments of 60 s in sequence, `bleed` and then `second`, and the call over
    /// both. A clip of the first segment is on the call track, and the first mic clip is on a stored
    /// level of its own recording and the call.
    static func twoSegments(second: [Float]) throws -> (session: Session, package: URL) {
        let first = bleed.excerpt(0..<60)
        var fixture = try Fixture()
        for segment in 1...2 {
            try fixture.add(take: 1, arm: 1, segment: segment, frames: 60 * rate, uid: "usb", on: "mic")
        }
        try fixture.add(take: 1, arm: 2, frames: 120 * rate, uid: Fixture.tap, on: "call")
        try fixture.putClip(of: "take1-1-1", on: "call")
        let package = try fixture.package([
            "take1-1-1": first.mic, "take1-1-2": second, "take1-2-1": first.reference + first.reference,
        ])
        try fixture.writeAnchors(in: package)
        try store(["take1-1-1", "take1-2-1"], on: "take1-1-1", in: &fixture.session)
        return (fixture.session, package)
    }

    /// C1 k: one request on a clip with a damaged level and on the second segment of its microphone
    /// renders both with one analysis, and a second run changes nothing. The near input: a second
    /// segment with no guest is a skip, and the first clip renders.
    @Test func aDamagedLevelRendersAgainBesideASecondMicFile() throws {
        let clips: [ClipID] = ["take1-1-1", "take1-1-2"]
        let first = Self.bleed.excerpt(0..<60)
        let both = try Self.twoSegments(second: first.mic)
        let silent = try Self.twoSegments(second: first.host)

        let outcome = try Self.render(clips, of: both.session, in: both.package)
        let again = try Self.render(clips, of: outcome.session, in: both.package)
        let near = try Self.render(clips, of: silent.session, in: silent.package)

        #expect(outcome.unchanged.isEmpty && outcome.skipped.isEmpty && outcome.analyses == 1)
        #expect(Set(outcome.clips.map(\.clip)) == Set(clips))
        for clip in clips { #expect(Self.storedFiles(clip, outcome.session) == ["take1-2-1"], "\(clip)") }
        #expect(Set(again.unchanged) == Set(clips) && again.made.isEmpty)
        #expect(near.clips.map(\.clip) == ["take1-1-1"] && near.skipped == ["take1-1-2": .noPair])
    }

    /// C1 l: a de-clip under a damaged level renders that level again with no recording of its clip.
    @Test func aDeclipUnderADamagedLevelStoresOnlyTheCall() throws {
        var (fixture, package) = try Self.package([(Self.bleed.mic, Self.bleed.reference)])
        try Self.store(["take1-1-1", "take1-2-1"], on: "take1-1-1", in: &fixture.session)

        let outcome = try Self.renderClip(Self.declip, of: fixture.session, in: package)

        #expect(outcome.clips.map(\.clip) == ["take1-1-1"] && outcome.skipped.isEmpty)
        #expect(Self.storedFiles("take1-1-1", outcome.session) == ["take1-2-1"])
    }

    /// The plan runs the own-recording rule once for each take file and level, and each pair has its own
    /// answer: two clips of one take file on two levels, and a clip of another take file on one of them.
    @Test func eachLevelOfEachTakeFileHasItsOwnAnswer() throws {
        var fixture = try Fixture.call()
        try fixture.putClip("b", of: "take1-1-1", on: "mic", start: 10_000_000)
        try fixture.putClip("line", of: "take1-2-1", on: "mic", start: 20_000_000)
        for (clip, file) in [("take1-1-1", "take1-1-1"), ("b", "take1-2-1"), ("line", "take1-1-1")]
            as [(ClipID, FileID)]
        {
            try Self.store([file], on: clip, in: &fixture.session)
        }

        let plan = try clipRenderPlan(["take1-1-1", "b", "line"], request: Self.declip, in: fixture.session)

        #expect(plan.skipped == ["take1-1-1": .noPair])
        #expect(plan.levels.map { $0.flatMap(\.clips) } == [["b", "line"], ["b", "line"]])
    }
}
