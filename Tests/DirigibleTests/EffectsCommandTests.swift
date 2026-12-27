import AppKit
import DirigibleCore
import DirigibleTimeline
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The second way to the effects popover (decision 0083 D7): Track > Effects... and the same item of
/// the header menu. The header menu item calls `showEffects`, as these tests do.
@Suite(.serialized) @MainActor struct EffectsCommandTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)
    let opens = PopoverOpens()

    init() throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        folder = try TemporaryFolder()
    }

    func open(tracks: Int = 2) async throws -> (SessionWindow, Studio, NSWindow, TimelineScrollView) {
        try await openLanes(app, try await timelinePackage(in: folder.url, tracks: tracks, seconds: 20, audio: true))
    }

    /// The popover anchors in the header rows.
    func anchors(_ view: NSView) -> [FXPopoverAnchorView] {
        ((view as? FXPopoverAnchorView).map { [$0] } ?? []) + view.subviews.flatMap { anchors($0) }
    }

    /// Returns when the popover of the row of `track` opens. It waits for the open itself: a transient
    /// popover closes at a click elsewhere, and other suites click while these tests run.
    func untilPopover(_ track: TrackID, _ model: SessionWindow, _ window: NSWindow, _ view: TimelineScrollView) async {
        let host = view.headers.host
        func opened() -> Bool {
            let laneHeight = CGFloat(view.lanes.inputs?.laneHeight ?? 1)
            let rows = opens.frames(in: window).map { Int(host.convert($0, from: nil).midY / laneHeight) }
            return rows.contains { model.studio?.session.tracks[$0].id == track }
        }
        await until("the popover of \(track) opens") {
            window.contentView?.layoutSubtreeIfNeeded()
            return opened()
        }
        #expect(opened(), "open effects \(model.openEffects), anchors \(anchors(host).count)")
    }

    /// Control: with no selected track, the command is off, opens nothing, and beeps.
    @Test func theCommandOpensTheEffectsOfTheFirstSelectedTrack() async throws {
        let (model, _, window, view) = try await open(tracks: 3)
        var beeps = 0
        model.beep = { beeps += 1 }
        model.timeline.selection = .none
        #expect(!model.isOn(.showEffects))
        model.run(.showEffects)
        #expect(model.openEffects.isEmpty && beeps == 1)

        model.timeline.marks = Marks(tracks: ["t2", "t3"])
        #expect(model.isOn(.showEffects))
        model.run(.showEffects)
        try #require(model.openEffects == ["t2"])
        await untilPopover("t2", model, window, view)
        await model.close()
    }

    @Test func theHeaderItemOpensItsOwnTrackAndKeepsTheFirst() async throws {
        let (model, _, window, view) = try await open()
        drawNow(window)
        let rows = model.headerRuns.rows

        model.showEffects("t2")
        try #require(model.openEffects == ["t2"])
        await untilPopover("t2", model, window, view)
        #expect(model.headerRuns.rows == rows, "an open runs no row body")

        model.showEffects("t1")
        #expect(model.openEffects == ["t1", "t2"], "a second popover does not take the place of the first")
        await model.close()
    }

    @Test func theCommandWorksDuringATake() async throws {
        let (model, studio, window, view) = try await open()
        model.timeline.marks = Marks(tracks: ["t1"])
        studio.transport = .recording(take: 1)
        #expect(model.isOn(.showEffects))
        model.run(.showEffects)
        try #require(model.openEffects == ["t1"])
        await untilPopover("t1", model, window, view)
        studio.transport = .idle
        await model.close()
    }

    /// The `FX` button and the close of its popover write the same set as the menus.
    @Test func theCloseOfThePopoverTakesItsTrackOut() async throws {
        let (model, _, window, view) = try await open()
        window.contentView?.layoutSubtreeIfNeeded()
        drawNow(window)
        let box = try #require(headerFXBoxes(under: view.headers.host, in: nil).max { $0.midY < $1.midY })
        try clickPoint(NSPoint(x: box.midX, y: box.midY), in: window)
        try #require(model.openEffects == ["t1"])
        await untilPopover("t1", model, window, view)

        let anchor = try #require(anchors(view.headers.host).first)
        anchor.popoverDidClose(Notification(name: NSPopover.didCloseNotification))

        await until("the track leaves the set") { model.openEffects.isEmpty }
        await until("the anchor goes") {
            window.contentView?.layoutSubtreeIfNeeded()
            return anchors(view.headers.host).isEmpty
        }
        await model.close()
    }
}

/// The `FX` anchors whose popover opened since the start, each with its window and its frame there.
@MainActor final class PopoverOpens: NSObject {
    private var opens: [(window: ObjectIdentifier, frame: NSRect)] = []

    override init() {
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(popoverOpens), name: NSPopover.willShowNotification, object: nil)
    }

    func frames(in window: NSWindow) -> [NSRect] {
        opens.filter { $0.window == ObjectIdentifier(window) }.map(\.frame)
    }

    @objc private func popoverOpens(_ notification: Notification) {
        guard let anchor = (notification.object as? NSPopover)?.delegate as? FXPopoverAnchorView,
            let window = anchor.window
        else { return }
        opens.append((ObjectIdentifier(window), anchor.convert(anchor.bounds, to: nil)))
    }
}
