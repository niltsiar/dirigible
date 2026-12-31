import Foundation
import Testing

@testable import DirigibleCore

/// Decision 0090: Remove Unused Files and the files of the readings (criterion C20 of run
/// `2026-12-31-record-over-range`).
extension UnusedFilesTests {
    /// The render "r" of "s" and the files "n" and "u", with no clip on the track. With `passage`, the clip
    /// "c" of a passage plays "n", and the old reading plays "r".
    static func readings(passage: Bool) throws -> Session {
        var session = try Self.chain("r", of: "s", placed: false, others: [("n", "n.wav"), ("u", "u.wav")])
        guard passage else { return session }
        let readings = [(1, "r"), (2, "n")].map { number, file in
            let clip = Clip(id: "c", file: FileID(file), start: 0, offset: 0, length: 100)
            return Reading(number: number, length: 100, clips: [clip])
        }
        session.passages = [
            try Passage(id: "take-2-1", layout: .mono, playing: 2, readings: readings, files: session.files)
        ]
        let link = PassageLink(passage: "take-2-1", position: 0)
        try session.place(Clip(id: "c", file: "n", start: 0, offset: 0, length: 100, link: link), on: "a")
        return session
    }

    /// The old reading keeps its file and the source of that file.
    @Test func aFileOfAReadingIsInUse() throws {
        var session = try Self.readings(passage: true)
        for name in ["n.wav", "r.wav", "s.wav", "u.wav"] { try plant(name) }

        let scan = try scan(session)
        #expect(Self.paths(scan) == ["u.wav"], "the scan")

        let report = try scan.prune(&session, save: save, trash: Self.fakeTrashURL)
        #expect(report.moved.map(\.item.path) == ["u.wav"] && report.failed.isEmpty)
        #expect(Set(session.files.keys) == ["n", "r", "s"])
        #expect(throws: SessionError.fileInUse("r")) { try session.removeFile("r") }
    }

    /// After the passage goes, an undo entry or a backup can still bring the reading back.
    @Test func aReadingOfAnUndoEntryOrABackupKeepsItsFiles() throws {
        let holder = try Self.readings(passage: true)
        let session = try Self.readings(passage: false)
        for name in ["n.wav", "r.wav", "s.wav", "u.wav"] { try plant(name) }
        #expect(Self.paths(try scan(session)) == ["n.wav", "r.wav", "s.wav", "u.wav"], "control: no holder")

        let byEntry = try scan(session, keptBy: [holder])
        try backup(holder)
        let byBackup = try scan(session)

        #expect(Self.paths(byEntry) == ["u.wav"], "an undo entry")
        #expect(Self.paths(byBackup) == ["u.wav"], "a backup")
    }
}
