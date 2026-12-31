import Testing

@testable import DirigibleCore
@testable import DirigibleTimeline

/// C44, C57, and C58: the drags in Shuffle mode. Fixture S: on t1, a at 0 ..< 48000, b at 96000 ..<
/// 144000, c at 192000 ..< 240000, d at 288000 ..< 336000, each at its own offset of f; on t2, e at
/// 0 ..< 480000 (file g); markers m1 at 200000, m2 at 120000, m3 at 400000. A move press is at
/// frame 120000 of b, so a pointer frame of f gives a wanted start of f - 24000.
struct ShuffleGestureTests {
    static func fixtureS(follow: Bool = false) throws -> Session {
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "f", path: "f.wav", layout: .mono, length: 480_000))
        try session.addFile(AudioFile(id: "g", path: "g.wav", layout: .mono, length: 480_000))
        try session.addTrack("t1", name: "T1", layout: .mono)
        try session.addTrack("t2", name: "T2", layout: .mono)
        for (id, start) in [("a", 0), ("b", 96_000), ("c", 192_000), ("d", 288_000)] {
            try session.place(
                Clip(id: ClipID(id), file: "f", start: Frames(start), offset: Frames(start), length: 48_000), on: "t1")
        }
        try session.place(Clip(id: "e", file: "g", start: 0, offset: 0, length: 480_000), on: "t2")
        for (id, position) in [("m1", 200_000), ("m2", 120_000), ("m3", 400_000)] {
            try session.setMarker(Marker(id: MarkerID(id), name: id, position: Frames(position), kind: .marker))
        }
        if follow { try session.setFollowTrack(true, tracks: ["t1"]) }
        return session
    }

    static let drops = [(160_000, 144_000), (170_000, 192_000), (168_000, 144_000), (240_000, 240_000)]

    /// Control: the wanted start passed to `shuffle` splits c at 160000.
    @Test(arguments: drops)
    func aDropInsideAClipGoesToItsNearerEdge(wanted: Int, drop: Int) throws {
        let session = try Self.fixtureS()
        var expected = session
        try expected.shuffle("b", to: "t1", start: Frames(drop))
        var g = ModeGesture(session, .shuffle)
        g.down(120_000)
        _ = g.drag(wanted + 24_000)
        ModeGesture.expectSame(g.drawn, expected)
        let count = g.drawn.tracks[0].clips.count
        #expect(count == 4, "no clip splits")
        let result = try #require(g.committed(g.up(wanted + 24_000)))
        ModeGesture.expectSame(result.session, expected)
        let ripple = result.commit.ripple
        #expect(ripple == true)
    }

    /// The clip b is a passage with a split at 120000, and its first part goes behind the last one (decision 0090).
    /// The first drag event drops it in front of a. Control: the close changes the passage.
    @Test func aDragOfAPartKeepsItsPassage() throws {
        var session = try Self.fixtureS()
        try session.removeClips(["b"])
        var b = Clip(id: "b", file: "f", start: 0, offset: 96_000, length: 48_000)
        let old = Clip(id: "old", file: "g", start: 0, offset: 0, length: 48_000)
        session.passages = [
            try Passage(
                id: "p", layout: .mono, playing: 2,
                readings: [
                    Reading(number: 1, length: 48_000, clips: [old]), Reading(number: 2, length: 48_000, clips: [b]),
                ], files: session.files)
        ]
        b.start = 96_000
        b.link = PassageLink(passage: "p", position: 0)
        try session.place(b, on: "t1")
        try session.split("b", at: 120_000)
        var expected = session
        try expected.shuffle("b", to: "t1", start: 120_000)

        var g = ModeGesture(session, .shuffle)
        let result = try #require(g.committed(g.move(from: 108_000, to: [22_000, 130_000])))
        ModeGesture.expectSame(result.session, expected)
        let linked = result.session.tracks[0].clips.filter { $0.link != nil }
        #expect(linked.map(\.start) == [96_000, 120_000])
        #expect(linked.map(\.link?.position) == [24_000, 0])
        #expect(result.session.passages == session.passages)
    }

    /// The end of b by -24000 (50 pt) in a ripple trim of t1 alone. Control: the all-tracks scope
    /// changes t2.
    @Test func aShuffleEdgeDragRipplesItsOwnTrack() throws {
        let session = try Self.fixtureS()
        var g = ModeGesture(session, .shuffle)
        g.down(143_000)
        _ = g.drag(119_000)
        let result = try #require(g.committed(g.up(119_000)))
        let s = result.session
        let ripple = result.commit.ripple
        let b = s.clip("b")?.clip.range
        let starts = [s.clip("c")?.clip.start, s.clip("d")?.clip.start]
        let t2 = s.tracks[1].clips.map(\.range)
        let markers = ["m1", "m2", "m3"].map { s.markers[MarkerID($0)]?.position }
        #expect(ripple == true)
        #expect(b == 96_000..<120_000)
        #expect(starts == [168_000, 264_000])
        #expect(t2 == [0..<480_000], "t2 stays")
        #expect(markers == [176_000, 120_000, 376_000])
    }

    /// Control: a beep that reads `press.option` gives a ripple preview of t1 under a split take.
    @Test func aShuffleEdgePressUnderASplitTakeBeeps() throws {
        var g = ModeGesture(try Self.fixtureS(), .shuffle)
        g.canRipple = false
        g.down(143_000)
        let effects = g.drag(119_000)
        #expect(effects == [.beep])
        ModeGesture.expectSame(g.drawn, g.session)
        let count = commits(g.up(119_000)).count
        #expect(count == 0)
    }
}
