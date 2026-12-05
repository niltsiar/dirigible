import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// A copy package that leaves its path during the take and comes back (C5 g).
extension SecondCopyTests {
    /// The copy package is replaced by a copy of itself during the take, so the `.lock` of the take
    /// has another inode, as after a detach and a reattach of the copy disk. With the package back
    /// at its path, the next copy segment (a layout change) opens in it; with no package there, the
    /// copy stops as `notAvailable` and makes nothing at that path.
    @Test(arguments: [true, false])
    func aCopyPackageThatComesBackGetsTheNextSegment(restored: Bool) async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        let input = try await start(studio, hal)
        var clock = DeviceClock()
        input.play(run(&clock, 0.5))
        await input.wait()
        let capture = package.appending(path: "Capture")
        await until("the copy segment did not open") {
            FileManager.default.fileExists(atPath: capture.appending(path: "take1-1-1.caf").path)
        }
        let away = folder.url.appending(path: "Away.dirigible")
        try FileManager.default.copyItem(at: package, to: away)
        try FileManager.default.removeItem(at: package)
        if restored { try FileManager.default.moveItem(at: away, to: package) }

        let wide = clock.run(seconds: 0.5).map { record in
            var record = record
            record.buffers = [[Float](repeating: 0.25, count: record.frameCount * 3)]
            return record
        }
        input.play(wide)
        await input.wait()
        let next = capture.appending(path: "take1-1-2.caf")
        await until("the copy neither opened a segment nor stopped") {
            FileManager.default.fileExists(atPath: next.path) || studio.secondCopyState != .recording
        }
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
}
