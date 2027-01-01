import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// A pending take over 96,000..<192,000 of each track. Each track has one old clip of 480,000 frames at
/// frame 0. The segments have a latency of 0, so the take frame 0 is at 96,000.
struct RangeTake {
    static let range = Recording.Range(end: 192_000, length: .fixed)
    let package: TakePackage
    let rate: Int

    /// `old` gives the parts of the old file, which fill 480,000 frames: nil is one tone. `armed: nil` arms each
    /// track. `pending: false` gives the session of before the take.
    init(
        tracks: [TrackID] = ["t1"], armed: [TrackID]? = nil, range: Recording.Range = RangeTake.range,
        rate: Int = 48_000,
        old: [(seconds: Double, dBFS: Double)]? = nil, pending: Bool = true
    ) throws {
        self.rate = rate
        package = try TakePackage(tracks: tracks.map { ($0, .mono) })
        let folder = package.url.appending(path: "Clips")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try writeSource(
            folder.appending(path: "old.wav"), .wav16, rate: rate,
            channels: tone(old ?? [(480_000 / Double(rate), -20)], rate: rate, layout: .mono))
        var session = Session(sampleRate: rate)
        for track in tracks { try session.addTrack(track, name: track.rawValue, layout: .mono) }
        try session.addFile(AudioFile(id: "old", path: "old.wav", layout: .mono, length: 480_000))
        for track in tracks { try session.place(Self.old(0..<480_000, on: track), on: track) }
        try session.setRoute(.device(uid: usbMic.uid, channels: .mono(1)), track: "t1")
        if pending {
            try session.setRecording(
                Recording(
                    take: 1, playheadFrame: 96_000, takeStartHostTimeNanos: takeStart,
                    armedTracks: armed ?? tracks, range: range))
        }
        try session.write(to: package.url)
    }

    /// Changes the session in the package.
    func edit(_ change: (inout Session) throws -> Void) throws {
        var session = try package.read()
        try change(&session)
        try session.write(to: package.url)
    }

    /// Makes the audio of `t1` in `range` the clip "p" of the passage "p". Its readings are 1 and `playing`, which plays.
    static func addPassage(_ range: Range<Int>, playing: Int = 2, to session: inout Session) throws {
        var clip = Clip(
            id: "p", file: "old", start: Frames(range.lowerBound), offset: Frames(range.lowerBound),
            length: Frames(range.count))
        clip.link = PassageLink(passage: "p", position: 0)
        try session.place(clip, on: "t1")
        (clip.start, clip.link) = (0, nil)
        let readings = [1, playing].map { Reading(number: $0, length: clip.length, clips: [clip]) }
        session.passages = [
            try Passage(id: "p", layout: .mono, playing: playing, readings: readings, files: session.files)
        ]
    }

    private var backupFolder: URL { package.url.appending(path: "Backups") }

    /// Adds a backup of 1 minute ago, so no save of the test is due for one (decision 0043).
    func addRecentBackup() throws {
        try FileManager.default.createDirectory(at: backupFolder, withIntermediateDirectories: true)
        let name = Backup(saved: Date(timeIntervalSinceNow: -60)).fileName
        try Data("recent".utf8).write(to: backupFolder.appending(path: name))
    }

    /// The session of each backup that reads.
    func backups() -> [Session] {
        Backup.all(in: package.url).compactMap { backup in
            try? Session(xml: Data(contentsOf: backupFolder.appending(path: backup.fileName)))
        }
    }

    /// Saves the finalized session with a pending take on `t1` from `start` to the end of `range`.
    func next(
        _ take: Int, after session: Session, from start: Frames = 96_000, over range: Recording.Range = RangeTake.range
    ) throws {
        var session = session
        try session.setRecording(
            Recording(
                take: take, playheadFrame: start, takeStartHostTimeNanos: takeStart, armedTracks: ["t1"],
                range: range))
        try session.write(to: package.url)
    }

    /// Writes a segment whose first sample arrives `frame` frames after the take start.
    func segment(
        _ number: Int = 1, take: Int = 1, arm: Int = 1, at frame: Int, seconds: Double, latency: Int = 0,
        dBFS: Double = -30
    ) throws {
        let nanos = Int64((Double(frame) * 1e9 / Double(rate)).rounded())
        try package.segment(
            take: take, arm: arm, segment: number,
            header: TakePackage.header(
                rate: Double(rate), latency: latency, firstHost: UInt64(Int64(takeStart) + nanos)),
            samples: tone([(seconds, dBFS)], rate: rate, layout: .mono)[0])
    }

    /// The part of the old clip of `track` at `range`, as a cut leaves it, with the crossfades of the finalize.
    static func old(_ range: Range<Int>, on track: TrackID = "t1", gain: Gain = .zero, crossfades: Crossfades = .zero)
        -> Clip
    {
        let id = range.lowerBound == 0 ? "old-\(track)" : "old-\(track)@\(range.lowerBound)"
        return Clip(
            id: ClipID(id), file: "old", start: Frames(range.lowerBound), offset: Frames(range.lowerBound),
            length: Frames(range.count), gain: gain, crossfades: crossfades)
    }

    /// The clip of segment 1 of `arm`.
    static func take(
        arm: Int = 1, start: Frames = 96_000, offset: Frames = 0, length: Frames, gain: Gain = .zero,
        crossfades: Crossfades = .zero
    ) -> Clip {
        let id = "take1-\(arm)-1"
        return Clip(
            id: ClipID(id), file: FileID(id), start: start, offset: offset, length: length, gain: gain,
            crossfades: crossfades)
    }

    /// The clips of `track` with no link. `PassageFinalizeTests` reads the links.
    static func lane(_ session: Session, _ track: TrackID = "t1") -> [Clip] {
        (session.track(track)?.clips).map { lane in
            lane.map { clip in
                var clip = clip
                clip.link = nil
                return clip
            }
        } ?? []
    }
}

/// The end of the range of a take (decision 0004 **Timing**).
struct FinalizeRangeTests {
    static let atStart = Crossfades(start: 480, end: 0)!
    static let atEnd = Crossfades(start: 0, end: 480)!
    static let atBoth = Crossfades(start: 480, end: 480)!

    @Test func aTakeOverARangeEndsAtItsEnd() throws {
        let fixture = try RangeTake()
        try fixture.segment(at: -48_000, seconds: 5)

        let session = try finalizeTake(of: fixture.package.read(), in: fixture.package.url).session

        #expect(
            RangeTake.lane(session) == [
                RangeTake.old(0..<96_000, crossfades: Self.atEnd),
                RangeTake.take(offset: 48_000, length: 96_000, crossfades: Self.atBoth),
                RangeTake.old(192_000..<480_000, crossfades: Self.atStart),
            ])
        #expect(session.files["take1-1-1"]?.length == 240_000, "the file keeps the frames after the end")
    }

    @Test func aStopBeforeTheEndKeepsTheOldAudioAfterIt() throws {
        let fixture = try RangeTake()
        try fixture.segment(at: 0, seconds: 1)

        let session = try finalizeTake(of: fixture.package.read(), in: fixture.package.url).session

        #expect(
            RangeTake.lane(session) == [
                RangeTake.old(0..<96_000), RangeTake.take(length: 48_000), RangeTake.old(144_000..<480_000),
            ])
    }

    @Test func aSegmentOneFrameBeforeTheEndHasAClipOfOneFrame() async throws {
        let fixture = try RangeTake()
        try fixture.segment(at: 95_999, seconds: 1)

        let outcome = try await completeTake(
            of: fixture.package.read(), lock: PackageLock(fixture.package.url))

        #expect(outcome.error == nil)
        #expect(
            RangeTake.lane(outcome.session) == [
                RangeTake.old(0..<96_000), RangeTake.old(96_000..<191_999),
                RangeTake.take(start: 191_999, length: 1, crossfades: Crossfades(start: 0, end: 2)!),
                RangeTake.old(192_000..<480_000, crossfades: Crossfades(start: 2, end: 0)!),
            ])
        #expect(outcome.rangeReports.map(\.noClip) == [[]])
    }

    /// The cases are take frames: a segment of 1 s before the playhead, at the end of the range, and 1 s after it.
    @Test(arguments: [-96_000, 96_000, 144_000])
    func aSegmentOutOfTheRangeIsAPoolFileThatTheOutcomeNames(frame: Int) async throws {
        let fixture = try RangeTake()
        try fixture.segment(at: frame, seconds: 1)

        let outcome = try await completeTake(
            of: fixture.package.read(), lock: PackageLock(fixture.package.url))

        #expect(outcome.error == nil)
        #expect(outcome.rangeReports.map(\.noClip) == [[SegmentName(take: 1, arm: 1, segment: 1)]])
        #expect(RangeTake.lane(outcome.session) == [RangeTake.old(0..<480_000)])
        #expect(outcome.session.files["take1-1-1"]?.length == 48_000)
        let wav = fixture.package.url.appending(path: "Clips/take1-1-1.wav")
        #expect(FileManager.default.fileExists(atPath: wav.path))
    }

    @Test func theOldAudioStaysInAHoleBetweenTwoSegments() throws {
        let fixture = try RangeTake()
        try fixture.segment(at: 0, seconds: 0.5)
        try fixture.segment(2, at: 72_000, seconds: 2)

        let lane = RangeTake.lane(try finalizeTake(of: fixture.package.read(), in: fixture.package.url).session)

        #expect(lane.map(\.file) == ["old", "take1-1-1", "old", "take1-1-2", "old"])
        #expect(
            lane.map(\.range) == [
                0..<96_000, 96_000..<120_000, 120_000..<168_000, 168_000..<192_000, 192_000..<480_000,
            ])
        #expect(lane.map(\.offset) == [0, 0, 120_000, 0, 192_000])
        #expect(lane.map(\.crossfades.end) == [0, 0, 0, 480, 0], "no file goes on into the hole")
    }

    /// A damaged sidecar gives the segment a start that no session can have.
    @Test(arguments: [Recording.Range.Length.fixed, .free])
    func aSegmentAfterTheLastFrameOfASessionStaysUnplaced(length: Recording.Range.Length) throws {
        let fixture = try RangeTake(range: Recording.Range(end: 192_000, length: length))
        try fixture.segment(at: Frames.limit.count, seconds: 1)

        let session = try finalizeTake(of: fixture.package.read(), in: fixture.package.url).session

        #expect(session.captures.isEmpty)
        #expect(session.files.keys.map(\.rawValue) == ["old"])
        #expect(RangeTake.lane(session) == [RangeTake.old(0..<480_000)])
    }

    @Test func eachArmEndsAtTheEndWithItsOwnLatency() throws {
        let fixture = try RangeTake(tracks: ["t1", "t2"])
        try fixture.segment(arm: 1, at: 0, seconds: 3)
        // 300 ms.
        try fixture.segment(arm: 2, at: 0, seconds: 3, latency: 14_400)

        let session = try finalizeTake(of: fixture.package.read(), in: fixture.package.url).session

        for (track, take) in [
            ("t1", RangeTake.take(length: 96_000, crossfades: Self.atEnd)),
            ("t2", RangeTake.take(arm: 2, offset: 14_400, length: 96_000, crossfades: Self.atBoth)),
        ] as [(TrackID, Clip)] {
            #expect(
                RangeTake.lane(session, track) == [
                    RangeTake.old(0..<96_000, on: track, crossfades: Crossfades(start: 0, end: take.crossfades.start)!),
                    take, RangeTake.old(192_000..<480_000, on: track, crossfades: Self.atStart),
                ])
        }
    }

    /// The studio after an Undo of a take with one segment from 1 s before the playhead to 2 s after the end: the
    /// WAV and the anchor are there, and the segment is not in the pool.
    @MainActor private func studioAfterUndo(_ fixture: RangeTake) async throws -> Studio {
        try fixture.segment(at: -48_000, seconds: 5)
        var session = try fixture.package.read()
        _ = try finalizeTake(of: session, in: fixture.package.url)
        try session.setRecording(nil)
        try session.write(to: fixture.package.url)
        let studio = try await Studio.open(fixture.package.url)
        studio.environment = .test(TestHAL([]), free: FreeBytes())
        return studio
    }

    @Test(arguments: [Recording.Range.Length.fixed, .free])
    @MainActor func aPlacementAtTheRecordedTimeEndsAtTheEnd(length: Recording.Range.Length) async throws {
        let fixture = try RangeTake(range: Recording.Range(end: 192_000, length: length))
        let studio = try await studioAfterUndo(fixture)

        let placed = try await studio.place(SegmentName(take: 1, arm: 1, segment: 1))

        #expect(placed == "take1-1-1")
        #expect(
            RangeTake.lane(studio.session) == [
                RangeTake.old(0..<96_000, crossfades: Self.atEnd),
                RangeTake.take(offset: 48_000, length: 96_000, crossfades: Self.atBoth),
                RangeTake.old(192_000..<480_000, crossfades: Self.atStart),
            ])
        #expect(try fixture.package.read() == studio.session)
    }

    @Test @MainActor func aPlacementAtAGivenStartHasTheWholeFile() async throws {
        let fixture = try RangeTake()
        let studio = try await studioAfterUndo(fixture)

        _ = try await studio.place(SegmentName(take: 1, arm: 1, segment: 1), on: "t1", at: 0)

        #expect(
            clips(studio, "t1") == [
                RangeTake.take(start: 0, length: 240_000), RangeTake.old(240_000..<480_000).copy(id: "old-t1"),
            ])
        #expect(try fixture.package.read() == studio.session)
    }
}
