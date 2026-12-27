import Foundation
import Testing
import os

@testable import DirigibleApp

/// Criterion C3 (run 2026-12-05-second-disk-copy, run 2026-12-06-ui-polish-release-8) and criterion C7
/// (run 2026-12-07-release-8-hardening): the check of the second-copy folder when a disk hangs, and what
/// counts as a folder.
extension SecondCopySettingTests {
    /// C7 case a: `isFolder` runs on a queue of its own, not on a thread of the concurrency pool, so a
    /// hung disk holds no pool thread.
    @Test func theFolderCheckRunsOffTheConcurrencyPool() async throws {
        let copies = try copies("Backup Disk")
        defaults.set(copies.path, forKey: AppDelegate.secondCopyKey)
        let app = app()
        let label = OSAllocatedUnfairLock<String?>(initialState: nil)
        app.isFolder = { _ in
            label.withLock { $0 = String(cString: __dispatch_queue_get_label(nil)) }
            return true
        }

        await app.refreshSecondCopyFolderState()

        #expect(app.secondCopyFolderState == .there(copies), "the check reached isFolder")
        let queue = try #require(label.withLock { $0 })
        #expect(!queue.contains("cooperative"), "isFolder ran on the queue \(queue)")
    }

    /// An `isFolder` that counts its calls, answers true, and holds its first call until the test signals
    /// `release`, as a hung disk does. The test signals `release` in a `defer`.
    private func holdingFirstCall(
        _ app: AppDelegate
    ) -> (calls: OSAllocatedUnfairLock<Int>, release: DispatchSemaphore) {
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let release = DispatchSemaphore(value: 0)
        app.isFolder = { _ in
            let number = calls.withLock { count -> Int in
                count += 1
                return count
            }
            if number == 1 { release.wait() }
            return true
        }
        return (calls, release)
    }

    /// C3 case h: a refresh while a check holds joins it. `isFolder` runs once, and both refreshes end
    /// with the same state. The first call of `isFolder` holds, as a hung disk does.
    @Test func aRefreshWhileACheckHoldsJoinsIt() async throws {
        let copies = try copies("Backup Disk")
        defaults.set(copies.path, forKey: AppDelegate.secondCopyKey)
        let app = app()
        let (calls, release) = holdingFirstCall(app)
        let first = Task { await app.refreshSecondCopyFolderState() }
        let second = Task { await app.refreshSecondCopyFolderState() }
        defer { release.signal() }
        await until("the check is inside isFolder") { calls.withLock { $0 } == 1 }
        #expect(app.secondCopyFolderState == .checking(copies), "the state stays checking while the check holds")

        release.signal()
        await first.value
        await second.value

        #expect(calls.withLock { $0 } == 1)
        #expect(app.secondCopyFolderState == .there(copies))
    }

    /// A refresh joins only a check of its own folder. The check of folder A holds, as a hung disk does;
    /// the folder B that the user then chooses gets its own check and leaves `checking` while A holds.
    /// When A returns, its answer does not write the state of B.
    @Test func aNewFolderStartsItsOwnCheckWhileTheOldOneHolds() async throws {
        let (old, new) = (try copies("Old"), try copies("New"))
        defaults.set(old.path, forKey: AppDelegate.secondCopyKey)
        let app = app()
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let release = DispatchSemaphore(value: 0)
        app.isFolder = { url in
            calls.withLock { $0 += 1 }
            guard url.path == old.path else { return true }
            release.wait()
            return false
        }
        let oldRefresh = Task { await app.refreshSecondCopyFolderState() }
        defer { release.signal() }
        await until("the check of the old folder is inside isFolder") { calls.withLock { $0 } == 1 }

        app.setSecondCopyFolder(new)
        let newRefresh = Task { await app.refreshSecondCopyFolderState() }
        await until("the new folder leaves checking while the old check holds") {
            app.secondCopyFolderState == .there(new)
        }
        release.signal()
        await oldRefresh.value
        await newRefresh.value

        #expect(app.secondCopyFolderState == .there(new), "the answer of the old folder does not reach the new one")
        #expect(calls.withLock { $0 } == 2)
    }
}
