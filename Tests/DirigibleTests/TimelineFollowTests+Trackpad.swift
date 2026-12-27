import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// A trackpad scroll back during a take or a play, with the head in view at its start (Phase 7
/// finding V3, criterion C32, decision 0017). The events have the scroll phases and the momentum
/// phases of `scripts/hid.swift scroll --phases`, and a display tick comes after each event.
extension TimelineFollowTests {
    /// A user scroll to `frame` as AppKit gives it: a live scroll that moves the view. A synthetic
    /// wheel event does not move the clip view of the test process (test-harness.md).
    func liveScroll(_ view: TimelineScrollView, toFrame frame: Double) {
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: view)
        view.scroll(toFrame: frame)
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: view)
    }

    /// Ticks of 8,000 frames from `head` while `more` is true, each with its draw. The head
    /// after them and the page turns. Each tick frees the main actor for the other suites: a
    /// loop that holds it lets a play of another suite reach its end.
    func ticks(
        _ view: TimelineScrollView, _ window: NSWindow, from head: Double, playback: Playback, taking: Bool,
        while more: (Double) -> Bool
    ) async -> (head: Double, turns: Int) {
        var (head, turns) = (head, 0)
        while more(head) {
            head += 8_000
            let origin = view.origin
            view.tick(playhead: head, playback: playback, taking: taking)
            drawNow(window)
            if view.origin != origin { turns += 1 }
            await Task.yield()
        }
        return (head, turns)
    }
}
