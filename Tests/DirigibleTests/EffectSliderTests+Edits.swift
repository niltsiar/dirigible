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
                #expect(studio.play.eqPreview?.eq == start.setting(try gain(tenths), of: .mid), "\(name): \(tenths)")
            }
            #expect(try popover.eq(studio) == start && studio.sessionRevision == revision, "\(name): no edit")
            mid.endDrag()

            #expect(try popover.eq(studio) == start.setting(try gain(60), of: .mid), "\(name): the release")
            #expect(try !popover.eq(studio).isBypassed && studio.play.eqPreview == nil, "\(name): it plays")
            #expect(studio.history.entries.count == entries + 1, "\(name): one undo step")
            try studio.undo()
            #expect(try popover.eq(studio) == start, "\(name): the undo")
        }
        await model.close()
    }

    /// A press on the knob with no move, and a drag back to its start, make no edit, so a bypassed EQ
    /// stays bypassed. The step back plays the session EQ.
    @Test func aReleaseAtTheStartMakesNoEdit() async throws {
        let (model, studio) = try await popover.model()
        let (window, sliders) = try await gains(model)
        let mid = try #require(sliders[.mid])
        for (name, start) in starts {
            model.setEQ(start, track: "t1")
            await popover.settle(window)
            let revision = studio.sessionRevision
            let tenths = Double(start.mid.gain.tenths)

            mid.beginDrag()
            // A press can move the knob a part of a point.
            mid.follow(tenths + 0.1)
            #expect(studio.play.eqPreview == nil, "\(name): a press plays nothing new")
            mid.endDrag()
            mid.beginDrag()
            mid.follow(tenths + 50)
            mid.follow(tenths)
            #expect(studio.play.eqPreview?.eq == start, "\(name): the step back plays the session EQ")
            mid.endDrag()

            #expect(studio.play.eqPreview == nil, "\(name): the preview ends")
            #expect(try popover.eq(studio) == start && studio.sessionRevision == revision, "\(name): no edit")
        }
        await model.close()
    }

    /// An agent edit of the High gain during a drag of Mid stays after the release.
    @Test func anEditOfAnotherGainDuringADragStays() async throws {
        let (model, studio) = try await popover.model()
        let (_, sliders) = try await gains(model)
        let mid = try #require(sliders[.mid])

        mid.beginDrag()
        mid.follow(40)
        try edit(studio, TrackEQ.flat.setting(try gain(70), of: .high))
        mid.follow(60)
        mid.endDrag()

        let set = try popover.eq(studio)
        #expect(set.mid.gain.tenths == 60 && set.high.gain.tenths == 70, "\(set)")
        await model.close()
    }

    /// C4: a double-click whose first click made an edit is one undo step, with the state of before
    /// that click and the gain at 0 dB: bypassed stays bypassed, and unused stays unused with no undo
    /// step. An Option-click keeps the state too, and it gives the slider the focus.
    @Test func aResetKeepsThePowerState() async throws {
        let (model, studio) = try await popover.model()
        let (window, sliders) = try await gains(model)
        let mid = try #require(sliders[.mid])
        for (name, start) in starts {
            let reset = start.setting(.zero, of: .mid).bypassed(start.isBypassed)
            for gesture in ["double-click", "double-click on the knob", "Option-click"] {
                model.setEQ(start, track: "t1")
                await popover.settle(window)
                window.makeFirstResponder(nil)
                let entries = studio.history.entries.count

                if gesture == "double-click" {
                    mid.beginDrag()
                    mid.follow(60)
                    mid.endDrag()
                    try #require(try popover.eq(studio) == start.setting(try gain(60), of: .mid), "the first click")
                } else if gesture == "double-click on the knob" {
                    mid.beginDrag()
                    mid.endDrag()
                }
                try click(
                    mid, count: gesture == "Option-click" ? 1 : 2, flags: gesture == "Option-click" ? .option : [])

                #expect(try popover.eq(studio) == reset, "\(name), \(gesture)")
                let steps = studio.history.entries.count - entries
                #expect(steps == (reset == start ? 0 : 1), "\(name), \(gesture): \(steps) undo steps")
                #expect(window.firstResponder === mid, "\(name), \(gesture): the focus")
            }
        }
        await model.close()
    }

    /// C4: an agent edit of the High gain during the first click stays after the reset. An edit
    /// between the two clicks ends the join: the reset is then an edit of its own and keeps the power
    /// state that the session has.
    @Test func aResetKeepsTheEditOfAnAgent() async throws {
        let (model, studio) = try await popover.model()
        let (window, sliders) = try await gains(model)
        let mid = try #require(sliders[.mid])
        let bypassed = TrackEQ.Preset.voice.eq.bypassed(true)
        let agent = bypassed.setting(try gain(70), of: .high).bypassed(true)
        model.setEQ(bypassed, track: "t1")
        await popover.settle(window)
        var entries = studio.history.entries.count

        mid.beginDrag()
        mid.follow(60)
        try edit(studio, agent)
        mid.endDrag()
        try click(mid, count: 2)
        #expect(try popover.eq(studio) == agent.setting(.zero, of: .mid).bypassed(true), "during the first click")
        #expect(studio.history.entries.count == entries + 2, "the agent edit and the reset")

        model.setEQ(bypassed, track: "t1")
        await popover.settle(window)
        entries = studio.history.entries.count
        mid.beginDrag()
        mid.follow(60)
        mid.endDrag()
        let clicked = try popover.eq(studio)
        try edit(studio, clicked.setting(try gain(70), of: .high))
        try click(mid, count: 2)
        let after = try popover.eq(studio)
        #expect(after == clicked.setting(try gain(70), of: .high).setting(.zero, of: .mid), "between the clicks")
        #expect(!after.isBypassed && studio.history.entries.count == entries + 3, "three edits")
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

    /// C3: Right gives +0.5 dB and Shift-Right +3 dB, one edit each, on the band of the slider only.
    @Test func anArrowOnAGainIsOneEdit() async throws {
        let (model, studio) = try await popover.model()
        let (_, sliders) = try await gains(model)
        let high = try #require(sliders[.high])
        let revision = studio.sessionRevision

        high.keyDown(with: arrowKey(.right))
        #expect(try popover.eq(studio) == TrackEQ.flat.setting(try gain(5), of: .high))
        high.keyDown(with: arrowKey(.right, shift: true))
        #expect(try popover.eq(studio) == TrackEQ.flat.setting(try gain(35), of: .high))
        #expect(studio.sessionRevision == revision + 2 && studio.play.eqPreview == nil)
        await model.close()
    }
}
