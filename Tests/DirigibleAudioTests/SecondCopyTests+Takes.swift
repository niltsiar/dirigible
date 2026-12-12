import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// A copy report of an earlier take reaches the copy of that take, and only that copy (C5).
extension SecondCopyTests {
    /// Take 1 with its copy held at the stop and a stop limit of 1 h, then take 2 with no hold.
    /// Returns the generation and the copy wait of take 1.
    func takeAfterAHeldCopy(_ studio: Studio, _ hal: TestHAL, _ hold: CopyHold) async throws -> (
        generation: Int, wait: Task<Void, Never>
    ) {
        studio.environment.stopLimit = .seconds(3600)
        try await holdAtTheStop(studio, hal, hold)
        let generation = studio.generation
        try await studio.stopRecording()
        let wait = try #require(studio.secondCopyWait)
        studio.environment.secondCopyGate = nil
        _ = try await studio.startTake(armed: ["t1", "t2"], devices: [duo], playhead: nil, hostTimeNanos: takeStart)
        return (generation, wait)
    }

    /// Waits until the copy of take `generation` ended and its entry went, then ends its copy
    /// wait. A copy that does not end fails at the hang bound, and its wait then ends at the
    /// stop deadline.
    func endCopy(of generation: Int, _ studio: Studio, _ wait: Task<Void, Never>) async {
        await until("the copy of take 1 did not end") { studio.secondCopyTakes[generation] == nil }
        passTheStopDeadline(studio)
        await wait.value
    }

    /// The journal lines of `event` after the log drained.
    func lines(_ event: String, in logs: URL) throws -> [String] {
        try journalLines(of: try #require(journalFiles(in: logs).first)).filter { $0.contains("\tdisk\t\(event)\t") }
    }

    /// A fault of take 1 while its copy wait runs, during take 2: the outcome line of take 1 names
    /// it, and the live state of take 2 does not change.
    @Test func aFaultOfAnEarlierTakeReachesItsOutcomeLine() async throws {
        let logs = folder.url.appending(path: "logs")
        let log = startLog(in: logs)
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies, log: log)
        let hold = CopyHold()
        defer { hold.gate.open() }
        let (first, wait) = try await takeAfterAHeldCopy(studio, hal, hold)

        studio.apply(.secondCopy(uid: "duo", .writeFailed(arm: 1, status: ENOSPC)), generation: first)
        #expect(studio.secondCopyState == .recording)
        hold.gate.open()
        await endCopy(of: first, studio, wait)
        try await studio.stopRecording()
        await studio.settle()
        log.drain()
        let outcomes = try lines("second-copy-outcome", in: logs).filter { $0.contains("take=1") }
        #expect(outcomes.count == 1, "\(outcomes)")
        #expect(outcomes.first.map { $0.contains("outcome=incomplete") && $0.contains("cause=full") } == true)
        let stopped = try lines("second-copy-stopped", in: logs)
        #expect(stopped.count == 1, "\(stopped)")
        #expect(stopped.first.map { $0.contains("arm=1") && $0.contains("cause=full") } == true)
    }

    /// A fault of take 1 after its copy wait ended, during take 2: one journal line, and the entry
    /// of take 1 goes when its copy writer sends `finished`.
    @Test func aFaultAfterTheWaitOfAnEarlierTakeIsInTheJournal() async throws {
        let logs = folder.url.appending(path: "logs")
        let log = startLog(in: logs)
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies, log: log)
        studio.environment.stopLimit = .seconds(3600)
        let hold = CopyHold()
        defer { hold.gate.open() }
        try await holdAtTheStop(studio, hal, hold)
        let first = studio.generation
        try await studio.stopRecording()
        passTheStopDeadline(studio)
        await studio.secondCopyWait?.value
        studio.environment.secondCopyNow = { .now }
        studio.environment.secondCopyGate = nil
        _ = try await studio.startTake(armed: ["t1", "t2"], devices: [duo], playhead: nil, hostTimeNanos: takeStart)

        studio.apply(.secondCopy(uid: "duo", .writeFailed(arm: 1, status: ENOSPC)), generation: first)
        #expect(studio.secondCopyTakes[first]?.arms.lowestRankCause == .full)
        #expect(studio.secondCopyState == .recording)
        hold.gate.open()
        await until("the copy of take 1 kept its entry") { studio.secondCopyTakes[first] == nil }
        try await studio.stopRecording()
        await studio.settle()
        log.drain()
        let stopped = try lines("second-copy-stopped", in: logs)
        #expect(stopped.count == 1, "\(stopped)")
        #expect(stopped.first.map { $0.contains("arm=1") && $0.contains("cause=full") } == true)
    }

    /// A fault of take 1 after take 2 stopped changes neither the outcome nor the live state of
    /// take 2, and it reaches the outcome line of take 1.
    @Test func aFaultOfAnEarlierTakeLeavesTheLastTake() async throws {
        let logs = folder.url.appending(path: "logs")
        let log = startLog(in: logs)
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies, log: log)
        let hold = CopyHold()
        defer { hold.gate.open() }
        let (first, wait) = try await takeAfterAHeldCopy(studio, hal, hold)
        let input = SyntheticInput(hal, "duo")
        var clock = DeviceClock()
        input.play(run(&clock, 1))
        await input.wait()
        try await studio.stopRecording()
        await studio.secondCopyWait?.value
        let second = copies.appending(path: "Show take 2.dirigible")
        #expect(studio.lastTake?.secondCopy == .complete(second))

        studio.apply(.secondCopy(uid: "duo", .writeFailed(arm: 1, status: ENOSPC)), generation: first)
        #expect(studio.lastTake?.secondCopy == .complete(second))
        #expect(studio.secondCopyState == nil)
        hold.gate.open()
        await endCopy(of: first, studio, wait)
        #expect(studio.lastTake?.secondCopy == .complete(second))
        await studio.settle()
        log.drain()
        let outcomes = try lines("second-copy-outcome", in: logs).filter { $0.contains("take=1") }
        #expect(outcomes.first.map { $0.contains("outcome=incomplete") && $0.contains("cause=full") } == true)
    }

    /// Control: the same fault with the generation of take 2 stops the live state of take 2.
    @Test func aFaultOfTheTakeThatRecordsStopsItsState() async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        let hold = CopyHold()
        defer { hold.gate.open() }
        _ = try await takeAfterAHeldCopy(studio, hal, hold)

        studio.apply(.secondCopy(uid: "duo", .writeFailed(arm: 1, status: ENOSPC)), generation: studio.generation)
        #expect(studio.secondCopyState == .stopped(.full))
        hold.gate.open()
        try await studio.stopRecording()
        await studio.settle()
    }

    /// The copy of take 1 still writes after take 2 stopped: the copy has not ended.
    @Test func theCopyOfAnEarlierTakeHoldsTheEnd() async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        let hold = CopyHold()
        defer { hold.gate.open() }
        let (first, wait) = try await takeAfterAHeldCopy(studio, hal, hold)
        try await studio.stopRecording()
        await studio.secondCopyWait?.value

        #expect(!studio.secondCopyEnded)
        hold.gate.open()
        await endCopy(of: first, studio, wait)
        #expect(studio.secondCopyEnded)
        await studio.settle()
    }

    /// Take 2 begins before the copy wait task of take 1 runs: take 1 still gets its outcome
    /// line, and its entry goes when its copy writer sends `finished`. The begin runs in the job
    /// of the stop return, so the wait task, queued at the stop, runs after it.
    @Test func aBeginBeforeTheCopyWaitKeepsTheOutcomeLine() async throws {
        let logs = folder.url.appending(path: "logs")
        let log = startLog(in: logs)
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies, log: log)
        studio.environment.stopLimit = .seconds(3600)
        let hold = CopyHold()
        defer { hold.gate.open() }
        try await holdAtTheStop(studio, hal, hold)
        let first = studio.generation
        try await studio.stopRecording()
        let wait = try #require(studio.secondCopyWait)
        var session = studio.session
        let routes = try checkRoutes(session, armed: ["t1", "t2"], devices: [duo])
        try session.setRecording(
            Recording(
                take: 2, playheadFrame: 0, takeStartHostTimeNanos: takeStart, armedTracks: routes.map(\.track),
                isPreRoll: false))
        studio.begin(StartedTake(session: session, take: 2, routes: routes, package: studio.url))

        #expect(studio.generation != first)
        await Task.yield()
        #expect(studio.secondCopyTakes[first] != nil, "the copy of take 1 lost its entry while it writes")
        hold.gate.open()
        await endCopy(of: first, studio, wait)
        try await studio.stopRecording()
        await studio.settle()
        log.drain()
        let outcomes = try lines("second-copy-outcome", in: logs).filter { $0.contains("take=1") }
        #expect(outcomes.count == 1, "\(outcomes)")
    }
}
