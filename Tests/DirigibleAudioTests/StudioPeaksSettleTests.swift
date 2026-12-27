import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The peak pass during a take and a close (timeline-view criteria 4, 5, 20, 21, and 22). A take
/// uses the test seam `startTake` with records from `takeStart`. The tests run one at a time.
@Suite(.serialized)
struct StudioPeaksSettleTests {
    /// Starts take 1 on `t1` and sends 1 s of records through the ring of `mic`.
    @MainActor
    func record(_ studio: Studio) async throws {
        let hal = TestHAL([PeakPackage.mic])
        studio.environment.hal = hal.hal
        _ = try await studio.startTake(armed: ["t1"], devices: [PeakPackage.mic], playhead: 0, hostTimeNanos: takeStart)
        let input = SyntheticInput(hal, "mic")
        input.play(
            records([sine(seconds: 1, rate: 48_000)], layout: [1], rate: 48_000, hostStart: takeStart + 1_000_000))
        await input.wait()
    }

    /// A take starts while the pass is held inside the hook of block 1. No hook call starts
    /// from the take start to the end of its finalize; then the compute ends `.ready`.
    @Test @MainActor func aTakeNeverWaitsAndNoBlockStartsDuringIt() async throws {
        let fixture = try await PeakPackage.make()
        let (gate, blocks) = (AsyncGate(), StepCounter())
        defer { gate.open() }
        let studio = try await fixture.studio {
            _ = blocks.next()
            await gate.wait()
        }
        await gate.entered()
        let before = blocks.calls

        try await record(studio)
        gate.open()
        try await Task.sleep(for: .milliseconds(100))
        try await studio.stopRecording()

        #expect(blocks.calls == before, "a block started during the take")
        #expect(studio.lastTake?.droppedFrames == [:])
        let clips = try #require(studio.session.track("t1")?.clips)
        #expect(clips.contains { $0.file != "f1" && $0.length.count > 0 }, "the take has no clip on t1")
        #expect(await waitForPeaks(studio) != nil)
        #expect(blocks.calls > before)
    }

    /// Holds block 1 of the pass in `gate` and then 50 ms, and runs `settle()` in a task that
    /// counts its end in `done`. Opens the gate when settle has begun.
    @MainActor
    func settleDuringBlockOne(_ fixture: PeakPackage) async throws -> (Studio, StepCounter, StepCounter) {
        let (gate, blocks, done) = (AsyncGate(), StepCounter(), StepCounter())
        defer { gate.open() }
        let studio = try await fixture.studio {
            _ = blocks.next()
            await gate.wait()
            try? await Task.sleep(for: .milliseconds(50))
        }
        await gate.entered()
        Task { @MainActor in
            await studio.settle()
            _ = done.next()
        }
        await until("settle did not begin") { studio.settling }
        gate.open()
        await until("settle() did not return") { done.calls > 0 }
        return (studio, blocks, done)
    }

    /// A close during a compute: `settle()` ends the pass, so an open at once succeeds.
    @Test @MainActor func reopenAtOnceAfterACloseDuringACompute() async throws {
        let fixture = try await PeakPackage.make()
        // The discarded studio is the close: its last reference goes here.
        let (_, blocks, _) = try await settleDuringBlockOne(fixture)
        let after = blocks.calls

        _ = try await Studio.open(fixture.url)
        try await Task.sleep(for: .milliseconds(100))
        #expect(blocks.calls == after, "the compute ended")
    }

    /// A read error during a compute (probe-read-error: -40, no errno): the hook of block 2
    /// detaches the volume. The file gets `.unavailable` and `.unreadable` in `missingMedia`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    @MainActor func aReadErrorGivesUnavailableAndAFault() async throws {
        let fixture = try await PeakPackage.make()
        let folder = try TemporaryFolder()
        let volume = folder.url.appending(path: "volume")
        try await offMainActor { try FullDiskTests.mount(volume) }
        // The fault detaches the volume, so this detach can fail.
        defer { FullDiskTests.run(["detach", volume.path, "-force"]) }
        let package = volume.appending(path: "Show.dirigible")
        try FileManager.default.copyItem(at: fixture.url, to: package)
        let blocks = StepCounter()

        let studio = try await fixture.studio(at: package) {
            _ = blocks.next()
            if blocks.calls == 2 { FullDiskTests.run(["detach", volume.path, "-force"]) }
        }

        await until("f1 is not unavailable") { studio.peaks["f1"] == .unavailable }
        #expect(blocks.calls == 2)
        #expect(studio.missingMedia["f1"] == .unreadable)
    }
}
