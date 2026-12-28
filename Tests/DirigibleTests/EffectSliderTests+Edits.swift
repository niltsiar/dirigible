import AppKit
import DirigibleCore
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The edits of the EQ gain sliders of the real section (criteria C2, C3, and C4 of run
/// ui-polish-release-9): one edit for a drag, one edit for a key, and a reset that keeps the power state.
extension EffectSliderTests {
    /// The gain sliders of the EQ section of track `t1`. The section is wide, because its labels are the
    /// long string keys here.
    func gains(_ model: SessionWindow) async throws -> (NSWindow, [EQBand: EffectSliderView]) {
        let (window, views) = try await sliders(LiveSection(model: model, value: .eqGain))
        try #require(views.count == 3, "one slider for each band")
        return (window, Dictionary(uniqueKeysWithValues: zip(EQBand.allCases, views)))
    }

    /// The sliders of `section` from the top to the bottom, in a window.
    func sliders(_ section: some View) async throws -> (NSWindow, [EffectSliderView]) {
        let host = NSHostingView(rootView: section.frame(width: 600))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        await popover.settle(window)
        // A hosting view is flipped, so the first slider has the lowest y.
        let views = TrackFXPopoverTests.views(host).compactMap { $0 as? EffectSliderView }
            .sorted { $0.convert($0.bounds, to: host).minY < $1.convert($1.bounds, to: host).minY }
        return (window, views)
    }

    func click(_ view: EffectSliderView, count: Int, flags: NSEvent.ModifierFlags = []) throws {
        let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        let event = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: view.window?.windowNumber ?? 0,
                context: nil, eventNumber: 0, clickCount: count, pressure: 1))
        view.mouseDown(with: event)
    }

    private func gain(_ tenths: Int) throws -> TrackEQ.Gain { try #require(TrackEQ.Gain(tenths: tenths)) }

    /// The EQ that an agent or a menu sets during a drag or between two clicks.
    private func edit(_ studio: Studio, _ eq: TrackEQ) throws {
        try studio.edit(ripple: false) { session throws(SessionError) in try session.setEQ(["t1": eq]) }
    }

    /// The start states of the reset and drag tests: the Voice preset bypassed and on, and a flat EQ.
    private var starts: [(name: String, eq: TrackEQ)] {
        let voice = TrackEQ.Preset.voice.eq
        return [("bypassed", voice.bypassed(true)), ("unused", .flat), ("on", voice)]
    }

    /// A drag plays each step with no edit, and its release is one edit and one undo step. It turns a
    /// bypassed or unused EQ on.
    @Test func aGainDragIsOneEdit() async throws {
        let (model, studio) = try await popover.model()
        let (window, sliders) = try await gains(model)
        let mid = try #require(sliders[.mid])
        for (name, start) in starts {
            model.setEQ(start, track: "t1")
            await popover.settle(window)
            let (revision, entries) = (studio.sessionRevision, studio.history.entries.count)

            mid.beginDrag()
            for tenths in [40, 50, 60] {
                mid.follow(Double(tenths))
                let moved = start.setting(try gain(tenths), of: .mid)
                #expect(studio.play.preview?.change == .eq(moved), "\(name): \(tenths)")
            }
            #expect(try popover.eq(studio) == start && studio.sessionRevision == revision, "\(name): no edit")
            mid.endDrag()

            #expect(try popover.eq(studio) == start.setting(try gain(60), of: .mid), "\(name): the release")
            #expect(try !popover.eq(studio).isBypassed && studio.play.preview == nil, "\(name): it plays")
            #expect(studio.history.entries.count == entries + 1, "\(name): one undo step")
            try studio.undo()
            #expect(try popover.eq(studio) == start, "\(name): the undo")
        }
        await model.close()
    }

    /// The first step of a drag ends a typed Details value, so the drag plays it.
    @Test func aDragOfEachValuePlaysATypedValue() async throws {
        let (model, studio) = try await popover.model()
        for (value, hertz) in zip(EffectValue.allCases, stride(from: 100, to: 170, by: 10)) {
            try studio.edit(ripple: false) { session throws(SessionError) in
                try value.set(value.numbers.from, other: value.other?.used ?? 0, bypassed: false, in: &session)
            }
            let (window, views) = try await sliders(LiveSection(model: model, value: value))
            let slider = try #require(views.dropFirst(value.place).first, "\(value) has a slider")
            model.detailsDrafts["t1"] = [.highPass: .highPass(hertz: hertz)]
            slider.beginDrag()
            slider.follow(Double(value.numbers.steps[0]))
            let played = try #require(studio.previewedSession().track("t1"))
            #expect(played.eq.highPass?.hertz == hertz, "\(value): the typed value plays")
            slider.endDrag()
            window.close()
        }
        await model.close()
    }
}
