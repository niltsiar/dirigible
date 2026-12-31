import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// An edit of the window: a timeline command, or a control or a drag with no command.
enum WindowEdit: Hashable, Sendable {
    enum Control: CaseIterable {
        case cutClips, deleteRow, deleteBin, deleteBinItem, renameRow, timeOfARow
        case addTrack, addCallTracks, follow, addToBin, newBin, savePreset
        case moveClip, moveClips, moveFlag, trimClip
        case agentSplit
    }

    case command(TimelineCommand)
    case control(Control)

    static let all = TimelineCommand.allCases.map(Self.command) + Control.allCases.map(Self.control)
}

/// A session with no window of its own, at the playhead 36,000. Track t1 has the clip R, a render. Track t2 has the
/// clips P and P@72000, which touch, and Q after a gap. The marker m1 is the current marker, and bin1 has item1.
@MainActor struct EditBench {
    typealias Run = @MainActor (EditBench) async throws -> Void

    static let range = Selection.range(Marks(inPoint: 24_000, outPoint: 96_000, tracks: ["t2"]))

    let model: SessionWindow
    let studio: Studio
    let folder: URL

    static func open(_ app: AppDelegate, in folder: URL) async throws -> EditBench {
        let package = try await RestoreOriginalWindowTests.renderedPackage(in: folder)
        let (model, studio) = try await timelineModel(package, app: app)
        app.reveal = { _ in }
        model.beep = {}
        model.deviceList = DeviceList(read: { [] })
        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.splitClips(at: [72_000], on: ["t2"])
            try s.place(Clip(id: "Q", file: "g", start: 200_000, offset: 0, length: 48_000), on: "t2")
            try s.setGain(Gain(dB: 3)!, track: "t2")
            try s.setMarker(Marker(id: "m1", name: "Marker 1", position: 100_000, kind: .marker))
            try s.addBin("bin1", named: "Music")
            try s.addItem(try s.excerpt(of: 0..<72_000, on: ["t2"]), named: "Jingle", to: "bin1", id: "item1")
        }
        await studio.perform(.seek(.frame(36_000)))
        return EditBench(model: model, studio: studio, folder: folder)
    }

    func run(_ command: TimelineCommand, on selection: Selection) {
        model.timeline.selection = selection
        model.timeline.marker = "m1"
        model.run(command)
    }

    /// Drags in the lanes at 512 frames per point. The lane of t1 is at y 0 to 100.
    func drag(x: Double, by dx: Double) throws {
        let (window, view) = standaloneLanes(model, studio)
        defer { window.close() }
        try laneMouse(.leftMouseDown, x, 10, in: view)
        try laneMouse(.leftMouseDragged, x + dx, 10, in: view)
        try laneMouse(.leftMouseUp, x + dx, 10, in: view)
    }

    func dragFlag(x: Double, by dx: Double) throws {
        let (window, view) = standaloneLanes(model, studio)
        defer { window.close() }
        view.ruler.mouseDown(with: try rulerMouse(.leftMouseDown, x, 10, in: view))
        view.ruler.mouseDragged(with: try rulerMouse(.leftMouseDragged, x + dx, 10, in: view))
        view.ruler.mouseUp(with: try rulerMouse(.leftMouseUp, x + dx, 10, in: view))
    }

    /// The title of the Undo or the Redo item, or nil when the item is off.
    func title(redo: Bool) -> String? {
        let action = redo ? #selector(UndoRoutingWindow.redo(_:)) : #selector(UndoRoutingWindow.undo(_:))
        let item = NSMenuItem(title: "", action: action, keyEquivalent: "")
        return UndoRoute(firstResponder: nil, model: model).validate(item) == true ? item.title : nil
    }
}

extension UndoRoutingTests {
    /// What Undo shows after an edit.
    enum Entry {
        case noEntry(EditBench.Run)
        /// The plain title.
        case plain(EditBench.Run)
        /// The edit runs in the studio: `eachStudioEditHasItsName` has its row.
        case studio
        /// The macOS pattern around the title of the command.
        case named(L10n, EditBench.Run)
        case agent(String, EditBench.Run)
    }

    static func entry(of edit: WindowEdit) -> Entry {
        switch edit {
        case .command(let command): entry(of: command)
        case .control(let control): entry(of: control)
        }
    }

    /// With no `default`, so a new command fails the build until it has a group.
    static func entry(of command: TimelineCommand) -> Entry {
        func run(_ selection: Selection = EditBench.range) -> EditBench.Run {
            { bench in bench.run(command, on: selection) }
        }
        switch command {
        case .zoomIn, .zoomOut, .zoomToSession, .zoomToSelection, .zoomBack, .zoomForward, .pagePrevious, .pageNext,
            .toggleFollow, .tallerTracks, .shorterTracks, .fitTracks, .waveformZoomIn, .waveformZoomOut,
            .waveformZoomReset:
            return .noEntry(run())
        case .setIn, .setOut, .deselectAll, .selectAll, .copy, .markerInfo, .previousMarker, .nextMarker,
            .previousGainPoint, .nextGainPoint, .showInFinder, .episodeInfo, .showEffects, .useAsVoiceReference:
            return .noEntry(run())
        case .export, .exportSelection, .exportChapters, .exportStems, .exportPresets, .exportTranscript:
            return .noEntry(run())
        case .muteTracks, .soloTracks, .raiseVolume, .lowerVolume, .resetVolume: return .plain(run())
        case .paste, .insert, .replace, .fill, .importAudio, .importSession, .autoLevel, .autoLevelPerTrack,
            .levelOverTime, .removeLevelOverTime, .duck, .splitStereo, .reduceNoise, .repairSound, .reduceBleed,
            .transcribe, .findSilences, .syncClip:
            return .studio
        case .cut: return .named(.menuEditCut, run())
        case .cutSelectedTracks: return .named(.menuEditCutSelectedTracks, run())
        case .delete: return .named(.menuEditDelete, run())
        case .deleteCloseGap: return .named(.menuEditDeleteCloseGap, run())
        case .deleteCloseGapSelectedTracks: return .named(.menuEditDeleteCloseGapSelectedTracks, run())
        case .duplicate: return .named(.menuEditDuplicate, run())
        case .split: return .named(.menuEditSplit, run())
        case .nudgeLeft: return .named(.menuEditNudgeLeft, run(set("Q")))
        case .nudgeRight: return .named(.menuEditNudgeRight, run(set("Q")))
        case .fade: return .named(.menuEditFade, run(set("R")))
        case .heal: return .named(.menuEditHeal, run())
        case .duckSelection: return .named(.menuEditDuckSelection, run())
        case .closeGaps: return .named(.menuEditCloseGaps, run(set("P@72000", "Q")))
        case .rollToPlayhead: return .named(.menuEditRollToPlayhead, run())
        case .slipLeft: return .named(.menuEditSlipContentLeft, run(set("R")))
        case .slipRight: return .named(.menuEditSlipContentRight, run(set("R")))
        case .addGainPoint: return .named(.menuEditAddGainPoint, run())
        case .addMarker: return .named(.menuMarkersAdd, run())
        case .addChapter: return .named(.menuMarkersAddChapter, run())
        case .moveMarker: return .named(.menuMarkersMove, run())
        case .deleteMarker: return .named(.menuMarkersDelete, run())
        case .restoreOriginal: return .named(.menuToolsRestoreOriginal, run(set("R")))
        case .renameTrack:
            return .named(.menuTrackRename) { bench in
                bench.model.drafts["t1"] = "Ana"
                bench.model.commitName("t1")
            }
        case .removeTrack: return .named(.menuTrackRemove) { $0.model.confirmRemoveTracks(["t1"]) }
        case .importTranscript:
            return .named(.menuFileImportTranscript) { bench in
                let url = bench.folder.appending(path: "episode.json")
                try Data(#"{"words":[{"word":" Hello","start":0.5,"end":1}]}"#.utf8).write(to: url)
                bench.model.importTranscript(from: url, track: "t2")
                await bench.model.importJob?.task?.value
            }
        }
    }

    static func entry(of control: WindowEdit.Control) -> Entry {
        switch control {
        case .cutClips: return .named(.menuEditCut) { $0.run(.cut, on: set("P")) }
        case .deleteRow: return .named(.menuEditDelete) { $0.model.removeIndexRows([.marker("m1")]) }
        case .deleteBin: return .named(.menuEditDelete) { $0.model.removeBin("bin1") }
        case .deleteBinItem: return .named(.menuEditDelete) { $0.model.removeBinItem("item1") }
        case .renameRow:
            return .named(.binsRename) { $0.model.saveRowEdit(.init(marker: "m1", text: "Intro", shown: "Marker 1")) }
        case .timeOfARow:
            return .plain { $0.model.saveRowEdit(.init(marker: "m1", field: .start, text: "3", shown: "2")) }
        case .addTrack: return .named(.menuTrackAdd) { $0.model.addTrack() }
        case .addCallTracks: return .named(.menuTrackAddCall) { $0.model.addCallTracks(app: nil) }
        case .follow: return .named(.menuTrackFollowRipples) { $0.model.setFollowTrack(true, tracks: ["t2"]) }
        case .addToBin:
            return .named(.menuEditAddToBin) { bench in
                bench.model.timeline.selection = EditBench.range
                bench.model.addToBin("bin1")
            }
        case .newBin: return .named(.binsNew) { $0.model.newBin() }
        case .savePreset:
            return .named(.exportPresetsSaveAs) { bench in
                let options = ExportOptions(format: .mp3(.k96), layout: .mono, rate: .session, loudness: nil)
                #expect(bench.model.savePreset(options, name: "Show", undoName: .savePreset) == nil)
            }
        case .moveClip: return .named(.undoNameMove) { try $0.drag(x: 100, by: 40) }
        case .moveClips:
            return .named(.undoNameMove) { bench in
                bench.model.timeline.selection = set("R", "P")
                try bench.drag(x: 100, by: 40)
            }
        case .moveFlag: return .named(.undoNameMove) { try $0.dragFlag(x: 196, by: 40) }
        // The end of R is at x 281.
        case .trimClip: return .plain { try $0.drag(x: 279, by: -40) }
        case .agentSplit:
            return .agent("Claude Code") { bench in
                let agent = AgentName(title: "Claude Code", clientName: "claude-code")
                try bench.studio.edit(ripple: false, agent: agent, name: .split) { s throws(SessionError) in
                    _ = try s.splitClips(at: [36_000], on: ["t1"])
                }
            }
        }
    }

    @Test(.serialized, arguments: WindowEdit.all) func eachEditHasItsName(_ edit: WindowEdit) async throws {
        let system = UndoManager()
        let (run, undo, redo): (EditBench.Run, String?, String?)
        switch Self.entry(of: edit) {
        case .noEntry(let body): (run, undo, redo) = (body, nil, nil)
        case .studio: return
        case .plain(let body): (run, undo, redo) = (body, system.undoMenuItemTitle, system.redoMenuItemTitle)
        case .named(let title, let body):
            run = body
            undo = system.undoMenuTitle(forUndoActionName: title.text)
            redo = system.redoMenuTitle(forUndoActionName: title.text)
        case .agent(let name, let body):
            (run, undo, redo) = (body, L10n.undoAgent.format(name), L10n.redoAgent.format(name))
        }
        let bench = try await EditBench.open(app, in: folder.url)
        let revision = bench.studio.sessionRevision

        try await run(bench)
        // The main actor runs its tasks in order, so the tasks that the command started ran.
        await Task { @MainActor in }.value

        guard let undo, let redo else {
            #expect(bench.studio.sessionRevision == revision, "the command makes an undo entry")
            return await bench.model.close()
        }
        #expect(bench.studio.sessionRevision == revision + 1, "not one undo entry")
        #expect(bench.title(redo: false) == undo)
        bench.model.undo()
        #expect(bench.title(redo: true) == redo)
        await bench.model.close()
    }

    /// The titles of the menus end in an ellipsis, with a space before it in some tables.
    @Test func noNameHasAnEllipsis() throws {
        for language in AppLanguage.allCases.map(\.rawValue) {
            let table = try stringsTable(language)
            for name in History.Name.allCases {
                let title = name.menuTitle(redo: false) { table[$0.rawValue] ?? "" }
                let clean = title.firstMatch(of: /\s(\s|$)|\u{2026}/) == nil
                #expect(clean, "\(language): \(title)")
            }
        }
    }
}
