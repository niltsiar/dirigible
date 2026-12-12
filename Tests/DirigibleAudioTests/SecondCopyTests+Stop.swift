import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The sample count of each CAF file of take 1 in the `Capture/` folder `capture`.
func captureSamples(_ capture: URL) throws -> [String: Int] {
    let names = try FileManager.default.contentsOfDirectory(atPath: capture.path)
        .filter { $0.hasPrefix("take1-") && $0.hasSuffix(".caf") }
    let counts = try names.map { ($0, try readAudio(capture.appending(path: $0)).samples.count) }
    return Dictionary(uniqueKeysWithValues: counts)
}

/// The stop of a take with a second copy (C5, C6): the session take finalizes first, and the copy
/// wait holds neither the stop nor the next take.
extension SecondCopyTests {
    /// Plays 1 s, waits until the copy package exists, and holds each copy job from then on.
    func holdAtTheStop(_ studio: Studio, _ hal: TestHAL, _ hold: CopyHold) async throws {
        studio.environment.secondCopyGate = hold.closure
        let input = try await start(studio, hal)
        var clock = DeviceClock()
        input.play(run(&clock, 1))
        await input.wait()
        await until("the copy package was not made") { FileManager.default.fileExists(atPath: package.path) }
        hold.hold()
    }

    /// Moves the clock of the copy wait past the deadline of the last stop. A test that calls it
    /// sets a stop limit of 1 h: the session writer finish of a loaded suite has no wall-clock
    /// deadline to miss.
    func passTheStopDeadline(_ studio: Studio) {
        let limit = studio.environment.stopLimit
        studio.environment.secondCopyNow = { .now + limit }
    }

    /// With the copy held, the stop returns with the session take finalized, the copy wait ends at
    /// the stop deadline with `unfinished`, and the copy stays locked; after the copy ends, the
    /// outcome is `complete` and the open succeeds.
    @Test func aBlockedCopyDoesNotHoldTheStop() async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        studio.environment.stopLimit = .seconds(3600)
        let hold = CopyHold()
        defer { hold.gate.open() }
        try await holdAtTheStop(studio, hal, hold)
        try await studio.stopRecording()

        #expect(takeClips(studio.session) == ["t1 take1-1-1 0 48000", "t2 take1-2-1 0 48000"])
        #expect(studio.lastTake?.secondCopy == nil)
        let wait = try #require(studio.secondCopyWait)
        passTheStopDeadline(studio)
        await wait.value
        #expect(studio.lastTake?.secondCopy == .incomplete(package, .unfinished))
        await #expect(throws: StudioError.locked) { _ = try await Studio.open(package) }

        hold.gate.open()
        await until("the copy did not end") { studio.lastTake?.secondCopy == .complete(package) }
        let copy = try await Studio.open(package)
        await copy.settle()
        await studio.settle()
    }

    /// With the default stop limit and the copy held, the stop returns with the session clips and
    /// the transport idle; after the copy ends, the wait gives `complete`.
    @Test func theSessionFinalizesBeforeTheCopyEnds() async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        let hold = CopyHold()
        defer { hold.gate.open() }
        try await holdAtTheStop(studio, hal, hold)
        try await studio.stopRecording()

        #expect(studio.transport == .idle)
        #expect(takeClips(studio.session) == ["t1 take1-1-1 0 48000", "t2 take1-2-1 0 48000"])
        hold.gate.open()
        await studio.secondCopyWait?.value
        #expect(studio.lastTake?.secondCopy == .complete(package))
        await studio.settle()
    }

    /// A start right after a stop with a held copy returns while the copy wait of take 1 still
    /// runs, and that wait does not set the result of take 2.
    @Test func aCopyWaitDoesNotDelayTheNextTake() async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        studio.environment.stopLimit = .seconds(30)
        let hold = CopyHold()
        defer { hold.gate.open() }
        try await holdAtTheStop(studio, hal, hold)
        try await studio.stopRecording()
        let wait = try #require(studio.secondCopyWait)
        let waited = Done()
        let watch = Task { @MainActor in
            await wait.value
            waited.value = true
        }
        _ = try await studio.startTake(armed: ["t1", "t2"], devices: [duo], playhead: nil, hostTimeNanos: takeStart)

        #expect(!waited.value, "the start waited for the copy wait of take 1")
        #expect(studio.transport == .recording(take: 2))
        hold.gate.open()
        await watch.value
        #expect(studio.lastTake == nil)
        #expect(studio.transport == .recording(take: 2))
        try await studio.stopRecording()
        await studio.settle()
    }

    /// A device writer that misses the stop deadline still holds records from before the stop in
    /// its ring. Its copy gets them when the writer drains them after the stop, as the session does.
    @Test func theCopyOfALateWriterKeepsTheRecordsBeforeTheStop() async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        studio.environment.stopLimit = .milliseconds(500)
        let input = try await start(studio, hal)
        let writer = try #require(studio.writer("duo"))
        var clock = DeviceClock()
        input.play(run(&clock, 1))
        await input.wait()
        await until("the copy wrote no frame") { hasFrames(package.appending(path: "Capture/take1-1-1.caf")) }
        let gate = Gate()
        defer { gate.open() }
        writer.queue.async { gate.waitOnce() }
        await gate.entered()
        input.play(run(&clock, 1))
        await input.wait()
        await #expect(throws: StudioError.writerDidNotStop("Duo")) { try await studio.stopRecording() }

        gate.open()
        await until("the late writer did not end") { writer.finishRecord != nil && writer.copy?.finished == true }
        let session = try captureSamples(url.appending(path: "Capture"))
        #expect(session["take1-1-1.caf"] == 96_000, "the session lost frames: \(session)")
        let copy = try captureSamples(package.appending(path: "Capture"))
        #expect(copy == session, "the copy lost the records from before the stop")
        studio.environment.stopLimit = .seconds(3600)
        try await studio.retryFinalize()
        await studio.settle()
    }

    /// A copy fault after the copy wait writes its journal line and sets the outcome to its cause,
    /// also after the copy ends: `unfinished` ranks last.
    @Test func aLateCopyFaultKeepsTheTakeIncomplete() async throws {
        let logs = folder.url.appending(path: "logs")
        let log = startLog(in: logs)
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies, log: log)
        studio.environment.stopLimit = .seconds(3600)
        let hold = CopyHold()
        defer { hold.gate.open() }
        try await holdAtTheStop(studio, hal, hold)
        try await studio.stopRecording()
        passTheStopDeadline(studio)
        await studio.secondCopyWait?.value
        #expect(studio.lastTake?.secondCopy == .incomplete(package, .unfinished))

        studio.apply(.secondCopy(uid: "duo", .writeFailed(arm: 1, status: EIO)), generation: studio.generation)
        #expect(studio.lastTake?.secondCopy == .incomplete(package, .writeFailed(EIO)))
        hold.gate.open()
        await until("the copy did not end") { studio.secondCopyEnded }
        #expect(studio.lastTake?.secondCopy == .incomplete(package, .writeFailed(EIO)))
        await studio.settle()
        log.drain()
        let lines = try journalLines(of: try #require(journalFiles(in: logs).first))
            .filter { $0.contains("\tdisk\tsecond-copy-stopped\t") }
        #expect(lines.count == 1, "\(lines)")
        #expect(lines.first.map { $0.contains("arm=1") && $0.contains("cause=writeFailed") } == true)
    }

    /// A copy fault after a `complete` outcome sets the outcome to its cause.
    @Test func aLateCopyFaultAfterACompleteCopySetsItsCause() async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        try await recordTake(studio, hal)
        #expect(studio.lastTake?.secondCopy == .complete(package))

        studio.apply(.secondCopy(uid: "duo", .writeFailed(arm: 2, status: ENOSPC)), generation: studio.generation)
        #expect(studio.lastTake?.secondCopy == .incomplete(package, .full))
        await studio.settle()
    }

    /// The outcome counts the `finished` reports of the copy writers, not the state of their
    /// queues: a `finished` report that the studio has when the wait looks gives `complete`,
    /// while the copy queue is still held.
    @Test func theOutcomeCountsTheFinishedReports() async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        studio.environment.stopLimit = .seconds(3600)
        let hold = CopyHold()
        defer { hold.gate.open() }
        try await holdAtTheStop(studio, hal, hold)
        try await studio.stopRecording()
        studio.apply(.secondCopy(uid: "duo", .finished), generation: studio.generation)
        passTheStopDeadline(studio)
        await studio.secondCopyWait?.value

        #expect(studio.lastTake?.secondCopy == .complete(package))
        hold.gate.open()
        await until("the copy did not end") { studio.secondCopyTakes[studio.generation]?.finished == 2 }
        #expect(studio.lastTake?.secondCopy == .complete(package))
        await studio.settle()
    }

    /// A take that ends before its first record makes no copy package and reports no fault: it
    /// gets no copy outcome.
    @Test func aTakeWithNoRecordHasNoCopyOutcome() async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        _ = try await start(studio, hal)
        try await studio.stopRecording()
        await studio.secondCopyWait?.value

        #expect(studio.lastTake?.take == 1)
        #expect(studio.lastTake?.secondCopy == nil)
        #expect(try names(copies).isEmpty)
        await studio.settle()
    }

    /// A retake while the copy of take 1 still writes clears the result of take 1, but the copy
    /// wait of take 1 still writes one journal line with its outcome.
    @Test func aRetakeKeepsTheCopyOutcomeInTheJournal() async throws {
        let logs = folder.url.appending(path: "logs")
        let log = startLog(in: logs)
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies, log: log)
        studio.environment.stopLimit = .seconds(30)
        let hold = CopyHold()
        defer { hold.gate.open() }
        try await holdAtTheStop(studio, hal, hold)
        try await studio.stopRecording()
        let wait = try #require(studio.secondCopyWait)
        _ = try await studio.startTake(armed: ["t1", "t2"], devices: [duo], playhead: nil, hostTimeNanos: takeStart)
        hold.gate.open()
        await wait.value

        #expect(studio.lastTake == nil)
        #expect(studio.transport == .recording(take: 2))
        try await studio.stopRecording()
        await studio.settle()
        log.drain()
        let lines = try journalLines(of: try #require(journalFiles(in: logs).first))
            .filter { $0.contains("\tdisk\tsecond-copy-outcome\t") }
        #expect(lines.count == 2, "\(lines)")
        #expect(lines.first.map { $0.contains("take=1") && $0.contains("outcome=complete") } == true, "\(lines)")
    }
}
