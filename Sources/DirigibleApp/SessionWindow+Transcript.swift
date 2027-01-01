import AppKit
import DirigibleAudio
import DirigibleCore
import DirigibleTimeline
import Observation

/// The state of the Transcript pane that the window keeps (decision 0023).
@Observable @MainActor final class TranscriptFollow {
    /// True from View > Show Transcript until the pane has the focus. The pane may not exist yet.
    var focusRequest = false
    /// The banner of the last Import Transcript.
    var importReport: TranscriptImportShown?
    @ObservationIgnored var importPresses = 0
    /// True while the pane keeps the current unit about one third from the top (P4, P18).
    var isOn = true
    /// The top of the visible text when the pane left the window, for the next pane (P4).
    @ObservationIgnored var scrollOrigin: Double?
    /// The pane that shows, held weakly so a removed pane and its text are freed (P4).
    @ObservationIgnored weak var pane: TranscriptTextView?
    /// True while the text of the pane has words for Correct Words.
    var canCorrect = false
}

/// The row under the text of the pane, and the range that it is for. The window keeps them, because a tab change makes
/// a new pane. It is a value of its own, so a new text does not run the body of the pane.
@Observable @MainActor final class TranscriptLost {
    /// The range that the pane wrote. It stays after a click in the text, because Cut still takes it.
    struct OwnRange {
        let marks: Marks
        /// The selected words of each track, and the words of a correction before and after it, so the row is right after
        /// an Undo. They have no clip, because an edit can put a word under another one.
        var words: [TrackID: Set<WordID>]
        /// True until VoiceOver reads the row for a selection of the user.
        var speaks: Bool
    }

    /// The range for the row, or nil when another writer has the range.
    @ObservationIgnored var ownRange: OwnRange?
    /// The last count of the words, also when an earlier pane started it.
    @ObservationIgnored var count: Task<Void, Never>?
    /// True with words on two tracks or more, also while the row is empty, so a selection moves no text.
    var isShown = false
    /// The other words that Cut removes, or empty: "Guest (4): yes and then we".
    var words = ""
    var line: String { words.isEmpty ? "" : String(format: text(.transcriptCutAlso), words) }
    @ObservationIgnored var text: (L10n) -> String = { $0.text }
    /// Medium, so VoiceOver ends the word count first.
    @ObservationIgnored var announce: (String) -> Void = { postAnnouncement($0, priority: .medium) }

    /// Adds the other form of corrected words to the range that has each of `words`. Another range does not name them.
    func add(_ other: Set<WordID>, to words: Set<WordID>, on track: TrackID) {
        guard ownRange?.words[track]?.isSuperset(of: words) == true else { return }
        ownRange?.words[track]?.formUnion(other)
    }
}

extension SessionWindow {
    /// True while the inspector shows the Transcript tab.
    var showsTranscript: Bool { showsInspector && inspectorTab == .transcript }

    /// View > Show Transcript (P1, Shift-Command-T): shows the inspector at the Transcript tab and
    /// gives the focus to the pane. A refused Episode draft keeps the Episode tab.
    func showTranscript() {
        if openTranscriptTab() { transcriptFollow.focusRequest = true }
    }

    /// Shows the inspector at the Transcript tab. False when a refused Episode draft keeps the Episode tab.
    func openTranscriptTab() -> Bool {
        guard studio != nil else { return false }
        selectInspectorTab(.transcript)
        guard inspectorTab == .transcript else { return false }
        if !showsInspector { toggleInspector() }
        return true
    }

    /// The display tick: marks the units that hold `frame` in the pane, when it shows (P4).
    func transcriptTick(frame: Frames) { transcriptFollow.pane?.highlight(frame: frame) }

    /// The Follow Playhead toggle and View item (P18).
    func toggleTranscriptFollow() {
        transcriptFollow.isOn.toggle()
        if transcriptFollow.isOn { transcriptFollow.pane?.scrollToCurrent() }
    }

    /// A play start or a seek turns the follow on (P4).
    func resumeTranscriptFollow() {
        guard !transcriptFollow.isOn else { return }
        toggleTranscriptFollow()
    }

    /// True for a command that seeks, or that starts a play from a stopped play.
    func startsOrSeeks(_ command: TransportCommand) -> Bool {
        switch command {
        case .seek: true
        case .pause, .stopAndReturn: false
        case .playStop, .forward, .reverse, .slowForward, .slowReverse: studio?.playback == .stopped
        }
    }

    /// The View item: Hide Transcript hides the inspector while the Transcript tab shows.
    func toggleTranscript() {
        if showsTranscript { toggleInspector() } else { showTranscript() }
    }
}

extension AppDelegate {
    /// The check mark and the state of View > Follow Playhead in Transcript for the key window.
    var transcriptFollowItem: (checked: Bool, enabled: Bool) {
        let shown = key?.showsInspector == true && key?.inspectorTab == .transcript
        return (key?.transcriptFollow.isOn == true, shown)
    }

    /// The title and the state of View > Show/Hide Transcript for the key window.
    var transcriptItem: (title: L10n, enabled: Bool) { transcriptItem(for: key) }

    func transcriptItem(for model: SessionWindow?) -> (title: L10n, enabled: Bool) {
        let shown = model?.showsInspector == true && model?.inspectorTab == .transcript
        return (shown ? .menuViewTranscriptHide : .menuViewTranscriptShow, model?.studio != nil)
    }
}
