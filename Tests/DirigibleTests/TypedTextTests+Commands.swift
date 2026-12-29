import AVFoundation
import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// C8 and C9: a command that reads the names or the values of the session uses the text that the user
/// just typed, also when the text is typed while the panel of the command shows.
extension TypedTextTests {
    enum NameReader: CaseIterable {
        case export, exportSelection, exportPresets, exportChapters, exportStems, exportTranscript
        case copy, cut, cutSelectedTracks, saveAsTemplate, addToBin, addToFavorites, pasteFromBins

        /// What `output(of:)` gives with the typed text.
        var expected: [String] {
            switch self {
            case .export, .exportSelection, .exportPresets, .exportChapters: ["Intro"]
            case .exportStems: ["01 Ana.wav"]
            case .exportTranscript: ["Ana: Hello."]
            case .copy, .cut, .cutSelectedTracks, .addToBin, .addToFavorites: ["Ana"]
            case .saveAsTemplate: ["Ana", "T2"]
            case .pasteFromBins: ["6.0", "0.0", "6.0"]
            }
        }
    }

    /// An app with a default folder and a Favorites store in the test folder.
    func commandApp() -> AppDelegate {
        AppDelegate(
            recordings: nil, defaults: preferences.defaults, defaultFolder: folder.url.appending(path: "Dirigible"),
            favorites: folder.url.appending(path: "Favorites.dirigible"))
    }

    /// The window of `open(in:)` with the chapter "Old" at 0 and the first 2 s of t1 selected.
    func openForCommands(_ app: AppDelegate) async throws -> (SessionWindow, Studio) {
        let (model, studio, _) = try await open(in: app)
        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.setMarker(Marker(id: "h1", name: "Old", position: 0, kind: .chapter))
        }
        model.timeline.marks = Marks(inPoint: 0, outPoint: 96_000, tracks: ["t1"])
        return (model, studio)
    }

    /// Types the text that `reader` reads, with no Return.
    func type(for reader: NameReader, _ model: SessionWindow) {
        switch reader {
        case .export, .exportSelection, .exportPresets, .exportChapters:
            model.beginRowEdit("h1")
            model.leadingPane.rowEdit?.text = "Intro"
        case .pasteFromBins:
            model.inspectorDraft = InspectorDraft(target: .clip(.gain), shown: "0.0", text: "6", clips: ["c1"])
        case .exportStems, .exportTranscript, .copy, .cut, .cutSelectedTracks, .saveAsTemplate, .addToBin,
            .addToFavorites:
            model.drafts["t1"] = "Ana"
        }
    }

    /// Runs `reader` and gives the names, or the clip gains, in what it makes. `typing` runs while the
    /// panel or the sheet of `reader` waits for its answer.
    func output(
        of reader: NameReader, _ app: AppDelegate, _ model: SessionWindow, _ studio: Studio,
        typing: @escaping @MainActor () -> Void = {}
    ) async throws -> [String] {
        let out = folder.url.appending(path: "out.m4a")
        switch reader {
        case .export, .exportSelection:
            let options = ExportOptions(format: .aac(.k128), layout: .mono, rate: .session)
            app.chooseExport = { _, _, _, _, _, _, done in
                typing()
                done(ExportTarget(url: out, options: options, confirmed: nil))
            }
            let command: TimelineCommand = reader == .export ? .export : .exportSelection
            model.run(command)
            await until("the export ends") { model.exportReport != nil }
            return try await chapterTitles(of: out)
        case .exportPresets:
            let name = try PresetName("Feed")
            let options = try PresetOptions(format: .aac(.k128), layout: .mono, rate: .session, loudness: nil)
            try studio.edit(ripple: false) { s throws(SessionError) in
                try s.setExportPreset(ExportPreset(name: name, options: options))
            }
            model.run(.exportPresets)
            await until("the preset sheet shows") { model.presetSheet != nil }
            let sheet = try #require(model.presetSheet)
            sheet.target = PresetFolder(folder: folder.url, prefix: "show")
            sheet.checked = [.session(name)]
            typing()
            model.runPresets()
            await until("the set ends") { model.exportSet != nil }
            return try await chapterTitles(of: try #require(model.exportSet?.files.first))
        case .exportChapters:
            let json = folder.url.appending(path: "out.json")
            app.chooseChaptersExport = { _, _, _, done in done(ChaptersTarget(url: json, confirmed: nil)) }
            model.run(.exportChapters)
            await until("the file is written") { FileManager.default.fileExists(atPath: json.path) }
            let file = try JSONSerialization.jsonObject(with: Data(contentsOf: json)) as? [String: Any]
            return try #require(file?["chapters"] as? [[String: Any]]).compactMap { $0["title"] as? String }
        case .exportStems:
            let stems = folder.url.appending(path: "Stems")
            let options = StemOptions(format: .wav(.bits16), layout: .mono, rate: .session)
            app.chooseStemsExport = { _, _, _, _, _, done in
                typing()
                done(StemsTarget(folder: stems, grouping: .track, options: options))
            }
            model.run(.exportStems)
            await until("the stem export ends") { model.stemsShown != nil }
            return try FileManager.default.contentsOfDirectory(atPath: stems.path)
        case .exportTranscript:
            let talk = try TranscriptFile(data: Data(#"{"words":[{"word":"Hello.","start":1,"end":2}]}"#.utf8))
            try studio.edit(ripple: false) { s throws(SessionError) in
                _ = try s.importTranscript(talk, name: "Talk", track: "t1", at: 0)
            }
            let file = folder.url.appending(path: "out.txt")
            app.chooseTranscriptExport = { _, _, _, _, done in
                typing()
                done(TranscriptTarget(url: file, form: .text, transcript: nil, speakers: true))
            }
            model.run(.exportTranscript)
            await until("the file is written") { FileManager.default.fileExists(atPath: file.path) }
            return try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
        case .copy, .cut, .cutSelectedTracks:
            let command: TimelineCommand = reader == .copy ? .copy : reader == .cut ? .cut : .cutSelectedTracks
            model.run(command)
            return try #require(app.clipboard).excerpt.lanes.map(\.name)
        case .saveAsTemplate:
            app.templatePanels.chooseName = { _, _, done in
                typing()
                done("Show")
            }
            await model.saveAsTemplate()
            let template = folder.url.appending(path: "Dirigible/Templates/Show.dirigible")
            return try Session(contentsOf: template).tracks.map(\.name)
        case .addToBin:
            model.addToBin(nil)
            return try #require(studio.session.bins.first?.items.first).lanes.map(\.name)
        case .addToFavorites:
            model.addToFavorites()
            await until("the add ends") { model.importJob == nil }
            return try #require(app.favorites.bins.first?.items.first).lanes.map(\.name)
        case .pasteFromBins:
            let excerpt = try studio.session.excerpt(of: 0..<48_000, on: ["t1"])
            let item = try studio.edit(ripple: false) { s throws(SessionError) -> BinItemID in
                let bin = try s.addBin(named: "Bin")
                return try s.addItem(excerpt, named: "Sting", to: bin)
            }
            await studio.perform(.seek(.frame(240_000)))
            model.perform(.paste, on: .session(item))
            return try #require(studio.session.track("t1")).clips.map { "\($0.gain.dB)" }
        }
    }

    @Test(arguments: NameReader.allCases) func eachNameReaderUsesTheTypedText(_ reader: NameReader) async throws {
        let app = commandApp()
        let (model, studio) = try await openForCommands(app)
        type(for: reader, model)

        let made = try await output(of: reader, app, model, studio)

        #expect(made == reader.expected, "alert: \(String(describing: model.alert))")
        await app.closeAsQuit()
    }

    @Test(arguments: [NameReader.export, .exportStems, .exportTranscript, .exportPresets, .saveAsTemplate])
    func aTextTypedWhileThePanelWaitsIsInTheFile(_ reader: NameReader) async throws {
        let app = commandApp()
        let (model, studio) = try await openForCommands(app)

        let made = try await output(of: reader, app, model, studio) { type(for: reader, model) }

        #expect(made == reader.expected, "alert: \(String(describing: model.alert))")
        await app.closeAsQuit()
    }

    /// The near input of C8: a command that reads no name leaves an open rename and its text alone.
    @Test func aZoomKeepsTheRenameOpen() async throws {
        let (model, studio) = try await openForCommands(app)
        type(for: .export, model)
        let open = try #require(model.leadingPane.rowEdit)
        model.drafts["t1"] = "Ana"

        model.run(.zoomIn)

        #expect(model.leadingPane.rowEdit == open && model.drafts["t1"] == "Ana")
        #expect(studio.session.markers["h1"]?.name == "Old" && studio.session.track("t1")?.name == "T1")
        await model.close()
    }
}

/// The chapter titles of an M4A file, in the order of the file.
private func chapterTitles(of url: URL) async throws -> [String] {
    var titles: [String] = []
    let groups = try await AVURLAsset(url: url).loadChapterMetadataGroups(
        withTitleLocale: Locale(identifier: "en"), containingItemsWithCommonKeys: [])
    for item in groups.flatMap(\.items) where item.commonKey == .commonKeyTitle {
        if let title = try await item.load(.stringValue) { titles.append(title) }
    }
    return titles
}
