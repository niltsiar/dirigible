import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// C15 to C17: an outside edit (an agent, an undo) of the value that a field shows. A typed text wins and
/// saves over it. A field with nothing typed shows the outside value and writes nothing.
extension TypedTextTests {
    enum SharedField: CaseIterable { case title, markerName, indexName, trackName, gain, fadeIn, pointGain }

    /// Shows `field` with its focus, and gives it. The track name is in an open rename.
    func focus(_ field: SharedField, _ model: SessionWindow, _ window: NSWindow) async throws -> NSTextField {
        let inspector = try InspectorTests()
        var row = 0
        switch field {
        case .gain, .fadeIn, .pointGain:
            if !model.showsInspector { model.toggleInspector() }
            model.selectInspectorTab(.clip)
            // The field of the gain point is on only with the playhead in the clip.
            if field == .pointGain { await model.idleStudio?.perform(.seek(.frame(20_000))) }
            _ = try await inspector.paneFields(window)
            row = field == .gain ? 0 : field == .fadeIn ? 1 : 3
        case .title:
            model.showEpisodeInfo()
            _ = try await inspector.episodeFields(window)
        case .markerName:
            model.timeline.marker = "h1"
            model.showMarkerInfo()
            _ = try await inspector.markerFields(window)
        case .indexName:
            return try await rowField(of: "h1", .name, model)
        case .trackName:
            // The field sends its text in the update after the focus, so it holds the focus for two polls. A window of
            // another suite can take the shared field editor between them, and that ends the rename.
            var held: NSTextField?
            await until("the name field keeps the focus") {
                let earlier = held
                held = inspector.focusedField(window)
                if held == nil { model.startRename("t1") }
                return held != nil && held === earlier
            }
            return try #require(held)
        }
        let shown = inspector.shownFields(window)[row]
        await until("the field has the focus") {
            if inspector.focusedField(window) !== shown { window.makeFirstResponder(shown) }
            let focused =
                model.episodeFocus == .title || model.markerFocus == .name || model.inspectorFocus != nil
            return focused && inspector.focusedField(window) === shown
        }
        return shown
    }

    /// Shows the index list and opens a field of the row of `marker`.
    func rowField(
        of marker: MarkerID, _ field: LeadingPaneState.RowEdit.Field, _ model: SessionWindow
    ) async throws -> NSTextField {
        model.toggleIndex()
        await until("the list shows the marker") { rows(model).contains { $0.id == .marker(marker) } }
        model.beginRowEdit(marker, field: field)
        await until("the row field has the focus") { editing(model)?.currentEditor() != nil }
        return try #require(editing(model))
    }

    func rows(_ model: SessionWindow) -> [SessionIndex.Row] {
        (model.leadingPane.table?.dataSource as? IndexTableSource)?.rows ?? []
    }

    func editing(_ model: SessionWindow) -> NSTextField? {
        (model.leadingPane.table?.dataSource as? IndexTableSource)?.editing
    }

    /// Replaces the text of the field with the focus, as typing does.
    func retype(_ text: String, _ window: NSWindow) throws {
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
    }

    /// The text of `field` after `agentEdit`.
    func agentText(_ field: SharedField) -> String {
        switch field {
        case .title, .markerName, .indexName, .trackName: "Agent"
        case .gain: ReadoutLayer.decibels(-6, locale: .current)
        case .fadeIn: "250"
        case .pointGain: ReadoutLayer.decibels(-12, locale: .current)
        }
    }

    /// The edit of an agent: `agentText` for the value of `field`, and a value for the field next to it, so a
    /// test can see that the window shows the edit.
    func agentEdit(_ field: SharedField, _ studio: Studio) throws {
        var episode = studio.session.episode
        try episode.set(.title, text: "Agent")
        try episode.set(.show, text: "Agent show")
        let edited = episode
        let link = try Marker.url(fromText: "https://agent.example")
        let (clips, session) = ([ClipID("c1")], studio.session)
        let gains = try #require(ClipInspection.gains(-6, for: clips, in: session))
        let fades = try #require(ClipInspection.fades(.start, ms: 250, for: clips, in: session))
        let envelopes = PointGain.envelopes(-12, at: studio.playhead, for: clips, in: session)
        try #require(envelopes != nil || field != .pointGain)
        try studio.edit(ripple: false) { s throws(SessionError) -> Void in
            switch field {
            case .title: s.setEpisode(edited)
            case .markerName, .indexName:
                try s.setMarker(Marker(id: "h1", name: "Agent", position: 0, kind: .chapter, url: link))
            case .trackName: try s.renameTrack("t1", to: "Agent")
            case .gain: try s.setGains(gains)
            case .fadeIn: try s.setFades(fades)
            case .pointGain: try s.setEnvelopes(envelopes ?? [:])
            }
        }
    }

    func stored(_ field: SharedField, _ studio: Studio) -> String? {
        let session = studio.session
        // The range of `openForCommands`.
        let selection = Selection.range(Marks(inPoint: 0, outPoint: 96_000, tracks: ["t1"]))
        let inspection = ClipInspection(selection: selection, session: session)
        return switch field {
        case .title: studio.session.episode.title?.text
        case .markerName, .indexName: studio.session.markers["h1"]?.name
        case .trackName: studio.session.track("t1")?.name
        case .gain: inspection.map { InspectorView.text(.gain, $0, rate: session.sampleRate) }
        case .fadeIn: inspection.map { InspectorView.text(.fadeIn, $0, rate: session.sampleRate) }
        case .pointGain:
            InspectorView.pointText(PointGain(at: studio.playhead, selection: selection, session: session))
        }
    }

    @Test(arguments: [SharedField.title, .markerName, .indexName])
    func aTypedTextWinsOverAnAgentEdit(_ field: SharedField) async throws {
        let (model, studio) = try await openForCommands(app)
        let window = try #require(model.window)
        let inspector = try InspectorTests()
        let shown = try await focus(field, model, window)
        try retype("Typed", window)

        try agentEdit(field, studio)
        await until("the window shows the edit of the agent") {
            if field == .indexName { return rows(model).contains { $0.name == "Agent" } }
            let next = field == .title ? "Agent show" : "https://agent.example"
            return inspector.shownFields(window).contains { $0.stringValue == next }
        }

        // A window of another suite can take the shared field editor here, and a focus loss saves the typed text.
        let expected = window.firstResponder is NSTextView ? "Agent" : "Typed"
        #expect(shown.stringValue == "Typed" && stored(field, studio) == expected)
        window.makeFirstResponder(model.timelineView?.lanes)
        await until("the focus loss saves the typed text") { stored(field, studio) == "Typed" }
        model.undo()
        #expect(stored(field, studio) == "Agent", "one Undo does not give the value of the agent")
        await model.close()
    }

    @Test(arguments: SharedField.allCases)
    func anAgentEditShowsInAFieldWithNothingTyped(_ field: SharedField) async throws {
        let (model, studio) = try await openForCommands(app)
        let window = try #require(model.window)
        let shown = try await focus(field, model, window)

        try agentEdit(field, studio)
        await until("the field shows the value of the agent") {
            window.contentView?.layoutSubtreeIfNeeded()
            return shown.stringValue == agentText(field)
        }
        let revision = studio.sessionRevision
        window.makeFirstResponder(model.timelineView?.lanes)
        await runLoopPass()
        model.commitDrafts()

        #expect(studio.sessionRevision == revision && stored(field, studio) == agentText(field), "the field wrote")
        await model.close()
    }

    /// The focus moves before the window shows the edit of the agent. The field sends its old text again.
    @Test(arguments: SharedField.allCases)
    func aFocusChangeKeepsTheEditOfAnAgent(_ field: SharedField) async throws {
        let (model, studio) = try await openForCommands(app)
        let window = try #require(model.window)
        let shown = try await focus(field, model, window)

        try agentEdit(field, studio)
        let revision = studio.sessionRevision
        window.makeFirstResponder(model.timelineView?.lanes)
        window.makeFirstResponder(shown)
        window.makeFirstResponder(model.timelineView?.lanes)
        await runLoopPass()
        model.commitDrafts()

        #expect(
            studio.sessionRevision == revision && stored(field, studio) == agentText(field),
            "the field wrote its old text")
        await model.close()
    }

    @Test func aDraftEqualToTheAgentValueAddsNoUndo() async throws {
        let (model, studio) = try await openForCommands(app)
        if !model.showsInspector { model.toggleInspector() }
        model.selectInspectorTab(.episode)
        model.typeEpisode("Agent", in: .title)
        try agentEdit(.title, studio)
        let revision = studio.sessionRevision

        model.commitEpisode()

        #expect(model.episodeDraft == nil && studio.sessionRevision == revision)
        await model.close()
    }

    /// The text goes back to the text that the field showed first, after the edit of the agent: nothing is
    /// typed, so the save leaves the value of the agent.
    @Test(arguments: [SharedField.title, .markerName, .indexName])
    func aTextTypedBackWritesNothing(_ field: SharedField) async throws {
        let (model, studio) = try await openForCommands(app)
        if !model.showsInspector { model.toggleInspector() }
        func typeText(_ text: String) {
            switch field {
            case .title: model.typeEpisode(text, in: .title)
            case .markerName: model.typeMarker(text, in: .name, of: "h1")
            case .indexName: model.leadingPane.rowEdit?.text = text
            case .trackName: model.drafts["t1"] = text
            case .gain, .fadeIn, .pointGain: break
            }
        }
        if field == .indexName { _ = try await rowField(of: "h1", .name, model) }
        let first = stored(field, studio) ?? ""
        typeText("Typed")
        try agentEdit(field, studio)
        if field == .indexName {
            await until("the list shows the edit of the agent") { rows(model).contains { $0.name == "Agent" } }
        }
        typeText(first)
        let revision = studio.sessionRevision

        model.commitDrafts()

        #expect(studio.sessionRevision == revision && stored(field, studio) == "Agent")
        await model.close()
    }

    @Test func aTrackNameTypedBackKeepsTheAgentName() async throws {
        let (model, studio) = try await openForCommands(app)
        let window = try #require(model.window)
        _ = try await focus(.trackName, model, window)
        let first = try #require(stored(.trackName, studio))
        try retype("Typed", window)
        await until("the row has the typed name") { model.drafts["t1"] == "Typed" }
        try retype(first, window)
        await until("the row has the first name") { model.drafts["t1"] != "Typed" }

        try agentEdit(.trackName, studio)
        let revision = studio.sessionRevision
        window.makeFirstResponder(model.timelineView?.lanes)
        await runLoopPass()
        model.commitDrafts()

        #expect(studio.sessionRevision == revision && stored(.trackName, studio) == "Agent")
        await model.close()
    }

    /// A refused link goes too: the field is off on a plain marker, so no user could correct the text that
    /// holds a close.
    @Test(arguments: ["https://typed.example", "nope"])
    func aLinkDraftGoesWhenTheMarkerIsNoChapter(_ link: String) async throws {
        let (model, studio) = try await openForCommands(app)
        if !model.showsInspector { model.toggleInspector() }
        model.timeline.marker = "h1"
        model.selectInspectorTab(.marker)
        model.typeMarker(link, in: .url, of: "h1")
        if link == "nope" { model.commitMarker() }
        try #require(model.markerDraft?.refused == (link == "nope"))
        let plain = Marker(id: "h1", name: "Old", position: 0, kind: .marker)
        try studio.edit(ripple: false) { s throws(SessionError) in try s.setMarker(plain) }

        #expect(!model.holdsRefusedMarker())

        #expect(studio.session.markers["h1"] == plain && model.markerDraft == nil && model.alert == nil)
        await model.close()
    }

    enum MarkerMove: CaseIterable { case rippleDelete, moveMarker, cutSelectedTracks }

    /// A typed start time gives way to a command that moves the marker. A Cut reads the names, so it saves
    /// the typed time first and then moves the marker from there.
    @Test(arguments: MarkerMove.allCases) func aTypedTimeGivesWayToAMove(_ move: MarkerMove) async throws {
        let (model, studio) = try await openForCommands(app)
        let window = try #require(model.window)
        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.setMarker(Marker(id: "m1", name: "Cue", position: 240_000, kind: .marker))
        }
        await studio.perform(.seek(.frame(120_000)))
        model.timeline.marker = "m1"
        let shown = try await rowField(of: "m1", .start, model)
        try retype("0:00:08.000", window)

        let moved: Frames
        switch move {
        case .rippleDelete:
            model.run(.deleteCloseGap)
            moved = 144_000
        case .moveMarker:
            model.run(.moveMarker)
            moved = 120_000
        case .cutSelectedTracks:
            model.run(.cutSelectedTracks)
            moved = 288_000
        }

        #expect(studio.session.markers["m1"]?.position == moved)
        if move == .cutSelectedTracks {
            #expect(model.leadingPane.rowEdit == nil, "the Cut left the field open")
        } else {
            let text = move == .rippleDelete ? "0:00:03.000" : "0:00:02.500"
            await until("the field shows the moved time") { shown.stringValue == text }
        }
        window.makeFirstResponder(model.timelineView?.lanes)
        await runLoopPass()
        model.commitDrafts()
        #expect(studio.session.markers["m1"]?.position == moved, "the typed time moved the marker again")
        await model.close()
    }

    @Test func aBinsChangeKeepsTheTypedRename() async throws {
        let (model, studio) = try await openForCommands(app)
        let window = try #require(model.window)
        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.addBin("b1", named: "Music")
            try s.addBin("b2", named: "Other")
        }
        model.toggleBins()
        func shows(_ name: String) -> Bool {
            let rows = model.leadingPane.binsTable?.source?.rows ?? []
            return rows.contains { if case .bin(let bin) = $0 { bin.name == name } else { false } }
        }
        await until("the list shows the bins") { shows("Music") }
        model.beginBinRename(.bin("b1"))
        _ = try await BinsSegmentTests().renameEditor(window)
        try studio.edit(ripple: false) { s throws(SessionError) in try s.renameBin("b1", to: "Tunes") }
        await until("the list shows the new name") { shows("Tunes") }
        #expect(try await BinsSegmentTests().renameEditor(window).string == "Tunes", "nothing is typed")
        try retype("Typed", window)

        try studio.edit(ripple: false) { s throws(SessionError) in try s.renameBin("b2", to: "Agent") }
        await until("the list shows the edit of the agent") { shows("Agent") }

        let editor = try await BinsSegmentTests().renameEditor(window)
        #expect(editor.string == "Typed" && studio.session.bins.map(\.name) == ["Tunes", "Agent"])
        model.finishBinRename(save: true)
        #expect(studio.session.bins.map(\.name) == ["Typed", "Agent"] && studio.undoName == .rename)
        await model.close()
    }
}
