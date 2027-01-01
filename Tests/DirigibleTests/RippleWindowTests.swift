import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The ripple items of the Edit menu (decision 0037, criteria C2, C6, C8, C9, and C10) on a real
/// Studio. Tracks t1 to t3 each have clip c<n> of file f1, split at 48 000 and 96 000, so each
/// track has c<n> at 0..<48 000, c<n>@48000 at 48 000..<96 000, and c<n>@96000 to 2 880 000.
@Suite(.serialized) @MainActor struct RippleWindowTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    func open(tracks: Int = 3) async throws -> (SessionWindow, Studio, NSWindow, TimelineScrollView) {
        let url = try await timelinePackage(in: folder.url, tracks: tracks, seconds: 60)
        // The split goes in the file, so the window opens with no undo entry.
        var session = try Session(contentsOf: url)
        _ = try session.splitClips(at: [48_000, 96_000], on: session.tracks.map(\.id))
        try session.write(to: url)
        let opened = try await openLanes(app, url)
        #expect(opened.2.makeFirstResponder(opened.3.lanes))
        return opened
    }

    func starts(_ studio: Studio, _ track: TrackID) -> [Frames] {
        studio.session.track(track).map { $0.clips.map(\.start) } ?? []
    }

    /// C6: each ripple is one undo entry. Control: a loop of single edits makes two entries.
    @Test func eachRippleIsOneUndoEntry() async throws {
        let (model, studio, _, _) = try await open()
        for command in rippleCommands {
            model.timeline.marks = Marks(inPoint: 48_000, outPoint: 96_000, tracks: ["t1", "t2"])
            if command == .insert { model.run(.copy) }
            let before = studio.session
            model.run(command)
            #expect(studio.session != before, "\(command) changes the session")
            model.undo()
            #expect(studio.session == before, "\(command): one undo gives the old session")
        }
        await model.close()
    }

    /// C8: a focused track name field gets Shift-Backspace, and the session does not change.
    /// Control: an item that does not forward its key ripples.
    @Test func shiftBackspaceGoesToAFocusedField() async throws {
        let (model, studio, window, _) = try await open()
        let marks = Marks(inPoint: 48_000, outPoint: 96_000, tracks: ["t1"])
        model.timeline.marks = marks
        let editor = try await focusName(in: window)
        editor.setSelectedRange(NSRange(location: 2, length: 0))
        let session = studio.session
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .shift, timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "\u{7F}", charactersIgnoringModifiers: "\u{7F}", isARepeat: false, keyCode: 51)

        app.timeline(.deleteCloseGap, event: event, in: window)

        #expect(editor.string == "T", "the field deletes one character")
        #expect(studio.session == session && model.timeline.marks == marks)
        await model.close()
    }

    /// C9: Insert moves every track right by the clipboard length at the playhead and pastes on
    /// the paste targets. Control: a plain paste overwrites the material at the playhead.
    @Test func insertPushesEveryTrackAndPastes() async throws {
        let (model, studio, _, _) = try await open()
        model.timeline.marks = Marks(inPoint: 0, outPoint: 48_000, tracks: ["t1"])
        model.run(.copy)
        await studio.perform(.seek(.frame(60_000)))

        model.run(.insert)

        let t1 = studio.session.track("t1").map { $0.clips.map(\.range) } ?? []
        #expect(t1 == [0..<48_000, 48_000..<60_000, 60_000..<108_000, 108_000..<144_000, 144_000..<2_928_000])
        let t2 = studio.session.track("t2").map { $0.clips.map(\.range) } ?? []
        #expect(t2 == [0..<48_000, 48_000..<60_000, 108_000..<144_000, 144_000..<2_928_000], "silence on t2")
        #expect(
            model.timeline.marks == Marks(inPoint: 60_000, outPoint: 108_000, tracks: ["t1"], trackSource: .pasted))
        await model.close()
    }

    /// C9, probe K5: Command-I is not a field key, so Insert runs with a focused track name field,
    /// and the field text stays.
    @Test func insertRunsWithAFocusedField() async throws {
        let (model, studio, window, _) = try await open()
        model.timeline.marks = Marks(inPoint: 0, outPoint: 48_000, tracks: ["t1"])
        model.run(.copy)
        let editor = try await focusName(in: window)
        let text = editor.string
        let before = studio.session

        app.timeline(.insert, event: commandKey("i", code: 34, in: window), in: window)

        #expect(studio.session != before, "Insert ran")
        #expect(editor.string == text, "the field text stays")
        await model.close()
    }

    /// C10: a twin ripples only the selected tracks. Control: the all-tracks scope moves t2.
    @Test func aTwinLeavesTheOtherTracks() async throws {
        let (model, studio, _, _) = try await open()
        model.timeline.marks = Marks(inPoint: 48_000, outPoint: 96_000, tracks: ["t1"])
        let before = studio.session

        model.run(.cutSelectedTracks)

        #expect(starts(studio, "t1") == [0, 48_000])
        #expect(studio.session.track("t2") == before.track("t2") && studio.session.track("t3") == before.track("t3"))
        #expect(model.clipboard?.lanes.map(\.source) == ["t1"])
        model.undo()
        model.timeline.marks = Marks(inPoint: 48_000, outPoint: 96_000, tracks: ["t1"])
        model.run(.deleteCloseGapSelectedTracks)
        #expect(starts(studio, "t1") == [0, 48_000] && studio.session.track("t2") == before.track("t2"))
        await model.close()
    }

    /// Chapter X at 0, chapter A at 48 000 with a link and an image, marker M at 60 000, and chapter B
    /// at 96 000. No file has the image, so a paste that reads it fails.
    func setMarkers(_ studio: Studio) throws {
        let markers = [
            Marker(id: "x", name: "X", position: 0, kind: .chapter),
            Marker(
                id: "a", name: "A", position: 48_000, kind: .chapter, url: try WebURL("https://example.com/a"),
                image: try ArtworkName("0B3C5B2E-6F1A-4D2B-9E57-1C8F2A9D4E60.png")),
            Marker(id: "m", name: "M", position: 60_000, kind: .marker),
            Marker(id: "b", name: "B", position: 96_000, kind: .chapter),
        ]
        try studio.edit(ripple: false) { session throws(SessionError) in
            for marker in markers { try session.setMarker(marker) }
        }
    }

    /// Cuts 48 000..<96 000 with t1 selected, and waits for the playhead at the join.
    func cut(_ command: TimelineCommand = .cut, in model: SessionWindow, _ studio: Studio) async {
        model.timeline.marks = Marks(inPoint: 48_000, outPoint: 96_000, tracks: ["t1"])
        model.run(command)
        await until("the playhead goes to the join") { studio.playhead == 48_000 }
    }

    /// The markers in the order of the session, with no ID.
    func markers(_ studio: Studio) -> [Marker] {
        studio.session.sortedMarkers.map {
            Marker(id: "", name: $0.name, position: $0.position, kind: $0.kind, url: $0.url, image: $0.image)
        }
    }

    /// C13 of run right-edits: Cut, then Insert at the join. Control: a clipboard with no marker leaves A
    /// a plain marker at 96 000.
    @Test func cutThenInsertGivesTheMarkersBack() async throws {
        let (model, studio, _, _) = try await open()
        try setMarkers(studio)
        let first = markers(studio)

        await cut(in: model, studio)
        #expect(studio.session.markers["a"] == nil && starts(studio, "t2") == [0, 48_000], "the Cut ran")
        model.run(.insert)

        #expect(markers(studio) == first)
        await model.close()
    }

    /// C22 of run right-edits: in a session of one track, Cut in Selected Tracks lists every track.
    @Test func cutInSelectedTracksOfOneTrackGivesTheMarkersBack() async throws {
        let (model, studio, _, _) = try await open(tracks: 1)
        try setMarkers(studio)
        let first = markers(studio)

        await cut(.cutSelectedTracks, in: model, studio)
        #expect(studio.session.markers["a"] == nil && starts(studio, "t1") == [0, 48_000], "the Cut ran")
        model.run(.insert)

        #expect(markers(studio) == first)
        await model.close()
    }

    /// C21 of run right-edits: after the undo of the Cut, an Insert leaves the first markers and adds new
    /// ones. Control: a clipboard with the first IDs moves A and M.
    @Test func cutUndoAndInsertLeavesTheFirstMarkers() async throws {
        let (model, studio, _, _) = try await open()
        try setMarkers(studio)
        let first = studio.session.markers

        await cut(in: model, studio)
        model.undo()
        #expect(studio.session.markers == first, "the undo gives the first markers")
        await studio.perform(.seek(.frame(240_000)))
        model.run(.insert)

        #expect(studio.session.markers.filter { first[$0.key] != nil } == first)
        let added = studio.session.sortedMarkers.filter { first[$0.id] == nil }
        #expect(added.map(\.name) == ["A", "M"] && added.map(\.position) == [240_000, 252_000])
        #expect(added.map(\.kind) == [.chapter, .marker])
        await model.close()
    }

    /// C25 of run right-edits: a rename of the open package between the Cut and the Insert.
    @Test func cutThenInsertAfterARenameKeepsTheImage() async throws {
        let (model, studio, _, _) = try await open()
        try setMarkers(studio)
        let first = markers(studio)

        await cut(in: model, studio)
        try FileManager.default.moveItem(at: model.url, to: folder.url.appending(path: "Moved.dirigible"))
        model.run(.insert)

        #expect(markers(studio) == first && first[1].image != nil)
        #expect(model.alert == nil)
        await model.close()
    }
}
