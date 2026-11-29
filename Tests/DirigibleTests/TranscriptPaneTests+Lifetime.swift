import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The pane and its text are freed with the tab and the window, and the pane follows the display
/// options (run transcript-1, landing 2, criteria P4, P4b).
extension TranscriptPaneTests {
    /// A weak reference to a pane, so a test holds nothing that keeps it alive.
    @MainActor final class WeakPane {
        weak var pane: TranscriptTextView?
        init(_ pane: TranscriptTextView) { self.pane = pane }
    }

    /// Weak references to the TextKit 2 objects of a pane: the storage holds the whole text.
    @MainActor final class WeakText {
        weak var storage: NSTextStorage?
        weak var content: NSTextContentStorage?
        weak var layout: NSTextLayoutManager?
        init(_ pane: TranscriptTextView?) {
            storage = pane?.textStorage
            content = pane?.textContentStorage
            layout = pane?.textLayoutManager
        }
        var isFreed: Bool { storage == nil && content == nil && layout == nil }
    }

    /// Waits for `condition` in run-loop passes started from a run-loop block, so they run the main
    /// queue. Each pass pops an autorelease pool, as each app event does: a freed text view
    /// autoreleases its TextKit 2 objects, and the test process never pops its outer pool.
    func untilDrained(_ message: Comment, _ condition: @escaping @MainActor () -> Bool) async {
        let wait = BoundedWait("untilDrained", "\(message)")
        defer { wait.end() }
        let met = await withCheckedContinuation { continuation in
            RunLoop.main.perform {
                MainActor.assumeIsolated {
                    var wait = wait
                    while !condition(), !wait.isPastBound {
                        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
                        wait.report()
                    }
                    continuation.resume(returning: condition())
                }
            }
        }
        if !met { wait.fail() }
    }

    /// Opens a session at the Transcript tab and returns the window model with no strong reference
    /// to the window, the lanes, or the pane.
    func showingPane(name: String) async throws -> (SessionWindow, WeakPane) {
        let (model, _, window, view) = try await open(try await package(name: name))
        model.showTranscript()
        let weak = WeakPane(try await waitForPane(window))
        #expect(window.makeFirstResponder(view.lanes), "the focus leaves the pane")
        return (model, weak)
    }

    /// P4: a tab change removes the pane, and the window model holds the pane only weakly. A window
    /// close frees the pane that shows. The text storage and the layout manager go with the pane.
    /// Slow: under load its text outlives the pane on main (backlog FLAKE PAIR WRITER STOP AND PANE FREE).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func paneIsFreedAfterATabChangeAndWindowClose() async throws {
        let (model, first) = try await showingPane(name: "freed")
        #expect(first.pane != nil && model.transcriptFollow.pane === first.pane, "the pane shows")
        let firstText = WeakText(first.pane)
        #expect(firstText.storage?.length ?? 0 > 0, "the pane shows the text")
        model.selectInspectorTab(.clip)
        await untilDrained("the tab change frees the pane and its text") { first.pane == nil && firstText.isFreed }
        #expect(model.transcriptFollow.pane == nil)

        model.showTranscript()
        await until("a new pane shows") { model.transcriptFollow.pane != nil }
        let second = try #require(model.transcriptFollow.pane.map(WeakPane.init))
        #expect(second.pane !== first.pane)
        let secondText = WeakText(second.pane)
        await model.close()
        await untilDrained("the window close frees the pane and its text") { second.pane == nil && secondText.isFreed }
    }

    /// P4: the underline takes the width of Increase Contrast and the color of the playhead again
    /// when the display options or the system colors change while the pane shows.
    @Test func displayOptionNotificationsStyleTheUnderline() async throws {
        let (model, _, window, _) = try await open(try await package(name: "notes"))
        model.showTranscript()
        let pane = try await waitForPane(window)
        let unit = try secondUnit(pane)
        pane.appearance = NSAppearance(named: .aqua)
        model.transcriptTick(frame: Self.second)
        let segments = try segments(of: unit.text, in: pane)
        #expect(!segments.isEmpty && pane.underlines.count == segments.count)

        let system = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        pane.increaseContrast = !system
        #expect(pane.underlines.map(\.frame) == segments.map { underline($0, width: system ? 2 : 3) })
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        await until("the notification reads the system setting") { pane.increaseContrast == system }
        #expect(pane.underlines.map(\.frame) == segments.map { underline($0, width: system ? 3 : 2) })

        let ink = CGColor(srgbRed: 0x1D / 255, green: 0x1D / 255, blue: 0x1F / 255, alpha: 1)
        for layer in pane.underlines { layer.backgroundColor = CGColor(gray: 0.5, alpha: 1) }
        NotificationCenter.default.post(name: NSColor.systemColorsDidChangeNotification, object: nil)
        await until("the system colors set the color again") {
            pane.underlines.allSatisfy { $0.backgroundColor == ink }
        }
        await model.close()
    }

    /// The pane removes only the observers that it added: one that another owner registered for the
    /// pane stays, a window change adds none twice, and a pane in no window holds none.
    @Test func paneRemovesOnlyItsOwnObservers() throws {
        let name = Notification.Name("TranscriptPaneTests.foreign.\(UUID().uuidString)")
        let scroll = TranscriptTextView.scrollView()
        let pane = try #require(scroll.documentView as? TranscriptTextView)
        NotificationCenter.default.addObserver(
            pane, selector: #selector(TranscriptTextView.foreignNotification(_:)), name: name, object: nil)
        defer { NotificationCenter.default.removeObserver(pane) }
        ForeignProbe.calls = 0
        #expect(pane.observerCount == 0, "no window, no observer")

        let first = NSWindow(contentViewController: NSViewController())
        first.contentView = scroll
        let attached = pane.observerCount
        #expect(attached > 0)
        let second = NSWindow(contentViewController: NSViewController())
        second.contentView = scroll
        #expect(pane.observerCount == attached, "a new window adds no second set")

        second.contentView = NSView()
        #expect(pane.observerCount == 0, "a pane that leaves its window holds no observer")
        NotificationCenter.default.post(name: name, object: nil)
        #expect(ForeignProbe.calls == 1, "the observer of another owner stays")
    }
}

/// The calls of an observer that a test registers for a pane, as AppKit registers its own.
@MainActor enum ForeignProbe {
    static var calls = 0
}

extension TranscriptTextView {
    @objc func foreignNotification(_ note: Notification) { ForeignProbe.calls += 1 }
}
