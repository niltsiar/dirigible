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
}

/// The section of an effect value as the popover shows it: each change of the session draws it again.
struct LiveSection: View {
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
