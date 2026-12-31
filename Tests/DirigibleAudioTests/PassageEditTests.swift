import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// Each path that takes the last clip of a passage off the timeline and writes `session.xml` leaves no
/// passage in the file and none in memory (decision 0090, C6). An Insert paste inside a passage changes its length.
@MainActor
struct PassageEditTests {
    /// `session` with the passage "take-9-1" of its one clip on "t1". Both readings play the file of the clip.
    static func linked(_ session: Session) throws -> Session {
        var linked = session
        var clip = try #require(session.track("t1")?.clips.first)
        let readings = [1, 2].map { number in
            let stored = Clip(id: clip.id, file: clip.file, start: 0, offset: clip.offset, length: clip.length)
            return Reading(number: number, length: clip.length, clips: [stored])
        }
        linked.passages = [
            try Passage(id: "take-9-1", layout: .mono, playing: 2, readings: readings, files: session.files)
        ]
        clip.link = PassageLink(passage: "take-9-1", position: 0)
        linked.tracks[try linked.trackIndex("t1")].clips.replace(at: 0, with: clip)
        return linked
    }

    /// The clip "c1" of a passage on "t1", 0 to 24 000, and the clip "c2" on "t2", 1 s of -30 dBFS.
    static func package() throws -> MixPackage {
        let package = try MixPackage()
        for (track, clip, file, length) in [("t1", "c1", "f1", 24_000), ("t2", "c2", "f2", 48_000)] {
            try package.addFile(FileID(file), channels: tone([(1, -30)], layout: .mono))
            try package.addTrack(
                TrackID(track), clip: ClipID(clip), file: FileID(file), start: 0, offset: 0, length: Frames(length))
        }
        try package.session.setRoute(Route.device(uid: "mic", channels: .mono(1)), track: "t1")
        package.session = try linked(package.session)
        try package.session.write(to: package.url)
        return package
    }

    /// The reader drops an empty passage, so the text of the file tells if the writer kept one.
    static func expectNoPassage(
        in session: Session, _ package: URL, sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let text = try String(contentsOf: package.appending(path: "session.xml"), encoding: .utf8)
        #expect(!text.contains("<passage"), "the file", sourceLocation: sourceLocation)
        #expect(session.passages.isEmpty, "the memory", sourceLocation: sourceLocation)
        let isEqual = try Session(contentsOf: package) == session
        #expect(isEqual, "the file and the memory", sourceLocation: sourceLocation)
    }

    static func expectNoNewEntry(_ studio: Studio, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let revision = studio.sessionRevision
        try studio.edit(ripple: false) { _ in }
        #expect(studio.sessionRevision == revision, "an edit that changes no clip", sourceLocation: sourceLocation)
    }

    @Test func anEditCommandLeavesNoEmptyPassage() throws {
        let package = try Self.package()

        try editPackageCore(
            package.url, ripple: false, touchesClips: false, log: { .disabled },
            { session, _ throws(SessionError) in try session.removeClips(["c1"]) })

        var expected = package.session
        try expected.removeClips(["c1"])
        expected.passages = []
        try Self.expectNoPassage(in: expected, package.url)
    }

    enum Job: CaseIterable { case importAudio, level }

    /// A job writes the session first, and then it puts the same value in the history.
    @Test(arguments: Job.allCases) func aJobLeavesNoEmptyPassage(job: Job) async throws {
        let package = try Self.package()
        let studio = try await Studio.open(package.url)
        studio.environment = .test(TestHAL([]))

        switch job {
        case .importAudio:
            let source = package.folder.url.appending(path: "Voice.wav")
            try writeSource(source, .wav16, rate: 48_000, channels: tone([(1, -30)], layout: .mono))
            _ = try await studio.importAudio(source, to: ImportTarget(track: "t1", start: 0)) { _ in }
        case .level:
            try studio.edit(ripple: false) { session throws(SessionError) in try session.removeClips(["c1"]) }
            try await studio.level(["c2"], .eachClip)
            #expect(studio.undoName == .autoLevel, "the job wrote the session")
        }

        try Self.expectNoPassage(in: studio.session, package.url)
        try Self.expectNoNewEntry(studio)
    }

    /// The take covers the clip of the passage, 100 000 to 148 000.
    @Test func anOpenThatFinalizesATakeLeavesNoEmptyPassage() async throws {
        let package = try TakePackage(playhead: 96_000)
        try package.segment(samples: sine(seconds: 2, rate: 48_000))
        var session = try package.read()
        try session.addFile(AudioFile(id: "old", path: "old.wav", layout: .mono, length: 48_000))
        try session.place(Clip(id: "c1", file: "old", start: 100_000, offset: 0, length: 48_000), on: "t1")
        try Self.linked(session).write(to: package.url)

        let studio = try await Studio.open(package.url)

        #expect(clips(studio, "t1").map(\.id) == ["take1-1-1"])
        try Self.expectNoPassage(in: studio.session, package.url)
        try Self.expectNoNewEntry(studio)
    }

    /// The first Undo removes the level of the take, and the second one the take.
    @Test func aStopLeavesNoEmptyPassageAndUndoBringsItBack() async throws {
        let package = try Self.package()
        let studio = try await Studio.open(package.url)
        let hal = TestHAL([usbMic])
        studio.environment = .test(hal)
        let before = studio.session

        _ = try await studio.startTake(armed: ["t1"], devices: [usbMic], playhead: 0, hostTimeNanos: takeStart)
        let input = SyntheticInput(hal, "mic")
        input.play(records(tone([(1, -30)], layout: .mono), layout: [1], rate: 48_000, hostStart: takeStart))
        await input.wait()
        try await studio.stopRecording()

        #expect(clips(studio, "t1").map(\.id) == ["take1-1-1"] && studio.undoName == .autoLevel)
        try Self.expectNoPassage(in: studio.session, package.url)
        try Self.expectNoNewEntry(studio)
        try studio.undo()
        try studio.undo()
        let isBack = studio.session == before
        #expect(isBack, "the clip and its passage")
    }

    /// The segment goes to 96 432 to 192 432 on "t1", over the clip of the passage.
    @Test func aPlacementByHandLeavesNoEmptyPassage() async throws {
        let fixture = try PlaceSegmentTests()
        let url = fixture.package.url
        var session = try fixture.package.read()
        try session.addFile(AudioFile(id: "old", path: "old.wav", layout: .mono, length: 48_000))
        try session.place(Clip(id: "c1", file: "old", start: 100_000, offset: 0, length: 48_000), on: "t1")
        session = try Self.linked(session)

        let outcome = await completePlacement(
            PlaceSegmentTests.segment, track: nil, start: nil, of: session, lock: try PackageLock(url),
            environment: .test(TestHAL([])), recordings: nil, previous: url)

        #expect(outcome.error == nil && outcome.session.track("t1")?.clips.map(\.id) == ["take1-1-1"])
        try Self.expectNoPassage(in: outcome.session, url)
    }

    /// Control: a ripple insert changes no passage.
    @Test func anInsertPasteInsideAPassageMakesItLonger() throws {
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "f1", path: "f1.wav", layout: .mono, length: 48_000))
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.place(Clip(id: "c1", file: "f1", start: 0, offset: 0, length: 24_000), on: "t1")
        session = try Self.linked(session)
        try session.place(Clip(id: "c2", file: "f1", start: 30_000, offset: 30_000, length: 4_000), on: "t1")
        let excerpt = try session.excerpt(of: 30_000..<34_000, on: ["t1"])

        _ = try session.paste(excerpt, mode: .insert(at: 10_000), on: ["t1"])

        let lane = try #require(session.track("t1")).clips
        #expect(lane.map(\.start) == [0, 10_000, 14_000, 34_000])
        #expect(lane.map(\.link?.position) == [0, nil, 14_000, nil])
        let readings = try #require(session.passages.first).readings
        #expect(readings.map(\.length) == [24_000, 28_000])
        #expect(readings.map { $0.clips.map(\.start) } == [[0], [0, 14_000]])
    }
}
