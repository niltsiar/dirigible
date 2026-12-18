import DirigibleAudio
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp

/// The read-only Effects row of a debleed level (criterion C21 of run bleed-removal): the Strength
/// only, with no track lookup (plan gate 1 item 24), in the English and the Spanish table.
@MainActor struct InspectorEffectsTests {
    /// Track "t1" with the plain clip "P" on "mic", and a clip on each debleed level of `levels`:
    /// the clip ID, the Strength, and the reference take files. Track "t2" is the reference track.
    static func session(_ levels: [(ClipID, Int, [FileID])]) throws -> Session {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.addTrack("t2", name: "Guest", layout: .mono)
        for id in ["mic", "ref 1", "ref 2"] as [FileID] {
            try session.addFile(AudioFile(id: id, path: "\(id.rawValue).wav", layout: .mono, length: 480_000))
        }
        try session.place(Clip(id: "P", file: "mic", start: 0, offset: 0, length: 48_000), on: "t1")
        for (index, (clip, decibels, files)) in levels.enumerated() {
            let debleed = try #require(Debleed(reference: "t2", decibels: decibels, files: files))
            let origin = RenderOrigin(
                source: "mic", offset: 0, treatment: Treatment(.debleed(debleed)), addedGain: .zero)
            let file = FileID("mic RB \(index)")
            try session.addFile(
                AudioFile(id: file, path: "\(file.rawValue).wav", layout: .mono, length: 480_000, origin: origin))
            let start = Frames((index + 1) * 48_000)
            try session.place(Clip(id: clip, file: file, start: start, offset: 0, length: 48_000), on: "t1")
        }
        return session
    }

    static let languages = [("en", "Reduce Bleed 10 dB", "Mixed"), ("es", "Reducir diafonía 10 dB", "Varios")]

    static func text(_ clips: [ClipID], _ session: Session, _ table: [String: String]) -> String? {
        InspectorView.effectsText(clips, in: session) { table[$0.rawValue] ?? $0.rawValue }
    }

    /// A clip on a debleed level shows its Strength. The near input: the plain clip shows no row.
    @Test func debleedRowShowsStrength() throws {
        let session = try Self.session([("A", 10, ["ref 1"])])
        for (language, row, _) in Self.languages {
            let table = try stringsTable(language)
            #expect(Self.text(["A"], session, table) == row, "\(language)")
            #expect(Self.text(["P"], session, table) == nil, "\(language) a plain clip")
        }
    }

    /// A deleted reference track keeps the row, and two clips at 10 dB with other reference take
    /// files show one row. The near input: 10 dB and 12 dB show the mixed text.
    @Test func debleedRowReadsOnlyStrength() throws {
        let session = try Self.session([("A", 10, ["ref 1"]), ("B", 10, ["ref 2", "ref 1"]), ("C", 12, ["ref 1"])])
        var deleted = session
        try deleted.removeTrack("t2")
        for (language, row, mixed) in Self.languages {
            let table = try stringsTable(language)
            #expect(Self.text(["A"], deleted, table) == row, "\(language) no reference track")
            #expect(Self.text(["A", "B"], session, table) == row, "\(language) other reference files")
            #expect(Self.text(["A", "C"], session, table) == mixed, "\(language) two Strengths")
        }
    }

    /// The session of `session([("A", 10, ["ref 1"])])` with clip A on the plain file, in a new
    /// package in `folder`. The writes run off the main actor.
    @concurrent nonisolated static func plainPackage(in folder: URL) async throws -> URL {
        var plain = try await Self.session([("A", 10, ["ref 1"])])
        let clip = try #require(plain.clip("A")?.clip)
        try plain.removeClips(["A"])
        try plain.place(Clip(id: "A", file: "mic", start: clip.start, offset: 0, length: clip.length), on: "t1")
        let url = folder.appending(path: "debleed.dirigible")
        try Session.create(at: url, sampleRate: 48_000)
        try plain.write(to: url)
        return url
    }

    /// C21: Undo of the edit that puts clip A on its debleed level, as a render does, removes the
    /// row, and Restore Original Audio after Redo removes it too. The near input: after the edit
    /// and after Redo, the row shows.
    @Test func undoAndRestoreRemoveDebleedRow() async throws {
        let folder = try TemporaryFolder()
        let app = AppDelegate(recordings: nil)
        let (model, studio, _, _) = try await openLanes(app, try await Self.plainPackage(in: folder.url))
        let table = try stringsTable("en")
        let row = { Self.text(["A"], studio.session, table) }
        let clip = try #require(studio.session.clip("A")?.clip)
        #expect(row() == nil)

        let render = { (s: inout Session) throws(StudioError) in
            do throws(SessionError) {
                try s.removeClips(["A"])
                try s.place(
                    Clip(id: "A", file: "mic RB 0", start: clip.start, offset: 0, length: clip.length), on: "t1")
            } catch { throw .session(error) }
        }
        try studio.edit(agent: nil, refused: { $0 }, render)
        #expect(row() == "Reduce Bleed 10 dB")
        try studio.undo()
        #expect(row() == nil, "Undo")
        try studio.redo()
        #expect(row() == "Reduce Bleed 10 dB", "Redo")
        model.timeline.selection = ClipSet(Set(["A"] as [ClipID])).map { .clips($0) } ?? .none
        model.run(.restoreOriginal)
        #expect(row() == nil, "Restore Original Audio")
        await model.close()
    }
}
