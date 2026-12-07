import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// A copy package, its `Capture/`, or one copy CAF that is removed during the take: `write` and
/// `F_FULLFSYNC` succeed on a removed file (probe-unlink), so the 5 s flush finds the removal.
extension SecondCopyTests {
    enum Removal: String, CaseIterable, CustomTestStringConvertible {
        case package, capture, caf, none
        var testDescription: String { rawValue }
    }

    /// Starts take 1, plays 1 s with `removal` after the first copy segment opens, and returns
    /// when the copy wrote that second: less than 5 s of device frames, so no flush came yet.
    func remove(_ removal: Removal, _ studio: Studio, _ hal: TestHAL) async throws -> (SyntheticInput, DeviceClock) {
        let input = try await start(studio, hal)
        var clock = DeviceClock()
        input.play(run(&clock, 0.5))
        await input.wait()
        let capture = package.appending(path: "Capture")
        // Arm 2 opens after arm 1, and both open before the first frame.
        await until("the copy segment did not open") { hasFrames(capture.appending(path: "take1-2-1.caf")) }
        switch removal {
        case .package: try FileManager.default.removeItem(at: package)
        case .capture: try FileManager.default.removeItem(at: capture)
        case .caf: try FileManager.default.removeItem(at: capture.appending(path: "take1-1-1.caf"))
        case .none: break
        }
        input.play(run(&clock, 0.5))
        await input.wait()
        // The writer sends each record to the copy before the session write.
        let session = url.appending(path: "Capture/take1-1-1.caf")
        await until("the session did not write 1 s") { (try? readAudio(session).samples.count) == 48_000 }
        await until("the copy did not write its buffer") { studio.writer("duo")?.copy?.heldFrames == 0 }
        return (input, clock)
    }

    /// The flush at 5 s of device frames stops the copy as `notAvailable`, and the outcome keeps
    /// it. Control: no removal gives `complete` and one segment for each track.
    @Test(arguments: [Removal.package, .capture, .none])
    func aRemovedCopyStopsAtTheFlush(removal: Removal) async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        let (input, after) = try await remove(removal, studio, hal)
        var clock = after
        #expect(studio.secondCopyState == .recording)

        input.play(run(&clock, 5))
        await input.wait()
        if removal != .none {
            await until("the copy did not stop") { studio.secondCopyState == .stopped(.notAvailable) }
        }
        try await studio.stopRecording()
        await studio.secondCopyWait?.value

        switch removal {
        case .none:
            #expect(studio.lastTake?.secondCopy == .complete(package))
            #expect(
                try names(package.appending(path: "Capture")) == [
                    "take1-1-1.caf", "take1-1-1.sidecar", "take1-2-1.caf", "take1-2-1.sidecar",
                ])
        default:
            #expect(studio.lastTake?.secondCopy == .incomplete(package, .notAvailable))
        }
        #expect(takeClips(studio.session) == ["t1 take1-1-1 0 288000", "t2 take1-2-1 0 288000"])
        await studio.settle()
    }

    /// A removed copy CAF stops its arm at the flush; 1 s of device frames later the arm opens
    /// its next segment and records again, and the outcome stays `notAvailable`.
    @Test func aRemovedCopyFileOpensTheNextSegment() async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        let (input, after) = try await remove(.caf, studio, hal)
        var clock = after
        #expect(studio.secondCopyState == .recording)

        input.play(run(&clock, 5))
        await input.wait()
        await until("the copy did not stop") { studio.secondCopyState == .stopped(.notAvailable) }
        input.play(run(&clock, 1.5))
        await input.wait()
        await until("the copy did not record again") { studio.secondCopyState == .recording }
        try await studio.stopRecording()
        await studio.secondCopyWait?.value

        #expect(studio.lastTake?.secondCopy == .incomplete(package, .notAvailable))
        #expect(FileManager.default.fileExists(atPath: package.appending(path: "Capture/take1-1-2.caf").path))
        await studio.settle()
    }
}
