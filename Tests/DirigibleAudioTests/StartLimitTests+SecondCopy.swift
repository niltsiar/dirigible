import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// Retry Finalize keeps the second-copy outcome of the stop, and a writer that the stop gives up
/// does not hold the copy wait (C6) or the wait of `dirigible record` (C8).
extension StartLimitTests {
    /// A stop while the first attach of `box` waits gives up `box`: its copy writer holds no audio
    /// and ends at the stop, so the copy of `mic` alone decides the outcome, `complete`.
    @Test func anAbandonedWriterLeavesTheCopyComplete() async throws {
        let hal = hal()
        hal.holdAttach("box")
        defer { hal.releaseAttach("box") }
        let copies = folder.url.appending(path: "Copies")
        try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: false)
        let package = copies.appending(path: "Show take 1.dirigible")
        let studio = try await studio(hal, start: .seconds(120), stop: limit)
        studio.secondCopyFolder = copies
        let mics = play(hal, "mic")
        let started = Task { try await studio.startRecording(armed: ["t1", "t2"], playhead: 0) }
        await until("the first attach of box did not wait") { hal.heldAttachCount("box") >= 1 }
        await until("mic wrote no audio") { (studio.writer("mic")?.wavBytes ?? 0) > 0 }

        let (error, _) = await stop(studio) { hal.releaseAttach("box") }
        try await started.value
        await studio.secondCopyWait?.value

        #expect(error == nil)
        #expect(hal.heldAttachCount("box") >= 1, "the attach of box ended before the copy wait")
        #expect(studio.lastTake?.secondCopy == .complete(package))
        hal.releaseAttach("box")
        await mics.wait()
        await studio.settle()
    }

    /// A session writer that misses the stop deadline and a held copy: the copy wait gives
    /// `unfinished`, and Retry Finalize keeps it and the late starts of `lastTake`.
    @Test func aRetryKeepsTheCopyOutcome() async throws {
        let hal = hal()
        defer { hal.releaseAttach("box") }
        let copies = folder.url.appending(path: "Copies")
        try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: false)
        let package = copies.appending(path: "Show take 1.dirigible")
        let studio = try await studio(hal, stop: limit)
        studio.secondCopyFolder = copies
        let hold = CopyHold()
        defer { hold.gate.open() }
        studio.environment.secondCopyGate = hold.closure
        // The copy is held to the end of the test, so only the real stop deadline ends the wait.
        studio.environment.secondCopyNow = { .now }
        let inputs = [play(hal, "mic"), play(hal, "box")]
        try await studio.startRecording(armed: ["t1", "t2"], playhead: 0)
        try await Task.sleep(for: .seconds(1))
        await until("the copy package was not made") { FileManager.default.fileExists(atPath: package.path) }
        hold.hold()
        try await holdComeBack(studio.writer("box"), hal, "box")
        let (error, _) = await stop(studio) { hal.releaseAttach("box") }
        #expect(error == .writerDidNotStop("Box"))
        await studio.secondCopyWait?.value
        #expect(studio.lastTake?.secondCopy == .incomplete(package, .unfinished))
        studio.lastTake?.lateStarts = ["t1"]

        hal.releaseAttach("box")
        for input in inputs { await input.wait() }
        studio.environment.stopLimit = busy
        try await studio.retryFinalize()

        #expect(studio.pendingTake == nil)
        #expect(studio.lastTake?.secondCopy == .incomplete(package, .unfinished))
        #expect(studio.lastTake?.lateStarts == ["t1"])
        hold.gate.open()
        await studio.settle()
    }

    /// A session writer that misses the stop deadline: the stop ends its copy as `unfinished`, so
    /// the copy ends while the writer queue is still held, Quit no longer counts it, and the frames
    /// that the writer writes after its release are not in the copy.
    @Test func theStopEndsTheCopyOfALateWriter() async throws {
        let hal = hal()
        defer { hal.releaseAttach("box") }
        let copies = folder.url.appending(path: "Copies")
        try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: false)
        let package = copies.appending(path: "Show take 1.dirigible")
        let capture = package.appending(path: "Capture")
        let studio = try await studio(hal, stop: limit)
        studio.secondCopyFolder = copies
        let writers = SecondCopyWriters()
        studio.secondCopyWriters = writers
        let inputs = [play(hal, "mic"), play(hal, "box")]
        try await studio.startRecording(armed: ["t1", "t2"], playhead: 0)
        #expect(writers.count == 2)
        await until("box wrote no copy segment") {
            (try? FileManager.default.contentsOfDirectory(atPath: capture.path))?.contains { $0.hasPrefix("take1-2-") }
                == true
        }
        try await holdComeBack(studio.writer("box"), hal, "box")
        let (error, _) = await stop(studio) { hal.releaseAttach("box") }
        #expect(error == .writerDidNotStop("Box"))
        let late = try #require(studio.unfinishedWriters.first?.writer)

        await until("the copy of box did not end at the stop") { studio.secondCopyEnded }
        await until("Quit still counts the copy of box") { writers.count == 0 }
        #expect(hal.heldAttachCount("box") >= 1, "the attach of box ended before the copy")
        await studio.secondCopyWait?.value
        #expect(studio.lastTake?.secondCopy == .incomplete(package, .unfinished))
        let files = { () throws -> [String: Data] in
            Dictionary(
                uniqueKeysWithValues: try FileManager.default.contentsOfDirectory(atPath: capture.path).map {
                    ($0, try Data(contentsOf: capture.appending(path: $0)))
                })
        }
        let before = try files()
        #expect(before.keys.contains { $0.hasPrefix("take1-2-") }, "\(before.keys.sorted())")

        hal.releaseAttach("box")
        _ = await late.finish()
        #expect(late.finishRecord != nil)
        for input in inputs { await input.wait() }
        let same = try files() == before
        #expect(same, "the copy changed after the release of box")
        #expect(studio.lastTake?.secondCopy == .incomplete(package, .unfinished))
        studio.environment.stopLimit = busy
        try await studio.retryFinalize()
        #expect(studio.lastTake?.secondCopy == .incomplete(package, .unfinished))
        await studio.settle()
    }

    /// A session writer that misses the stop deadline, and a copy that is not held: the wait of
    /// `dirigible record` returns `unfinished` while the writer queue is still held.
    @Test func theWaitForTheCopiesEndsWhileALateWriterIsHeld() async throws {
        let hal = hal()
        defer { hal.releaseAttach("box") }
        let copies = folder.url.appending(path: "Copies")
        try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: false)
        let package = copies.appending(path: "Show take 1.dirigible")
        let capture = package.appending(path: "Capture")
        let studio = try await studio(hal, stop: limit)
        studio.secondCopyFolder = copies
        let inputs = [play(hal, "mic"), play(hal, "box")]
        try await studio.startRecording(armed: ["t1", "t2"], playhead: 0)
        await until("box wrote no copy segment") {
            (try? FileManager.default.contentsOfDirectory(atPath: capture.path))?.contains { $0.hasPrefix("take1-2-") }
                == true
        }
        try await holdComeBack(studio.writer("box"), hal, "box")
        let (error, _) = await stop(studio) { hal.releaseAttach("box") }
        #expect(error == .writerDidNotStop("Box"))

        let returned = Done()
        let wait = Task { @MainActor in
            let outcome = await studio.waitForSecondCopies()
            returned.value = true
            return outcome
        }
        await until("the wait for the copies did not return while box is held") { returned.value }
        #expect(hal.heldAttachCount("box") >= 1, "the attach of box ended before the wait returned")
        let outcome = await wait.value
        #expect(outcome == .incomplete(package, .unfinished))

        hal.releaseAttach("box")
        for input in inputs { await input.wait() }
        studio.environment.stopLimit = busy
        try await studio.retryFinalize()
        await studio.settle()
    }
}
