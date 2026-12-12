import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// A copy package that leaves its path during the take and comes back (C5 g), also after a rename.
extension SecondCopyTests {
    /// Starts take 1, waits for its first copy frames, and moves the copy package away from its
    /// path. With `renamed`, the package first gets that path and the flush at 5 s follows it.
    /// `back` gets the moved copy, whose `.lock` has another inode, as after a detach and a
    /// reattach of the copy disk. Then a layout change makes the copy open its next segment, and
    /// the call returns when that segment exists or the copy stopped.
    func replaceThePackage(
        _ studio: Studio, _ hal: TestHAL, renamed: URL? = nil, back: (URL) throws -> Void
    ) async throws {
        let (input, start) = try await startCopy(studio, hal)
        var clock = start
        if let renamed { try await move(to: renamed, input, &clock, studio, seconds: 5) }
        let path = renamed ?? package
        let capture = path.appending(path: "Capture")
        let away = folder.url.appending(path: "Away.dirigible")
        try FileManager.default.copyItem(at: path, to: away)
        try FileManager.default.removeItem(at: path)
        try back(away)

        let wide = clock.run(seconds: 0.5).map { record in
            var record = record
            record.buffers = [[Float](repeating: 0.25, count: record.frameCount * 3)]
            return record
        }
        input.play(wide)
        await input.wait()
        await until("the copy neither opened a segment nor stopped") {
            FileManager.default.fileExists(atPath: capture.appending(path: "take1-1-2.caf").path)
                || studio.secondCopyState != .recording
        }
    }

    /// With the package back at its path, the next copy segment (a layout change) opens in it;
    /// with no package there, the copy stops as `notAvailable` and makes nothing at that path.
    @Test(arguments: [true, false])
    func aCopyPackageThatComesBackGetsTheNextSegment(restored: Bool) async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        try await replaceThePackage(studio, hal) { away in
            if restored { try FileManager.default.moveItem(at: away, to: package) }
        }
        let next = package.appending(path: "Capture/take1-1-2.caf")
        if restored {
            await #expect(throws: StudioError.locked) { _ = try await Studio.open(package) }
        } else {
            #expect(studio.secondCopyState == .stopped(.notAvailable))
        }
        try await studio.stopRecording()
        await studio.secondCopyWait?.value

        if restored {
            #expect(studio.lastTake?.secondCopy == .complete(package))
            let sessionClip = takeClips(studio.session).first { $0.hasPrefix("t1 take1-1-2 ") }
            let frames = try readAudio(next).samples.count
            #expect(sessionClip?.hasSuffix(" \(frames)") == true, "\(String(describing: sessionClip)) \(frames)")
        } else {
            #expect(studio.lastTake?.secondCopy == .incomplete(package, .notAvailable))
            #expect(!FileManager.default.fileExists(atPath: package.path))
        }
        await studio.settle()
    }

    /// A package that comes back at the path that the copy followed after a rename gets the next
    /// segment, and the outcome names that path.
    @Test func aRenamedCopyPackageThatComesBackGetsTheNextSegment() async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        let renamed = copies.appending(path: "Renamed.dirigible")
        try await replaceThePackage(studio, hal, renamed: renamed) { away in
            try FileManager.default.moveItem(at: away, to: renamed)
        }
        #expect(studio.secondCopyState == .recording)
        try await studio.stopRecording()
        await studio.secondCopyWait?.value

        #expect(identity(studio.lastTake?.secondCopy) == .complete(packageIdentity(renamed)))
        #expect(FileManager.default.fileExists(atPath: renamed.appending(path: "Capture/take1-1-2.caf").path))
        await studio.settle()
    }

    /// A rename after the last flush, before the stop, is in the outcome: the last copy writer
    /// reads the path once more before it drops the lock.
    @Test func aRenameAfterTheLastFlushIsInTheOutcome() async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        let renamed = copies.appending(path: "Renamed.dirigible")
        let (input, start) = try await startCopy(studio, hal)
        var clock = start
        // 1.5 s of device frames: the first flush comes at 5 s.
        try await move(to: renamed, input, &clock, studio, seconds: 1)
        try await studio.stopRecording()
        await studio.secondCopyWait?.value

        #expect(identity(studio.lastTake?.secondCopy) == .complete(packageIdentity(renamed)))
        #expect(takeClips(studio.session) == ["t1 take1-1-1 0 72000", "t2 take1-2-1 0 72000"])
        await studio.settle()
    }

    /// A folder at the package path with no `session.xml` is not the package: the copy stops as
    /// `notAvailable`, opens no segment in it, and does not lock it.
    @Test func aFolderWithNoSessionAtThePackagePathGetsNoLock() async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        try await replaceThePackage(studio, hal) { away in
            try FileManager.default.moveItem(at: away, to: package)
            try FileManager.default.removeItem(at: package.appending(path: "session.xml"))
        }

        #expect(studio.secondCopyState == .stopped(.notAvailable))
        #expect(!FileManager.default.fileExists(atPath: package.appending(path: "Capture/take1-1-2.caf").path))
        // Throws `.locked` while the copy holds the folder.
        _ = try PackageLock(package)
        try await studio.stopRecording()
        await studio.secondCopyWait?.value

        #expect(studio.lastTake?.secondCopy == .incomplete(package, .notAvailable))
        await studio.settle()
    }
}
