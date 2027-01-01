import DirigibleCore
import Foundation
import Testing

@testable import DirigibleTimeline

/// The text of the transcript pane (run transcript-1, landing 2, criteria P3 and P4). Each test
/// builds a session through the public import, so the words have the clips and frames of a real
/// session.
struct TranscriptTextTests {
    /// A unit as (start frame, end frame, text).
    typealias Spoken = (Int, Int, String)

    struct Voice {
        let id: String
        let name: String
        let file: TranscriptFile

        init(_ id: String, _ name: String, _ units: [Spoken], rate: Int = 48_000) throws {
            struct Word: Encodable { let word: String, start: Double, end: Double }
            struct Words: Encodable { let words: [Word] }
            let words = units.map {
                Word(word: " " + $0.2, start: Double($0.0) / Double(rate), end: Double($0.1) / Double(rate))
            }
            self.id = id
            self.name = name
            file = try TranscriptFile(data: JSONEncoder().encode(Words(words: words)))
        }

        init(_ id: String, _ name: String, vtt: String) throws {
            self.id = id
            self.name = name
            file = try TranscriptFile(data: Data(vtt.utf8))
        }
    }

    /// One mono track for each voice, with one clip over the whole file, and one transcript for
    /// each track.
    static func session(rate: Int = 48_000, _ voices: [Voice]) throws -> Session {
        var session = Session(sampleRate: rate)
        for voice in voices {
            let file = FileID(voice.id + "-file")
            try session.addTrack(TrackID(voice.id), name: voice.name, layout: .mono)
            try session.addFile(AudioFile(id: file, path: voice.id + ".wav", layout: .mono, length: 1_000_000_000))
            try session.place(
                Clip(id: ClipID(voice.id + "-clip"), file: file, start: 0, offset: 0, length: 1_000_000_000),
                on: TrackID(voice.id))
            try session.importTranscript(voice.file, name: voice.name, track: TrackID(voice.id), at: 0)
        }
        return session
    }

    static func slice(_ text: TranscriptText, _ range: Range<Int>) -> String {
        (text.string as NSString).substring(with: NSRange(location: range.lowerBound, length: range.count))
    }

    static func spoken(_ text: TranscriptText, at frame: Frames) -> [String] {
        text.units(at: frame).map { slice(text, $0.text) }
    }

    /// `count` words of 9 characters, one each 0.5 s, with a period after each `sentence` words.
    static func speech(_ count: Int, sentence: Int? = nil) -> [Spoken] {
        (0..<count).map { index in
            let ends = sentence.map { index % $0 == $0 - 1 } ?? false
            return (index * 24_000, (index + 1) * 24_000, ends ? "abcdefgh." : "abcdefghi")
        }
    }

    /// The count of the units of each line.
    static func lineSizes(_ text: TranscriptText) -> [Int] {
        Dictionary(grouping: text.lines) { $0 }.sorted { $0.key < $1.key }.map(\.value.count)
    }

    /// One speech with no pause shows in paragraphs: each one ends after a sentence at 600 characters or more, and at
    /// 1,200 with no sentence end. A short reply of another track comes after the sentence in which it starts, and the
    /// paragraph goes on after it.
    @Test func aLongSpeechHasPieces() throws {
        let sentences = Self.speech(200, sentence: 10)
        let text = TranscriptText(session: try Self.session([Voice("host", "Host", sentences)]))
        #expect(Self.lineSizes(text) == [70, 70, 60])
        let headers = ["Host · 0:00:00", "Host · 0:00:35", "Host · 0:01:10"]
        #expect(text.headers.map { Self.slice(text, $0.range) } == headers)

        let endless = TranscriptText(session: try Self.session([Voice("host", "Host", Self.speech(300))]))
        #expect(Self.lineSizes(endless) == [124, 124, 52])

        let replied = TranscriptText(
            session: try Self.session([
                Voice("host", "Host", sentences), Voice("guest", "Guest", [(724_800, 739_200, "yes")]),
            ]))
        #expect(Self.lineSizes(replied) == [40, 1, 30, 70, 60])
        #expect(replied.headers.map { Self.slice(replied, $0.range) } == headers)
        #expect(replied.string.contains("abcdefgh.\nGuest · 0:00:15: yes\nabcdefghi"))
    }

    /// P3. After a ripple delete the cut units go and the later headers move.
    @Test func textFollowsAnEdit() throws {
        var session = try Self.session([
            Voice("host", "Host", [(0, 24_000, "one"), (24_000, 48_000, "two"), (480_000, 504_000, "three")])
        ])
        #expect(TranscriptText(session: session).string == "Host · 0:00:00\none two\nHost · 0:00:10\nthree\n")

        try session.rippleDelete(0..<48_000, on: ["host"], naming: [])

        let text = TranscriptText(session: session)
        #expect(text.string == "Host · 0:00:09\nthree\n")
        #expect(text.units.map(\.frames) == [432_000..<456_000])
    }
}
