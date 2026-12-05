import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// Retry Finalize keeps the second-copy outcome of the stop (C6).
extension StartLimitTests {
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
}
