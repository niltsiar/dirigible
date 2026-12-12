import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// A copy package that moves during the take: into a Trash folder, or to another name. A test
/// never calls `trashItem`, which moves a folder into the Trash of the user: it renames the
/// package into a `.Trashes` folder of its own, as `trashItem` does on a volume (probe-unlink).
extension SecondCopyTests {
    /// Starts take 1, plays 0.5 s, and returns when each copy segment has frames: a removal
    /// before the writer of a segment opens its file again fails that open.
    func startCopy(_ studio: Studio, _ hal: TestHAL) async throws -> (SyntheticInput, DeviceClock) {
        let input = try await start(studio, hal)
        var clock = DeviceClock()
        input.play(run(&clock, 0.5))
        await input.wait()
        // Arm 2 opens after arm 1, and both open before the first frame.
        await until("the copy segment did not open") { hasFrames(package.appending(path: "Capture/take1-2-1.caf")) }
        return (input, clock)
    }

    /// After `startCopy`, moves the copy package to `destination`, plays `seconds`, and returns
    /// when the copy wrote them.
    func move(
        to destination: URL, _ input: SyntheticInput, _ clock: inout DeviceClock, _ studio: Studio, seconds: Double
    ) async throws {
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: package, to: destination)
        input.play(run(&clock, seconds))
        await input.wait()
        // The writer sends each record to the copy before the session write.
        let session = url.appending(path: "Capture/take1-1-1.caf")
        let frames = Int((0.5 + seconds) * 48_000)
        await until("the session did not write the take") { (try? readAudio(session).samples.count) == frames }
        await until("the copy did not write its buffer") { studio.writer("duo")?.copy?.heldFrames == 0 }
    }

    /// `outcome` with its path in `packageIdentity` form: the copy follows a moved package with
    /// `F_GETPATH`, which gives `/private/var` where the test folder has `/var`.
    func identity(_ outcome: SecondCopyOutcome?) -> SecondCopyOutcome? {
        switch outcome {
        case .complete(let url): .complete(packageIdentity(url))
        case .incomplete(let url, let cause): .incomplete(url.map(packageIdentity), cause)
        case nil: nil
        }
    }

    /// The package in the Trash folder of a volume, as `trashItem` moves it.
    var trashed: URL { copies.appending(path: ".Trashes/501/Show take 1.dirigible") }

    /// A move into a Trash folder stops the copy as `notAvailable` at the next flush, and the
    /// outcome names the package path before the move. The session take is whole.
    @Test func aCopyPackageInTheTrashStops() async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        let (input, start) = try await startCopy(studio, hal)
        var clock = start
        try await move(to: trashed, input, &clock, studio, seconds: 5)
        await until("the copy did not stop") { studio.secondCopyState == .stopped(.notAvailable) }
        try await studio.stopRecording()
        await studio.secondCopyWait?.value

        #expect(studio.lastTake?.secondCopy == .incomplete(package, .notAvailable))
        #expect(takeClips(studio.session) == ["t1 take1-1-1 0 264000", "t2 take1-2-1 0 264000"])
        await studio.settle()
    }

    /// A renamed package, also one in a folder `Trashes` with no dot, is no fault: the flush
    /// follows it, and the outcome names its new path.
    @Test(arguments: ["Renamed.dirigible", "Trashes/Show take 1.dirigible"])
    func aRenamedCopyPackageIsFollowed(to name: String) async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        let moved = copies.appending(path: name)
        let (input, start) = try await startCopy(studio, hal)
        var clock = start
        try await move(to: moved, input, &clock, studio, seconds: 5)
        try await studio.stopRecording()
        await studio.secondCopyWait?.value

        #expect(identity(studio.lastTake?.secondCopy) == .complete(packageIdentity(moved)))
        #expect(
            try names(moved.appending(path: "Capture")) == [
                "take1-1-1.caf", "take1-1-1.sidecar", "take1-2-1.caf", "take1-2-1.sidecar",
            ])
        await studio.settle()
    }

    /// A package put back from the Trash records again at the next reopen, and the outcome
    /// keeps `notAvailable`.
    @Test func aCopyPackagePutBackRecordsAgain() async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, copyFolder: copies)
        let (input, start) = try await startCopy(studio, hal)
        var clock = start
        try await move(to: trashed, input, &clock, studio, seconds: 5)
        await until("the copy did not stop") { studio.secondCopyState == .stopped(.notAvailable) }
        try FileManager.default.moveItem(at: trashed, to: package)
        input.play(run(&clock, 1.5))
        await input.wait()
        await until("the copy did not record again") { studio.secondCopyState == .recording }
        try await studio.stopRecording()
        await studio.secondCopyWait?.value

        #expect(studio.lastTake?.secondCopy == .incomplete(package, .notAvailable))
        #expect(FileManager.default.fileExists(atPath: package.appending(path: "Capture/take1-1-2.caf").path))
        await studio.settle()
    }

    /// Only a folder named `.Trash` or `.Trashes` is a Trash folder.
    @Test func theTrashRuleNamesOnlyATrashFolder() {
        let paths = [
            "/Volumes/Backup/.Trashes/501/Show take 1.dirigible": true,
            "/Users/host/.Trash/Show take 1.dirigible": true,
            "/Volumes/Backup/Trashes/Show take 1.dirigible": false,
            "/Volumes/Backup/.Trashx/Show take 1.dirigible": false,
            "/Volumes/Backup/Copies/.Trash.txt": false,
            "/Volumes/Backup/Copies/Show take 1.dirigible": false,
        ]
        for (path, expected) in paths {
            #expect(inTrashFolder(URL(filePath: path)) == expected, "\(path)")
        }
    }
}
