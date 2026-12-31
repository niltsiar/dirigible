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
            Passage(
                id: "take-4-1", layout: .mono, playing: 2,
                readings: [
                    Reading(number: 1, length: 12_000, clips: [old]), Reading(number: 2, length: 10_000, clips: [new]),
                ])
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
}
