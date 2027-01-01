import AppKit
import DirigibleCore
import DirigibleTimeline

enum UndoTarget: Equatable {
    /// The typing in a focused text field. The `UndoManager` of the field editor has it: a
    /// SwiftUI text field gives the editor one that is not the window `UndoManager`.
    case text
    /// A session edit: `Studio` keeps the history.
    case session
}

/// A focused text field makes the field editor (an `NSText`) the first responder. The read-only
/// text of the Transcript tab is not text for the keys: each key with a menu item acts as in the
/// lanes, except Shift-Left, Shift-Right, Command-F, and Return in a header or on words (0016, 0023).
func undoTarget(firstResponder: NSResponder?) -> UndoTarget {
    firstResponder is NSText && !(firstResponder is TranscriptTextView) ? .text : .session
}

/// Undo and Redo for a window with `firstResponder`: the edits, and the state and the title of the
/// two menu items. The Studio history never enters an `UndoManager`, so a text undo and a session undo
/// cannot mix.
@MainActor struct UndoRoute {
    let firstResponder: NSResponder?
    let model: SessionWindow?

    func undo() {
        switch undoTarget(firstResponder: firstResponder) {
        case .text: firstResponder?.undoManager?.undo()
        case .session: model?.undo()
        }
    }

    func redo() {
        switch undoTarget(firstResponder: firstResponder) {
        case .text: firstResponder?.undoManager?.redo()
        case .session: model?.redo()
        }
    }

    /// Sets the title of the Undo or the Redo item and gives its state. Nil for each other item.
    func validate(_ menuItem: NSMenuItem) -> Bool? {
        let text = undoTarget(firstResponder: firstResponder) == .text
        let studio = text ? nil : model?.studio
        switch menuItem.action {
        case #selector(UndoRoutingWindow.undo(_:)):
            menuItem.title = title(studio?.undoAgent, studio?.undoName, redo: false)
            // The SwiftUI item gives VoiceOver its own label, not the title: the label carries the title.
            menuItem.setAccessibilityLabel(menuItem.title)
            return text ? firstResponder?.undoManager?.canUndo == true : model?.canUndo == true
        case #selector(UndoRoutingWindow.redo(_:)):
            menuItem.title = title(studio?.redoAgent, studio?.redoName, redo: true)
            menuItem.setAccessibilityLabel(menuItem.title)
            return text ? firstResponder?.undoManager?.canRedo == true : model?.canRedo == true
        default: return nil
        }
    }

    /// "Undo <name> Edit" after an agent edit (C11), "Undo Agent Edit" for an agent with no valid
    /// name, the title of `History.Name` after a user edit that has one, else the plain title of the
    /// system.
    private func title(_ agent: AgentName?, _ name: History.Name?, redo: Bool) -> String {
        switch (agent, agent?.name) {
        case (nil, _):
            name?.menuTitle(redo: redo)
                ?? (redo ? UndoManager().redoMenuItemTitle : UndoManager().undoMenuItemTitle)
        case (_, let name?): (redo ? L10n.redoAgent : L10n.undoAgent).format(name)
        case (_, nil): (redo ? L10n.redoAgentUnnamed : L10n.undoAgentUnnamed).text
        }
    }
}

extension History.Name {
    /// The title of the Undo or the Redo item: the macOS pattern around the title of the command, with no
    /// ellipsis. A session import and a correction have their own texts.
    @MainActor func menuTitle(redo: Bool, text: (L10n) -> String = { $0.text }) -> String {
        let command: L10n
        switch self {
        case .importSession: return text(redo ? .redoImportSession : .undoImportSession)
        case .correctWords: return text(redo ? .redoCorrectWords : .undoCorrectWords)
        case .correctAllPlaces: command = .undoNameCorrectAll
        case .cut: command = .menuEditCut
        case .cutSelectedTracks: command = .menuEditCutSelectedTracks
        case .delete: command = .menuEditDelete
        case .deleteCloseGap: command = .menuEditDeleteCloseGap
        case .deleteCloseGapSelectedTracks: command = .menuEditDeleteCloseGapSelectedTracks
        case .duplicate: command = .menuEditDuplicate
        case .split: command = .menuEditSplit
        case .nudgeLeft: command = .menuEditNudgeLeft
        case .nudgeRight: command = .menuEditNudgeRight
        case .fade: command = .menuEditFade
        case .heal: command = .menuEditHeal
        case .duckSelection: command = .menuEditDuckSelection
        case .closeGaps: command = .menuEditCloseGaps
        case .roll: command = .menuEditRollToPlayhead
        case .slipLeft: command = .menuEditSlipContentLeft
        case .slipRight: command = .menuEditSlipContentRight
        case .addGainPoint: command = .menuEditAddGainPoint
        case .addMarker: command = .menuMarkersAdd
        case .addChapter: command = .menuMarkersAddChapter
        case .moveMarker: command = .menuMarkersMove
        case .deleteMarker: command = .menuMarkersDelete
        case .addTrack: command = .menuTrackAdd
        case .addCallTracks: command = .menuTrackAddCall
        case .removeTrack: command = .menuTrackRemove
        case .renameTrack: command = .menuTrackRename
        case .followInRipples: command = .menuTrackFollowRipples
        case .addToBin: command = .menuEditAddToBin
        case .newBin: command = .binsNew
        case .rename: command = .binsRename
        case .restoreOriginal: command = .menuToolsRestoreOriginal
        case .importTranscript: command = .menuFileImportTranscript
        case .savePreset: command = .exportPresetsSaveAs
        case .move: command = .undoNameMove
        case .autoLevel: command = .menuToolsLevel
        case .autoLevelPerTrack: command = .menuToolsLevelTrack
        case .levelOverTime: command = .menuToolsLevelOverTime
        case .removeLevelOverTime: command = .menuToolsRemoveLevelOverTime
        case .duck: command = .menuToolsDuck
        case .matchVoice: command = .menuTrackMatch
        case .syncClip: command = .menuToolsSyncClip
        case .findSilences: command = .menuToolsSilences
        case .splitStereo: command = .menuToolsSplitStereo
        case .reduceNoise: command = .menuToolsReduceNoise
        case .repairSound: command = .menuToolsRepairSound
        case .reduceBleed: command = .menuToolsReduceBleed
        case .importAudio: command = .menuFileImport
        case .paste: command = .menuEditPaste
        case .insert: command = .menuEditInsert
        case .replace: command = .menuEditReplace
        case .fill: command = .menuEditFill
        case .transcribe: command = .sheetTranscribeStart
        case .record: command = .menuRecordStart
        case .place: command = .menuUnplacedPlace
        }
        // German, for example, has a space before the ellipsis.
        let action = text(command).trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\u{2026}")))
        return redo
            ? UndoManager().redoMenuTitle(forUndoActionName: action)
            : UndoManager().undoMenuTitle(forUndoActionName: action)
    }
}

/// The session window. The default Undo and Redo items send `undo:` and `redo:` along the
/// responder chain (P12), and the window is on that chain also when it is the first responder
/// itself.
final class UndoRoutingWindow: NSWindow {
    weak var model: SessionWindow?

    private var route: UndoRoute { UndoRoute(firstResponder: firstResponder, model: model) }

    @objc func undo(_ sender: Any?) { route.undo() }
    @objc func redo(_ sender: Any?) { route.redo() }

    /// Select All with no text focused: the whole session on every track (decision 0017). A focused
    /// text field takes `selectAll:` before the window on the responder chain.
    @objc override func selectAll(_ sender: Any?) {
        model?.run(.selectAll)
    }

    /// Cut, Copy, Paste, and Delete with no text focused (decision 0018). A focused text field
    /// takes these selectors before the window on the responder chain (probe E3).
    @objc func cut(_ sender: Any?) { model?.run(.cut) }
    @objc func copy(_ sender: Any?) { model?.run(.copy) }
    @objc func paste(_ sender: Any?) { model?.run(.paste) }
    @objc func delete(_ sender: Any?) { model?.run(.delete) }

    /// Esc (decision 0017): with no text focused, the Marks empty. During a timeline gesture, Esc
    /// ends only the gesture (decision 0020), in order: an inspector drag, an index drag, a header drag, an overview
    /// drag (0025), a lane gesture. Then, during a pre-roll, Esc ends only the take, and the selection stays. There is
    /// no Esc menu item, so alerts and sheets keep the key.
    override func cancelOperation(_ sender: Any?) {
        switch undoTarget(firstResponder: firstResponder) {
        case .text: super.cancelOperation(sender)
        case .session:
            if model?.cancelInspectorDrag() == true { return }
            if model?.cancelIndexDrag() == true { return }
            if model?.timelineView?.headers.cancelDrag() == true { return }
            if model?.timelineView?.cancelOverview() == true { return }
            if model?.timelineView?.cancelGesture() == true { return }
            if model?.cancelPreRoll() == true { return }
            model?.run(.deselectAll)
        }
    }

    /// Command-= zooms in as Command-plus does (U1): on a US keyboard the item of Command-"+"
    /// needs Shift (probe K1). The Spanish Shift-0 gives "=" too, so an "=" with Shift does not zoom.
    /// Command-F with the focus in the Transcript tab goes to its find field: the key is also the key of Edit > Fade.
    /// Only the four modifier keys count: Caps Lock and the keypad flag do not change the key.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, let model, let key = event.charactersIgnoringModifiers?.lowercased(),
            event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command
        {
            if key == String(MenuKeys.zoomInEquals.key.character) {
                model.run(TimelineCommand.zoomIn)
                return true
            }
            if key == String(MenuKeys.findInTranscript.key.character), model.transcriptHasFocus {
                model.focusFind()
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    /// A mouse-down in the window is a click outside the popover of a correction: typed text applies first. The text
    /// view saves after its own click, because no point of the pane has a word from the save to the next build.
    override func sendEvent(_ event: NSEvent) {
        guard event.type == .leftMouseDown || event.type == .rightMouseDown else { return super.sendEvent(event) }
        if !(contentView?.hitTest(event.locationInWindow) is TranscriptTextView) { model?.clickOutsideCorrection() }
        super.sendEvent(event)
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        route.validate(menuItem) ?? super.validateMenuItem(menuItem)
    }
}

/// True when a plain transport key acts: the key window is a session window, and its first
/// responder is not text (decision 0016, plan gate 1 item 4).
@MainActor func takesTransportKeys(_ keyWindow: NSWindow?) -> Bool {
    keyWindow is UndoRoutingWindow && undoTarget(firstResponder: keyWindow?.firstResponder) == .session
}

/// A plain-key menu item takes its key also when it is disabled (probe K1). So each plain-key
/// action first calls this. When the key window does not take transport keys (a panel, an
/// alert, a focused text field), it gives the key-down to the first responder of that window,
/// which inserts it (probe K3), and returns true. With no key window, it returns false.
///
/// When no responder uses the key (the export progress sheet has no Return button), `NSWindow.keyDown`
/// routes it back to the menu item of the key, which calls this again. That call returns true and
/// forwards nothing, so the key ends there (run 2026-10-05-alert-return-hang).
@MainActor func forwardTypingKey(_ event: NSEvent, in keyWindow: NSWindow?) -> Bool {
    guard event.type == .keyDown, let keyWindow, !takesTransportKeys(keyWindow) else { return false }
    guard !forwardingKey else { return true }
    forwardingKey = true
    defer { forwardingKey = false }
    (keyWindow.firstResponder ?? keyWindow).keyDown(with: event)
    return true
}

/// True while `forwardTypingKey` gives a key-down to a window.
@MainActor private var forwardingKey = false
