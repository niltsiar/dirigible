import Foundation
import Testing

@testable import DirigibleCore

/// Decision 0057: the origin chain of a held file is held too (run render-link, criteria C7 and
/// C13). Each chain is a rendered file and its source, both mono with 48 000 frames.
extension UnusedFilesTests {
    /// The session of `session(_:used:)` with the files `source` and `rendered`, a render of
    /// `source`, and a clip on `rendered` when `placed`.
    static func chain(
        _ rendered: FileID, of source: FileID, placed: Bool, others: [(FileID, String)] = []
    ) throws -> Session {
        var session = try Self.session([(source, "\(source.rawValue).wav")] + others)
        let origin = RenderOrigin(source: source, offset: 0, treatment: Treatment(.noise(.standard)), addedGain: .zero)
        try session.addFile(
            AudioFile(id: rendered, path: "\(rendered.rawValue).wav", layout: .mono, length: 48_000, origin: origin))
        if placed { try session.place(Clip(id: "c", file: rendered, start: 0, offset: 0, length: 1), on: "a") }
        return session
    }

    /// C7. A clip on the rendered file keeps its source and the pool entry of the source. The
    /// unrelated file "u" is the one item, and the prune moves only it.
    @Test func originSourceIsKept() throws {
        var session = try Self.chain("r", of: "s", placed: true, others: [("u", "u.wav")])
        for name in ["r.wav", "s.wav", "u.wav"] { try plant(name) }

        let scan = try scan(session)
        let report = try scan.prune(&session, save: save, trash: Self.fakeTrashURL)

        #expect(Self.paths(scan) == ["u.wav"])
        #expect(report.moved.map(\.item.path) == ["u.wav"] && report.failed.isEmpty)
        #expect(session.files["u"] == nil && session.files["s"] != nil && session.files["r"]?.origin?.source == "s")
    }

    /// C7. A clip of an undo entry or of a backup on the rendered file keeps its source too. The
    /// session has no clip on either file, so only the chain of the holder keeps "s".
    @Test func heldRenderKeepsItsSource() throws {
        let holder = try Self.chain("r", of: "s", placed: true)
        let session = try Self.chain("r", of: "s", placed: false)
        for name in ["r.wav", "s.wav"] { try plant(name) }
        #expect(Self.paths(try scan(session)) == ["r.wav", "s.wav"], "control: no holder")

        let byEntry = try scan(session, keptBy: [holder])
        try backup(holder)
        let byBackup = try scan(session)

        for kept in [byEntry, byBackup] {
            #expect(kept.items.isEmpty, "items: \(Self.paths(kept))")
            #expect(kept.kept.count == 2)
        }
    }

    /// C12, plan gate 1 item 18 of run bleed-removal: with the call clips deleted, each reference
    /// take file of a stored debleed level stays, and `removeFile` refuses it with `fileIsSource`. The
    /// near input: the take file "u", which no clip plays and no level names, is the one item.
    @Test func debleedReferenceFilesStayInUse() throws {
        var session = try SessionFormatTests.debleeded()
        try session.addTrack("a", name: "A", layout: .mono)
        try session.addFile(AudioFile(id: "u", path: "u.wav", layout: .mono, length: 1_000_000))
        try session.place(Clip(id: "c", file: "mic RB", start: 0, offset: 0, length: 1), on: "a")
        for name in ["mic.wav", "mic RB.wav", "ref 1.wav", "ref 2.wav", "u.wav"] { try plant(name) }

        let scan = try scan(session)
        let report = try scan.prune(&session, save: save, trash: Self.fakeTrashURL)

        #expect(Self.paths(scan) == ["u.wav"])
        #expect(report.moved.map(\.item.path) == ["u.wav"] && report.failed.isEmpty)
        #expect(Set(session.files.keys) == ["mic", "mic RB", "ref 1", "ref 2"])
        for reference in ["ref 1", "ref 2"] as [FileID] {
            #expect(throws: SessionError.fileIsSource(reference, of: "mic RB")) { try session.removeFile(reference) }
        }
    }
}
