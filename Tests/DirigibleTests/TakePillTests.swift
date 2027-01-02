import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The pill with the seconds of a take over a range (run record-selection, C23).
@Suite(.serialized) @MainActor struct TakePillTests {
    let base: RecordSelectionTests

    init() throws { base = try RecordSelectionTests() }

    /// The pre-roll of the preference is 3 s, and the range is 5 s long.
    @Test func thePillChangesAtTheStartOfTheRange() {
        let start = ContinuousClock.now.advanced(by: .seconds(100))
        let clock = RangeTakeClock(start: start, length: .seconds(5), preRoll: 3)

        let states = [-2.9, -0.1, 0, 4.9, 5].map { clock.state(at: start.advanced(by: .seconds($0))) }

        #expect(states == [.wait(3), .wait(1), .read(5), .read(1), .done])
        #expect(states.map(\.seconds) == [3, 1, 5, 1, nil])
        #expect(states.map(\.isFilled) == [false, false, true, true, false])
        #expect(Set(states.map(\.symbol)).count == 3 && Set(states.map(\.word)).count == 3)
    }

    /// The window of a take over "Second part" with the whole pre-roll of 10 s before it, and short ticks.
    private func take(showing tab: InspectorTab) async throws -> (SessionWindow, Studio, NSWindow) {
        let (model, studio, window, _) = try await base.open()
        base.words.app.preRollSeconds = 10
        model.bannerTick = 0.05
        if tab == .transcript {
            model.showTranscript()
            _ = try await base.words.base.waitForPane(window)
        }
        model.timeline.selection = RecordSelectionTests.second
        await model.recordSelection()
        try #require(model.rangeTakeClock != nil)
        return (model, studio, window)
    }

    /// Waits until the pill is in `places` and in no other place. Each poll lays out the window, so the wait needs no
    /// display cycle of the window.
    private func wait(_ model: SessionWindow, _ places: Set<TakePill.Place>, _ comment: String) async {
        await until(comment) {
            model.window?.contentView?.layoutSubtreeIfNeeded()
            return Set(model.pillRuns.keys) == places
        }
    }

    @Test func thePillIsInOnePlace() async throws {
        let (model, studio, _) = try await take(showing: .transcript)
        await wait(model, [.transcript], "the transcript shows")
        model.selectInspectorTab(.clip)
        await wait(model, [.headers], "another tab")
        model.selectInspectorTab(.transcript)
        await wait(model, [.transcript], "the transcript again")
        model.toggleInspector()
        await wait(model, [.headers], "no inspector")
        model.toggleInspector()
        await wait(model, [.transcript], "the inspector again")

        await model.stop()
        await until("the take ends") { studio.transport == .idle }
        await wait(model, [], "after a cancel")
        await model.close()
    }

    @Test func thePillMovesNoText() async throws {
        let (model, studio, window, _) = try await base.open()
        model.showTranscript()
        let pane = try await base.words.base.waitForPane(window)
        func frame() throws -> NSRect {
            window.contentView?.layoutSubtreeIfNeeded()
            let scroll = try #require(pane.enclosingScrollView)
            return scroll.convert(scroll.bounds, to: nil)
        }
        // The text of two people has a row under it, and the row comes after the text.
        await until("the row under the text shows") {
            window.contentView?.layoutSubtreeIfNeeded()
            return base.words.row(window) != nil
        }
        let before = try frame()

        model.timeline.selection = RecordSelectionTests.second
        await model.recordSelection()
        await wait(model, [.transcript], "the take starts")

        let during = try frame()
        #expect(during == before)
        await model.stop()
        await until("the take ends") { studio.transport == .idle }
        await model.close()
    }

    @Test func aTranscriptTabWithNoTextHasNoPill() async throws {
        let panes = base.words.base
        let (model, studio, _, _) = try await panes.open(try await panes.package(spoken: false), shown: true)
        studio.environment = base.hal.environment
        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.setRoute(Route.device(uid: "duo", channels: .mono(1)), track: "t1")
        }
        model.showTranscript()
        model.timeline.selection = .range(Marks(inPoint: 288_000, outPoint: 336_000, tracks: ["t1"]))

        await model.recordSelection()

        await wait(model, [.headers], "no transcript")
        await model.stop()
        await until("the take ends") { studio.transport == .idle }
        await model.close()
    }

    /// The other takes have a banner with no seconds of a range.
    @Test func onlyATakeOfTheUserOverARangeHasAPill() async throws {
        let (model, studio, window) = try await take(showing: .clip)
        await wait(model, [.headers], "the take of the user")
        let take = try #require(studio.session.recording).take

        model.agentRecord.take = AgentTake(take: take, agent: "Claude", tracks: ["Host"], seconds: 5, since: .now)
        await wait(model, [], "an agent take")
        model.agentRecord.take = nil
        await model.stop()
        await until("the take ends") { studio.transport == .idle }

        await model.recordPreRoll()
        try #require(studio.session.recording != nil)
        let runs = model.bannerRuns
        await until("the banner runs") {
            window.contentView?.layoutSubtreeIfNeeded()
            return model.bannerRuns > runs
        }
        #expect(model.pillRuns.isEmpty, "a take with no range")
        await model.stop()
        await until("the take ends") { studio.transport == .idle }
        await model.close()
    }

    /// The pre-roll is 10 s, so no state of the take changes during the 20 ticks.
    @Test func aTickRunsOnlyThePill() async throws {
        let (model, studio, window) = try await take(showing: .transcript)
        let lanes = try #require(model.timelineView?.lanes)
        func ticks(_ count: Int) async {
            let runs = model.pillRuns[.transcript, default: 0]
            await until("the pill has \(count) ticks") {
                window.contentView?.layoutSubtreeIfNeeded()
                return model.pillRuns[.transcript, default: 0] >= runs + count
            }
        }
        await ticks(10)
        let (bodies, panes, draws) = (model.bodyRuns, model.inspectorRuns, lanes.draws)

        await ticks(10)

        #expect(model.bodyRuns == bodies, "the window and the lanes")
        #expect(model.inspectorRuns == panes, "the text of the transcript")
        #expect(lanes.draws == draws, "the drawn lanes")
        try #require(studio.preRollFrame != nil, "the 20 ticks are before the range")
        await model.stop()
        await until("the take ends") { studio.transport == .idle }
        await model.close()
    }
}
