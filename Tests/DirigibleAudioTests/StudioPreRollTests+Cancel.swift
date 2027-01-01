import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// C6 and C11 of run record-selection: a stop before T changes nothing but the pool, and a take over a range puts the
/// playhead at T. Each take starts at T = 2 s, over the range to 3 s or with no range (Record with Pre-roll).
extension StudioPreRollTests {
    private func start(_ studio: Studio, range: Bool) async throws {
        if range {
            _ = try await studio.startRecording(
                armed: ["t1"], playhead: 96_000, for: .fixed(until: 144_000), preRoll: 1)
        } else {
            try await studio.startRecording(armed: ["t1"], playhead: 96_000, preRoll: 1)
        }
    }

    /// Records from T - 0.5 s to T + 0.5 s, and stops with the host clock after T.
    private func recordPastT(_ studio: Studio, range: Bool) async throws {
        try await start(studio, range: range)
        await input(from: -500_000_000, seconds: 1)
        let anchor = try #require(studio.session.recording?.takeStartHostTimeNanos)
        studio.environment.hostNanos = { anchor + 500_000_000 }
        try await studio.stopRecording()
    }

    private func rename(_ studio: Studio, to name: String) throws {
        try studio.edit(ripple: false, name: .renameTrack) { s throws(SessionError) in
            try s.renameTrack("t1", to: name)
        }
    }

    @Test(arguments: [true, false]) func aStopBeforeTMakesNoUndoStep(range: Bool) async throws {
        let studio = try await studio()
        try studio.edit(ripple: false, name: .renameTrack) { s throws(SessionError) in
            try s.renameTrack("t1", to: "First")
            try s.setMarker(Marker(id: "m1", name: "Intro", position: 96_000, kind: .marker))
        }
        try rename(studio, to: "Second")
        try studio.undo()
        let before = studio.session
        try await start(studio, range: range)
        await input(from: -900_000_000, seconds: 0.5)

        try await studio.stopRecording()

        #expect(studio.undoName == .renameTrack && studio.redoName == .renameTrack)
        #expect(studio.session.tracks == before.tracks && studio.session.passages == before.passages)
        #expect(studio.session.markers == before.markers && before.markers["m1"] != nil)
        #expect(studio.rangeReports == [] && studio.playhead == 96_000)
        #expect(studio.pendingTake == nil && studio.session.recording == nil)
        let saved = try Session(contentsOf: package.url)
        #expect(saved.recording == nil && saved.files["take1-1-1"] != nil)

        try studio.undo()
        #expect(!studio.canUndo && studio.session.files["take1-1-1"] != nil)
        try studio.redo()
        try studio.redo()
        #expect(studio.session.track("t1")?.name == "Second" && studio.session.files["take1-1-1"] != nil)
        await studio.settle()
    }

    /// The writer misses the stop limit, so the retry completes the cancelled take.
    @Test func aRetryOfACancelledTakeHasNoRangeReport() async throws {
        let studio = try await studio()
        studio.environment.stopLimit = .milliseconds(300)
        let gate = Gate()
        defer { gate.open() }
        try await start(studio, range: true)
        await input(from: -900_000_000, seconds: 0.5)
        hal.holdNextDetach(in: gate)
        await #expect(throws: StudioError.writerDidNotStop(Self.mic.name)) { try await studio.stopRecording() }
        try #require(studio.pendingTake?.take == 1 && studio.rangeReports == [])

        gate.open()
        studio.environment.stopLimit = .seconds(20)
        try await studio.retryFinalize()

        #expect(studio.pendingTake == nil && studio.session.files["take1-1-1"] != nil)
        #expect(studio.rangeReports == [], "the cancelled take reports a fault")
        await studio.settle()
    }

    /// The save of the start is slow: the host clock is 0.5 s after T when the start returns. The device has given
    /// 1 s of audio around T before the stop comes.
    @Test func aCancelOfASlowStartLeavesNoClip() async throws {
        let studio = try await studio()
        let gate = EventGate()
        defer { gate.open() }
        studio.environment.beforeTakeSave = { await gate.wait() }
        let (device, url) = (SyntheticInput(hal, "mic"), package.url)
        let audio = records(
            [sine(seconds: 1, rate: 48_000)], layout: [1], rate: 48_000, hostStart: takeStart - 500_000_000)
        // The start calls it after the attach begins, and the stop waits for the main actor.
        studio.environment.makeSleepAssertion = {
            device.play(audio, takeStartIn: url)
            var wait = BoundedWait("StudioPreRollTests.cancel", "the device did not send its audio")
            _ = SyntheticInput.poll(&wait) { device.isSending ? nil : true }
            return SleepAssertion()
        }
        let begin = Task { try await start(studio, range: true) }
        await until("the start waits") { gate.waiting }

        studio.cancelStart()
        studio.environment.hostNanos = { Self.hostNow + 1_600_000_000 }
        gate.open()
        try await begin.value

        await until("the take ends") { studio.isIdle }
        await device.wait()
        #expect(studio.lastTake?.take == 1 && studio.lastTake?.isCancelled == true)
        #expect(takeClip(studio) == nil && studio.rangeReports == [] && !studio.canUndo)
        #expect(studio.pendingTake == nil && studio.playhead == 96_000)
        await studio.settle()
    }

    /// The host clock is 0.5 s after T at the cancel, and the start still runs.
    @Test func aCancelAfterTLetsTheTakeRun() async throws {
        let studio = try await studio()
        let gate = EventGate()
        defer { gate.open() }
        studio.environment.beforeTakeSave = { await gate.wait() }
        let begin = Task { try await start(studio, range: true) }
        await until("the start waits") { gate.waiting }

        studio.environment.hostNanos = { Self.hostNow + 1_600_000_000 }
        studio.cancelStart()
        gate.open()
        try await begin.value

        try #require(studio.transport == .recording(take: 1), "the cancel ended the take")
        await input(from: -500_000_000, seconds: 1)
        try await studio.stopRecording()
        #expect(studio.lastTake?.isCancelled == false && takeClip(studio) != nil)
        #expect(studio.rangeReports.map(\.take) == [1], "the end before the end of the range is a fact")
        await studio.settle()
    }

    /// The first cancel is before T and the second one 0.5 s after T, and the start still runs. The timer of the take
    /// ends at once, so a take that goes on also stops.
    @Test func aSecondCancelAfterTKeepsTheFirstOne() async throws {
        let studio = try await studio()
        let (save, hold) = (EventGate(), EventGate())
        defer {
            save.open()
            hold.open()
        }
        studio.environment.beforeTakeSave = { await save.wait() }
        studio.environment.afterStart = { await hold.wait() }
        studio.environment.takeStop = { _, _ in }
        let begin = Task { try await start(studio, range: true) }
        await until("the start waits") { save.waiting }

        let late = Self.hostNow + 1_600_000_000
        studio.cancelStart()
        studio.environment.hostNanos = { late }
        studio.cancelStart()
        try #require(studio.isStarting && save.waiting, "the start ended before the cancels")
        save.open()
        await until("the take has its T") { hold.waiting }
        let anchor = try #require(studio.session.recording?.takeStartHostTimeNanos)
        try #require(Self.hostNow < anchor && anchor < late, "T is not between the cancels")
        hold.open()
        try await begin.value

        await until("the take ends") { studio.isIdle }
        #expect(studio.lastTake?.isCancelled == true, "the second cancel took the first one back")
        await studio.settle()
    }

    @Test func aTakeAfterACancelledStartRecords() async throws {
        let studio = try await studio()
        let gate = EventGate()
        defer { gate.open() }
        studio.environment.beforeTakeSave = { await gate.wait() }
        let begin = Task { try await start(studio, range: true) }
        await until("the start waits") { gate.waiting }
        studio.cancelStart()
        gate.open()
        try await begin.value
        await until("the cancelled take ends") { studio.isIdle }
        try #require(studio.lastTake?.isCancelled == true && studio.pendingTake == nil)

        try await recordPastT(studio, range: true)

        let next = try #require(studio.lastTake)
        let ranges = studio.clipIDs(ofTake: next.take).compactMap { studio.session.clip($0)?.clip.range }
        #expect(ranges == [96_000..<120_000], "the next take lost its audio")
        #expect(!next.isCancelled)
        await studio.settle()
    }

    /// The automatic level can add a step of its own. The range take ends before the end of its range, which is a fact
    /// of its report.
    @Test(arguments: [true, false]) func aStopAfterTMakesOneUndoStep(range: Bool) async throws {
        let studio = try await studio()
        try rename(studio, to: "First")

        try await recordPastT(studio, range: range)

        #expect(studio.rangeReports.map(\.take) == (range ? [1] : []))
        var steps: [History.Name?] = []
        while studio.canUndo {
            steps.append(studio.undoName)
            try studio.undo()
        }
        #expect(steps.filter { $0 != .autoLevel } == [.record, .renameTrack])
        await studio.settle()
    }

    @Test(arguments: [true, false]) func aRangeTakePutsThePlayheadAtT(range: Bool) async throws {
        let studio = try await studio()

        try await recordPastT(studio, range: range)

        #expect(takeClip(studio)?.end == 120_000)
        #expect(studio.playhead == (range ? 96_000 : 120_000))
    }
}
