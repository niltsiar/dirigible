import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// A take of free length over a range (decision 0004 **Timing**).
extension FinalizeRangeTests {
    static let free = Recording.Range(end: 192_000, length: .free)

    /// A pending take on `t1`. `t2` is not armed and has no audio in the range.
    private static func take(length: Recording.Range.Length = .free) throws -> RangeTake {
        let fixture = try RangeTake(
            tracks: ["t1", "t2"], armed: ["t1"], range: Recording.Range(end: 192_000, length: length))
        try fixture.edit { try $0.clear(96_000..<192_000, on: ["t2"]) }
        return fixture
    }

    /// The old audio of `track` from the end of the range on, moved by `move`.
    private static func later(movedBy move: Int, on track: TrackID = "t1") -> Clip {
        var clip = RangeTake.old(192_000..<480_000, on: track)
        clip.start = clip.start + Frames(move)
        return clip
    }

    @Test(arguments: [3, 1]) func aFreeTakeMovesTheLaterAudioOfEveryTrack(seconds: Int) throws {
        let fixture = try Self.take()
        try fixture.edit { session in
            try session.setMarker(Marker(id: "inside", name: "inside", position: 120_000, kind: .marker))
            try session.setMarker(Marker(id: "after", name: "after", position: 200_000, kind: .marker))
        }
        try fixture.segment(at: 0, seconds: Double(seconds))

        let session = try finalizeTake(of: fixture.package.read(), in: fixture.package.url).session

        let move = seconds * 48_000 - 96_000
        #expect(
            RangeTake.lane(session) == [
                RangeTake.old(0..<96_000), RangeTake.take(length: Frames(seconds * 48_000)),
                Self.later(movedBy: move),
            ])
        #expect(
            RangeTake.lane(session, "t2") == [
                RangeTake.old(0..<96_000, on: "t2"), Self.later(movedBy: move, on: "t2"),
            ])
        #expect(session.markers["inside"]?.position == 120_000)
        #expect(session.markers["after"]?.position == Frames(200_000 + move))
    }

    /// The cases are take frames: 1 frame before the end of the range, at it, and 1 s after it.
    @Test(arguments: [95_999, 96_000, 144_000]) func aFreeTakeThatStartsLateIsOnTheTimeline(frame: Int) throws {
        let fixture = try Self.take()
        try fixture.segment(at: frame, seconds: 1)

        let session = try finalizeTake(of: fixture.package.read(), in: fixture.package.url).session

        #expect(
            RangeTake.lane(session) == [
                RangeTake.old(0..<96_000), RangeTake.take(start: Frames(96_000 + frame), length: 48_000),
                Self.later(movedBy: frame + 48_000 - 96_000),
            ])
    }

    @Test func theLastArmGivesTheLengthOfAFreeTake() throws {
        let fixture = try RangeTake(tracks: ["t1", "t2"], range: Self.free)
        try fixture.segment(arm: 1, at: 0, seconds: 3)
        try fixture.segment(arm: 2, at: 48_000, seconds: 2.5)

        let session = try finalizeTake(of: fixture.package.read(), in: fixture.package.url).session

        for (track, take) in [
            ("t1", RangeTake.take(length: 144_000)), ("t2", RangeTake.take(arm: 2, start: 144_000, length: 120_000)),
        ] as [(TrackID, Clip)] {
            #expect(
                RangeTake.lane(session, track) == [
                    RangeTake.old(0..<96_000, on: track), take, Self.later(movedBy: 72_000, on: track),
                ])
        }
    }

    /// `t1` is armed and follows, and `t2` is a music bed under the range.
    @Test func aFreeTakeCutsAFollowTrackOnlyWhenItIsArmed() throws {
        let fixture = try RangeTake(tracks: ["t1", "t2"], armed: ["t1"], range: Self.free)
        try fixture.edit { try $0.setFollowTrack(true, tracks: ["t1", "t2"]) }
        try fixture.segment(at: 0, seconds: 3)

        let session = try finalizeTake(of: fixture.package.read(), in: fixture.package.url).session

        #expect(
            RangeTake.lane(session) == [
                RangeTake.old(0..<96_000), RangeTake.take(length: 144_000), Self.later(movedBy: 48_000),
            ])
        #expect(RangeTake.lane(session, "t2") == [RangeTake.old(0..<480_000, on: "t2")])
    }

    enum NoMove: String, CaseIterable, CustomTestStringConvertible {
        /// `t2` has a clip in the range, only the silent end of a passage, or no audio from its own arm.
        case otherVoice, silentPassage, silentArm
        /// Segment 2 has no sidecar, a clip of a follow track would cover the next one, or the take ends before T.
        case splitTake, followOverlap, noAudio
        /// A marker or a music bed starts in the frames that go, or a marker is in the rest of the passage. The last
        /// take is longer than the range.
        case marker, followStart, markerInPassage, markerInPassageOfALongerTake
        var testDescription: String { rawValue }
    }

    @Test(arguments: NoMove.allCases) func aFreeTakeThatCannotMoveTheLaterAudioIsAFixedTake(reason: NoMove) throws {
        func finalized(_ length: Recording.Range.Length) throws -> Session {
            let range = Recording.Range(end: 192_000, length: length)
            let fixture =
                switch reason {
                case .otherVoice: try RangeTake(tracks: ["t1", "t2"], armed: ["t1"], range: range)
                case .silentArm: try RangeTake(tracks: ["t1", "t2"], range: range)
                default: try Self.take(length: length)
                }
            switch reason {
            case .otherVoice, .silentArm, .noAudio: break
            case .silentPassage:
                try fixture.edit { try Self.link(Self.clip("old-t2", in: $0), length: 120_000, in: &$0) }
            case .splitTake:
                try fixture.segment(2, at: 72_000, seconds: 1)
                try FileManager.default.removeItem(
                    at: fixture.package.capture.appending(path: SegmentName(take: 1, arm: 1, segment: 2).sidecarName))
            case .followOverlap:
                try fixture.edit { session in
                    try session.place(Clip(id: "bed", file: "old", start: 100_000, offset: 0, length: 80_000), on: "t2")
                    try session.setFollowTrack(true, tracks: ["t2"])
                }
            case .marker:
                try fixture.edit { session in
                    try session.setMarker(Marker(id: "m", name: "m", position: 168_000, kind: .marker))
                }
            case .followStart:
                try fixture.edit { session in
                    try session.clear(96_000..<480_000, on: ["t2"])
                    try session.place(Clip(id: "bed", file: "old", start: 168_000, offset: 0, length: 80_000), on: "t2")
                    try session.setFollowTrack(true, tracks: ["t2"])
                }
            case .markerInPassage, .markerInPassageOfALongerTake:
                try fixture.edit { session in
                    try RangeTake.addPassage(0..<480_000, to: &session)
                    try session.setMarker(Marker(id: "m", name: "m", position: 216_000, kind: .marker))
                }
            }
            try fixture.segment(
                at: reason == .noAudio ? -96_000 : 0, seconds: reason == .markerInPassageOfALongerTake ? 3 : 1)
            return try finalizeTake(of: fixture.package.read(), in: fixture.package.url).session
        }

        #expect(try finalized(.free) == finalized(.fixed))
    }

    /// The neighbor of the passage covers it from 60,000 on, and the take removes frames that the passage has there.
    @Test func aShorterFreeTakeKeepsAPassageUnderItsNeighbor() throws {
        let fixture = try RangeTake(range: Self.free)
        try fixture.edit { session in
            try session.split("old-t1", at: 60_000)
            try Self.link(Self.clip("old-t1", in: session), length: 170_000, in: &session)
        }
        let before = try fixture.package.read()
        try fixture.segment(at: 0, seconds: 1)

        let session = try finalizeTake(of: before, in: fixture.package.url).session

        #expect(
            RangeTake.lane(session).map(\.range) == [
                0..<60_000, 60_000..<96_000, 96_000..<144_000, 144_000..<432_000,
            ])
        #expect(session.passages.first == before.passages.first)
        #expect(session.clip("old-t1")?.clip == before.clip("old-t1")?.clip)
    }

    /// A take of 3 s that records on `t1`. The user adds a marker 0.5 s after the end of the range, at the frame of the
    /// marker "older".
    @MainActor private func takeWithAMarker(_ fixture: RangeTake, length: Recording.Range.Length) async throws -> (
        studio: Studio, marker: Marker
    ) {
        try fixture.edit { try $0.setMarker(Marker(id: "older", name: "older", position: 216_000, kind: .marker)) }
        let studio = try await Studio.open(fixture.package.url)
        try await record(studio, from: 96_000, over: Recording.Range(end: 192_000, length: length))
        let marker = try studio.addMarkerAtRecordHead(.marker, name: "new", atHostNanos: takeStart + 2_500_000_000)
        try #require(marker.position == 216_000)
        return (studio, marker)
    }

    /// Starts a take on `t1` at `playhead` and sends 3 s of audio to it.
    @MainActor private func record(_ studio: Studio, from playhead: Frames, over range: Recording.Range) async throws {
        let hal = TestHAL([usbMic])
        studio.environment = .test(hal)
        _ = try await studio.startTake(
            armed: ["t1"], devices: [usbMic], playhead: playhead, range: range, hostTimeNanos: takeStart)
        let input = SyntheticInput(hal, usbMic.uid)
        input.play(records(tone([(3, -30)], layout: .mono), layout: [1], rate: 48_000, hostStart: takeStart))
        await input.wait()
        await drained(hal, usbMic.uid)
    }

    @Test(arguments: [Recording.Range.Length.fixed, .free])
    @MainActor func aMarkerOfTheTakeStaysAtItsWord(length: Recording.Range.Length) async throws {
        let fixture = try RangeTake(pending: false)
        let (studio, marker) = try await takeWithAMarker(fixture, length: length)

        try await studio.stopRecording()

        let later = try #require(clips(studio, "t1").last)
        #expect((later.start > 192_000) == (length == .free))
        #expect(studio.session.markers["older"]?.position == later.start + 24_000)
        #expect(studio.session.markers[marker.id] == marker)

        // The level, then the take.
        try studio.undo()
        try studio.undo()
        #expect(clips(studio, "t1") == [RangeTake.old(0..<480_000)])
        #expect(studio.session.markers["older"]?.position == 216_000)
        #expect(studio.session.markers[marker.id] == marker)
    }

    /// The second take is before the first one and is longer than its range.
    @Test @MainActor func aMarkerOfATakeMovesWithItsWordInTheNextTake() async throws {
        let fixture = try RangeTake(pending: false)
        let (studio, marker) = try await takeWithAMarker(fixture, length: .free)
        try await studio.stopRecording()

        try await record(studio, from: 24_000, over: Recording.Range(end: 48_000, length: .free))
        try await studio.stopRecording()

        let first = try #require(studio.session.clip("take1-1-1")?.clip)
        #expect(first.start == 216_000)
        #expect(studio.session.markers[marker.id]?.position == first.start + 120_000)
    }

    /// The marker is after the range, in the rest of a passage, where an older one gives the take a fixed length.
    @Test func aMarkerOfAFreeTakeInsideAPassageDoesNotFixItsLength() throws {
        let fixture = try Self.take()
        try fixture.edit { session in
            try RangeTake.addPassage(0..<480_000, to: &session)
            try session.setMarker(Marker(id: "new", name: "new", position: 216_000, kind: .marker))
        }
        try fixture.segment(at: 0, seconds: 3)

        let session = try finalizeTake(
            of: fixture.package.read(), in: fixture.package.url, takeMarkers: ["new"]
        ).session

        #expect(RangeTake.lane(session).map(\.range) == [0..<96_000, 96_000..<240_000, 240_000..<528_000])
        #expect(session.markers["new"]?.position == 216_000)
    }

    /// The chapter "older" moves by 48,000 frames to the chapter "new" of the take. The device of the take went away
    /// before the user added "late".
    @Test func aFreeTakeLeavesOneChapterAtItsEndAndNoMarkerOfTheTakeAfterIt() throws {
        let fixture = try Self.take()
        try fixture.edit { session in
            for (id, position, kind) in [
                ("older", 192_000, .chapter), ("new", 240_000, .chapter), ("late", 300_000, .marker),
            ] as [(MarkerID, Frames, Marker.Kind)] {
                try session.setMarker(Marker(id: id, name: id.rawValue, position: position, kind: kind))
            }
        }
        try fixture.segment(at: 0, seconds: 3)

        let session = try finalizeTake(
            of: fixture.package.read(), in: fixture.package.url, takeMarkers: ["new", "late"]
        ).session

        #expect(session.markers.mapValues(\.position) == ["older": 240_000, "new": 240_000, "late": 240_000])
        #expect(session.markers.mapValues(\.kind) == ["older": .marker, "new": .chapter, "late": .marker])
    }

    /// The file does not say which marker is new.
    @Test @MainActor func aRecoveredFreeTakeMovesEachLaterMarker() async throws {
        let fixture = try RangeTake(pending: false)
        let (studio, marker) = try await takeWithAMarker(fixture, length: .free)
        await studio.serialized {}
        // The copy holds the files of a crash now: the take records, and its writer is open.
        let copy = fixture.package.folder.url.appending(path: "Crash.dirigible")
        try FileManager.default.copyItem(at: fixture.package.url, to: copy)
        try await studio.stopRecording()

        let recovered = try await Studio.open(copy)

        let later = try #require(clips(recovered, "t1").last)
        #expect(later.start > 192_000)
        #expect(recovered.session.markers["older"]?.position == later.start + 24_000)
        #expect(recovered.session.markers[marker.id]?.position == later.start + 24_000)
    }

    private static func clip(_ id: ClipID, in session: Session) throws -> Clip { try #require(session.clip(id)).clip }

    /// Makes `clip` the one clip of a passage of `length` frames with two readings.
    private static func link(_ clip: Clip, length: Frames, in session: inout Session) throws {
        let readings = [1, 2].map { number in
            let stored = Clip(id: clip.id, file: clip.file, start: 0, offset: clip.offset, length: clip.length)
            return Reading(number: number, length: length, clips: [stored])
        }
        session.passages = [
            try Passage(id: "take-9-1", layout: .mono, playing: 2, readings: readings, files: session.files)
        ]
        var linked = clip
        linked.link = PassageLink(passage: "take-9-1", position: 0)
        let (lane, index) = try session.position(of: clip.id)
        session.tracks[lane].clips.replace(at: index, with: linked)
    }
}
