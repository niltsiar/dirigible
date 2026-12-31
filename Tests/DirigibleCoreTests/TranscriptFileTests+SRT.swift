import Foundation
import Testing

@testable import DirigibleCore

/// The SRT reader (decision 0061, criterion C9 of run 2026-10-22-take-sync). The fixtures are made
/// by hand in the shape that Whisper writes.
extension TranscriptParseTests {
    static let whisperSRT =
        "1\n00:00:01,000 --> 00:00:03,500\n Hello there.\n\n2\n00:00:03,500 --> 00:00:05,120\n How are you?\n\n"
        + "3\n01:02:03,004 --> 01:02:04,000\n Fine, thanks.\n\n"

    /// C9. A Whisper SRT of 3 cues gives one cue unit each, with the times exact to the millisecond.
    @Test func aWhisperSRTReadsEachCue() throws {
        let file = try parse(Self.whisperSRT)
        #expect(
            file.units == [
                .init(start: 1, end: 3.5, text: "Hello there."), .init(start: 3.5, end: 5.12, text: "How are you?"),
                .init(start: 3723.004, end: 3724, text: "Fine, thanks."),
            ])
        #expect(file.kind == .cues && file.untimed == 0)
    }

    /// C9. CRLF, CR, and a byte order mark read as LF; the index line is optional; a dot before the
    /// fraction, a short fraction, and a time of one hour digit or of three read.
    @Test func theTolerantVariantsRead() throws {
        let crlf = Self.whisperSRT.replacing("\n", with: "\r\n")
        #expect(try parse(crlf) == parse(Self.whisperSRT), "CRLF")
        #expect(try parse(Self.whisperSRT.replacing("\n", with: "\r")) == parse(Self.whisperSRT), "CR")
        #expect(try parse("\u{FEFF}" + Self.whisperSRT) == parse(Self.whisperSRT), "BOM")
        let loose = try parse(
            "0:00:01.5 --> 0:00:02,25\nNo index.\n\n100:00:00,000 --> 100:00:01,000\nThree hour digits.\n\n"
                + "00:00:04,5 --> 00:00:05,0\nShort fraction.\n")
        #expect(loose.units.map(\.start) == [1.5, 360_000, 4.5])
        #expect(loose.units.map(\.end) == [2.25, 360_001, 5])
        #expect(loose.untimed == 0)
    }

    /// C9. The format comes from the content: JSON starts with `{` or `[` after white space and a
    /// byte order mark, WebVTT with `WEBVTT`, and other text is SRT. A JSON file and a WebVTT file
    /// keep their parse.
    @Test func formatComesFromTheFirstCharacter() throws {
        let word = #"{"words":[{"word":"Hi","start":0,"end":1}]}"#
        #expect(try parse("\n  " + word).units.map(\.text) == ["Hi"], "JSON after white space")
        #expect(try parse("\u{FEFF}\n  " + word).units.map(\.text) == ["Hi"], "JSON after a BOM and white space")
        #expect(try parse("WEBVTT\n\n00:01.000 --> 00:02.000\nHi\n").units.map(\.text) == ["Hi"])
        let marked = "\u{FEFF}WEBVTT\n\n00:00.000 --> 00:01.000\nHi\n"
        #expect(try parse(marked).units.map(\.text) == ["Hi"], "WebVTT after a BOM")
        #expect(try parse(word).kind == .words && parse(Self.whisperSRT).kind == .cues)
    }
}
