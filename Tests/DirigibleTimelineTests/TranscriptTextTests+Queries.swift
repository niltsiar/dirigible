import DirigibleCore
import Foundation
import Testing

@testable import DirigibleTimeline

extension TranscriptTextTests {
    // MARK: Slice 13 (P8, P9, P16)

    /// Host "so right" and "again." in two paragraphs, a guest backchannel "Mm-hm." in the first.
    static func selectionText() throws -> TranscriptText {
        TranscriptText(
            session: try session([
                Voice("host", "Host", [(0, 24_000, "so"), (48_000, 72_000, "right"), (240_000, 264_000, "again.")]),
                Voice("guest", "Guest", [(30_000, 40_000, "Mm-hm.")]),
            ]))
    }

    /// P9: a text range snaps to the whole units that it touches, in one range. A range inside a
    /// header, a backchannel track name, or a line break, and a collapsed range, give none.
    @Test func snapsToWholeUnits() throws {
        let text = try Self.selectionText()
        let so = try #require(text.units.first { Self.slice(text, $0.text) == "so" })
        let right = try #require(text.units.first { Self.slice(text, $0.text) == "right" })
        let again = try #require(text.units.first { Self.slice(text, $0.text) == "again." })
        let header = try #require(text.headers.last)
        let line = try #require(text.backchannels.first)

        #expect(
            text.snapped(so.text.lowerBound + 1..<right.text.lowerBound + 1) == so.text
                .lowerBound..<right.text.upperBound)
        #expect(
            text.snapped(right.text.upperBound - 1..<again.text.lowerBound + 1) == right.text
                .lowerBound..<again.text.upperBound)
        #expect(text.snapped(so.text.upperBound..<so.text.upperBound + 1) == nil, "the space between two units")
        #expect(text.snapped(header.range) == nil, "a header only")
        #expect(text.snapped(line.name) == nil, "a backchannel track name only")
        #expect(text.snapped(so.text.lowerBound + 1..<so.text.lowerBound + 1) == nil, "a collapsed range")
    }

    /// P9: the frames of a text range go from the earliest start to the latest end of its units,
    /// so a long cue in the middle that ends after the last unit sets the end.
    @Test func framesOfARangeUseTheLatestEnd() throws {
        let text = TranscriptText(
            session: try Self.session([
                Voice("host", "Host", [(0, 24_000, "one"), (48_000, 72_000, "two")]),
                Voice("guest", "Guest", [(30_000, 200_000, "long")]),
            ]))
        let all = 0..<text.string.utf16.count
        #expect(text.frames(inText: all) == 0..<200_000)
        let two = try #require(text.units.first { Self.slice(text, $0.text) == "two" })
        #expect(text.frames(inText: two.text) == 48_000..<72_000)
        #expect(text.frames(inText: try #require(text.headers.first).range) == nil)
    }

    /// P16: the text of a range: the tinted units in text order, one space apart, a line break
    /// between paragraphs and before a backchannel line, with no header and no track name.
    @Test func copyTextOfARange() throws {
        let text = try Self.selectionText()
        #expect(text.copyText(0..<300_000, tracks: ["host", "guest"]) == "so right\nMm-hm.\nagain.")
        #expect(text.copyText(40_000..<300_000, tracks: ["host"]) == "right\nagain.")
        #expect(text.copyText(100_000..<200_000, tracks: ["host", "guest"]) == nil, "a range with no unit")

        let long = TranscriptText(session: try Self.session([Voice("host", "Host", Self.speech(100, sentence: 10))]))
        try #require(Self.lineSizes(long) == [70, 30] && Set(long.speeches).count == 1, "one speech, two paragraphs")
        #expect(
            long.copyText(1_632_000..<1_704_000, tracks: ["host"]) == "abcdefghi abcdefgh.\nabcdefghi",
            "the paragraphs of the pane")
    }
}
