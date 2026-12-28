import AppKit
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Holds the first copy job after `hold()` on its own queue until `release()`.
private final class CopyBlock: Sendable {
    private let (gate, armed) = (Gate(), LockedFlag())

    var closure: @Sendable () -> Void { { [gate, armed] in gate.waitOnce(when: armed.value) } }

    func hold() { armed.value = true }
    func release() { gate.open() }
}

/// A Record that a test runs during a Quit: whether Record was on, and what the start gave.
@MainActor private final class RecordAttempt {
    var could: Bool?
    var start: RecordStart?
}

/// Criterion C11 (run 2026-12-05-second-disk-copy) and C6 (run 2026-12-07-release-8-hardening):
/// Quit, after its settle, asks while a copy writer of the app has not ended, in any take and any
/// window, also a closed one. Wait keeps the Quit pending until the copy writers end or the wait
/// limit passes, and then Quit asks again. Quit Now does not wait.
extension ChromeTests {
    /// Records 0.5 s with a second copy, holds the copy queue, and stops. After the stop, the copy
    /// writers have not ended.
    private func stopWithAHeldCopy(_ block: CopyBlock) async throws -> (SessionWindow, Studio) {
        let (model, studio, _) = try await open(tracks: 1)
        let copies = folder.url.appending(path: "Copies")
        try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
        studio.secondCopyFolder = copies
        studio.environment.secondCopyGate = block.closure
        studio.environment.stopLimit = .milliseconds(300)
        model.armed = ["t1"]
        await model.record()
        try #require(model.canStop, "the take runs")
        await hal.feed(seconds: 0.5)
        try await Task.sleep(for: .milliseconds(600))
        await until("the copy package exists") {
            ((try? FileManager.default.contentsOfDirectory(atPath: copies.path)) ?? []).isEmpty == false
        }
        block.hold()
        await model.stop()
        try #require(!studio.secondCopyEnded, "the copy writers have ended")
        return (model, studio)
    }

    /// The Quit of the app: `answers` answer the copy questions in order (true for Wait), and Quit
    /// Now answers each later one. The other questions say yes. `act` runs at each copy question
    /// with its number from 1. Returns the first reply of Quit, the number of copy questions, and
    /// the final reply with the count of copy writers at the moment of that reply.
    private func quit(answers: [Bool], then act: @escaping @MainActor (Int) -> Void = { _ in }) async
        -> (answer: NSApplication.TerminateReply, asked: Int, reply: Bool?, writersAtReply: Int?)
    {
        let writers = app.secondCopyWriters
        var asked = 0
        var reply: Bool?
        var writersAtReply: Int?
        app.confirmQuit = { _, _, _ in true }
        app.confirmWaitForCopy = {
            asked += 1
            act(asked)
            return asked <= answers.count && answers[asked - 1]
        }
        app.replyToTerminate = {
            reply = $0
            writersAtReply = writers.count
        }
        let answer = app.applicationShouldTerminate(NSApp)
        if answer == .terminateLater { await until("Quit replies") { reply != nil } }
        return (answer, asked, reply, writersAtReply)
    }

    /// Releases the copy of `block` and waits until no copy writer of the app writes.
    private func endTheCopy(_ block: CopyBlock) async {
        block.release()
        await until("the copy ends") { app.secondCopyWriters.count == 0 }
    }

    /// Wait, and a Record during the wait: no take starts, because the reply of the Quit ends the
    /// app. Take 2 has no copy, so the end of the held copy ends the wait.
    @Test func recordDuringTheCopyWaitStartsNoTake() async throws {
        let block = CopyBlock()
        defer { block.release() }
        let (model, studio) = try await stopWithAHeldCopy(block)
        studio.secondCopyFolder = nil
        app.copyWaitLimit = waitBound
        try #require(model.canRecord, "Record is off before the Quit")
        let attempt = RecordAttempt()

        let result = await quit(answers: [true]) { _ in
            Task { @MainActor in
                attempt.could = model.canRecord
                attempt.start = await model.startTake(armed: ["t1"], playhead: nil)
                block.release()
            }
        }

        #expect(attempt.start == .busy(.quit), "Record started a take during the Quit")
        #expect(attempt.could == false, "Record was on during the Quit")
        #expect(result.reply == true)
        if model.canStop { await model.stop() }
        await model.close()
    }

    /// The microphone prompt of a Record is open when Quit comes, and the user answers it during the
    /// Wait: no take starts, because the reply of the Quit ends the app.
    @Test func aMicrophoneAnswerDuringTheCopyWaitStartsNoTake() async throws {
        let (block, prompt, granted) = (CopyBlock(), AsyncGate(), LockedFlag())
        defer {
            block.release()
            prompt.open()
        }
        let (model, studio) = try await stopWithAHeldCopy(block)
        studio.secondCopyFolder = nil
        app.copyWaitLimit = waitBound
        studio.environment.microphoneAccess = { granted.value ? nil : .notDetermined }
        model.requestMicrophoneAccess = {
            await prompt.wait()
            granted.value = true
            return true
        }
        let record = Task { await model.startTake(armed: ["t1"], playhead: nil) }
        await prompt.entered()

        let result = await quit(answers: [true]) { _ in
            Task { @MainActor in
                prompt.open()
                _ = await record.value
                block.release()
            }
        }

        #expect(result.reply == true)
        #expect(!model.canStop, "the reply of the Quit ended the app during a take")
        #expect(await record.value == .busy(.quit), "a cancelled Quit leaves the window open")
        if model.canStop { await model.stop() }
        await model.close()
    }

    /// Quit Now: the Quit replies at once, with a copy writer that has not ended.
    @Test func quitNowDoesNotWaitForTheCopy() async throws {
        let block = CopyBlock()
        defer { block.release() }
        let (model, _) = try await stopWithAHeldCopy(block)

        let result = await quit(answers: [false])

        #expect(result.asked == 1)
        #expect(result.reply == true)
        #expect(result.writersAtReply == 1)
        await endTheCopy(block)
        await model.close()
    }

    /// The copy of take 1 still writes, and take 2 has no copy: Quit asks for the copy of take 1.
    @Test func theHeldCopyOfAnEarlierTakeGivesAQuestion() async throws {
        let block = CopyBlock()
        defer { block.release() }
        let (model, studio) = try await stopWithAHeldCopy(block)
        studio.secondCopyFolder = nil
        await model.record()
        try #require(model.canStop, "take 2 runs")
        await hal.feed(seconds: 0.5)
        await model.stop()
        try #require(studio.lastTake?.take == 2 && studio.lastTake?.secondCopy == nil, "take 2 has a copy")

        let result = await quit(answers: [false])

        #expect(result.asked == 1)
        #expect(result.reply == true)
        #expect(result.writersAtReply == 1)
        await endTheCopy(block)
        await model.close()
    }

    /// The window of a held copy closes, and no window is open: Quit still asks.
    @Test func theHeldCopyOfAClosedWindowGivesAQuestion() async throws {
        let block = CopyBlock()
        defer { block.release() }
        let (model, _) = try await stopWithAHeldCopy(block)
        await model.close()
        try #require(app.windows.isEmpty, "a window is open")

        let result = await quit(answers: [false])

        #expect(result.answer == .terminateLater)
        #expect(result.asked == 1)
        #expect(result.reply == true)
        await endTheCopy(block)
    }

    /// Wait, Wait again, and then the copy ends: the Quit replies after two questions. The second
    /// Wait has the hang bound as its limit, so only the end of the copy ends it.
    @Test func aSecondWaitEndsWithTheCopy() async throws {
        let block = CopyBlock()
        defer { block.release() }
        let (model, _) = try await stopWithAHeldCopy(block)
        app.copyWaitLimit = .milliseconds(100)

        let result = await quit(answers: [true, true]) { asked in
            guard asked == 2 else { return }
            app.copyWaitLimit = waitBound
            Task { @MainActor in block.release() }
        }

        #expect(result.asked == 2)
        #expect(result.reply == true)
        #expect(result.writersAtReply == 0)
        #expect(copyQuestion().buttons.map(\.title) == [L10n.secondCopyQuitWait.text, L10n.secondCopyQuitNow.text])
        #expect(copyQuestion().buttons.map(\.keyEquivalent) == ["\r", ""])
        await model.close()
    }
}
