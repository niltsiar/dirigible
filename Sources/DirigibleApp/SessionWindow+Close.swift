import AppKit
import DirigibleAudio

/// The close and the quit of a session window.
extension SessionWindow {
    /// Waits for the open, stops a take, and waits for every write. When the last save failed,
    /// it asks before it closes. Each close that starts writes `close-begin` and, at its end,
    /// `close-end` or `close-cancel` (decision 0059).
    func close(via trigger: CloseTrigger) async {
        if holdsRefusedEpisode() { return }
        commitDrafts()
        alert = nil
        unusedFiles = nil
        denoiseDraft = nil
        repairDraft = nil
        debleedDraft = nil
        cancelTranscribeSheet()
        closeConsent()
        switch phase {
        case .closing, .closed: return
        case .failed:
            beginCloseSpan(via: trigger)
            finishClose()
            return
        case .opening, .open:
            beginCloseSpan(via: trigger)
            phase = .closing(studio)
        }
        await opening?.value
        guard case .closing(let studio) = phase else { return }
        if let studio {
            // `settle` empties the monitor and listen requests, so the toggles go off too.
            monitoring = false
            listened = []
            let before = lateWriter
            await studio.settle()
            // Only the window can offer Retry Finalize, so the close that found the writer keeps it.
            if let late = lateWriter, late != before {
                cancelUnsavedClose()
                alert = .error(.writerDidNotStop(late))
                return
            }
            if studio.saveError != nil {
                alert = .confirmUnsavedClose
                return
            }
        }
        finishClose()
    }

    /// The writer that missed the stop limit: its last audio can be in memory only (decision 0030).
    var lateWriter: String? {
        if case .writerDidNotStop(let name)? = studio?.takeError { name } else { nil }
    }

    /// "Close anyway?": Cancel. The window stays open with the same studio, which keeps its lock.
    /// The close settle started no peak pass, so the files of a finalized take get their peaks now (0017).
    func cancelUnsavedClose() {
        alert = nil
        guard case .closing(let studio?) = phase else { return }
        closeSpan?.end("close-cancel", ["window": closeWindow])
        closeSpan = nil
        phase = .open(studio)
        studio.loadPeaks()
    }

    /// The `window` field pairs the lines of two closes that overlap: an opaque number of this launch.
    private var closeWindow: DiagnosticValue { .number(Int64(window?.windowNumber ?? 0)) }

    private func beginCloseSpan(via trigger: CloseTrigger) {
        closeSpan = app?.log.begin(.session, "close-begin", ["window": closeWindow, "via": .text(trigger.rawValue)])
    }

    /// Ends the span of `finishClose()`. `save` is the state of the last session save: `failed` after
    /// Close Anyway, `none` with no studio.
    func endCloseSpan() {
        guard let span = closeSpan else { return }
        closeSpan = nil
        var save = "none"
        if case .closing(let studio?) = phase { save = studio.saveError == nil ? "ok" : "failed" }
        span.end("close-end", ["window": closeWindow, "save": .text(save)])
    }

    /// For Quit: waits for the open, turns the monitor off, stops a take, and waits for every write.
    func settle() async {
        closeConsent()
        await opening?.value
        commitDrafts()
        monitoring = false
        listened = []
        await studio?.settle()
    }
}
