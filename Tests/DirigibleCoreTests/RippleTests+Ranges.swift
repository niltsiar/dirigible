import Foundation
import Testing

@testable import DirigibleCore

/// Ripple delete of several ranges in one edit (run ripple-ranges, criteria RR1 to RR4 and RR13).
extension RippleTests {
    /// The session after one ripple delete of each range on track "a", in the given order.
    func cuts(_ ranges: [Range<Frames>]) throws -> Session {
        var copy = session
        for range in ranges { try copy.rippleDelete(range, on: ["a"], naming: []) }
        return copy
    }

    /// RR3. Touching ranges cut as one range, so the part after the cut keeps the clip ID (two
    /// cuts name it "A@20000"). Threshold: a gap of 1 frame keeps frame 10 000.
    @Test mutating func touchingRangesCutAsOne() throws {
        try session.place(Clip(id: "A", file: "f", start: 5_000, offset: 5_000, length: 25_000), on: "a")
        var touching = session
        try touching.rippleDelete([5_000..<10_000, 10_000..<20_000], on: ["a"], naming: [])
        let merged = touching == (try cuts([5_000..<20_000]))
        #expect(merged, "touching ranges equal their union")
        #expect(
            touching.track("a")?.clips.map(\.id) == ["A"], "the part after one cut keeps the clip ID")
        let gap: [Range<Frames>] = [5_000..<10_000, 10_001..<20_000]
        let expected = try cuts(gap.reversed())
        try session.rippleDelete(gap, on: ["a"], naming: [])
        let apart = session == expected
        #expect(apart, "a gap of 1 frame cuts two ranges")
        #expect(
            lane("a").map { [$0.start, $0.offset, $0.length] } == [[5_000, 10_000, 1], [5_001, 20_000, 10_000]],
            "frame 10 000 stays")
    }

    /// RR4. A range past the limit, last in the input and after the sort, throws and changes
    /// nothing. Control: the first range alone changes the session. An empty range is skipped.
    @Test mutating func aBadRangeInTheListChangesNothing() throws {
        try session.place(Clip(id: "A", file: "f", start: 0, offset: 0, length: 60_000), on: "a")
        try marker("m", at: 30_000)
        let before = session
        let reached = try cuts([10_000..<20_000]) != before
        #expect(reached, "the first range alone changes the session")
        #expect(throws: SessionError.frameOutOfRange) {
            try session.rippleDelete(
                [10_000..<20_000, (Frames.limit - 10)..<(Frames.limit + 1)], on: ["a"], naming: [])
        }
        let unchanged = session == before
        #expect(unchanged, "a refused list changes nothing")
        let expected = try cuts([10_000..<20_000])
        try session.rippleDelete([10_000..<20_000, 30_000..<30_000], on: ["a"], naming: [])
        let skipped = session == expected
        #expect(skipped, "an empty range in the list is skipped")
    }
}

/// A run of continuous media: frames of one file at continuous timeline and file positions.
struct MediaSpan: Equatable {
    var file: FileID
    var start: Int
    var offset: Int
    var length: Int
}

extension [MediaSpan] {
    /// Appends `span`, or joins it to the last span when the timeline and the file run on.
    mutating func join(_ span: MediaSpan) {
        if let last, last.file == span.file, last.start + last.length == span.start,
            last.offset + last.length == span.offset
        {
            self[count - 1].length += span.length
        } else {
            append(span)
        }
    }
}

extension RippleTests {
    /// RR13. 100 random ranges of 1 to 800 frames, 10 touching pairs, and 10 empty ranges, in a
    /// random order, against a frame oracle that does not call `rippleDelete`. Each clip has its
    /// own file, so no crossfade forms. 40 % or more of the frames stay, so the oracle checks most
    /// frames.
    @Test mutating func manyRandomRangesMatchAFrameOracle() throws {
        var random = SplitMix(seed: 13)
        for file in ["p", "q", "r"] {
            try session.addFile(AudioFile(id: FileID(file), path: "\(file).wav", layout: .mono, length: 480_000))
        }
        try session.place(Clip(id: "P", file: "p", start: 0, offset: 1_000, length: 45_000), on: "a")
        try session.place(Clip(id: "Q", file: "q", start: 50_000, offset: 0, length: 50_000), on: "a")
        try session.place(Clip(id: "R", file: "r", start: 10_000, offset: 5_000, length: 85_000), on: "b")
        let markers = (0..<5).map { _ in Int.random(in: 0..<100_000, using: &random) }
        for (index, at) in markers.enumerated() { try marker(MarkerID("m\(index)"), at: Frames(at)) }
        func draw(from start: Int) -> Range<Frames> {
            Frames(start)..<Frames(start + Int.random(in: 1...800, using: &random))
        }
        var ranges = (0..<100).map { _ in draw(from: Int.random(in: 0..<100_000, using: &random)) }
        for _ in 0..<10 {
            let first = draw(from: Int.random(in: 0..<100_000, using: &random))
            ranges += [first, draw(from: first.upperBound.count)]
        }
        ranges += (0..<10).map { _ in
            let at = Frames(Int.random(in: 0..<100_000, using: &random))
            return at..<at
        }
        ranges.shuffle(using: &random)

        // The oracle: `before[t]` is the count of removed frames under t.
        // The clips and the markers end at or before 100 000; a range can end after it.
        let extent = max(100_000, ranges.map(\.upperBound.count).max() ?? 0)
        var removed = [Bool](repeating: false, count: extent)
        for range in ranges { for frame in range.lowerBound.count..<range.upperBound.count { removed[frame] = true } }
        var before = [0]
        for frame in 0..<extent { before.append(before[frame] + (removed[frame] ? 1 : 0)) }
        #expect(100_000 - before[100_000] >= 40_000, "40 % or more of the frames stay")
        func expected(_ track: TrackID) -> [MediaSpan] {
            var spans: [MediaSpan] = []
            for clip in lane(track) {
                for frame in clip.start.count..<clip.end.count where !removed[frame] {
                    spans.join(
                        MediaSpan(
                            file: clip.file, start: frame - before[frame],
                            offset: clip.offset.count + frame - clip.start.count, length: 1))
                }
            }
            return spans
        }
        let oracle = (a: expected("a"), b: expected("b"))

        try session.rippleDelete(ranges, on: ["a", "b"], naming: [])
        func spans(_ track: TrackID) -> [MediaSpan] {
            var spans: [MediaSpan] = []
            for clip in lane(track) {
                spans.join(
                    MediaSpan(
                        file: clip.file, start: clip.start.count, offset: clip.offset.count, length: clip.length.count))
            }
            return spans
        }
        let same = spans("a") == oracle.a && spans("b") == oracle.b
        #expect(same, "the clips equal the oracle spans: a \(oracle.a.count), b \(oracle.b.count)")
        #expect(
            markers.indices.map { position(MarkerID("m\($0)")) } == markers.map { Frames($0 - before[$0]) },
            "each marker moves left by the removed frames before it")
    }

    /// Decision 0090: only the end of the range moves, so a marker inside it stays, and each later clip of each
    /// track moves by the change.
    @Test(arguments: [7_000, -7_000, 0] as [Frames])
    mutating func aRangeGetsAnotherLengthAtItsEnd(change: Frames) throws {
        try session.place(Clip(id: "A", file: "f", start: 10_000, offset: 0, length: 20_000), on: "a")
        try session.place(Clip(id: "B", file: "f", start: 30_000, offset: 50_000, length: 5_000), on: "a")
        try session.place(Clip(id: "C", file: "f", start: 40_000, offset: 0, length: 5_000), on: "b")
        try marker("inside", at: 20_000)
        try marker("end", at: 30_000)
        try session.changeLength(of: 10_000..<30_000, by: change, on: ["a", "b"], naming: [])
        let end = 30_000 + change
        #expect(lane("a").map(\.range) == [10_000..<min(30_000, end), end..<(end + 5_000)])
        #expect(lane("a").map(\.offset) == [0, 50_000])
        #expect(lane("b").map(\.start) == [40_000 + change])
        #expect([position("inside"), position("end")] == [20_000, end])
    }
}
