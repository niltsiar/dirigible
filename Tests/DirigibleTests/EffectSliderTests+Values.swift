import AppKit
import DirigibleCore
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The slider of each effect value in its real section (criteria C2, C4, and C7 of run
/// ui-polish-release-9). A match has no unused state: its section has a slider only for a match.
extension EffectSliderTests {
    private func effect(
        _ value: EffectValue, at number: Int, other: Int?, bypassed: Bool = false, on studio: Studio
    ) throws -> Track {
        var session = studio.session
        try value.set(number, other: other ?? 0, bypassed: bypassed, in: &session)
        return try #require(session.track("t1"))
    }

    private func edit(
        _ studio: Studio, _ value: EffectValue, at number: Int, other: Int?, bypassed: Bool = false
    ) throws {
        try studio.edit(ripple: false) { session throws(SessionError) in
            try value.set(number, other: other ?? 0, bypassed: bypassed, in: &session)
        }
    }

    /// Gives track `t1` the start state of a test, and returns the track.
    private func start(_ value: EffectValue, _ power: EffectValue.Power, on studio: Studio) throws -> Track {
        if power == .unused {
            try studio.edit(ripple: false) { session throws(SessionError) in try value.clear(in: &session) }
        } else {
            try edit(
                studio, value, at: value.numbers.from, other: value.other?.used, bypassed: power == .bypassed)
        }
        return try track(studio)
    }

    private func track(_ studio: Studio) throws -> Track { try #require(studio.session.track("t1")) }

    /// Track `t1` as the Player and the record monitor get it.
    private func played(_ studio: Studio) throws -> Track { try #require(studio.previewedSession().track("t1")) }

    private func previews(_ studio: Studio) -> Bool {
        let play = studio.play
        return play.eqPreview != nil || play.deessPreview != nil || play.noiseGatePreview != nil
            || play.compressorPreview != nil || play.matchPreview != nil
    }

    /// The undo steps of the session. `History.entries` counts the redo entries too, so its count stays
    /// the same when an edit after an undo takes them out.
    private func undoSteps(_ studio: Studio) throws -> Int {
        var (history, steps) = (studio.history, 0)
        while history.canUndo {
            try history.undo()
            steps += 1
        }
        return steps
    }

    /// The slider of `value` in its section, with the Details open.
    private func sectionSlider(
        _ value: EffectValue, _ model: SessionWindow
    ) async throws -> (NSWindow, EffectSliderView) {
        let (window, views) = try await sliders(LiveSection(model: model, value: value))
        return (window, try #require(views.dropFirst(value.place).first, "\(value) has a slider"))
    }

    /// A drag of three steps plays each one with no edit, and its release is one edit, one undo step,
    /// and the end of the preview.
    @Test func aDragIsOneEditForEachValue() async throws {
        let (model, studio) = try await popover.model()
        for value in EffectValue.allCases {
            let before = try start(value, .on, on: studio)
            let (window, slider) = try await sectionSlider(value, model)
            let (revision, steps) = (studio.sessionRevision, try undoSteps(studio))

            slider.beginDrag()
            for number in value.numbers.steps {
                slider.follow(Double(number))
                let same = try played(studio) == effect(value, at: number, other: value.other?.used, on: studio)
                #expect(same, "\(value): the step \(number) plays")
            }
            let kept = try track(studio) == before
            #expect(kept && studio.sessionRevision == revision, "\(value): a drag makes no edit")
            slider.endDrag()

            let last = try #require(value.numbers.steps.last)
            let set = try track(studio) == effect(value, at: last, other: value.other?.used, on: studio)
            #expect(set && !previews(studio), "\(value): the release")
            #expect(studio.sessionRevision == revision + 1, "\(value): one edit")
            #expect(try undoSteps(studio) == steps + 1, "\(value): one undo step")
            try studio.undo()
            let undone = try track(studio) == before
            #expect(undone, "\(value): the undo")
            window.close()
        }
        await model.close()
    }

    /// An edit of the other value of the effect during the drag plays in the next step and stays after
    /// the release.
    @Test func anEditOfAnotherValueDuringADragStays() async throws {
        let (model, studio) = try await popover.model()
        for value in EffectValue.allCases {
            guard let other = value.other else { continue }
            _ = try start(value, .on, on: studio)
            let (window, slider) = try await sectionSlider(value, model)
            let steps = value.numbers.steps

            slider.beginDrag()
            slider.follow(Double(steps[0]))
            try edit(studio, value, at: value.numbers.from, other: other.agent)
            slider.follow(Double(steps[2]))
            let expected = try effect(value, at: steps[2], other: other.agent, on: studio)
            let heard = try played(studio) == expected
            #expect(heard, "\(value): the step after the edit")
            slider.endDrag()

            let stays = try track(studio) == expected
            #expect(stays, "\(value): the release")
            window.close()
        }
        await model.close()
    }

    /// A drag on a bypassed or an unused effect plays it at each step, and the release turns it on. The
    /// exception is a match: each step and the release keep its bypass.
    @Test func aDragDoesWhatItsReleaseDoes() async throws {
        let (model, studio) = try await popover.model()
        for value in EffectValue.allCases {
            let powers: [EffectValue.Power] = value == .matchAmount ? [.bypassed] : [.bypassed, .unused]
            for power in powers {
                _ = try start(value, power, on: studio)
                let (window, slider) = try await sectionSlider(value, model)
                let other = power == .unused ? value.other?.first : value.other?.used
                func moved(to number: Int) throws -> Track {
                    try effect(value, at: number, other: other, bypassed: value == .matchAmount, on: studio)
                }

                slider.beginDrag()
                for number in value.numbers.steps {
                    slider.follow(Double(number))
                    let same = try played(studio) == moved(to: number)
                    #expect(same, "\(value), \(power): the step \(number)")
                }
                slider.endDrag()
                let same = try track(studio) == moved(to: value.numbers.steps[2])
                #expect(same && !previews(studio), "\(value), \(power): the release")
                window.close()
            }
        }
        await model.close()
    }

    /// A press with no move, and a drag back to its start, make no edit, so an effect that is off stays
    /// off. The step back plays the session state.
    @Test func aReleaseAtTheStartOfEachValueMakesNoEdit() async throws {
        let (model, studio) = try await popover.model()
        for value in EffectValue.allCases {
            for power in EffectValue.Power.allCases where value != .matchAmount || power != .unused {
                let before = try start(value, power, on: studio)
                let (window, slider) = try await sectionSlider(value, model)
                let (revision, number) = (studio.sessionRevision, slider.shown)

                slider.beginDrag()
                slider.endDrag()
                #expect(studio.sessionRevision == revision, "\(value), \(power): a press with no move")

                slider.beginDrag()
                slider.follow(Double(value.numbers.steps[1]))
                slider.follow(Double(number))
                let same = try played(studio) == before
                #expect(same && previews(studio), "\(value), \(power): the step back")
                slider.endDrag()

                let kept = try track(studio) == before
                #expect(kept && studio.sessionRevision == revision, "\(value), \(power): the release at the start")
                #expect(!previews(studio), "\(value), \(power): the preview ends")
                window.close()
            }
        }
        await model.close()
    }

    /// C4: a double-click whose first click made an edit is one undo step with the state of before that
    /// click and the value at its start: on stays on, and bypassed stays bypassed. An Option-click does
    /// the same.
    @Test func aResetOfEachValueKeepsThePowerState() async throws {
        let (model, studio) = try await popover.model()
        let gestures: [(EffectValue.Power, Int)] = [(.on, 2), (.on, 1), (.bypassed, 2), (.bypassed, 1)]
        for value in EffectValue.allCases {
            for (power, count) in gestures {
                let before = try start(value, power, on: studio)
                let (window, slider) = try await sectionSlider(value, model)
                let steps = try undoSteps(studio)
                let name = "\(value), \(power), \(count == 2 ? "double-click" : "Option-click")"

                if count == 2 {
                    slider.beginDrag()
                    slider.follow(Double(value.numbers.steps[2]))
                    slider.endDrag()
                    try #require(try undoSteps(studio) == steps + 1, "\(name): the first click")
                }
                try click(slider, count: count, flags: count == 2 ? [] : .option)

                let expected = try effect(
                    value, at: value.numbers.reset, other: value.other?.used, bypassed: power == .bypassed, on: studio)
                let reset = try track(studio) == expected
                let added = try undoSteps(studio) - steps
                #expect(reset && added == 1, "\(name): \(added) undo steps")
                try studio.undo()
                let undone = try track(studio) == before
                #expect(undone, "\(name): the undo")
                window.close()
            }
        }
        await model.close()
    }

    /// C4: a reset of a value that is at its start adds no undo step and keeps the power state: with an
    /// Option-click, and with a double-click whose first click moved the value.
    @Test func aResetAtTheStartValueAddsNoUndoStep() async throws {
        let (model, studio) = try await popover.model()
        for value in EffectValue.allCases {
            for bypassed in [false, true] {
                try edit(studio, value, at: value.numbers.reset, other: value.other?.used, bypassed: bypassed)
                let before = try track(studio)
                let (window, slider) = try await sectionSlider(value, model)
                let (revision, steps) = (studio.sessionRevision, try undoSteps(studio))
                let name = "\(value), \(bypassed ? "bypassed" : "on")"

                try click(slider, count: 1, flags: .option)
                #expect(studio.sessionRevision == revision, "\(name): the Option-click makes no edit")

                slider.beginDrag()
                slider.follow(Double(value.numbers.steps[2]))
                slider.endDrag()
                try #require(try undoSteps(studio) == steps + 1, "\(name): the first click")
                try click(slider, count: 2)
                let kept = try track(studio) == before
                let added = try undoSteps(studio) - steps
                #expect(kept && added == 0, "\(name), double-click: \(added) undo steps")
                window.close()
            }
        }
        await model.close()
    }

    /// C4: the first click of a double-click turns an unused effect on, and the reset takes that edit
    /// back, so no undo step stays. An Option-click makes no edit.
    @Test func aDoubleClickOnAnUnusedEffectLeavesItUnused() async throws {
        let (model, studio) = try await popover.model()
        for value in EffectValue.allCases where value != .matchAmount {
            let before = try start(value, .unused, on: studio)
            let (window, slider) = try await sectionSlider(value, model)
            let steps = try undoSteps(studio)

            slider.beginDrag()
            slider.follow(Double(value.numbers.steps[2]))
            slider.endDrag()
            try #require(try undoSteps(studio) == steps + 1, "\(value): the first click")
            try click(slider, count: 2)
            let unused = try track(studio) == before
            let added = try undoSteps(studio) - steps
            #expect(unused && added == 0, "\(value), double-click: \(added) undo steps")

            await popover.settle(window)
            let revision = studio.sessionRevision
            try click(slider, count: 1, flags: .option)
            #expect(studio.sessionRevision == revision, "\(value): the Option-click")
            window.close()
        }
        await model.close()
    }

    /// A typed Details value is an edit of its own before a reset, so the first undo takes back the reset.
    @Test func aResetOfEachValueComesAfterATypedValue() async throws {
        let (model, studio) = try await popover.model()
        for (value, hertz) in zip(EffectValue.allCases, stride(from: 100, to: 170, by: 10)) {
            let before = try start(value, .on, on: studio)
            let (window, slider) = try await sectionSlider(value, model)
            model.detailsDrafts["t1"] = [.highPass: .highPass(hertz: hertz)]
            _ = slider.accessibilityCustomActions()?.first?.handler?()
            let reset = try track(studio)
            try studio.undo()
            let typed = try track(studio)
            try studio.undo()
            let inOrder = try track(studio) == before && typed != reset && typed.eq.highPass?.hertz == hertz
            #expect(inOrder, "\(value): the typed value, then the reset")
            window.close()
        }
        await model.close()
    }

    /// C4: an edit of the other value during the first click stays after the reset, and the effect
    /// stays bypassed. An edit between the clicks ends the join: the reset is an edit of its own.
    @Test func aResetOfEachValueKeepsTheEditOfAnAgent() async throws {
        let (model, studio) = try await popover.model()
        for value in EffectValue.allCases {
            guard let other = value.other else { continue }
            let (from, steps, reset) = value.numbers
            _ = try start(value, .bypassed, on: studio)
            let (window, slider) = try await sectionSlider(value, model)
            var count = try undoSteps(studio)

            slider.beginDrag()
            slider.follow(Double(steps[2]))
            try edit(studio, value, at: from, other: other.agent, bypassed: true)
            slider.endDrag()
            try click(slider, count: 2)
            let during = try track(studio) == effect(value, at: reset, other: other.agent, bypassed: true, on: studio)
            var added = try undoSteps(studio) - count
            #expect(during && added == 2, "\(value), during the first click: \(added) undo steps")

            _ = try start(value, .bypassed, on: studio)
            await popover.settle(window)
            count = try undoSteps(studio)
            slider.beginDrag()
            slider.follow(Double(steps[2]))
            slider.endDrag()
            try edit(studio, value, at: steps[2], other: other.agent)
            try click(slider, count: 2)
            let between = try track(studio) == effect(value, at: reset, other: other.agent, on: studio)
            added = try undoSteps(studio) - count
            #expect(between && added == 3, "\(value), between the clicks: \(added) undo steps")
            window.close()
        }
        await model.close()
    }

    /// C7: the center of the thumb, the number of the readout, and the VoiceOver value are one number:
    /// at both ends, at the start value, in the middle, and in a drag. A press outside the slider stops
    /// at an end.
    @Test func theThumbAndTheReadoutAgree() async throws {
        let (model, studio) = try await popover.model()
        for value in EffectValue.allCases {
            _ = try start(value, .on, on: studio)
            let (window, slider) = try await sectionSlider(value, model)
            let (low, high) = (try #require(value.shown.first), try #require(value.shown.last))
            // The thumb has a tolerance of 0.5 % of the range.
            func agrees(_ number: Int) throws -> Bool {
                let center = try Self.cell(slider).knobRect(flipped: slider.isFlipped).midX
                let gap = abs(slider.amount(atX: Double(center)) - Double(number))
                let text = try value.text(number)
                return slider.shown == number && gap < Double(high - low) / 200
                    && slider.accessibilityValueDescription() == text
            }
            #expect(slider.accessibilityLabel() == value.label, "\(value): the label")
            #expect(slider.amount(atX: -30) == Double(low) && slider.amount(atX: 900) == Double(high), "\(value)")
            for number in value.shown {
                try edit(studio, value, at: number, other: value.other?.used)
                await popover.settle(window)
                let same = try agrees(number)
                #expect(same, "\(value) at \(number): the readout has \(slider.shown)")
            }

            let step = value.numbers.steps[1]
            slider.beginDrag()
            slider.doubleValue = Double(step)
            slider.follow(slider.doubleValue)
            let same = try agrees(step)
            #expect(same, "\(value): in a drag")
            slider.endDrag()
            window.close()
        }
        await model.close()
    }

    /// The tooltip of the Threshold slider says how to set it, then how to reset it.
    @Test func theThresholdSliderSaysHowToSetIt() async throws {
        let (model, _) = try await popover.model()
        let (window, threshold) = try await sectionSlider(.threshold, model)
        #expect(threshold.toolTip == "track.fx.gate.threshold.help\ntrack.fx.slider.help")
        let (other, range) = try await sectionSlider(.gateRange, model)
        #expect(range.toolTip == "track.fx.slider.help")
        window.close()
        other.close()
        await model.close()
    }
}

/// The section of an effect value as the popover shows it: each change of the session draws it again.
private struct LiveSection: View {
    let model: SessionWindow
    let value: EffectValue

    var body: some View {
        if let session = model.studio?.session, let track = session.track("t1") {
            switch value {
            case .eqGain: EQSection(model: model, session: session, track: track)
            case .deessAmount, .frequency:
                DeEssSection(model: model, track: track, sampleRate: session.sampleRate)
            case .threshold, .gateRange: NoiseGateSection(model: model, track: track)
            case .compression: CompressorSection(model: model, track: track)
            case .matchAmount: MatchSection(model: model, track: track)
            }
        }
    }
}
