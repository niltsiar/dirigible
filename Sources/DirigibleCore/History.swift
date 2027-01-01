import Foundation

/// Snapshot undo (decision 0002): each entry is a whole `Session` value.
///
/// Undo and redo keep the current `recording` and `archive` through `Session.reverted(to:)`, as a
/// revert to a backup does (decisions 0043 and 0072). The `<recording>` element records a take on
/// the disk and `archive` the form of the clip files, not an edit, so an undo must not bring back
/// a take that finalize already placed or a form that the files no longer have.
public struct History: Hashable, Sendable {
    /// The change of an entry that the Undo and Redo titles name. Nil is a plain edit.
    public enum Name: Hashable, Sendable, CaseIterable {
        /// File > Import Session (decision 0075).
        case importSession
        /// Edit > Correct Words of the window (decision 0023).
        case correctWords
        /// The list of Correct All of the window (decision 0023).
        case correctAllPlaces
        case cut, cutSelectedTracks, delete, deleteCloseGap, deleteCloseGapSelectedTracks, duplicate
        case split, nudgeLeft, nudgeRight, fade, heal, duckSelection, closeGaps, roll, slipLeft, slipRight
        case addGainPoint
        case addMarker, addChapter, moveMarker, deleteMarker
        case addTrack, addCallTracks, removeTrack, renameTrack, followInRipples
        case addToBin, newBin
        /// A new name of a bin, an item of a bin, or a marker in the index. A track has `renameTrack`.
        case rename
        case restoreOriginal, importTranscript
        /// Save as Preset of the Export panel.
        case savePreset
        /// A drag of clips or of a marker flag.
        case move
        /// Tools > Auto Level, and the automatic gain of a take.
        case autoLevel
        case autoLevelPerTrack, levelOverTime, removeLevelOverTime, duck, matchVoice, syncClip, findSilences
        case splitStereo, reduceNoise, repairSound, reduceBleed
        case importAudio, paste, insert, replace, fill, transcribe
        /// A take, and the placement of a segment of a take.
        case record, place
    }

    /// The session on the other side of one recorded change, the agent that made the change
    /// (decision 0046), or nil for the user, and the name of the change.
    private struct Entry: Hashable, Sendable {
        let session: Session
        let agent: AgentName?
        let name: Name?
    }

    public private(set) var session: Session
    private var undoStack: [Entry] = []
    private var redoStack: [Entry] = []
    /// The count of undo entries that no undo removes (`holdUndo`).
    private var floor = 0
    /// One more for each recorded edit, undo, and redo, so a reader can tell that the session
    /// changed since a moment (the export report banner).
    public private(set) var revision = 0

    public init(_ session: Session) {
        self.session = session
    }

    /// The entry that `undo` reverts, or nil at the floor.
    private var last: Entry? { undoStack.count > floor ? undoStack.last : nil }

    public var canUndo: Bool { last != nil }
    public var canRedo: Bool { !redoStack.isEmpty }
    /// The agent of the change that `undo` reverts, or nil for a user change or no entry.
    public var undoAgent: AgentName? { last?.agent }
    /// The agent of the change that `redo` makes again, or nil for a user change or no entry.
    public var redoAgent: AgentName? { redoStack.last?.agent }
    /// The name of the change that `undo` reverts, or nil.
    public var undoName: Name? { last?.name }
    /// The name of the change that `redo` makes again, or nil.
    public var redoName: Name? { redoStack.last?.name }

    /// The undo and the redo entries: their clips keep their files (decision 0047 D3).
    public var entries: [Session] { (undoStack + redoStack).map(\.session) }

    /// Removes the pool entries `ids(session)` from the session and from each undo and redo entry,
    /// with no new entry, so no undo brings back a pool entry of a file in the Trash (decision 0047
    /// D3). The revision goes up by one. Throws `.fileInUse` and changes nothing when a clip of the
    /// session or of an entry uses an ID, and `.fileIsSource` when a file that is not removed names
    /// an ID as its source (decision 0057). When the session still equals `saved.before`, it becomes
    /// `saved.pruned`, so the saved transcript file names stay and the next save writes no copy.
    public mutating func removeUnusedFiles(
        _ ids: (Session) -> Set<FileID>, saved: (before: Session, pruned: Session)? = nil
    ) throws(SessionError) {
        func removed(_ value: Session) throws(SessionError) -> Session {
            var copy = value
            try copy.removeFiles(ids(value).filter { value.files[$0] != nil })
            return copy
        }
        func removed(_ entry: Entry) throws(SessionError) -> Entry {
            Entry(session: try removed(entry.session), agent: entry.agent, name: entry.name)
        }
        let current: Session
        if let saved, saved.before == session { current = saved.pruned } else { current = try removed(session) }
        let (undo, redo) = (try undoStack.map(removed), try redoStack.map(removed))
        (session, undoStack, redoStack) = (current, undo, redo)
        revision += 1
    }

    /// Adds the new captures and files of `finalized` to the session and to each undo and redo entry, with no new
    /// entry, so an undo keeps the pool entry of a file that is in the package. The recording of the session goes. The
    /// revision goes up by one.
    public mutating func addPool(of finalized: Session) {
        let captures = finalized.captures.filter { session.captures[$0.key] == nil }
        let files = finalized.files.filter { session.files[$0.key] == nil }
        func added(_ entry: Entry) -> Entry {
            var copy = entry.session
            copy.addPool(captures, files)
            return Entry(session: copy, agent: entry.agent, name: entry.name)
        }
        session.addPool(captures, files)
        session.recording = nil
        (undoStack, redoStack) = (undoStack.map(added), redoStack.map(added))
        revision += 1
    }

    /// Records `finalized`, the session after a take or a placement. A take that only adds to the pool has no entry
    /// (`addPool`), because its undo would show no change. The entry of a placement makes its segment unplaced again.
    public mutating func finish(_ finalized: Session, name: Name) {
        var pooled = session
        pooled.addPool(finalized.captures, finalized.files)
        pooled.recording = nil
        if name == .record, finalized.files != session.files, pooled == finalized {
            addPool(of: finalized)
        } else {
            edit(name: name) { $0 = finalized }
        }
    }

    /// Runs `body` on a copy of the session. A throw discards the copy. An edit that changes
    /// only `recording` or `archive` records no entry, because undo could not change it back. `agent` names the
    /// agent of an MCP edit (decision 0046), and `name` the change for the Undo and Redo titles.
    @discardableResult
    public mutating func edit<Result, Failure: Error>(
        agent: AgentName? = nil, name: Name? = nil, _ body: (inout Session) throws(Failure) -> Result
    ) throws(Failure) -> Result {
        var copy = session
        let result = try body(&copy)
        copy = copy.withoutEmptyPassages
        var withOldRecording = copy
        withOldRecording.recording = session.recording
        withOldRecording.archive = session.archive
        if withOldRecording != session {
            undoStack.append(Entry(session: session, agent: agent, name: name))
            redoStack.removeAll()
            revision += 1
        }
        session = copy
        return result
    }

    /// Runs `body` as a part of the last recorded edit, with no new entry: the reset of a fader
    /// double-click joins the edit of its first click. When the result equals the state before
    /// that edit, its entry goes. With no entry over the floor, it is `edit`. The entry keeps its agent.
    public mutating func amend<Failure: Error>(_ body: (inout Session) throws(Failure) -> Void) throws(Failure) {
        guard let before = last?.session else { return try edit(body) }
        var copy = session
        try body(&copy)
        copy = copy.withoutEmptyPassages
        // As in `edit`, a change of only the recording or the archive state is no change of the entry.
        var withCurrentRecording = copy
        withCurrentRecording.recording = session.recording
        withCurrentRecording.archive = session.archive
        guard withCurrentRecording != session else {
            session = copy
            return
        }
        var withOldRecording = copy
        withOldRecording.recording = before.recording
        withOldRecording.archive = before.archive
        if withOldRecording == before { undoStack.removeLast() }
        redoStack.removeAll()
        session = copy
        revision += 1
    }

    /// Throws `.trackInRecording` and changes nothing if the entry removes a track that the
    /// current recording arms, or changes its route or layout (decision 0012).
    public mutating func undo() throws(SessionError) {
        guard let entry = last else { return }
        let restored = try session.reverted(to: entry.session)
        undoStack.removeLast()
        redoStack.append(Entry(session: session, agent: entry.agent, name: entry.name))
        session = restored
        revision += 1
    }

    /// With `on`, no undo removes an entry of now, so `canUndo` is false until a later edit. Else each
    /// entry can go again. A transcription job holds the entries of its finished tracks (decision 0065 D5).
    public mutating func holdUndo(_ on: Bool) { floor = on ? undoStack.count : 0 }

    public mutating func redo() throws(SessionError) {
        guard let entry = redoStack.last else { return }
        let restored = try session.reverted(to: entry.session)
        redoStack.removeLast()
        undoStack.append(Entry(session: session, agent: entry.agent, name: entry.name))
        session = restored
        revision += 1
    }
}

extension Session {
    /// `entry` with the `recording` and the `archive` of this session. Undo, redo, and a revert to a
    /// backup use it.
    /// Throws `.trackInRecording` if `entry` removes a track that the current recording arms, or
    /// changes its route or layout (decision 0012).
    public func reverted(to entry: Session) throws(SessionError) -> Session {
        let changed = recording?.armedTracks.first { id in
            let old = track(id)
            let new = entry.track(id)
            return new == nil || new?.route != old?.route || new?.layout != old?.layout
        }
        if let changed { throw .trackInRecording(changed) }
        var restored = entry
        restored.recording = recording
        restored.archive = archive
        return restored
    }
}
