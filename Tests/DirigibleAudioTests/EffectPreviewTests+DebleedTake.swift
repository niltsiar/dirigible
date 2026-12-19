import Foundation
import Testing
import os

@testable import DirigibleAudio
@testable import DirigibleCore

/// Capture comes first (decision 0019): a take start and the disk check of a take end the debleed
/// analysis of a Preview, which the app can make again (criterion C12 of the bleed-removal run).
extension EffectPreviewTests {
    static let usb = InputDevice(
        uid: "usb", name: "USB Mic", nominalRate: 48_000, availableRates: [48_000...48_000], channelsPerBuffer: [1],
        latency: 0)!

    /// A studio on the debleed fixture whose Preview analysis job waits at `gate` in its space check,
    /// the task of the Preview, and the stop flag of the job.
    @MainActor static func heldAnalysis(_ gate: Gate) async throws -> (
        studio: Studio, package: URL, preview: Task<Void, any Error>, stop: OSAllocatedUnfairLock<Bool>
    ) {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let studio = try await Self.studio(fixture.session, package)
        studio.environment = .test(TestHAL([usb]))
        studio.environment.previewAnalysisReason = UUID().uuidString
        studio.environment.freeBytes = { _ in
            gate.waitOnce()
            return 100_000_000_000
        }
        let preview = Self.startPreview(studio)
        await gate.entered()
        let stop = try #require(await studio.effectPreview.engine?.debleed?.stop)
        return (studio, package, preview, stop)
    }

    /// Code gate 1 item 14: the Preview analysis holds one activity that keeps idle sleep away, as a
    /// blocking run does, and the activity ends with the job. Fail: the system sleeps in a long analysis.
    @MainActor @Test func analysisHoldsTheActivity() async throws {
        let gate = Gate()
        defer { gate.open() }
        let held = try await Self.heldAnalysis(gate)
        let reason = held.studio.environment.previewAnalysisReason
        let assertions = { try StudioRenderTests().assertions(reason) }
        let during = try assertions()

        let close = Task { await held.studio.closeEffectPreview() }
        await untilHolds("the close did not stop the analysis") { held.stop.withLock { $0 } }
        gate.open()
        await close.value
        try await held.preview.value

        #expect(during == 1, "the analysis holds the activity")
        #expect(try assertions() == 0, "the end of the job ended the activity")
        await held.studio.settle()
    }

    /// C12: the free space of a take falls under its margin while a Preview analysis runs in another
    /// studio on the volume. The disk check stops the job and its folder goes before the check stops
    /// the take, and the take records on when the space comes back.
    @MainActor @Test func diskCheckEndsPreviewAnalysisOfOtherStudio() async throws {
        let gate = Gate()
        defer { gate.open() }
        let held = try await Self.heldAnalysis(gate)
        let a = try await ExportStudioFixture.make()
        let studioA = try await a.open(TestHAL([a.mic]))
        let low = OSAllocatedUnfairLock(initialState: false)
        // The stop of the job frees the space of its scratch.
        studioA.environment.freeBytes = { [stop = held.stop] _ in
            low.withLock { $0 } && !stop.withLock { $0 } ? 0 : 100_000_000_000
        }
        studioA.otherStudios = { [held.studio] }
        try await studioA.startRecording(armed: ["t1"])

        low.withLock { $0 = true }
        await untilHolds("the disk check ended neither the analysis nor the take") {
            held.stop.withLock { $0 } || studioA.lastTake != nil
        }
        let stoppedFirst = held.stop.withLock { $0 }
        low.withLock { $0 = false }
        gate.open()
        try await held.preview.value
        let (folders, slot) = (
            try Level.scratchFolders(held.package), await held.studio.effectPreview.engine?.debleed?.key
        )
        let recording = studioA.transport
        try await studioA.stopRecording()

        #expect(stoppedFirst && studioA.lastTake?.end == .requested && recording == .recording(take: 1))
        #expect(folders.isEmpty && slot == nil, "\(folders)")
        await held.studio.settle()
    }

    /// C12: the Preview analysis job of another studio stalls in its space check, and the free space
    /// stays low. The disk check stops the job with no wait for its end, and stops the take at the
    /// next check.
    @MainActor @Test func stalledPreviewAnalysisDoesNotHoldDiskLowStop() async throws {
        let gate = Gate()
        defer { gate.open() }
        let held = try await Self.heldAnalysis(gate)
        let a = try await ExportStudioFixture.make()
        let studioA = try await a.open(TestHAL([a.mic]))
        let low = OSAllocatedUnfairLock(initialState: false)
        studioA.environment.freeBytes = { _ in low.withLock { $0 } ? 0 : 100_000_000_000 }
        studioA.otherStudios = { [held.studio] }
        try await studioA.startRecording(armed: ["t1"])

        low.withLock { $0 = true }
        await untilHolds("a stalled Preview analysis keeps the take from its disk-low stop") {
            studioA.lastTake?.end == .diskLow
        }
        let stopped = held.stop.withLock { $0 }
        gate.open()
        try await held.preview.value

        #expect(stopped && studioA.lastTake?.end == .diskLow)
        #expect(try Level.scratchFolders(held.package).isEmpty)
        await held.studio.settle()
    }

    /// C12: a take start in the studio of a Preview analysis stops the job, and its folder goes.
    @MainActor @Test func takeStartEndsPreviewAnalysis() async throws {
        let gate = Gate()
        defer { gate.open() }
        let held = try await Self.heldAnalysis(gate)

        try await held.studio.startRecording(armed: ["mic"])
        await untilHolds("the take start did not stop the analysis") { held.stop.withLock { $0 } }
        let stopped = held.stop.withLock { $0 }
        gate.open()
        try await held.preview.value
        let (folders, slot) = (
            try Level.scratchFolders(held.package), await held.studio.effectPreview.engine?.debleed?.key
        )
        try await held.studio.stopRecording()

        #expect(stopped && folders.isEmpty && slot == nil, "\(folders)")
        await held.studio.settle()
    }
}
