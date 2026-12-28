import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The record-over chip in the corner over the track headers (run timeline-clarity, L1-S2).
extension BannerTests {
    func popUps(under view: NSView?) -> [NSPopUpButton] {
        guard let view else { return [] }
        return ((view as? NSPopUpButton).map { [$0] } ?? []) + view.subviews.flatMap { popUps(under: $0) }
    }

    /// The alignment rect of `button` in window coordinates: the frame that the user sees.
    func shownFrame(_ button: NSPopUpButton) -> NSRect {
        button.convert(button.alignmentRect(forFrame: button.bounds), to: nil)
    }

    /// The pull-down button of the chip: the one pop-up button in the band of the time ruler. The
    /// route menus of the headers are below that band.
    func chipButton(_ window: NSWindow, _ view: TimelineScrollView) -> NSPopUpButton? {
        window.contentView?.layoutSubtreeIfNeeded()
        let band = view.ruler.convert(view.ruler.bounds, to: nil)
        return popUps(under: window.contentView).first {
            let frame = shownFrame($0)
            return frame.minY >= band.minY && frame.maxY <= band.maxY
        }
    }

    /// The window with 20 tracks of 20 s, the last track armed, and the playhead at 100000: the
    /// lane of the last track is under the view, so the chip shows.
    func chipWindow() async throws -> (SessionWindow, Studio, NSWindow, TimelineScrollView) {
        let (model, studio, window, _) = try await open(tracks: TimelineViewTests.tracksThatDoNotFit, seconds: 20)
        await until("the window shows the lanes") { model.timelineView?.window != nil }
        let view = try #require(model.timelineView)
        view.viewWillMove(toWindow: nil)
        model.armed = [TrackID("t\(TimelineViewTests.tracksThatDoNotFit)")]
        await studio.perform(.seek(.frame(100_000)))
        await until("the chip body shows the warning") {
            window.contentView?.layoutSubtreeIfNeeded()
            return !model.shown.recordOver.isEmpty && model.overlayShows > 0
        }
        return (model, studio, window, view)
    }

    /// The readout of the waveform range has its own slot at the trailing end of the band and the chip
    /// has the rest: at each header width the two frames do not intersect.
    @Test func theChipAndTheReadoutDoNotIntersect() async throws {
        let (model, _, window, view) = try await chipWindow()
        model.timeline.waveformRange = .db96
        func readout(in view: NSView) -> ReadoutView? {
            (view as? ReadoutView) ?? view.subviews.lazy.compactMap(readout(in:)).first
        }
        for width in [180.0, 340, 480] {
            view.headers.step(by: width - view.headers.width.points)
            var frames: (chip: NSRect, readout: NSRect)?
            await until("the chip and the readout show at \(width) pt") {
                window.contentView?.layoutSubtreeIfNeeded()
                guard let chip = chipButton(window, view), let range = window.contentView.flatMap(readout(in:)) else {
                    return false
                }
                frames = (shownFrame(chip), range.convert(range.bounds, to: nil))
                return abs(frames!.chip.maxX + RecordOverChip.inset + WaveformReadout.slot - frames!.readout.maxX) < 1.5
            }
            let shown = try #require(frames)
            #expect(!shown.chip.intersects(shown.readout), "\(width) pt: chip \(shown.chip), readout \(shown.readout)")
            let headers = view.headers.convert(view.headers.bounds, to: nil)
            #expect(shown.readout.maxX <= headers.maxX, "\(width) pt: the readout is inside the column")
        }
        await model.close()
    }

    /// The text field that shows the title of a pop-up button.
    func titleField(_ view: NSView) -> NSTextField? {
        (view as? NSTextField) ?? view.subviews.lazy.compactMap { titleField($0) }.first
    }

    /// C3: Go to End moves the playhead past every clip, so the warning goes.
    @Test func goToEndFromTheChipHidesIt() async throws {
        let (model, studio, _, _) = try await chipWindow()
        let end = studio.session.end
        try #require(studio.playhead < end)

        model.recordOver(.goToEnd)

        await until("the playhead goes to the end and the warning goes") {
            studio.playhead == end && model.shown.recordOver.isEmpty
        }
        await model.close()
    }

    /// C3: Show Clip puts the frame that Record reaches and the whole lane in view, with the view
    /// zoomed in and scrolled away from both.
    @Test func showClipBringsTheReachedClipIntoView() async throws {
        let (model, _, window, view) = try await chipWindow()
        for _ in 0..<3 { model.run(.zoomIn) }
        view.scroll(toFrame: 800_000)
        let last = TimelineViewTests.tracksThatDoNotFit - 1
        let visible = try #require(model.timeline.visible)
        try #require(!visible.frames.contains(100_000) && !visible.lanes.contains(last), "\(visible)")

        model.recordOver(.showClip)

        await until("the warning goes") {
            window.contentView?.layoutSubtreeIfNeeded()
            return model.shown.recordOver.isEmpty
        }
        let laneHeight = try #require(view.lanes.inputs?.laneHeight)
        let shown = view.shown
        #expect(model.timeline.visible?.frames.contains(100_000) == true, "the frame is in view")
        #expect(
            shown.minY <= Double(last) * laneHeight && shown.maxY >= Double(last + 1) * laneHeight,
            "the whole lane is in view: \(shown)")
        await model.close()
    }

    /// C3: Turn Off Record disarms the track of its item and no other track.
    @Test func turnOffRecordDisarmsOnlyThatTrack() async throws {
        let (model, _, _, view) = try await chipWindow()
        let (first, last) = (TrackID("t1"), TrackID("t\(TimelineViewTests.tracksThatDoNotFit)"))
        let insets = view.contentView.contentInsets
        view.contentView.scroll(to: NSPoint(x: view.contentView.bounds.minX, y: 100 - insets.top))
        view.reflectScrolledClipView(view.contentView)
        model.armed = [first, last]
        await until("both armed tracks are in the warning") {
            model.shown.recordOver.reached.map(\.track) == [first, last]
        }

        model.recordOver(.turnOffRecord(last))

        #expect(model.armed == [first], "only the first track stays armed")
        await until("the warning names the first track") {
            model.shown.recordOver.reached.map(\.track) == [first]
        }
        await model.close()
    }

    /// Record does not start by itself, so a warning that comes during a play waits for the stop.
    @Test func theWarningIsAnnouncedAtTheStopOfAPlay() async throws {
        let (model, studio, _, chrome) = try await open(tracks: TimelineViewTests.tracksThatDoNotFit, seconds: 20)
        await until("the window shows the lanes") { model.timelineView?.window != nil }
        model.timelineView?.viewWillMove(toWindow: nil)
        var heard: [String] = []
        chrome.announce = { text, _ in heard.append(text) }
        await studio.perform(.playStop)
        await until("the play runs") { model.shown.isRunning }

        model.armed = [TrackID("t\(TimelineViewTests.tracksThatDoNotFit)")]
        await until("the chip shows during the play") { !model.shown.recordOver.isEmpty }
        #expect(heard.isEmpty && model.shown.isRunning, "\(heard)")

        await studio.perform(.playStop)
        await until("the stop announces the warning") { heard == [model.shown.recordOver.detail] }
        await model.close()
    }
}
