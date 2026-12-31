import AppKit
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

/// All Tracks in the Transcribe sheet (decision 0065 D5, C14): the start of the Track pop-up, the tracks of the
/// job, Replace existing words, and the notes.
extension TranscribeSheetTests {
    /// A sheet over the tracks t1, t2, ... with `names`, each with a file of its own but the tracks of `empty`.
    /// Each track of `words` has one word.
    static func allTracks(
        _ names: [String], selected: TrackID? = nil, words: [TrackID] = [], muted: [TrackID] = [],
        empty: [TrackID] = []
    ) throws -> TranscribeDraft {
        var session = Session(sampleRate: 48_000)
        for (index, name) in names.enumerated() {
            let (track, file) = (TrackID("t\(index + 1)"), FileID("f\(index + 1)"))
            try session.addTrack(track, name: name, layout: .mono)
            if empty.contains(track) { continue }
            try session.addFile(AudioFile(id: file, path: "\(file).wav", layout: .mono, length: 48_000))
            try session.place(
                Clip(id: ClipID("c\(index + 1)"), file: file, start: 0, offset: 0, length: 48_000), on: track)
        }
        let cue = try TranscriptFile(data: Data(#"{"words":[{"word":"cue","start":0.5,"end":0.6}]}"#.utf8))
        for track in words { _ = try session.importTranscript(cue, name: "import", track: track, at: 0) }
        try session.setMuted(true, tracks: muted)
        return try draft(TranscribeDraft.choices(in: session), selected: selected)
    }

    static func notes(_ draft: TranscribeDraft) throws -> [String] {
        let table = try stringsTable("en")
        return draft.trackNotes(locale: Locale(identifier: "en")) { table[$0.rawValue] ?? $0.rawValue }
    }

    @Test(.tags(.goodTest)) func noSelectedHeaderStartsOnAllTracks() throws {
        let all = try Self.allTracks(["Host", "Guest"])
        let request = try #require(all.request)
        #expect(all.target == .all && request.tracks.map(\.name) == ["Host", "Guest"] && request.replace.isEmpty)
        #expect(all.canStart && !all.offersReplace && all.buttonTitle == .sheetTranscribeStart)

        #expect(try Self.allTracks(["Host", "Guest"], selected: "t2").target == .one("t2"))
        #expect(try Self.allTracks(["Host"]).target == .one("t1"))
    }

    /// The sheet names each track that it leaves out for its words or its mute, and no track with no clip.
    @Test(.tags(.goodTest)) func theNotesNameTheTracks() throws {
        var draft = try Self.allTracks(
            ["Host", "Guest", "Music", "Room"], words: ["t1", "t3"], muted: ["t3"], empty: ["t4"])
        #expect(draft.request?.tracks.map(\.id) == ["t2"] && draft.offersReplace && !draft.replace)
        #expect(try Self.notes(draft) == ["Skipped (already has words): Host", "Skipped (Mute or Solo): Music"])
        #expect(draft.buttonTitle == .sheetTranscribeStart)

        draft.replace = true
        #expect(draft.request?.tracks.map(\.id) == ["t1", "t2"] && draft.request?.replace == ["t1"])
        #expect(try Self.notes(draft) == ["Words to replace: Host", "Skipped (Mute or Solo): Music"])
        #expect(draft.buttonTitle == .sheetTranscribeReplace)
    }

    /// The button is off, and the text shows only when Replace existing words gives each track that has a clip.
    @Test func noTrackLeftTurnsTheButtonOff() throws {
        var draft = try Self.allTracks(["Host", "Guest", "Room"], words: ["t1", "t2"], empty: ["t3"])
        #expect(!draft.replace && draft.offersReplace && draft.needsReplace && !draft.canStart)
        #expect(try Self.notes(draft).isEmpty)
        draft.replace = true
        #expect(!draft.needsReplace && draft.canStart && draft.buttonTitle == .sheetTranscribeReplace)

        let muted = try Self.allTracks(["Host", "Music"], words: ["t1"], muted: ["t2"])
        #expect(!muted.needsReplace && !muted.canStart)
        #expect(try Self.notes(muted) == ["Skipped (already has words): Host", "Skipped (Mute or Solo): Music"])
    }

    /// A track that the user picks runs with Replace on, also when it is muted, and shows no checkbox.
    @Test(arguments: [[], ["t1"]] as [[TrackID]])
    func aPickedTrackWithWordsKeepsTheReplaceButton(muted: [TrackID]) throws {
        let draft = try Self.allTracks(["Host", "Guest"], selected: "t1", words: ["t1"], muted: muted)
        #expect(draft.request?.tracks.map(\.id) == ["t1"] && draft.request?.replace == ["t1"])
        #expect(draft.buttonTitle == .sheetTranscribeReplace && draft.replaceNote != nil && !draft.offersReplace)
        #expect(try Self.notes(draft).isEmpty)
    }

    /// Each job that replaces words says that the corrections go too.
    @Test func aReplaceNamesTheCorrections() throws {
        let note = L10n.sheetTranscribeNoteCorrections.text
        #expect(try Self.allTracks(["Host", "Guest"], selected: "t1", words: ["t1"]).correctionsNote == note)

        var bare = try Self.allTracks(["Host", "Guest"], selected: "t2", words: ["t1"])
        bare.replace = true
        #expect(bare.correctionsNote == nil, "a track with no words")

        var all = try Self.allTracks(["Host", "Guest"], words: ["t1"])
        #expect(all.correctionsNote == nil, "Replace existing words is off")
        all.replace = true
        #expect(all.correctionsNote == note)
    }

    /// A sheet is centered in its window, so a new height moves the pop-ups under the pointer.
    @Test(arguments: [["t2"], ["t1", "t2", "t3"]] as [[TrackID]])
    @MainActor func anotherTrackKeepsTheHeightOfTheSheet(words: [TrackID]) throws {
        let start = try Self.allTracks(["Host", "Guest", "Music"], words: words, muted: words.count == 1 ? ["t3"] : [])
        let targets: [TranscribeDraft.Target] = [.all, .one("t1"), .one("t2")]
        let heights = targets.flatMap { target in
            [false, true].map { replace in
                var draft = start
                (draft.target, draft.replace) = (target, replace)
                let notes = TranscribeNotes(draft: draft, replace: .constant(replace)) { Text(verbatim: "model") }
                return NSHostingView(rootView: notes.frame(width: 400)).fittingSize.height
            }
        }
        #expect(heights[0] > TranscribeSheet.lineRegionHeight && Set(heights).count == 1, "\(heights)")
    }
}
