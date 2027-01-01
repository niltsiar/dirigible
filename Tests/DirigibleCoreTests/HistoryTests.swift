import DirigibleCore
import Testing

struct HistoryTests {
    var history = History(Session(sampleRate: 48_000))

    @Test mutating func anEditRecordsOneEntry() throws {
        try history.edit { session in
            try session.addTrack("t1", name: "Host", layout: .mono)
            try session.addTrack("t2", name: "Guest", layout: .mono)
        }
        #expect(history.session.tracks.map(\.id) == ["t1", "t2"])
        #expect(history.canUndo)

        try history.undo()
        #expect(history.session == Session(sampleRate: 48_000))
        #expect(!history.canUndo)
    }

    @Test mutating func aThrowingEditRecordsNothingAndChangesNothing() throws {
        try history.edit { try $0.addTrack("t1", name: "Host", layout: .mono) }
        let before = history.session
        #expect(throws: SessionError.duplicateID("t1")) {
            try history.edit { session in
                try session.renameTrack("t1", to: "Changed")
                try session.addTrack("t1", name: "Again", layout: .mono)
            }
        }
        #expect(history.session == before)
        try history.undo()
        #expect(!history.canUndo)
    }

    @Test mutating func undoAndRedoRestoreTheExactValues() throws {
        try history.edit { try $0.addTrack("t1", name: "Host", layout: .mono) }
        let first = history.session
        try history.edit { try $0.renameTrack("t1", to: "Anna") }
        let second = history.session

        try history.undo()
        #expect(history.session == first)
        try history.redo()
        #expect(history.session == second)
        #expect(!history.canRedo)
    }

    @Test mutating func undoAndRedoKeepTheRecording() throws {
        try history.edit { try $0.addTrack("t1", name: "Host", layout: .mono) }
        let take = Recording(take: 1, playheadFrame: 0, takeStartHostTimeNanos: 9, armedTracks: ["t1"])
        try history.edit { try $0.setRecording(take) }
        try history.edit { try $0.renameTrack("t1", to: "Anna") }
        try history.edit { try $0.setRecording(nil) }

        try history.undo()
        #expect(history.session.recording == nil)
        #expect(history.session.track("t1")?.name == "Host")
        try history.redo()
        #expect(history.session.recording == nil)
        #expect(history.session.track("t1")?.name == "Anna")
    }

    /// Run 14 C7: a revert to a backup keeps the current recording, as an undo does.
    @Test func revertKeepsTheRecording() throws {
        var current = Session(sampleRate: 48_000)
        try current.addTrack("t1", name: "Host", layout: .mono)
        var backup = current
        try backup.renameTrack("t1", to: "Old")
        let take = Recording(take: 2, playheadFrame: 0, takeStartHostTimeNanos: 9, armedTracks: ["t1"])
        try current.setRecording(take)

        let reverted = try? current.reverted(to: backup)

        #expect(reverted?.recording == take, "the revert keeps the recording")
        #expect(reverted?.track("t1")?.name == "Old")
    }

    /// Run 14 C7: a backup that removes an armed track, or changes its route or layout, throws.
    @Test func revertRefusesToRemoveAnArmedTrack() throws {
        var current = Session(sampleRate: 48_000)
        try current.addTrack("t1", name: "Host", layout: .mono)
        try current.setRoute(Route.device(uid: "usb-1", channels: .mono(1)), track: "t1")
        var removed = current
        try removed.removeTrack("t1")
        var routed = current
        try routed.setRoute(Route.device(uid: "usb-1", channels: .mono(2)), track: "t1")
        var stereo = current
        try stereo.setLayout(.stereo, route: Route.device(uid: "usb-1", channels: .stereo(1, 2)), track: "t1")
        try current.setRecording(
            Recording(take: 1, playheadFrame: 0, takeStartHostTimeNanos: 9, armedTracks: ["t1"]))

        for backup in [removed, routed, stereo] {
            #expect(throws: SessionError.trackInRecording("t1"), "the revert refuses a change to an armed track") {
                try current.reverted(to: backup)
            }
        }
    }

    /// Track fader code gate 1 item 1: the reset of a double-click joins the edit of its first
    /// click, so the double-click is one undo step. A result equal to the state before that edit
    /// leaves no entry, and no redo entry stays.
    @Test mutating func anAmendJoinsTheLastEdit() throws {
        try history.edit { try $0.addTrack("t1", name: "Host", layout: .mono) }
        try history.edit { try $0.setGain(Gain(dB: -36)!, track: "t1") }
        let revision = history.revision

        try history.amend { try $0.setGain(Gain(dB: 3)!, track: "t1") }
        #expect(history.session.track("t1")?.gain.dB == 3)
        #expect(history.revision == revision + 1, "an amend is a change")
        try history.undo()
        #expect(history.session.track("t1")?.gain == .zero, "one undo gives the state before the joined edit")
        try history.redo()

        try history.amend { try $0.setGain(.zero, track: "t1") }
        #expect(history.session.track("t1")?.gain == .zero)
        #expect(!history.canRedo, "no redo entry")
        try history.undo()
        #expect(history.session.tracks.isEmpty, "the joined edit that changed nothing has no entry")
    }

    /// C17 of run transcribe-all: the held entry stays, an edit after it can be undone and made again, and an
    /// amend at the floor does not join the held entry.
    @Test mutating func theFloorHoldsTheEntriesUnderIt() throws {
        let agent = AgentName(title: "Test Agent", clientName: nil)
        try history.edit(agent: agent) { try $0.addTrack("t1", name: "Host", layout: .mono) }
        let held = history.session
        history.holdUndo(true)
        #expect(!history.canUndo && history.undoAgent == nil)
        try history.undo()
        #expect(history.session == held)

        try history.edit { try $0.renameTrack("t1", to: "Anna") }
        try history.undo()
        #expect(history.session == held && !history.canUndo)
        try history.redo()
        #expect(history.session.track("t1")?.name == "Anna" && history.canUndo)
        try history.undo()
        try history.amend { try $0.renameTrack("t1", to: "Eva") }

        history.holdUndo(false)
        try history.undo()
        #expect(history.session == held && history.undoAgent == agent)
        try history.undo()
        #expect(history.session.tracks.isEmpty && !history.canUndo)
    }

    /// C11 of run 2026-10-12-mcp-in-app: each entry keeps its agent through undo, redo, and amend.
    @Test mutating func agentFollowsTheEntry() throws {
        let agent = AgentName(title: "Claude Code", clientName: nil)
        try history.edit { try $0.addTrack("t1", name: "Host", layout: .mono) }
        #expect(history.undoAgent == nil, "a user edit has no agent")
        try history.edit(agent: agent) { try $0.renameTrack("t1", to: "Guest") }
        #expect(history.undoAgent == agent)

        try history.undo()
        #expect(history.redoAgent == agent, "the redo entry keeps the agent")
        #expect(history.undoAgent == nil)
        try history.redo()
        #expect(history.undoAgent == agent, "the undo entry keeps the agent after a redo")

        try history.amend { try $0.renameTrack("t1", to: "Co-host") }
        #expect(history.undoAgent == agent, "an amend joins the entry and keeps its agent")
        try history.undo()
        #expect(history.session.track("t1")?.name == "Host")
    }

    /// C7 (decision 0047 D3): the prune removes pool entries from the session and from each entry,
    /// records no entry, and counts one revision. A file that a clip of an entry uses throws.
    @Test mutating func removeUnusedFilesKeepsEntries() throws {
        try history.edit {
            try $0.addTrack("a", name: "A", layout: .mono)
            for id: FileID in ["h", "z"] {
                try $0.addFile(AudioFile(id: id, path: "\(id.rawValue).wav", layout: .mono, length: 48_000))
            }
            try $0.place(Clip(id: "c", file: "h", start: 0, offset: 0, length: 1_000), on: "a")
        }
        try history.edit { try $0.removeClips(["c"]) }
        try history.edit { try $0.renameTrack("a", to: "B") }
        try history.undo()
        let (revision, title) = (history.revision, history.session.track("a")?.name)
        let before = history

        #expect(throws: SessionError.fileInUse("h")) { try history.removeUnusedFiles { _ in ["h", "z"] } }
        #expect(history == before, "a refused removal changes nothing")

        try history.removeUnusedFiles { _ in ["z"] }

        #expect(history.revision == revision + 1)
        #expect(history.canUndo && history.canRedo, "no entry is added or lost")
        #expect(history.session.files["z"] == nil && history.session.track("a")?.name == title)
        #expect(history.entries.count == 3 && history.entries.allSatisfy { $0.files["z"] == nil })
        try history.redo()
        #expect(history.session.track("a")?.name == "B" && history.session.files["z"] == nil)
        try history.undo()
        try history.undo()
        #expect(history.session.files["z"] == nil && history.session.files["h"] != nil)
    }

    /// The history of an import and a rename that were made, with the rename undone, and the session after a take that
    /// adds only `file` to the pool.
    private mutating func takeWithNoClip(_ file: AudioFile) throws -> Session {
        try history.edit { try $0.addTrack("t1", name: "Host", layout: .mono) }
        try history.edit(name: .importAudio) {
            try $0.addFile(AudioFile(id: "song", path: "song.wav", layout: .mono, length: 48_000))
        }
        try history.edit(name: .renameTrack) { try $0.renameTrack("t1", to: "Anna") }
        try history.undo()
        var finalized = history.session
        try finalized.addFile(file)
        try history.edit {
            try $0.setRecording(
                Recording(take: 1, playheadFrame: 0, takeStartHostTimeNanos: 9, armedTracks: ["t1"]))
        }
        return finalized
    }

    /// C6 of run record-selection: an undo and a redo keep the file of the take, and the undo of the import still takes
    /// its file away.
    @Test mutating func aCancelledTakeStaysInThePoolAfterAnUndo() throws {
        let file = AudioFile(id: "take1-1-1", path: "take1-1-1.wav", layout: .mono, length: 48_000)
        let finalized = try takeWithNoClip(file)
        let revision = history.revision

        history.finish(finalized, name: .record)

        #expect(history.session == finalized && history.revision == revision + 1)
        #expect(history.undoName == .importAudio && history.redoName == .renameTrack)
        #expect(history.entries.count == 3 && history.entries.allSatisfy { $0.files["take1-1-1"] == file })
        try history.undo()
        #expect(history.session.files == ["take1-1-1": file])
        try history.redo()
        try history.redo()
        #expect(history.session.track("t1")?.name == "Anna" && history.session.files.count == 2)
    }

    /// Its undo makes the segment unplaced again.
    @Test mutating func aPlacementWithNoClipIsAnUndoStep() throws {
        let file = AudioFile(id: "take1-1-1", path: "take1-1-1.wav", layout: .mono, length: 48_000)
        let finalized = try takeWithNoClip(file)

        history.finish(finalized, name: .place)

        #expect(history.undoName == .place && !history.canRedo)
        try history.undo()
        #expect(history.session.files["take1-1-1"] == nil)
    }

    /// Render-link C13 (decision 0057): the prune removes a rendered file and its source from the
    /// session and from each entry in any order of the set (20 chains with new IDs). A source that
    /// a file outside the set names throws and changes nothing.
    @Test func removeUnusedChain() throws {
        for run in 0..<20 {
            let (rendered, source) = (FileID("r\(run)"), FileID("s\(run)"))
            let origin = RenderOrigin(
                source: source, offset: 0, treatment: Treatment(.noise(.standard)), addedGain: .zero)
            var history = History(Session(sampleRate: 48_000))
            try history.edit {
                try $0.addFile(AudioFile(id: source, path: "s\(run).wav", layout: .mono, length: 48_000))
                try $0.addFile(
                    AudioFile(id: rendered, path: "r\(run).wav", layout: .mono, length: 48_000, origin: origin))
            }
            try history.edit { try $0.addTrack("a", name: "A", layout: .mono) }
            let before = history

            #expect(throws: SessionError.fileIsSource(source, of: rendered)) {
                try history.removeUnusedFiles { _ in [source] }
            }
            #expect(history == before, "run \(run): a refused removal changes nothing")

            try history.removeUnusedFiles { _ in [rendered, source] }

            #expect(([history.session] + history.entries).allSatisfy { $0.files.isEmpty }, "run \(run)")
        }
    }

    /// Code gate 2: an amend of only the recording records nothing, as `edit` does.
    @Test mutating func anAmendOfOnlyTheRecordingRecordsNothing() throws {
        try history.edit { try $0.addTrack("t1", name: "Host", layout: .mono) }
        try history.edit { try $0.setGain(Gain(dB: -36)!, track: "t1") }
        try history.undo()
        let revision = history.revision
        let take = Recording(take: 1, playheadFrame: 0, takeStartHostTimeNanos: 9, armedTracks: [])

        try history.amend { try $0.setRecording(take) }

        #expect(history.session.recording == take)
        #expect(history.revision == revision, "code gate 2: no new revision")
        #expect(history.canRedo, "code gate 2: the redo entry stays")
    }
}
