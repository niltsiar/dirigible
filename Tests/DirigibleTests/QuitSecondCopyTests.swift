import AppKit
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Holds the first copy job after `hold()` on its own queue until `release()`.
private final class CopyBlock: @unchecked Sendable {
    private let held = NSLock()
    private var isHeld = false
    private var used = false
    private let semaphore = DispatchSemaphore(value: 0)

    var closure: @Sendable () -> Void {
        { [self] in
            let block = held.withLock { () -> Bool in
                guard isHeld, !used else { return false }
                used = true
                return true
            }
            if block { semaphore.wait() }
        }
    }

    func hold() { held.withLock { isHeld = true } }
    func release() { semaphore.signal() }
}

/// Criterion C11 (run 2026-12-05-second-disk-copy): Quit, after its settle, asks to wait while a copy
/// writer has not ended. Wait keeps the Quit pending until the copy writers end. Quit Now does not wait.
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

    /// The Quit of `studio`: `wait` answers the copy question, the other questions say yes. Returns
    /// the number of copy questions, and the reply with the copy state at the moment of the reply.
    private func quit(_ studio: Studio, wait: Bool, then act: @escaping @MainActor () -> Void = {}) async
        -> (asked: Int, reply: Bool?, endedAtReply: Bool?)
    {
        var asked = 0
        var reply: Bool?
        var endedAtReply: Bool?
        app.confirmQuit = { _, _, _ in true }
        app.confirmWaitForCopy = {
            asked += 1
            act()
            return wait
        }
        app.replyToTerminate = {
            reply = $0
            endedAtReply = studio.secondCopyEnded
        }
        let answer = app.applicationShouldTerminate(NSApp)
        if answer == .terminateLater { await until("Quit replies") { reply != nil } }
        return (asked, reply, endedAtReply)
    }

    /// Wait: the Quit replies only after the copy writers ended. The release comes from a task that
    /// runs after the question returns, so a Quit that ignores the answer replies before it.
    @Test func waitKeepsTheQuitPendingUntilTheCopyEnds() async throws {
        let block = CopyBlock()
        defer { block.release() }
        let (model, studio) = try await stopWithAHeldCopy(block)

        let result = await quit(studio, wait: true) { Task { @MainActor in block.release() } }

        #expect(result.asked == 1)
        #expect(result.reply == true)
        #expect(result.endedAtReply == true, "the Quit replied while a copy writer still wrote")
        await model.close()
    }

    /// Quit Now: the Quit replies at once, with a copy writer that has not ended.
    @Test func quitNowDoesNotWaitForTheCopy() async throws {
        let block = CopyBlock()
        defer { block.release() }
        let (model, studio) = try await stopWithAHeldCopy(block)

        let result = await quit(studio, wait: false)

        #expect(result.asked == 1)
        #expect(result.reply == true)
        #expect(result.endedAtReply == false)
        block.release()
        await until("the copy ends") { studio.secondCopyEnded }
        await model.close()
    }

    /// Control: a copy that ended before the Quit gives no question.
    @Test func aCopyThatEndedGivesNoQuestion() async throws {
        let block = CopyBlock()
        let (model, studio) = try await stopWithAHeldCopy(block)
        block.release()
        await until("the copy ends") { studio.secondCopyEnded }

        let result = await quit(studio, wait: false)

        #expect(result.asked == 0)
        #expect(result.reply == true)
        await model.close()
    }
}

/// The text of the question that Quit asks while a copy writes (decision 0010, Voice), with the
/// English table.
@MainActor struct QuitSecondCopyTests {
    /// The message says what runs, the detail says what Quit Now costs, and the buttons keep their
    /// order and keys: Wait takes Return, Quit Now is destructive and takes no key.
    @Test func theQuestionSaysWhatQuitNowCosts() async throws {
        try await HeaderStateLineTests().withStrings("en") {
            let alert = copyQuestion()

            #expect(alert.messageText == "The second copy is still writing.")
            #expect(alert.informativeText == "If you quit now, the copy of the last take won't be complete.")
            #expect(alert.buttons.map(\.title) == ["Wait", "Quit Now"])
            #expect(alert.buttons.map(\.keyEquivalent) == ["\r", ""])
            #expect(alert.buttons.map(\.hasDestructiveAction) == [false, true])
        }
    }
}
