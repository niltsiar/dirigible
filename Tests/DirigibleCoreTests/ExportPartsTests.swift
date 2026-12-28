import Foundation
import Testing

@testable import DirigibleCore

/// The parts of an export range at the chapters or the markers, and their file names (run
/// 2026-10-28-chapter-export-files, criteria C1 to C4 and the C7 rule).
struct ExportPartsTests {
    static let end: Frames = 1_440_000
    static let limit = 209

    static func session(_ markers: [(String, Frames, Marker.Kind)], title: String? = nil) throws -> Session {
        var session = Session(sampleRate: 48_000)
        for (name, position, kind) in markers {
            try session.setMarker(Marker(id: MarkerID(name), name: name, position: position, kind: kind))
        }
        if let title {
            var episode = Episode()
            episode.title = try EpisodeLine(title)
            session.setEpisode(episode)
        }
        return session
    }

    static func chapters(_ points: [(String, Frames)], title: String? = nil) throws -> Session {
        try session(points.map { ($0.0, $0.1, .chapter) }, title: title)
    }

    static func ranges(_ parts: ExportParts) -> [Range<Frames>] { parts.parts.map(\.range) }

    static func length(_ range: Range<Frames>) -> Int { (range.upperBound - range.lowerBound).count }

    static func names(_ parts: ExportParts, prefix: String = "Ep 12", ext: String = "mp3") -> [String] {
        parts.parts.map {
            Session.partFileName($0, digits: parts.digits, prefix: prefix, pathExtension: ext, limit: limit)
        }
    }

    /// C1 case 4. Control: no millisecond rule gives a part of 0 frames for "c".
    @Test func twoChaptersAtOneFrameGiveOnePart() throws {
        let session = try Self.chapters([("b", 480_000), ("c", 480_000)])
        let parts = session.exportParts(in: 0..<Self.end, by: .chapters, introTitle: "Intro")
        #expect(Self.ranges(parts) == [0..<480_000, 480_000..<Self.end])
        #expect(parts.parts.map(\.start) == [.rangeStart, .point(session.markers[MarkerID("b")]!, number: 1)])
        #expect(parts.dropped.map(\.id) == [MarkerID("c")])
        // 480000 and 480023 round to 10000 ms.
        let near = try Self.chapters([("b", 480_000), ("c", 480_023)])
        let nearParts = near.exportParts(in: 0..<Self.end, by: .chapters, introTitle: "Intro")
        #expect(Self.ranges(nearParts) == [0..<480_000, 480_000..<Self.end])
        #expect(nearParts.dropped.map(\.id) == [MarkerID("c")])
    }

    /// C1 case 4: the rule compares rounded milliseconds, not a distance.
    @Test(arguments: [(480_000, 480_024, 24), (480_023, 480_024, 1)])
    func pointsOneFrameApartAcrossAMillisecondGiveAOneFramePart(first: Int, second: Int, length: Int) throws {
        let session = try Self.chapters([("b", Frames(first)), ("c", Frames(second))])
        let parts = session.exportParts(in: 0..<Self.end, by: .chapters, introTitle: "Intro")
        #expect(parts.parts.count == 3)
        #expect(parts.parts[1].range == Frames(first)..<Frames(second))
        #expect(Self.length(parts.parts[1].range) == length)
        #expect(parts.dropped.isEmpty)
    }

    /// C1 case 2. Control: no part before the first point loses 5 s.
    @Test func audioBeforeTheFirstChapterIsPartZero() throws {
        let session = try Self.chapters([("a", 240_000), ("b", 720_000)])
        let parts = session.exportParts(in: 0..<Self.end, by: .chapters, introTitle: "Intro")
        #expect(Self.ranges(parts) == [0..<240_000, 240_000..<720_000, 720_000..<Self.end])
        #expect(parts.parts.first?.start == .rangeStart)
    }

    /// C1 case 5: a point at the rounded millisecond of the end has no length and is dropped.
    @Test(
        arguments: [
            (1_440_000, 10, nil), (1_440_000, 24, nil), (1_440_000, 25, 25), (1_440_024, 1, 1),
        ] as [(Int, Int, Int?)])
    func aChapterAtTheMillisecondOfTheEndIsDropped(end: Int, before: Int, length: Int?) throws {
        let session = try Self.chapters([("a", 0), ("late", Frames(end - before))])
        let parts = session.exportParts(in: 0..<Frames(end), by: .chapters, introTitle: "Intro")
        if let length {
            #expect(parts.parts.count == 2)
            #expect(parts.parts.last.map { Self.length($0.range) } == length)
            #expect(parts.dropped.isEmpty)
        } else {
            #expect(Self.ranges(parts) == [0..<Frames(end)])
            #expect(parts.dropped.map(\.id) == [MarkerID("late")])
        }
    }

    /// C1 case 6 (code gate 1 item 3): a point at the rounded millisecond of the range start takes the
    /// range start, as a point at the start frame does. Control: 24 frames (1 ms) give a part 00.
    @Test(
        arguments: [(0, 10, nil), (0, 23, nil), (0, 24, 24), (384_000, 10, nil), (384_000, 24, 24)]
            as [(Int, Int, Int?)])
    func aPointAtTheMillisecondOfTheStartTakesTheStart(start: Int, after: Int, partZero: Int?) throws {
        let session = try Self.chapters([("First", Frames(start + after))])
        let parts = session.exportParts(in: Frames(start)..<Self.end, by: .chapters, introTitle: "Intro")
        let first = try #require(session.markers[MarkerID("First")])
        if let partZero {
            #expect(parts.parts.map(\.start) == [.rangeStart, .point(first, number: 1)])
            #expect(parts.parts.first.map { Self.length($0.range) } == partZero)
        } else {
            #expect(Self.ranges(parts) == [Frames(start)..<Self.end])
            #expect(parts.parts.map(\.start) == [.point(first, number: 1)])
            #expect(parts.parts.first?.title?.text == "First")
        }
        #expect(parts.dropped.isEmpty)
    }

    /// Right-edits C10: at one millisecond, the chapter names the part, also when the marker is first by
    /// ID or by one frame. 335 999 and 336 000 round to 7000 ms.
    @Test(arguments: [336_000, 335_999] as [Frames])
    func aChapterNamesThePartAtTheMillisecondOfAMarker(marker: Frames) throws {
        let session = try Self.session([("a old", marker, .marker), ("b new", 336_000, .chapter)])
        let parts = session.exportParts(in: 0..<Self.end, by: .markers, introTitle: "Intro")
        #expect(Self.ranges(parts) == [0..<336_000, 336_000..<Self.end])
        #expect(parts.parts.map(\.title?.text) == ["Intro", "b new"])
        #expect(parts.dropped.map(\.id) == ["a old"])
    }

    /// Control: with no chapter at its millisecond, a marker keeps its part, and the first by ID stays.
    @Test func aMarkerWithNoChapterAtItsMillisecondKeepsItsPart() throws {
        let points: [(String, Frames, Marker.Kind)] = [
            ("near", 335_952, .marker), ("chapter", 336_000, .chapter), ("x", 720_000, .marker),
            ("y", 720_000, .marker),
        ]
        let parts = try Self.session(points).exportParts(in: 0..<Self.end, by: .markers, introTitle: "Intro")
        #expect(Self.ranges(parts) == [0..<335_952, 335_952..<336_000, 336_000..<720_000, 720_000..<Self.end])
        #expect(parts.parts.map(\.title?.text) == ["Intro", "near", "chapter", "x"])
        #expect(parts.dropped.map(\.id) == ["y"])
    }

    /// Right-edits C10: part 00 takes the chapter of the last frame before the range that has a point.
    /// Control: a marker after that chapter names the part.
    @Test func partZeroTakesTheChapterAtTheFrameOfAMarker() throws {
        let joined: [(String, Frames, Marker.Kind)] = [
            ("a new", 240_000, .chapter), ("b old", 240_000, .marker), ("next", 720_000, .chapter),
        ]
        func title(_ points: [(String, Frames, Marker.Kind)]) throws -> String? {
            try Self.session(points).exportParts(in: 384_000..<Self.end, by: .markers, introTitle: "Intro")
                .parts.first?.title?.text
        }
        #expect(try title(joined) == "a new")
        #expect(try title(joined + [("later", 240_001, .marker)]) == "later")
    }

    /// C3: the part before the first split point of a selection.
    @Test func theFirstPartOfASelectionTakesTheChapterBeforeIt() throws {
        let session = try Self.chapters([("Five", 240_000), ("Fifteen", 720_000)], title: "Episode 12")
        let parts = session.exportParts(in: 384_000..<Self.end, by: .chapters, introTitle: "Intro")
        #expect(Self.ranges(parts) == [384_000..<720_000, 720_000..<Self.end])
        #expect(parts.parts.map(\.title?.text) == ["Five", "Fifteen"])
        #expect(parts.parts.first?.start == .rangeStart)
        // No point before the range start: the episode title, else the show, else introTitle.
        let titled = session.exportParts(in: 0..<Self.end, by: .chapters, introTitle: "Intro")
        #expect(titled.parts.first?.title?.text == "Episode 12")
        var show = try Self.chapters([("Five", 240_000)])
        var episode = Episode()
        episode.show = try EpisodeLine("The Show")
        show.setEpisode(episode)
        #expect(
            show.exportParts(in: 0..<Self.end, by: .chapters, introTitle: "Intro").parts.first?.title?.text
                == "The Show")
        let bare = try Self.chapters([("Five", 240_000)])
        #expect(
            bare.exportParts(in: 0..<Self.end, by: .chapters, introTitle: "Intro").parts.first?.title?.text == "Intro")
    }
    /// C10. A split at the frame of two chapters names their part after the first ID, so the part before a
    /// later range has the same name.
    @Test func theFirstPartTakesTheChapterThatNamesThePartOfItsFrame() throws {
        let session = try Self.chapters([("a", 240_000), ("b", 240_000), ("Next", 720_000)])
        let whole = session.exportParts(in: 0..<Self.end, by: .chapters, introTitle: "Intro")
        let later = session.exportParts(in: 384_000..<Self.end, by: .chapters, introTitle: "Intro")
        #expect(whole.parts.map(\.title?.text) == ["Intro", "a", "Next"])
        #expect(later.parts.map(\.title?.text) == ["a", "Next"])
    }

}
