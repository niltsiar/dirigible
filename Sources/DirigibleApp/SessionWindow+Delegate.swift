import AppKit
import DirigibleAudio

/// What asked for the close of a session window: the `via` field of the `close-begin` line. A click
/// on the close button gives a left mouse up, Command-W a key down, and an accessibility press of
/// the button or of File > Close no event.
enum CloseTrigger: String {
    case pointer, key, other

    init(_ event: NSEvent?) {
        switch event?.type {
        case .leftMouseDown, .leftMouseUp: self = .pointer
        case .keyDown: self = .key
        default: self = .other
        }
    }
}

extension SessionWindow: NSWindowDelegate {
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // `NSApp` stays nil until something makes it, so a window of a test has no event.
        requestClose(via: CloseTrigger(NSApp?.currentEvent))
        return false
    }

    /// The close button and Close: during a take, ask first. The grant ends before the question, as at a Quit.
    func requestClose(via trigger: CloseTrigger) {
        if case .closing = phase { return }
        if isTakeRunning {
            endGrant()
            takeCloseTrigger = trigger
            alert = .confirmStopAndClose
            return
        }
        Task { await close(via: trigger) }
    }

    /// "Close Recording?": Stop and Close, with the trigger of the request that asked.
    func confirmStopAndClose() async {
        await close(via: takeCloseTrigger)
    }

    /// "Close anyway?": Close.
    func closeAnyway() {
        alert = nil
        finishClose()
    }

    /// A focus reads the device list again, so a channel change of a present device shows, and
    /// checks the media, so a file that the user put back shows (decision 0016). It loads the
    /// peaks again, because a WAV can change outside the app (decision 0017).
    func windowDidBecomeKey(_ notification: Notification) {
        app?.key = self
        chrome?.refreshRecordTime()
        deviceList.changed()
        refreshApps()
        if case .open(let studio) = phase { studio.loadPeaks() }
        Task { await idleStudio?.checkMedia() }
    }

    func windowDidResignKey(_ notification: Notification) {
        if app?.key === self { app?.key = nil }
    }
}
