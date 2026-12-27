import Foundation
import Testing

@testable import DirigibleCore

/// The `<compressor>` element of a track (decision 0084 D6, criterion C9): each field saves and reads
/// back, `off` writes no element (0024 P6), each bad value is refused with its attribute, and an
/// archived session with a compressor takes the compressor version.
struct SessionCompressorFileTests: EditedTrackEffectFile {
    let files = SessionFileTests()

    static var effect: WritableKeyPath<Track, TrackCompressor> { \.compressor }
    static var sample: TrackCompressor { get throws { try compressor(50) } }

    static func compressor(_ amount: Int, bypassed: Bool = false) throws -> TrackCompressor {
        TrackCompressor(amount: try TrackCompressor.Amount(amount), isBypassed: bypassed)
    }

    /// C9: amount 50 on "t1", amount 100 bypassed on "t2", and `off` on "t3" save and read back
    /// equal. Only "t1" and "t2" write an element, and `bypassed` is only on "t2".
    @Test func eachFieldSavesAndReadsBack() throws {
        var session = try files.fullSession()
        try session.addTrack("t3", name: "Music", layout: .mono)
        let fifty = try Self.compressor(50)
        let full = try Self.compressor(100, bypassed: true)
        session = Self.with(fifty, Self.with(full, session, tracks: ["t2"]), tracks: ["t1"])

        try session.write(to: files.package)
        let read = try Session(contentsOf: files.package)

        let equal = read == session
        #expect(equal, "the read session equals the saved session")
        #expect(read.track("t1")?.compressor == fifty && read.track("t2")?.compressor == full)
        #expect(read.track("t3")?.compressor == .off)
        let saved = try String(contentsOf: files.sessionXML, encoding: .utf8)
        #expect(saved.contains(#"<compressor amount="50">"#), "\(saved)")
        #expect(saved.contains(#"<compressor amount="100" bypassed="true">"#), "\(saved)")
        #expect(saved.components(separatedBy: "<compressor ").count == 3, "\(saved)")
        #expect(saved.contains(#"version="\#(compressorSessionVersion)""#), "\(saved)")
    }

    /// C9 and 0024 P6: `off` writes no element and the version of the other data, also after the
    /// last compressor goes off, with the same bytes as before.
    @Test func offWritesNoElementAndTheOldVersion() throws {
        var session = try files.fullSession()
        try session.setRole(.dialogue, tracks: ["t1"])
        session = Self.with(TrackCompressor(amount: nil, isBypassed: true), session, tracks: ["t2"])
        let document = Self.written(session.xmlDocument().xmlData())
        #expect(!document.contains("<compressor"), "P6: off writes no element, also with a bypass")
        let before = try session.checkedData()
        #expect(session.fileVersion == 11 && Self.written(before).contains(#"version="11""#))

        session = Self.with(try Self.compressor(30), session, tracks: ["t1", "t2"])
        #expect(session.fileVersion == compressorSessionVersion, "two tracks with a compressor")
        session = Self.with(.off, session, tracks: ["t1"])
        #expect(session.fileVersion == compressorSessionVersion, "one track keeps its compressor")
        session = Self.with(.off, session, tracks: ["t2"])

        let after = try session.checkedData()
        #expect(session.fileVersion == 11 && after == before, "the last compressor goes off")
    }

    /// C9 and 0072 State: an archived session with a compressor saves `compressorSessionVersion` with
    /// `archive="flac"` and reads back equal.
    @Test func anArchivedSessionWithACompressorSavesVersion24() throws {
        var plain = try files.fullSession()
        plain.archive = .flac
        let session = Self.with(try Self.compressor(70, bypassed: true), plain, tracks: ["t2"])
        #expect(session.fileVersion == compressorSessionVersion, "P7: the archive takes the compressor version")

        let data = try session.checkedData()
        let read = try Session(xml: data)

        let saved = Self.written(data)
        #expect(saved.contains(#"version="\#(compressorSessionVersion)""#), "\(saved)")
        #expect(saved.contains(#"archive="flac""#), "\(saved)")
        let equal = read == session
        #expect(equal && read.archive == .flac, "the read session equals the archived session")
    }
}
