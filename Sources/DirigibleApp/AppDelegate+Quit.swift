import AppKit
import DirigibleAudio

extension AppDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// During a take, one question. A refused draft or correction stops Quit, as it stops Close. Then the
    /// takes of all windows end. Quit saves the typed texts, and it waits for the Favorites edits for
    /// `copyWaitLimit` at most (decision 0081). The windows take input in that wait, so they settle after
    /// it. While a copy writer of the app writes, also with no window open, Quit asks again after each Wait
    /// of `copyWaitLimit`. A writer that missed the stop limit gives one more question, and so does a
    /// window whose last save still failed.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        beginQuit()
        for window in windows.values { window.closeConsent() }
        let writing = secondCopyWriters.count > 0 || !lateWriters.names.isEmpty || favorites.openEdits > 0
        guard !windows.isEmpty || writing else { return .terminateNow }
        if windows.values.contains(where: \.isTakeRunning),
            !confirmQuit(L10n.alertQuitRecording.text, L10n.alertQuitRecordingConfirm.text, false)
        {
            cancelQuit()
            return .terminateCancel
        }
        let held = windows.values.first {
            $0.holdsRefusedEpisode() || $0.holdsRefusedMarker() || $0.holdsRefusedCorrection()
        }
        if let held {
            cancelQuit()
            held.window?.makeKeyAndOrderFront(nil)
            held.transcriptCorrection?.popover?.focus()
            return .terminateCancel
        }
        // After the cancel gates and before the settle: no agent edit can come after its window
        // settles (decision 0046).
        agents.stop()
        let open = Array(windows.values)
        Task {
            // All takes first: a settle can wait for ever for a job on a disk that hangs.
            let takes = open.map { window in
                Task {
                    // The window follows these requests, and the end of the take would start its monitor again.
                    window.monitoring = false
                    window.listened = []
                    await window.studio?.endTake()
                }
            }
            for take in takes { await take.value }
            for window in open { window.commitDrafts() }
            await waitToLimit { favorites.openEdits > 0 }
            for window in open { await window.settle() }
            // The settle waits for a copy at most the stop limit. Quit now ends the copy queues.
            let writers = secondCopyWriters
            while writers.count > 0, confirmWaitForCopy() { await waitToLimit { writers.count > 0 } }
            while let studio = lateWrite(of: open) { await studio.writesEnded() }
            let failed = open.filter { $0.studio?.saveError != nil }.map {
                $0.url.deletingPathExtension().lastPathComponent
            }
            let message = L10n.alertQuitUnsaved.text + "\n\n" + failed.joined(separator: ", ")
            let late = lateWriters.names.joined(separator: ", ")
            let quit =
                (late.isEmpty
                    || confirmQuit(L10n.alertQuitLate.format(late), L10n.alertQuitUnsavedConfirm.text, true))
                && (failed.isEmpty || confirmQuit(message, L10n.alertQuitUnsavedConfirm.text, true))
            // A cancelled Quit: the settle started no peak pass (decision 0017).
            if !quit {
                cancelQuit()
                for window in open { window.studio?.loadPeaks() }
                startAgentsIfOn()
            }
            replyToTerminate(quit)
        }
        return .terminateLater
    }

    /// Only a Quit that goes on comes here, so a cancelled Quit writes no `app quit` line.
    /// The watchdog stops first, so no `hang` line comes after `app quit`.
    func applicationWillTerminate(_ notification: Notification) {
        watchdog?.stop()
        log.quit()
    }

    /// Opens the packages of `reopening`, except during a Quit.
    func openWaiting() {
        guard !terminating, !reopening.isEmpty else { return }
        let urls = reopening
        reopening = []
        Task { for url in urls { await open(url) } }
    }

    /// Saves the typed texts of `open`, and gives a studio whose package write has not ended. A window takes
    /// input after its settle, and nothing else waits for that save.
    private func lateWrite(of open: [SessionWindow]) -> Studio? {
        for window in open {
            window.commitDrafts()
            window.saveCorrection()
        }
        return open.lazy.compactMap(\.studio).first(where: \.isWriting)
    }

    /// Returns when `busy` is false, or after `copyWaitLimit`.
    private func waitToLimit(while busy: () -> Bool) async {
        let end = ContinuousClock.now + copyWaitLimit
        while busy(), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(50)) }
    }
}

/// A Quit question: the action button, then Cancel with Esc in each language (NSAlert gives Esc
/// only to the title "Cancel"). Stop and Quit takes Return. After a failed save, Quit takes no
/// Return: one key must not drop edits that Undo cannot give back (decision 0014).
@MainActor func quitQuestion(_ message: String, button: String, unsaved: Bool) -> NSAlert {
    let alert = NSAlert()
    alert.messageText = message
    let action = alert.addButton(withTitle: button)
    alert.addButton(withTitle: L10n.alertCancel.text).keyEquivalent = "\u{1b}"
    if unsaved {
        action.keyEquivalent = ""
        action.hasDestructiveAction = true
    }
    return alert
}

/// The message says that the copy writes, and the detail says what Quit Now costs. Wait takes Return.
/// Quit Now has no key: one key must not cut the end of a copy.
@MainActor func copyQuestion() -> NSAlert {
    let alert = NSAlert()
    alert.messageText = L10n.secondCopyQuit.text
    alert.informativeText = L10n.secondCopyQuitDetail.text
    alert.addButton(withTitle: L10n.secondCopyQuitWait.text)
    alert.addButton(withTitle: L10n.secondCopyQuitNow.text).hasDestructiveAction = true
    return alert
}
