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

    /// C7 case b: checks of more folders than the concurrency pool has threads all hold in `isFolder`, as
    /// on a hung disk. A new `@concurrent` task still runs, and a main-actor sleep still ends.
    @Test func heldChecksLeaveTheConcurrencyPoolFree() async {
        let count = ProcessInfo.processInfo.activeProcessorCount + 1
        let entered = OSAllocatedUnfairLock(initialState: 0)
        let release = DispatchSemaphore(value: 0)
        let hung: @Sendable (URL) -> Bool = { _ in
            entered.withLock { $0 += 1 }
            release.wait()
            return false
        }
        let checks = (0..<count).map { number in
            let disk = folder.url.appending(path: "Disk \(number)", directoryHint: .isDirectory)
            return Task { await secondCopyFolderExists(disk, isFolder: hung) }
        }
        defer { for _ in 0..<count { release.signal() } }
        await until("each check is inside isFolder") { entered.withLock { $0 } == count }

        let ran = OSAllocatedUnfairLock(initialState: false)
        Task { @concurrent in ran.withLock { $0 = true } }
        await until("a new @concurrent task runs while the checks hold") { ran.withLock { $0 } }
        let slept = OSAllocatedUnfairLock(initialState: false)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(10))
            slept.withLock { $0 = true }
        }
        await until("a main-actor sleep ends while the checks hold") { slept.withLock { $0 } }

        for _ in 0..<count { release.signal() }
        for check in checks { #expect(await check.value == false) }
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

    /// A check that returns after the close of Settings does not give the next open an answer.
    @Test func aCheckThatReturnsAfterTheCloseLeavesTheNextOpenAtChecking() async throws {
        let copies = try copies("Backup Disk")
        defaults.set(copies.path, forKey: AppDelegate.secondCopyKey)
        let app = app()
        let (calls, release) = holdingFirstCall(app)
        let open = Task { await app.refreshSecondCopyFolderState() }
        defer { release.signal() }
        await until("the check is inside isFolder") { calls.withLock { $0 } == 1 }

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

    /// The CLI takes a folder only: a plain file at the stored path reads as not available, as a missing
    /// path does. A folder at the same place shows that the check reaches the default.
    @Test func aPlainFileAtTheStoredPathIsNotAvailable() async throws {
        let file = folder.url.appending(path: "Copies")
        try Data("x".utf8).write(to: file)
        defaults.set(file.path, forKey: AppDelegate.secondCopyKey)
        let app = app()

        await app.refreshSecondCopyFolderState()

        #expect(app.secondCopyFolderState == .missing(URL(fileURLWithPath: file.path, isDirectory: true)))
        let copies = try copies("Real")
        app.setSecondCopyFolder(copies)
        await app.refreshSecondCopyFolderState()
        #expect(app.secondCopyFolderState == .there(copies))
    }
}
