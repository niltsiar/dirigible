import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The wait of `dirigible record` for the second copy (C8): `waitForSecondCopies()` returns the
/// final outcome of the take after each copy writer ended.
extension SecondCopyTests {
    /// Starts `waitForSecondCopies()` in a main-actor task. After one yield of the caller, a wait
    /// that returns at once has set `returned`.
    func waitForCopies(_ studio: Studio) async -> (task: Task<SecondCopyOutcome?, Never>, returned: Done) {
        let returned = Done()
        let task = Task { @MainActor in
            let outcome = await studio.waitForSecondCopies()
            returned.value = true
            return outcome
        }
        await Task.yield()
        return (task, returned)
    }

    /// A copy held past the stop deadline: the wait does not return while the copy is held, and
    /// after the copy ends it returns `complete`, the value of `lastTake`.
    @Test func theWaitForTheCopiesReturnsTheFinalOutcome() async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        studio.environment.stopLimit = .seconds(3600)
        let hold = CopyHold()
        defer { hold.gate.open() }
        try await holdAtTheStop(studio, hal, hold)
        try await studio.stopRecording()
        passTheStopDeadline(studio)
        await studio.secondCopyWait?.value
        #expect(studio.lastTake?.secondCopy == .incomplete(package, .unfinished))

        let (task, returned) = await waitForCopies(studio)
        #expect(!returned.value, "the wait returned while the copy is held")
        hold.gate.open()
        await until("the wait did not return after the copy ended") { returned.value }
        let outcome = await task.value

        #expect(outcome == .complete(package), "the wait did not give the outcome after the copy ended")
        #expect(outcome == studio.lastTake?.secondCopy)
        await studio.settle()
    }

    /// A copy that ends before the stop deadline: the wait returns `complete` after the copy wait.
    @Test func theWaitForTheCopiesWaitsForTheCopyWait() async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        studio.environment.stopLimit = .seconds(3600)
        let hold = CopyHold()
        defer { hold.gate.open() }
        try await holdAtTheStop(studio, hal, hold)
        try await studio.stopRecording()

        let (task, returned) = await waitForCopies(studio)
        #expect(!returned.value, "the wait returned before the copy wait ended")
        hold.gate.open()
        await until("the wait did not return after the copy ended") { returned.value }
        let outcome = await task.value

        #expect(outcome == .complete(package))
        await studio.settle()
    }

    /// A take with no copy folder: the wait returns nil at once.
    @Test func theWaitForTheCopiesOfATakeWithNoCopyGivesNil() async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: nil)
        try await recordTake(studio, hal)

        let (task, returned) = await waitForCopies(studio)
        await until("the wait of a take with no copy did not return") { returned.value }
        let outcome = await task.value

        #expect(outcome == nil)
        #expect(studio.lastTake?.take == 1)
        await studio.settle()
    }
}
