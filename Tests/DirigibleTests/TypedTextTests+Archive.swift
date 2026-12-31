import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// C11: an archived session refuses each edit, so its fields take no text, and a rename unarchives first.
extension TypedTextTests {
    enum Renamed: CaseIterable { case track, indexRow, bin, binItem }

    func name(_ place: Renamed, _ session: Session) -> String? {
        switch place {
        case .track: session.track("t1")?.name
        case .indexRow: session.markers["h1"]?.name
        case .bin: session.bins.first?.name
        case .binItem: session.bins.first?.items.first?.name
        }
    }

    @Test(arguments: Renamed.allCases)
    func aRenameInAnArchivedSessionUnarchivesFirst(_ place: Renamed) async throws {
        let (model, studio) = try await openForCommands(app)
        let window = try #require(model.window)
        let view = try #require(model.timelineView)
        let headers = try HeaderClickTests()
        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.addBin("b1", named: "Music")
            try s.addBin("b2", named: "Other")
            _ = try s.addItem(try s.excerpt(of: 0..<48_000, on: ["t1"]), named: "Jingle", to: "b1", id: "i1")
        }
        let point = try headers.namePoint(0, in: view)
        _ = try await studio.archive { _ in }

        switch place {
        case .track:
            await until("the rows show plain names") {
                window.contentView?.layoutSubtreeIfNeeded()
                return headers.nameFields(view).isEmpty
            }
            try headers.click(point, clicks: 2, in: window)
            await until("the name field has the focus") { headers.editsName(0, in: view) }
        case .indexRow:
            model.toggleIndex()
            await until("the list shows the marker") { rows(model).contains { $0.id == .marker("h1") } }
            model.renameIndexRow(.marker("h1"))
            await until("the row field has the focus") { editing(model)?.currentEditor() != nil }
        case .bin, .binItem:
            let target: BinRename = place == .bin ? .bin("b1") : .item("i1")
            model.toggleBins()
            await until("the list shows the target") {
                model.leadingPane.binsTable?.source?.rows.contains { $0.rename == target } == true
            }
            model.beginBinRename(target)
            _ = try await BinsSegmentTests().renameEditor(window)
        }
        #expect(!studio.isArchived, "the field opened in an archived session")
        try retype("Typed", window)
        window.firstResponder?.doCommand(by: #selector(NSResponder.insertNewline(_:)))

        await until("the session has the name, or an alert shows") {
            name(place, studio.session) == "Typed" || model.alert != nil
        }
        #expect(model.alert == nil, "\(String(describing: model.alert))")
        await model.close()
    }

    enum RefusedText: CaseIterable { case number, link }

    /// Types a text that its field refuses, and ends the edit.
    func refuse(_ text: RefusedText, _ model: SessionWindow) {
        if !model.showsInspector { model.toggleInspector() }
        switch text {
        case .number:
            model.selectInspectorTab(.episode)
            model.typeEpisode("0", in: .number)
            model.commitEpisode()
        case .link:
            model.timeline.marker = "h1"
            model.selectInspectorTab(.marker)
            model.typeMarker("nope", in: .url, of: "h1")
            model.commitMarker()
        }
    }

    func isRefused(_ text: RefusedText, _ model: SessionWindow) -> Bool {
        switch text {
        case .number: model.episodeDraft?.text == "0" && model.episodeDraft?.refused == true
        case .link: model.markerDraft?.text == "nope" && model.markerDraft?.refused == true
        }
    }

    @Test(arguments: RefusedText.allCases) func aRefusedTextStopsAnArchive(_ text: RefusedText) async throws {
        let (model, studio) = try await openForCommands(app)
        let window = try #require(model.window)
        refuse(text, model)
        model.inspectorTab = .clip
        var ended = false
        let archiving = Task {
            await model.confirmArchive(studio)
            ended = true
        }

        await until("the command stops or asks") { ended || window.attachedSheet != nil }

        #expect(window.attachedSheet == nil, "the archive question shows")
        #expect(model.inspectorTab == (text == .number ? .episode : .marker), "the pane does not show the field")
        #expect(isRefused(text, model) && !studio.isArchived)
        if let sheet = window.attachedSheet { window.endSheet(sheet) }
        await archiving.value
        (model.episodeDraft, model.markerDraft) = (nil, nil)
        await model.close()
    }

    /// The text comes while the question shows, after the check of the command.
    @Test(arguments: RefusedText.allCases)
    func aRefusedTextDoesNotStopACloseAfterAnArchive(_ text: RefusedText) async throws {
        let (model, studio) = try await openForCommands(app)
        let window = try #require(model.window)
        let archiving = Task { await model.confirmArchive(studio) }
        await until("the archive question shows") { window.attachedSheet != nil }
        refuse(text, model)
        try await ArchiveWindowTests().confirm(in: window)
        await archiving.value
        try #require(studio.isArchived && isRefused(text, model), "no archive with a refused text")

        await model.close()

        #expect(app.windows.isEmpty, "the refused text of a field that is off holds the close")
        #expect(model.episodeDraft == nil && model.markerDraft == nil)
    }

    @Test func aFavoriteRenameNeedsNoUnarchive() async throws {
        let (app, _) = try await favoritesApp()
        let (model, studio, window) = try await open(in: app)
        _ = try await studio.archive { _ in }
        model.toggleBins()
        await until("the list shows the groups") {
            model.leadingPane.binsTable?.source?.rows.contains { $0.rename == .favoriteBin("jingles") } == true
        }

        model.beginBinRename(.favoriteBin("jingles"))

        _ = try await BinsSegmentTests().renameEditor(window)
        #expect(studio.isArchived && studio.archiveRun == nil)
        model.finishBinRename(save: false)
        await model.close()
    }

    /// The inspector on `tab` in a window of its own, drawn once.
    func pane(_ tab: InspectorTab, _ model: SessionWindow, _ studio: Studio) -> NSWindow {
        model.selectInspectorTab(tab)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 280, height: 1_000), styleMask: [.borderless], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(rootView: InspectorView(model: model, studio: studio))
        host.sizingOptions = []
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        drawNow(window)
        return window
    }

    func picture(_ tab: InspectorTab, _ model: SessionWindow, _ studio: Studio) throws -> Data {
        let window = pane(tab, model, studio)
        let view = try #require(window.contentView)
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return try #require(bitmap.tiffRepresentation)
    }

    /// The controls that take an edit: the fields and the buttons of `tab` that are on.
    func controls(
        _ tab: InspectorTab, _ model: SessionWindow, _ studio: Studio
    ) throws -> (fields: Int, buttons: Int) {
        let window = pane(tab, model, studio)
        let inspector = try InspectorTests()
        let fields = inspector.textFields(in: window.contentView).filter(\.isEnabled)
        let notes = inspector.textViews(in: window.contentView).filter(\.isEditable)
        let buttons = try ArchiveWindowTests().buttons(window.contentView).filter(\.isEnabled)
        return (fields.count + notes.count, buttons.count)
    }

    func trackNameFields(_ model: SessionWindow, _ studio: Studio) throws -> Int {
        let (_, host) = try HeaderRowTests().rows(model, studio, laneHeight: 100, width: 300)
        return try InspectorTests().textFields(in: host).count
    }

    @Test func anArchivedSessionShowsItsTextAndTakesNone() async throws {
        let (model, studio) = try await openForCommands(app)
        model.timeline.marker = "h1"
        var episode = studio.session.episode
        try episode.set(.title, text: "Pilot")
        try episode.set(.notes, text: "Old notes")
        let filled = episode
        let link = try Marker.url(fromText: "https://typed.example")
        try studio.edit(ripple: false) { s throws(SessionError) in
            s.setEpisode(filled)
            try s.setMarker(Marker(id: "h1", name: "Old", position: 0, kind: .chapter, url: link))
        }
        // A selected track with no range shows only Gain at Playhead, when a clip plays the playhead.
        await studio.perform(.seek(.frame(24_000)))
        func pointFields() throws -> Int {
            let marks = model.timeline.marks
            defer { model.timeline.marks = marks }
            model.timeline.marks = Marks(tracks: ["t1"])
            return try controls(.clip, model, studio).fields
        }
        let clipOn = try controls(.clip, model, studio)
        let episodeOn = try controls(.episode, model, studio)
        let markerOn = try controls(.marker, model, studio)
        #expect(clipOn.fields >= 3 && episodeOn.fields >= 10 && markerOn.fields == 2)
        #expect(try trackNameFields(model, studio) == 2 && model.canChangeEffects("t1"))
        let pointOn = try pointFields()
        #expect(pointOn == 1)

        _ = try await studio.archive { _ in }

        let clipOff = try controls(.clip, model, studio)
        let episodeOff = try controls(.episode, model, studio)
        let markerOff = try controls(.marker, model, studio)
        #expect(clipOff.fields == 0 && episodeOff.fields == 0 && markerOff.fields == 0)
        #expect(episodeOn.buttons - episodeOff.buttons == 2, "Explicit or Choose of the artwork is on")
        #expect(markerOn.buttons - markerOff.buttons == 1, "Choose of the chapter image is on")
        #expect(try trackNameFields(model, studio) == 0 && !model.canChangeEffects("t1"))
        let pointOff = try pointFields()
        #expect(pointOff == 0)
        model.showMarkerInfo()
        #expect(model.markerFocusRequest == nil, "the request takes the focus after the unarchive")
        #expect(model.canEdit, "the Unarchive button is off")

        // A pane that shows a text changes when only that text goes. Nil is the link of the marker.
        let shownTexts: [EpisodeField?] = [.title, .notes, nil]
        for field in shownTexts {
            let tab: InspectorTab = field == nil ? .marker : .episode
            let shown = try picture(tab, model, studio)
            try #require(try picture(tab, model, studio) == shown, "two draws of one state differ")
            _ = try await studio.unarchive { _ in }
            var episode = studio.session.episode
            if let field { try episode.set(field, text: "") }
            let cleared = episode
            try studio.edit(ripple: false) { s throws(SessionError) in
                s.setEpisode(cleared)
                if field == nil {
                    try s.setMarker(Marker(id: "h1", name: "Old", position: 0, kind: .chapter))
                }
            }
            _ = try await studio.archive { _ in }
            #expect(try picture(tab, model, studio) != shown, "no text of \(String(describing: field)) shows")
        }
        await model.close()
    }
}
