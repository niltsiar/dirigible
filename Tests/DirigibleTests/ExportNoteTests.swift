import DirigibleAudio
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp

/// Mute and solo C12 (decision 0039): the note of the export panel counts the unheard tracks of the
/// export source, or says that the file will be silent.
struct ExportNoteTests {
    func session() throws -> Session {
        var session = Session(sampleRate: 48_000)
        for id: TrackID in ["t1", "t2", "t3"] { try session.addTrack(id, name: id.rawValue, layout: .mono) }
        return session
    }

    func note(_ session: Session, tracks: Set<TrackID>? = nil) throws -> ExportNote? {
        exportNote(session, try #require(ExportSource(range: 0..<48_000, tracks: tracks)))
    }

    @Test func theNoteCountsTheUnheardTracksOfTheSource() throws {
        var session = try session()
        #expect(try note(session) == nil, "a: every track heard, no note")
        try session.setMuted(true, tracks: ["t1"])
        #expect(try note(session) == ExportNote(key: .panelExportNoteOne, count: 1), "b: one muted track")
        try session.setSoloed(true, tracks: ["t3"])
        #expect(try note(session) == ExportNote(key: .panelExportNoteMany, count: 2), "c: t1 muted and t2 not soloed")
        try session.setMuted(true, tracks: ["t3"])
        #expect(try note(session) == ExportNote(key: .panelExportNoteSilent, count: 3), "d: no track is heard")
        try session.setMuted(false, tracks: ["t1", "t3"])
        try session.setSoloed(false, tracks: ["t3"])
        try session.setMuted(true, tracks: ["t1"])
        #expect(try note(session, tracks: ["t2"]) == nil, "f: Export Selection of t2 counts only t2")
        #expect(
            try note(session, tracks: ["t1", "t2"]) == ExportNote(key: .panelExportNoteOne, count: 1),
            "f: Export Selection of t1 and t2")
    }

    /// The One and Many notes show the count in English and Spanish.
    @Test func theNotesReadInEnglishAndSpanish() throws {
        for language in ["en", "es"] {
            let table = try stringsTable(language)
            for key in [L10n.panelExportNoteOne, .panelExportNoteMany] {
                #expect(table[key.rawValue]?.contains("%lld") == true, "\(language) \(key.rawValue)")
            }
        }
    }
}
