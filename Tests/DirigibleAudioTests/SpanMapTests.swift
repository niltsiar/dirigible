import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The file spans of a transcription job and the map of its words to file frames (decision 0065
/// D3, D4; run whisper-in-app, criteria C6, C7, and C25). Word times are in ticks of 10 ms; one
/// tick is 480 frames at 48 kHz.
struct SpanMapTests {
    static let rate = 48_000

    func clip(_ id: String, _ file: FileID, start: Int, offset: Int, length: Int) -> Clip {
        Clip(id: ClipID(id), file: file, start: Frames(start), offset: Frames(offset), length: Frames(length))
    }

    func span(_ file: FileID, _ frames: Range<Frames>, time: Frames) -> SpanMap.Span {
        SpanMap.Span(file: file, frames: frames, time: time)
    }

    /// C6. A duplicated region gives one span, a touching clip joins it, and a gap gives nothing:
    /// the length is the sum of the merged spans, not the timeline length.
    @Test func aDuplicatedRegionAndAGapGiveTheMergedSpans() {
        let map = SpanMap(
            clips: [
                clip("A", "h", start: 0, offset: 0, length: 1_000),
                clip("B", "h", start: 5_000, offset: 0, length: 1_000),
                clip("C", "h", start: 7_000, offset: 1_000, length: 500),
            ], session: Session(sampleRate: Self.rate))

        #expect(map.spans == [span("h", 0..<1_500, time: 0)])
        #expect(map.length == 1_500)
    }

    /// C7, seeded property. Random spans, pieces, and words: each word whose midpoint is more than
    /// 1 frame from a span edge lands in the span of its midpoint, and its start and end are within
    /// 1 frame of `span start + round((t - span time) x rate)` with t in seconds, clamped to the span.
    @Test func everyWordLandsInTheSpanOfItsMidpoint() throws {
        var generator = SeededGenerator(seed: 41)
        for _ in 0..<50 {
            var clips: [Clip] = []
            var start = 0
            for index in 0..<Int.random(in: 1...6, using: &generator) {
                let length = Int.random(in: 10_000...500_000, using: &generator)
                let file = FileID(["a", "b", "c"][Int.random(in: 0...2, using: &generator)])
                clips.append(clip("C\(index)", file, start: start, offset: index * 600_000, length: length))
                start += length + Int.random(in: 0...50_000, using: &generator)
            }
            let map = SpanMap(clips: clips, session: Session(sampleRate: Self.rate))
            let total = map.length.count
            let cut = Int.random(in: 1..<total, using: &generator)
            let ranges: [Range<Frames>] = [0..<Frames(cut), Frames(cut)..<map.length]
            var pieces: [[TimedWord]] = [[], []]
            var expected: [String: (file: FileID, start: Double, end: Double)] = [:]
            for index in 0..<40 {
                let piece = Int.random(in: 0...1, using: &generator)
                let ticks = (ranges[piece].upperBound.count - ranges[piece].lowerBound.count) / 480
                guard ticks >= 2 else { continue }
                let first = Int.random(in: 0..<(ticks - 1), using: &generator)
                let last = Int.random(in: (first + 1)...min(ticks, first + 300), using: &generator)
                let seconds = (Double(ranges[piece].lowerBound.count) / Double(Self.rate))
                let startTime = seconds + Double(first) / 100
                let endTime = seconds + Double(last) / 100
                let midpoint = (startTime + endTime) / 2 * Double(Self.rate)
                guard
                    let span = map.spans.first(where: {
                        let end = Double($0.time.count + $0.frames.upperBound.count - $0.frames.lowerBound.count)
                        return midpoint >= Double($0.time.count) + 1 && midpoint < end - 1
                    })
                else { continue }
                let time = Double(span.time.count) / Double(Self.rate)
                func frame(_ t: Double) -> Double {
                    let mapped = Double(span.frames.lowerBound.count) + ((t - time) * Double(Self.rate)).rounded()
                    return min(max(mapped, Double(span.frames.lowerBound.count)), Double(span.frames.upperBound.count))
                }
                pieces[piece].append(TimedWord(text: "w\(index)", start: first, end: last))
                expected["w\(index)"] = (span.file, frame(startTime), frame(endTime))
            }
            let result = map.fileWords(pieces, in: ranges)
            #expect(result.untimed == 0)
            #expect(Set(result.words.words.map(\.text)) == Set(expected.keys))
            for word in result.words.words {
                let want = try #require(expected[word.text])
                let close =
                    word.file == want.file && abs(Double(word.range.lowerBound.count) - want.start) <= 1
                    && abs(Double(word.range.upperBound.count) - want.end) <= 1
                #expect(close, "\(word.text): \(word.file) \(word.range) against \(want)")
            }
        }
    }

    /// U24. 25 min of audio gives pieces of at most 10 min, each cut at the pause that the search
    /// gives for a point 2 s before the limit, with a window of 2 s.
    @Test func piecesAreAtMostTenMinutesCutAtTheNearestPause() {
        let minute = 60 * Self.rate
        let map = SpanMap(
            clips: [clip("A", "h", start: 0, offset: 0, length: 25 * minute)], session: Session(sampleRate: Self.rate))
        var asked: [(at: Frames, window: Frames)] = []
        let pieces = map.pieces { at, window in
            asked.append((at, window))
            return at - 1_000
        }

        let first = Frames(10 * minute - 2 * Self.rate - 1_000)
        let second = first + Frames(10 * minute - 2 * Self.rate - 1_000)
        #expect(pieces == [0..<first, first..<second, second..<Frames(25 * minute)])
        #expect(asked.map(\.at) == [Frames(10 * minute - 2 * Self.rate), first + Frames(10 * minute - 2 * Self.rate)])
        #expect(asked.allSatisfy { $0.window == Frames(2 * Self.rate) })
        #expect(pieces.allSatisfy { $0.upperBound - $0.lowerBound <= Frames(10 * minute) })
    }

    /// Gate 1 item 7 (decision 0057 D11). Clip A plays root h at 90 000 ..< 130 000, and clip B plays
    /// the render r of h at 100 000 ..< 150 000 in root frames. The overlap reads once, from A, the
    /// first clip; the rest of B reads from r. A word in the overlap shows once under each clip.
    @Test func aRenderAndItsRootReadEachRootFrameOnce() throws {
        var session = Session(sampleRate: Self.rate)
        try session.addTrack("host", name: "host", layout: .mono)
        try session.addFile(AudioFile(id: "h", path: "h.wav", layout: .mono, length: 1_000_000))
        let origin = RenderOrigin(
            source: "h", offset: 100_000, treatment: Treatment(.noise(.standard)), addedGain: .zero)
        try session.addFile(AudioFile(id: "r", path: "r.wav", layout: .mono, length: 50_000, origin: origin))
        try session.place(clip("A", "h", start: 0, offset: 90_000, length: 40_000), on: "host")
        try session.place(clip("B", "r", start: 100_000, offset: 0, length: 50_000), on: "host")
        let map = SpanMap(clips: try #require(session.track("host")).clips, session: session)

        #expect(map.spans == [span("h", 90_000..<130_000, time: 0), span("r", 30_000..<50_000, time: 40_000)])
        #expect(map.length == 60_000)
        let words = [TimedWord(text: "both", start: 45, end: 50), TimedWord(text: "late", start: 100, end: 110)]
        let result = map.fileWords([words], in: [0..<map.length])
        #expect(result.words.read == ["h": [90_000..<130_000], "r": [30_000..<50_000]])
        try session.addTranscript(result.words, name: "t", derived: [])
        let shown = session.words().map { "\($0.text) \($0.occurrence.word.number)@\($0.occurrence.clip)" }
        #expect(Set(shown) == ["both 1@A", "both 1@B", "late 2@B"])
        #expect(shown.count == 3)
    }
}
