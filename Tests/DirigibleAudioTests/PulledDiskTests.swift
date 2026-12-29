import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// A session on a disk image that goes away with a forced detach, as a pulled disk (criteria C2, C4,
/// and C5 of the run recording-faults). Slow: each test makes and attaches its own image, at a
/// mount point in its own folder. The disk work runs off the main actor.
@MainActor
struct PulledDiskTests {
    let folder: TemporaryFolder
    var volume: URL { folder.url.appending(path: "volume") }
    var package: URL { volume.appending(path: "Show.dirigible") }

    init() throws { folder = try TemporaryFolder() }

    /// Makes a sparse image of 3 GB, over the 1 GB margin of the disk rule, and writes a show on it.
    func mountShow() async throws {
        let volume = volume
        try await offMainActor {
            try FullDiskTests.hdiutil(
                "create", "-size", "3g", "-type", "SPARSE", "-fs", "HFS+", "-volname", "Dirigible", volume.path)
        }
        try await attach()
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.setRoute(.device(uid: "mic", channels: .mono(1)), track: "t1")
        try session.write(to: package)
    }

    func attach() async throws {
        let volume = volume
        try await offMainActor {
            try FullDiskTests.hdiutil(
                "attach", volume.path + ".sparseimage", "-nobrowse", "-mountpoint", volume.path)
        }
    }

    func pull() async throws {
        let volume = volume
        try await offMainActor { try FullDiskTests.hdiutil("detach", volume.path, "-force") }
    }

    /// The studio of the show, with the live free space.
    func studio(_ hal: TestHAL) async throws -> Studio {
        let studio = try await Studio.open(package)
        studio.environment = .test(hal)
        studio.environment.freeBytes = CaptureEnvironment.live.freeBytes
        return studio
    }

    func bytes(_ file: URL) -> Int {
        (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
    }

    /// The disk goes away during a take: the take goes on, and its second copy, on another disk,
    /// gets 3 s more.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aPulledDiskKeepsTheTakeAndItsCopy() async throws {
        defer { FullDiskTests.run(["detach", volume.path, "-force"]) }
        try await mountShow()
        let copies = folder.url.appending(path: "Copies")
        try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
        let hal = TestHAL([usbMic])
        let studio = try await studio(hal)
        studio.secondCopyFolder = copies
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        let copy = copies.appending(path: "Show take 1.dirigible/Capture/take1-1-1.caf")
        let input = SyntheticInput(hal, "mic")
        // The records keep the pace of the host clock until the stop detaches the device.
        var clock = DeviceClock(hostNanos: Double(try #require(studio.session.recording).takeStartHostTimeNanos))
        input.play(clock.run(seconds: 600), pace: .lagging(nanos: 0))
        let second = 48_000 * 4
        await until("the copy did not start") { bytes(copy) > second }

        try await pull()
        await until("no write error") { studio.liveTracks["t1"]?.state == .writeFailed || studio.transport == .idle }
        let atFault = bytes(copy)
        await until("the copy did not grow") { bytes(copy) > atFault + 3 * second || studio.transport == .idle }

        #expect(studio.transport == .recording(take: 1))
        #expect(studio.recordTimeLeft == nil)
        try? await studio.stopRecording()
        await input.wait()
        await studio.secondCopyWait?.value
        #expect(studio.lastTake?.end == .requested)
    }
}
