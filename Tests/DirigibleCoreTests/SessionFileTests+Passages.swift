import Foundation
import Testing

@testable import DirigibleCore

/// The passages of a session in `session.xml` (decision 0090), at `passageSessionVersion`.
extension SessionFileTests {
    /// Track "t" (mono) with the clip "c1" of "f1", then the clips "n1" and "n2" of "f4": the two parts of
    /// reading 2 of the passage "take-4-1". The passage starts at frame 96 000. A trim to the outside put
    /// the start of "n1" 500 frames before it. "c1" and reading 1 have one ride, and "n1" has another ride
    /// than the clip of reading 2 with its ID.
    static func passageSession() throws -> Session {
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "f1", path: "take1-1-1.wav", layout: .mono, length: 480_000))
        try session.addFile(AudioFile(id: "f4", path: "take4-1-1.wav", layout: .mono, length: 480_000))
        try session.addTrack("t", name: "Host", layout: .mono)
        let shared = envelope([(2_000, -3), (98_000, 2.5)])
        for clip in [
            Clip(id: "c1", file: "f1", start: 0, offset: 0, length: 95_500, ride: shared),
            Clip(
                id: "n1", file: "f4", start: 95_500, offset: 1_500, length: 5_500, ride: envelope([(3_000, 1.25)]),
                link: PassageLink(passage: "take-4-1", position: -500)),
            Clip(
                id: "n2", file: "f4", start: 101_000, offset: 7_000, length: 5_000,
                link: PassageLink(passage: "take-4-1", position: 5_000)),
        ] { try session.place(clip, on: "t") }
        let old = Clip(id: "c1@96000", file: "f1", start: 0, offset: 96_000, length: 9_000, ride: shared)
        let new = Clip(id: "n1", file: "f4", start: 0, offset: 2_000, length: 10_000, ride: envelope([(3_000, -6)]))
        session.passages = [
            try Passage(
                id: "take-4-1", layout: .mono, playing: 2,
                readings: [
                    Reading(number: 1, length: 12_000, clips: [old]), Reading(number: 2, length: 10_000, clips: [new]),
                ], files: session.files)
        ]
        return session
    }

    /// C5. Control: the rides of the readings are not in the ride lists.
    @Test func passagesReadBackEqual() throws {
        let session = try Self.passageSession()

        try session.write(to: package)
        let text = try String(contentsOf: sessionXML, encoding: .utf8)
        let isEqual = try Session(contentsOf: package) == session

        #expect(isEqual, "the session reads back equal")
        for line in [
            #"<passage id="take-4-1" layout="mono" playing="2">"#,
            #"<reading number="1" length="12000">"#,
            #"<clip id="c1@96000" file="f1" start="0" offset="96000" length="9000" gain="0" ride="r1">"#,
            #"<reading number="2" length="10000">"#,
            #"<clip id="n1" file="f4" start="0" offset="2000" length="10000" gain="0" ride="r3">"#,
            #"length="5500" gain="0" ride="r2" passage="take-4-1" at="-500">"#,
            #"length="5000" gain="0" passage="take-4-1" at="5000">"#,
        ] { #expect(text.contains(line), "no \(line) in \(text)") }
        #expect(text.components(separatedBy: "<ride id=").count == 4, "one list for the shared ride")
    }

    /// A count of 0 has no attribute, and the reader takes an absent one as 0.
    @Test(arguments: [
        ([0, 0], ""), ([5, 0], #" unplacedStart="5""#), ([0, 4], #" unplacedEnd="4""#),
        ([5, 4], #" unplacedStart="5" unplacedEnd="4""#),
    ]) func theUnplacedFramesReadBackEqual(counts: [Int], attributes: String) throws {
        var session = try Self.passageSession()
        let passage = session.passages[0]
        session.passages = [
            try Passage(
                id: passage.id, layout: passage.layout, playing: passage.playing, readings: passage.readings,
                unplacedAtStart: Frames(counts[0]), unplacedAtEnd: Frames(counts[1]), files: session.files)
        ]
        let data = try session.checkedData()
        let line = #"<passage id="take-4-1" layout="mono" playing="2"\#(attributes)>"#
        #expect(String(decoding: data, as: UTF8.self).contains(line))
        let isEqual = try Session(xml: data) == session
        #expect(isEqual, "the session reads back equal")
    }

    @Test func theBuildBeforeRefusesAPassage() throws {
        let data = try Self.passageSession().checkedData()
        #expect(throws: SessionFileError.unsupportedVersion(passageSessionVersion)) {
            try Session(xml: data, newest: passageSessionVersion - 1)
        }
    }

    /// The version of the file is the one before `passageSessionVersion`: a link is refused, and `<passages>`
    /// alone too.
    @Test func aPassageInALowerVersionIsRefused() throws {
        let text = try Self.passageSession().xmlText()
        let lower = text.replacing(
            #"version="\#(passageSessionVersion)""#, with: #"version="\#(passageSessionVersion - 1)""#)
        #expect(throws: SessionFileError.invalidValue(element: "clip", attribute: "passage")) {
            try Session(xml: Data(lower.utf8))
        }
        let unlinked = lower.replacing(#/ passage="[^"]*" at="[^"]*"/#, with: "")
        #expect(throws: SessionFileError.invalidValue(element: "passages", attribute: "version")) {
            try Session(xml: Data(unlinked.utf8))
        }
    }

    /// One damage of the file of `passageSession`: `edits` gives it, and `valid` gives the nearest file that
    /// reads. A key is a text that the file has one time, and the value replaces it.
    struct Damage: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let edits: [String: String]
        let valid: [String: String]
        let error: SessionFileError

        init(
            _ testDescription: String, _ edits: [String: String], valid: [String: String] = [:],
            _ error: SessionFileError
        ) {
            (self.testDescription, self.edits, self.valid, self.error) = (testDescription, edits, valid, error)
        }

        static func file(with edits: [String: String]) throws -> Data {
            var text = try SessionFileTests.passageSession().xmlText()
            for (old, new) in edits {
                try #require(text.components(separatedBy: old).count == 2, "one \(old) in \(text)")
                text = text.replacing(old, with: new)
            }
            return Data(text.utf8)
        }

        static func clip(
            _ id: String, file: String = "f1", start: Int, offset: Int = 0, _ more: String = ""
        ) -> String {
            #"<clip id="\#(id)" file="\#(file)" start="\#(start)" offset="\#(offset)" length="10" gain="0" \#(more)/>"#
        }

        /// The start tag of the passage with these counts. Reading 2 plays, and it has 10 000 frames.
        static func unplaced(_ start: Int, _ end: Int) -> [String: String] {
            [#"playing="2""#: #"playing="2" unplacedStart="\#(start)" unplacedEnd="\#(end)""#]
        }

        /// Reading 3 with these clips, and the end of the passage.
        static func added(_ first: String, _ second: String) -> String {
            #"<reading number="3" length="20">\#(first)\#(second)</reading></passage>"#
        }

        static func passage(_ id: String, file: String = "f1", layout: String = "mono") -> String {
            let reading = #"<reading number="1" length="10">\#(clip("p", file: file, start: 0))</reading>"#
            return #"<passage id="\#(id)" layout="\#(layout)" playing="1">\#(reading)</passage>"#
        }

        static func bins(_ link: String) -> String {
            let lane = #"<lane source="t" name="Host" layout="mono">\#(clip("b", start: 0, link))</lane>"#
            let item = #"<item id="i1" name="I" kind="clips" length="10">\#(lane)</item>"#
            return #"<bins><bin id="b1" name="B">\#(item)</bin></bins>"#
        }

        static let linkedBin = bins(#"passage="take-4-1" at="0""#)
        static let link = #"passage="take-4-1" at="5000""#
        static let first = #"<reading number="1" length="12000">"#
        static let stereo = [
            "<files>": #"<files><file id="s" path="s.wav" channels="2" length="10"/>"#,
            "</passages>": "\(passage("take-5-1", file: "s", layout: "stereo"))</passages>",
        ]
        static let stereoLink = stereo.merging([link: #"passage="take-5-1" at="5000""#]) { $1 }

        static let list: [Damage] = [
            Damage(
                "a second list", ["</passages>": "</passages><passages></passages>"],
                .invalidValue(element: "passages", attribute: "count")),
            Damage(
                "a passage ID with a tab", [#"<passage id="take-4-1""#: #"<passage id="take&#x9;4""#],
                .invalidSession(.invalidText("take\t4"))),
            Damage(
                "two passages with one ID", ["</passages>": "\(passage("take-4-1"))</passages>"],
                valid: ["</passages>": "\(passage("take-5-1"))</passages>"],
                .invalidSession(.duplicateID("take-4-1"))),
            Damage(
                "no layout", [#"layout="mono" playing="2""#: #"playing="2""#],
                .missingAttribute(element: "passage", attribute: "layout")),
            Damage(
                "an unknown layout", [#"layout="mono" playing="2""#: #"layout="5.1" playing="2""#],
                .invalidValue(element: "passage", attribute: "layout")),
            Damage(
                "clips of another layout", [#"layout="mono" playing="2""#: #"layout="stereo" playing="2""#],
                .invalidSession(.invalidPassage("take-4-1", .layout("f1")))),
            Damage(
                "a clip past its file", [#"offset="96000""#: #"offset="471001""#],
                valid: [#"offset="96000""#: #"offset="471000""#], .invalidSession(.clipOutsideFile("c1@96000"))),
            Damage(
                "a clip start near Int.max", [#"start="0" offset="2000""#: #"start="\#(Int.max)" offset="2000""#],
                .invalidSession(.frameOutOfRange)),
            Damage(
                "a clip ID with a tab", [#"id="c1@96000""#: #"id="c1&#x9;96000""#],
                .invalidSession(.invalidText("c1\t96000"))),
            Damage(
                "a length of 0", [first: #"<reading number="1" length="0">"#],
                .invalidSession(.invalidPassage("take-4-1", .length(reading: 1)))),
            Damage(
                "a length over the limit", [first: #"<reading number="1" length="1099511627777">"#],
                valid: [first: #"<reading number="1" length="1099511627776">"#],
                .invalidSession(.invalidPassage("take-4-1", .length(reading: 1)))),
            Damage(
                "two clips that overlap", [first: "\(first)\(clip("e", start: 0))"],
                .invalidSession(.overlap("c1@96000", "e"))),
            Damage(
                "clips out of order", [first: "\(first)\(clip("e", start: 9_000))"],
                .invalidSession(.overlap("c1@96000", "e"))),
            Damage(
                "a crossfade at an edge of a reading", [#"id="c1@96000""#: #"id="c1@96000" crossfadeOut="4""#],
                .invalidSession(.crossfadeWithoutJoin("c1@96000"))),
            Damage(
                "a crossfade with no partner in a reading",
                ["</passage>": added(clip("e", start: 0, #"crossfadeOut="4""#), clip("g", start: 10, offset: 2))],
                valid: [
                    "</passage>": added(
                        clip("e", start: 0, #"crossfadeOut="4""#),
                        clip("g", start: 10, offset: 2, #"crossfadeIn="4""#))
                ], .invalidSession(.crossfadeWithoutJoin("e"))),
            Damage(
                "a clip past its reading", [first: #"<reading number="1" length="8999">"#],
                valid: [first: #"<reading number="1" length="9000">"#],
                .invalidSession(.invalidPassage("take-4-1", .clipPastEnd("c1@96000", reading: 1)))),
            Damage(
                "two clips with one ID in a reading", ["</passage>": added(clip("e", start: 0), clip("e", start: 10))],
                valid: ["</passage>": added(clip("e", start: 0), clip("g", start: 10))],
                .invalidSession(.duplicateID("e"))),
            Damage(
                "a reading with no clip", ["</passage>": added("", "")],
                .invalidSession(.invalidPassage("take-4-1", .noClip(reading: 3)))),
            Damage(
                "a reading number of 0", [first: #"<reading number="0" length="12000">"#],
                valid: [first: #"<reading number="3" length="12000">"#],
                .invalidSession(.invalidPassage("take-4-1", .number(0)))),
            Damage(
                "a reading number over the limit", [first: #"<reading number="1000000000" length="12000">"#],
                valid: [first: #"<reading number="999999999" length="12000">"#],
                .invalidSession(.invalidPassage("take-4-1", .number(1_000_000_000)))),
            Damage(
                "two readings with one number", [first: #"<reading number="2" length="12000">"#],
                .invalidSession(.invalidPassage("take-4-1", .number(2)))),
            Damage(
                "an unknown reading that plays", [#"playing="2""#: #"playing="3""#],
                valid: [#"playing="2""#: #"playing="1""#],
                .invalidSession(.invalidPassage("take-4-1", .playing(3)))),
            Damage(
                "unplaced frames under 0", unplaced(-1, 0), valid: unplaced(0, 0),
                .invalidSession(.invalidPassage("take-4-1", .unplaced))),
            Damage(
                "unplaced frames under 0 at the end", unplaced(0, -1),
                .invalidSession(.invalidPassage("take-4-1", .unplaced))),
            Damage(
                "unplaced frames near Int.max", unplaced(.max, .max),
                .invalidSession(.invalidPassage("take-4-1", .unplaced))),
            Damage(
                "a reading with each frame unplaced", unplaced(5_000, 5_000), valid: unplaced(5_000, 4_999),
                .invalidSession(.invalidPassage("take-4-1", .unplaced))),
            Damage(
                "a passage with no position", [link: #"passage="take-4-1""#],
                .missingAttribute(element: "clip", attribute: "at")),
            Damage(
                "a position with no passage", [link: #"at="5000""#], valid: [link: ""],
                .missingAttribute(element: "clip", attribute: "passage")),
            Damage(
                "a position over the limit", [#"at="5000""#: #"at="1099511627777""#],
                valid: [#"at="5000""#: #"at="1099511627776""#], .invalidValue(element: "clip", attribute: "at")),
            Damage(
                "a position under the limit", [#"at="-500""#: #"at="-1099511627777""#],
                valid: [#"at="-500""#: #"at="-1099511627776""#], .invalidValue(element: "clip", attribute: "at")),
            Damage(
                "a link in a reading", [#"ride="r3""#: #"ride="r3" passage="take-4-1" at="0""#],
                .invalidSession(.linkedClip("n1"))),
            Damage(
                "a link in a bin", ["<passages>": "\(linkedBin)<passages>"],
                valid: ["<passages>": "\(bins(""))<passages>"], .invalidSession(.linkedClip("b"))),
            Damage(
                "a link to an unknown passage", [link: #"passage="take-9-1" at="5000""#],
                .invalidSession(.unknownPassage("take-9-1"))),
            Damage(
                "a link to a passage of another layout",
                stereoLink, valid: stereo,
                .invalidSession(.layoutMismatch("t", .passage("take-5-1")))),
        ]
    }

    /// C5: the refusals of the format, each with the nearest file that reads.
    @Test(arguments: Damage.list) func eachDamagedPassageIsRefused(damage: Damage) throws {
        let (damaged, valid) = (try Damage.file(with: damage.edits), try Damage.file(with: damage.valid))
        #expect(throws: damage.error) { try Session(xml: damaged) }
        #expect(throws: Never.self) { try Session(xml: valid) }
    }
}
