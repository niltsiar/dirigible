import Foundation
import Testing

@testable import DirigibleCore

/// The `<debleed track decibels>` element of an `<origin>`, with one `<file id>` child for each
/// reference take file (decision 0087 D7, criterion C11 of run bleed-removal).
struct SessionFormatTests {
    /// A session with the track "t1", the mic take file "mic", the reference take files "ref 2" and
    /// "ref 1", and "mic RB", a debleed render of "mic" against them, in take order. No track has the
    /// reference ID "t2".
    static func debleeded(decibels: Int = 10, files: [FileID] = ["ref 2", "ref 1"]) throws -> Session {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        for id in ["mic", "ref 2", "ref 1"] as [FileID] {
            try session.addFile(AudioFile(id: id, path: "\(id.rawValue).wav", layout: .mono, length: 1_000_000))
        }
        let debleed = try #require(Debleed(reference: "t2", decibels: decibels, files: files))
        let origin = RenderOrigin(source: "mic", offset: 0, treatment: Treatment(.debleed(debleed)), addedGain: .zero)
        try session.addFile(
            AudioFile(id: "mic RB", path: "mic RB.wav", layout: .mono, length: 1_000_000, origin: origin))
        return session
    }

    /// The `session.xml` of `session` with the root and the `<debleed>` element of "mic RB" changed
    /// by `change`.
    static func document(_ session: Session, _ change: (XMLElement, XMLElement) throws -> Void) throws -> Data {
        let document = try XMLDocument(data: try session.checkedData())
        let root = try #require(document.rootElement())
        let files = try #require(root.elements(forLocalName: "files", uri: sessionNamespace).first)
        let file = try #require(
            files.elements(forLocalName: "file", uri: sessionNamespace).first {
                $0.attribute(forName: "id")?.stringValue == "mic RB"
            })
        let origin = try #require(file.elements(forLocalName: "origin", uri: sessionNamespace).first)
        try change(root, try #require(origin.elements(forLocalName: "debleed", uri: sessionNamespace).first))
        return document.xmlData
    }

    /// The element saves at `debleedSessionVersion` with its files in take order, not in ID order,
    /// and reads back equal. The track ID that no track holds reads. Each end of the Strength reads.
    @Test func debleedRoundTrip() throws {
        let session = try Self.debleeded()

        let text = String(decoding: try session.checkedData(), as: UTF8.self)
        #expect(session.fileVersion == debleedSessionVersion)
        #expect(text.contains(#"version="\#(debleedSessionVersion)""#), "\(text)")
        let places = try [#"<debleed track="t2" decibels="10">"#, #"<file id="ref 2""#, #"<file id="ref 1""#]
            .map { try #require(text.range(of: $0), "\($0) in \(text)").lowerBound }
        #expect(places == places.sorted(), "take order: \(text)")
        let read = try Session(xml: try session.checkedData())
        #expect(read == session && read.track("t2") == nil)
        for decibels in [0, 20] {
            let end = try Self.debleeded(decibels: decibels)
            #expect(try Session(xml: try end.checkedData()) == end, "\(decibels) dB")
        }
    }

    /// The reader takes 20 dB and refuses 21 and -1, with the element and the attribute.
    @Test(arguments: [("20", true), ("21", false), ("-1", false)])
    func debleedDecibelsOutOfRangeRefused(value: String, reads: Bool) throws {
        let data = try Self.document(try Self.debleeded()) { _, debleed in
            debleed.attribute(forName: "decibels")?.stringValue = value
        }
        if reads {
            #expect(try Session(xml: data) == (try Self.debleeded(decibels: 20)))
        } else {
            #expect(throws: SessionFileError.invalidValue(element: "debleed", attribute: "decibels")) {
                try Session(xml: data)
            }
        }
    }

    /// An `<origin>` with `<debleed>` and `<declip>` refuses: a debleed level is alone in its level
    /// (decision 0087 D2). The near input, debleed alone, reads in `debleedRoundTrip`.
    @Test func debleedWithOtherKindRefused() throws {
        let data = try Self.document(try Self.debleeded()) { _, debleed in
            try #require(debleed.parent as? XMLElement).addChild(element("declip", ("percent", "99")))
        }
        #expect(throws: SessionFileError.invalidValue(element: "origin", attribute: "effects")) {
            try Session(xml: data)
        }
    }

    /// A `<debleed>` with no `<file>`, with a file ID that the pool does not hold, with a rendered
    /// file (here the level itself), or with another child refuses. The near input: one take file
    /// of the pool reads.
    @Test(arguments: ["none", "gone", "rendered", "other child", "one"])
    func debleedReferenceFileRefused(change: String) throws {
        let data = try Self.document(try Self.debleeded()) { _, debleed in
            let first = try #require(debleed.child(at: 0) as? XMLElement)
            switch change {
            case "none": debleed.setChildren(nil)
            case "gone": first.attribute(forName: "id")?.stringValue = "gone"
            case "rendered": first.attribute(forName: "id")?.stringValue = "mic RB"
            case "other child": debleed.addChild(element("track", ("id", "t2")))
            default: debleed.removeChild(at: 1)
            }
        }
        switch change {
        case "one": #expect(try Session(xml: data) == (try Self.debleeded(files: ["ref 2"])))
        case "none", "other child":
            #expect(throws: SessionFileError.invalidValue(element: "debleed", attribute: "file")) {
                try Session(xml: data)
            }
        default:
            #expect(throws: SessionFileError.invalidSession(.invalidOrigin("mic RB"))) { try Session(xml: data) }
        }
    }

    /// A `<debleed>` in a file of the version before `debleedSessionVersion` refuses, with the reason.
    @Test func debleedInAnOlderVersionRefused() throws {
        let data = try Self.document(try Self.debleeded()) { root, _ in
            root.attribute(forName: "version")?.stringValue = String(debleedSessionVersion - 1)
        }
        #expect(throws: SessionFileError.invalidValue(element: "debleed", attribute: "version")) {
            try Session(xml: data)
        }
    }
}
