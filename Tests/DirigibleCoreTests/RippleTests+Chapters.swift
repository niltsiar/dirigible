import Foundation
import Testing

@testable import DirigibleCore

/// The chapters at a join (Rule M, decision 0037; run right-edits, criteria C10 to C12): an edit
/// that lists every track leaves one chapter at each frame, and each other one is a plain marker.
extension RippleTests {
    static func chapter(_ id: MarkerID, at position: Frames) -> Marker {
        Marker(id: id, name: id.rawValue, position: position, kind: .chapter)
    }

    /// The kind of each marker of `session` at `frame`.
    static func kinds(_ session: Session, at frame: Frames) -> [MarkerID: Marker.Kind] {
        session.markers.filter { $0.value.position == frame }.mapValues(\.kind)
    }

    /// C10. Control: with no join rule, both are chapters at 100 000, and the export takes the
    /// title of A.
    @Test mutating func aCutOnEveryTrackKeepsTheLastChapterOfTheJoin() throws {
        let first = Marker(
            id: "A", name: "First", position: 120_000, kind: .chapter, url: try WebURL("https://example.com/a"),
            image: try ArtworkName("0B3C5B2E-6F1A-4D2B-9E57-1C8F2A9D4E60.png"))
        try session.setMarker(first)
        try session.setMarker(Self.chapter("B", at: 250_000))

        try session.rippleDelete(100_000..<250_000, on: ["a", "b", "s"], naming: [])

        var plain = first
        plain.position = 100_000
        plain.kind = .marker
        #expect(session.markers == ["A": plain, "B": Self.chapter("B", at: 100_000)])
    }

    /// C12. Two of the three tracks, one of them given twice. Control: a join rule in the marker loop
    /// that each scope shares, or a count of the listed tracks, makes A a plain marker.
    @Test mutating func aCutOnSomeTracksKeepsEachChapter() throws {
        try session.setMarker(Self.chapter("A", at: 120_000))
        try session.setMarker(Self.chapter("B", at: 250_000))
        try session.rippleDelete(100_000..<250_000, on: ["a", "b", "a"], naming: [])
        #expect(Self.kinds(session, at: 100_000) == ["A": .chapter, "B": .chapter])
    }

    /// C10. Seeded property: 1 to 4 random ranges and 12 markers, about half of them at a range bound,
    /// against an oracle that counts the removed frames. Of the chapters at one frame, the last one
    /// before the cut stays a chapter (the first by ID at a tie). No marker goes, and no other field changes.
    @Test(arguments: [1, 2, 3] as [UInt64])
    func eachJoinOfARandomCutKeepsOneChapter(seed: UInt64) throws {
        var random = SplitMix(seed: seed)
        var joined = 0
        for step in 0..<100 {
            var ranges: [Range<Int>] = []
            for _ in 0..<Int.random(in: 1...4, using: &random) {
                let start = Int.random(in: 0..<900, using: &random)
                ranges.append(start..<(start + Int.random(in: 1...100, using: &random)))
            }
            let bounds = ranges.flatMap { [$0.lowerBound, $0.upperBound] }
            var cut = try editFixture()
            for n in 0..<12 {
                let inside = Int.random(in: 0...1_000, using: &random)
                let at = Bool.random(using: &random) ? bounds.randomElement(using: &random)! : inside
                let kind: Marker.Kind = Int.random(in: 0..<4, using: &random) == 0 ? .marker : .chapter
                try cut.setMarker(Marker(id: MarkerID("m\(n)"), name: "M\(n)", position: Frames(at), kind: kind))
            }
            let before = cut.markers

            let removed = Set(ranges.joined())
            let places = before.mapValues { marker in
                marker.position - Frames(removed.count(where: { $0 < marker.position.count }))
            }
            var expected = before
            for (id, marker) in before {
                expected[id]?.position = places[id]!
                let isBeforeAnother = before.values.contains { other in
                    other.kind == .chapter && places[other.id] == places[id]
                        && (other.position > marker.position || (other.position == marker.position && other.id < id))
                }
                if marker.kind == .chapter, isBeforeAnother {
                    expected[id]?.kind = .marker
                    joined += 1
                }
            }

            try cut.rippleDelete(
                ranges.map { Frames($0.lowerBound)..<Frames($0.upperBound) }, on: ["a", "b", "s"], naming: [])
            let same = cut.markers == expected
            #expect(same, "seed \(seed) case \(step): \(ranges)")
            if !same { break }
        }
        #expect(joined >= 100, "seed \(seed): \(joined) chapters became plain markers")
    }

    /// C11 and C12. The end of clip "K" moves from 96 000 to 91 200. The track of the clip ripples
    /// when no one lists it, so "b" and "s" are every other track. Control: with "b" alone, "s" does
    /// not ripple, and both stay chapters. The last chapter has the first ID.
    @Test mutating func aRippleTrimKeepsTheLastChapterOfTheJoin() throws {
        try session.place(Clip(id: "K", file: "f", start: 48_000, offset: 0, length: 48_000), on: "a")
        try session.setMarker(Self.chapter("B", at: 93_000))
        try session.setMarker(Self.chapter("A", at: 96_000))
        var some = session

        try session.rippleTrim("K", edge: .end, by: -4_800, on: ["b", "s"], naming: [])
        #expect(Self.kinds(session, at: 91_200) == ["A": .chapter, "B": .marker])

        try some.rippleTrim("K", edge: .end, by: -4_800, on: ["b"], naming: [])
        #expect(Self.kinds(some, at: 91_200) == ["A": .chapter, "B": .chapter])
    }

    /// C11. The cut of word 2 removes 20 000..<30 000.
    @Test func aWordCutKeepsTheLastChapterOfTheJoin() throws {
        var session = try transcriptSession()
        try session.place(Clip(id: "H", file: "h", start: 0, offset: 0, length: 100_000), on: "host")
        session.addWords([(1, 10_000..<20_000, "one"), (2, 20_000..<30_000, "two")], file: "h")
        try session.setMarker(Self.chapter("A", at: 25_000))
        try session.setMarker(Self.chapter("B", at: 30_000))
        try session.cutWords(session.occurrences([2]))
        #expect(Self.kinds(session, at: 20_000) == ["A": .marker, "B": .chapter])
    }

    /// C11. A shorten with a keep of 24 000 frames removes 112 000..<188 000.
    @Test mutating func aShortenKeepsTheLastChapterOfTheJoin() throws {
        try session.setMarker(Self.chapter("A", at: 150_000))
        try session.setMarker(Self.chapter("B", at: 188_000))
        try session.editSilences(try SilenceEditTests.plan([(100_000..<200_000, .shorten)]), muting: [])
        #expect(Self.kinds(session, at: 112_000) == ["A": .marker, "B": .chapter])
    }

    /// C11. The two chapters in the range go to its start. The one at its end moves with its audio.
    @Test mutating func aReplaceKeepsTheLastChapterOfTheRange() throws {
        try session.setMarker(Self.chapter("A", at: 100_000))
        try session.setMarker(Self.chapter("B", at: 150_000))
        try session.setMarker(Self.chapter("C", at: 192_000))
        try session.replace(96_000..<192_000, with: try ReplaceTests.clipboard(144_000), on: ["a"])
        #expect(Self.kinds(session, at: 96_000) == ["A": .marker, "B": .chapter])
        #expect(Self.kinds(session, at: 240_000) == ["C": .chapter])
    }

    /// C12. In a session of one track, the track of the clip is every track. Control: a close through
    /// the public ripple delete makes A a plain marker.
    @Test func aShuffleInASessionOfOneTrackKeepsEachChapter() throws {
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "f", path: "f.wav", layout: .mono, length: 480_000))
        try session.addTrack("a", name: "A", layout: .mono)
        try session.place(Clip(id: "K", file: "f", start: 0, offset: 0, length: 48_000), on: "a")
        try session.place(Clip(id: "L", file: "f", start: 48_000, offset: 48_000, length: 48_000), on: "a")
        try session.setMarker(Self.chapter("A", at: 10_000))
        try session.setMarker(Self.chapter("B", at: 48_000))
        try session.shuffle("K", to: "a", start: 48_000)
        #expect(session.track("a")?.clips.map(\.id) == ["L", "K"], "the clip moved")
        #expect(Self.kinds(session, at: 0) == ["A": .chapter, "B": .chapter])
    }
}
