import Foundation
import Testing
import os

/// The wait helper `until`: its last check, its hang bound, and the WAIT line of an open wait.
/// The cases hold the main thread, so they run one at a time.
@Suite(.serialized) @MainActor struct UntilTests {
    /// A stall past the bound can queue a main-queue job behind the poll that ends the stall. An
    /// example is the retry of a refused draw (`TimelineDocumentView`). The wait gives that job one
    /// more turn before it records the issue. The poll sleeps 10 ms. The job is due at 25 ms. The
    /// hold takes the main thread for 60 ms. Both timers fire during the hold, so the sleep resume
    /// enters the main queue before the job. The resume then sees the clock past the 30 ms bound.
    @Test func aJobThatAStallQueuedRunsBeforeTheLastCheck() async {
        var done = false
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(25)) { done = true }
        DispatchQueue.main.async { Thread.sleep(forTimeInterval: 0.06) }
        await WaitSettings.$bound.withValue(.milliseconds(30)) {
            await until("the job that the stall queued did not run") { done }
        }
    }

    @Test func aWaitPastTheHangBoundRecordsItsMessage() async {
        await WaitSettings.$bound.withValue(.seconds(1)) {
            await withKnownIssue {
                await until("the condition stayed false") { false }
            } matching: { issue in
                issue.description.contains("the condition stayed false (hang bound 1.0 seconds)")
            }
        }
    }

    /// The condition holds before the bound, so the wait records no issue.
    @Test func aWaitThatEndsBeforeTheHangBoundPasses() async {
        let start = ContinuousClock.now
        await WaitSettings.$bound.withValue(.seconds(1)) {
            await until("the half second passes") { ContinuousClock.now - start >= .milliseconds(500) }
        }
    }

    /// The wait ends only when its own WAIT line is in the sink, so the line comes while the wait
    /// is open. The line starts with the name of the test.
    @Test func anOpenWaitWritesItsLineWhileItWaits() async {
        let lines = OSAllocatedUnfairLock(initialState: [String]())
        await WaitSettings.$bound.withValue(.seconds(10)) {
            await WaitSettings.$reportAge.withValue(.seconds(1)) {
                await WaitSettings.$sink.withValue({ line in lines.withLock { $0.append(line) } }) {
                    await until("the wait writes its line") {
                        lines.withLock { lines in
                            lines.contains {
                                $0.hasPrefix("anOpenWaitWritesItsLineWhileItWaits() WAIT until ")
                                    && $0.hasSuffix(" s the wait writes its line")
                            }
                        }
                    }
                }
            }
        }
    }

    /// A wait that ends before the report age writes no line. The age is 30 s, so a stall of the
    /// poll under load does not reach it.
    @Test func aShortWaitWritesNoLine() async {
        let lines = OSAllocatedUnfairLock(initialState: [String]())
        let start = ContinuousClock.now
        await WaitSettings.$reportAge.withValue(.seconds(30)) {
            await WaitSettings.$sink.withValue({ line in lines.withLock { $0.append(line) } }) {
                await until("the half second passes") { ContinuousClock.now - start >= .milliseconds(500) }
            }
        }
        #expect(lines.withLock { $0 } == [])
    }

    @Test func theHangBoundReadsItsValue() {
        #expect(hangBound(nil) == .seconds(600))
        #expect(hangBound("30") == .seconds(30))
        withKnownIssue {
            #expect(hangBound("abc") == .seconds(600))
        } matching: { issue in
            issue.description.contains("DIRIGIBLE_WAIT_LIMIT")
        }
    }
}
