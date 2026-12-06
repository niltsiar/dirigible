import Foundation
import Testing
import os

@testable import DirigibleApp

/// Criterion C3 (run 2026-12-05-second-disk-copy, run 2026-12-06-ui-polish-release-8): the check of the
/// second-copy folder when a disk hangs, and what counts as a folder.
extension SecondCopySettingTests {
    /// An `exists` that counts its calls, answers true, and holds its first call until the test signals
    /// `release`, as a hung disk does. The test signals `release` in a `defer`.
    private func holdingFirstCall(
        _ app: AppDelegate
    ) -> (calls: OSAllocatedUnfairLock<Int>, release: DispatchSemaphore) {
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let release = DispatchSemaphore(value: 0)
        app.exists = { _ in
            let number = calls.withLock { count -> Int in
                count += 1
                return count
            }
            if number == 1 { release.wait() }
            return true
        }
        return (calls, release)
    }

    /// C3 case h: a refresh while a check holds joins it. `exists` runs once, and both refreshes end
    /// with the same state. The first call of `exists` holds, as a hung disk does.
    @Test func aRefreshWhileACheckHoldsJoinsIt() async throws {
        let copies = try copies("Backup Disk")
        defaults.set(copies.path, forKey: AppDelegate.secondCopyKey)
        let app = app()
        let (calls, release) = holdingFirstCall(app)
        let first = Task { await app.refreshSecondCopyFolderState() }
        let second = Task { await app.refreshSecondCopyFolderState() }
        defer { release.signal() }
        await until("the check is inside exists") { calls.withLock { $0 } == 1 }
        #expect(app.secondCopyFolderState == .checking(copies), "the state stays checking while the check holds")

        release.signal()
        await first.value
        await second.value

        #expect(calls.withLock { $0 } == 1)
        #expect(app.secondCopyFolderState == .there(copies))
    }

    /// A check that returns after the close of Settings does not give the next open an answer.
    @Test func aCheckThatReturnsAfterTheCloseLeavesTheNextOpenAtChecking() async throws {
        let copies = try copies("Backup Disk")
        defaults.set(copies.path, forKey: AppDelegate.secondCopyKey)
        let app = app()
        let (calls, release) = holdingFirstCall(app)
        let open = Task { await app.refreshSecondCopyFolderState() }
        defer { release.signal() }
        await until("the check is inside exists") { calls.withLock { $0 } == 1 }

        open.cancel()
        app.forgetSecondCopyFolderAnswer()
        release.signal()
        await open.value

        #expect(app.secondCopyFolderState == .checking(copies))
        await app.refreshSecondCopyFolderState()
        #expect(app.secondCopyFolderState == .there(copies))
        #expect(calls.withLock { $0 } == 2)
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
        app.exists = { url in
            calls.withLock { $0 += 1 }
            guard url.path == old.path else { return true }
            release.wait()
            return false
        }
        let oldRefresh = Task { await app.refreshSecondCopyFolderState() }
        defer { release.signal() }
        await until("the check of the old folder is inside exists") { calls.withLock { $0 } == 1 }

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
