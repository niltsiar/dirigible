import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The seconds in the banner of a take over a range (run record-selection, C8).
@Suite(.serialized) @MainActor struct RangeTakeTextTests {
    let start = ContinuousClock.now.advanced(by: .seconds(100))

    /// The pre-roll of the preference is 3 s, and the range is 5 s long.
    @Test func theBannerCountsToTheStartAndToTheEnd() throws {
        let clock = RangeTakeClock(start: start, length: .seconds(5), preRoll: 3)
        let table = try stringsTable("en")
        let cases: [(seconds: Double, text: String)] = [
            (-3.15, "Take 4 starts in 0:03."), (-3, "Take 4 starts in 0:03."), (-2.9, "Take 4 starts in 0:03."),
            (-0.1, "Take 4 starts in 0:01."), (0, "Recording take 4. 0:05 left."),
            (4.9, "Recording take 4. 0:01 left."), (5, "Take 4 has its range. The old audio plays."),
            (6.9, "Take 4 has its range. The old audio plays."),
        ]
        for (seconds, expected) in cases {
            let text = clock.text(take: 4, at: start.advanced(by: .seconds(seconds))) { table[$0.rawValue] ?? "" }
            #expect(text == expected, "\(seconds) s from the start")
        }
    }

    /// The ticks before the start are whole seconds from it, and the later ones are whole seconds from the end, which
    /// is 1.4 s later. Each tick shows a new second, at most 0.1 s late.
    @Test func theTicksAreWholeSecondsFromTheStart() {
        let clock = RangeTakeClock(start: start, length: .seconds(1.4), preRoll: 3)
        let (now, date) = (start.advanced(by: .seconds(-2.3)), Date.now)

        let ticks = clock.ticks(at: now, date: date)

        func state(_ tick: Date, early: Double = 0) -> RangeTakeClock.State {
            clock.state(at: now.advanced(by: .seconds(tick.timeIntervalSince(date) - early)))
        }
        #expect(ticks.first == date)
        #expect(ticks.map { state($0) } == [.wait(3), .wait(2), .wait(1), .read(2), .read(1), .done, .done])
        for (last, tick) in zip(ticks, ticks.dropFirst()) {
            #expect(state(tick, early: 0.1) == state(last), "the tick is late")
        }
    }

    /// The only later tick of the row is the one at the end of the range.
    @Test func theRowDrawsTheEndOfTheRange() async throws {
        let base = try RecordSelectionTests()
        let (model, _, window, _) = try await base.open()
        model.bannerTick = 2
        let clock = RangeTakeClock(start: .now, length: .seconds(2), preRoll: 0)
        window.contentView?.addSubview(
            NSHostingView(rootView: RangeTakeRow(model: model, clock: clock, take: 1, detail: nil)))
        func draws(_ count: Int) async {
            await until("draw \(count) of the row") {
                window.contentView?.layoutSubtreeIfNeeded()
                return model.bannerRuns >= count
            }
        }

        await draws(1)
        try #require(clock.state() == .read(2) || clock.state() == .read(1))
        await draws(2)

        #expect(clock.state() == .done)
        await model.close()
    }

    @Test func onlyATakeOverARangeCounts() async throws {
        let base = try RecordSelectionTests()
        let (model, studio, _, _) = try await base.open()
        base.words.app.preRollSeconds = 2
        model.timeline.selection = RecordSelectionTests.second

        let press = ContinuousClock.now
        await model.recordSelection()
        let clock = try #require(model.rangeTakeClock)
        #expect(clock.length == .seconds(2) && clock.preRoll == 2)
        #expect(clock.start >= press.advanced(by: .seconds(2)), "the range starts after the whole pre-roll")
        await model.stop()
        await until("the take ends") { studio.transport == .idle }
        #expect(model.rangeTakeClock == nil)

        await model.recordPreRoll()
        try #require(studio.session.recording != nil)
        #expect(model.rangeTakeClock == nil, "a take with no range")
        await model.stop()
        await until("the take ends") { studio.transport == .idle }
        await model.close()
    }

    /// The start of an agent take waits for its input, and the window does not know the agent yet. The take before it
    /// is one of the user.
    @Test func onlyTheStartOfTheUserCounts() async throws {
        let base = try RecordSelectionTests()
        let (model, studio, _, _) = try await base.open()
        model.timeline.selection = RecordSelectionTests.second
        let agent: @MainActor () async -> Void = {
            _ = await model.startTake(armed: ["t1"], playhead: 288_000, timed: .fixed(until: 336_000), preRoll: 3)
        }
        let starts: [(name: String, end: Frames, counts: Bool, start: @MainActor () async -> Void)] = [
            ("the user", 384_000, true, { await model.recordSelection() }), ("an agent", 336_000, false, agent),
        ]
        for (name, end, counts, start) in starts {
            let gate = EventGate()
            defer { gate.open() }
            studio.environment.afterStart = { await gate.wait() }
            let begin = Task { await start() }
            await until("the start of \(name) waits") { gate.waiting }
            try #require(studio.session.recording?.range?.end == end)
            #expect((model.rangeTakeClock != nil) == counts, "\(name)")
            gate.open()
            await begin.value
            await model.stop()
            await until("the take ends") { studio.transport == .idle }
        }
        await model.close()
    }

    @Test func aNewPreRollInTheSettingsKeepsTheCountOfTheTake() async throws {
        let base = try RecordSelectionTests()
        let (model, studio, _, _) = try await base.open()
        base.words.app.preRollSeconds = 3
        model.timeline.selection = RecordSelectionTests.second
        await model.recordSelection()

        base.words.app.preRollSeconds = 1

        let clock = try #require(model.rangeTakeClock)
        #expect(clock.state(at: clock.start.advanced(by: .seconds(-2.5))) == .wait(3))
        await model.stop()
        await until("the take ends") { studio.transport == .idle }
        await model.close()
    }
}
