import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio

/// The app monitor tap while a take start runs (decision 0015): the monitor app task waits until
/// the start begins its take or throws, so only a tap that the monitor still holds shows the
/// System Audio Recording prompt.
extension MonitorAppTests {
    /// A take start that fails after its lookup: the disk check refuses it, or the start save fails.
    enum StartFault: CaseIterable, Sendable {
        case diskLow, saveFails
    }

    /// Counts the ends of the monitor app tasks of `studio`. Set it before the first monitor turn.
    func countAppMonitorTaskEnds(_ studio: Studio) -> OSAllocatedUnfairLock<Int> {
        let ends = OSAllocatedUnfairLock(initialState: 0)
        studio.environment.appMonitorTaskEnded = { ends.withLock { $0 += 1 } }
        return ends
    }

    /// Starts a take that waits before its lookup, then releases the microphone attach that holds
    /// the device wait of the monitor app task, and waits until that task passed its device wait.
    /// The caller holds the attach of `mic` and the lookups, and releases both in a `defer`.
    func startDuringTheMonitorWait(_ studio: Studio, _ hal: TestHAL, monitor: DeviceWriter) async -> Task<
        Void, any Error
    > {
        let start = Task { @MainActor in try await studio.startRecording(armed: ["host", "guest"], playhead: 0) }
        await hal.lookUpHeld()
        hal.releaseAttach("mic")
        await until("the monitor app task does not pass its device wait") {
            studio.startWaiters == 1 || taps(hal) > 0 || monitor.finishRecord != nil
        }
        return start
    }

    @Test func aTakeStartBeforeItsWritersHoldsTheMonitorTap() async throws {
        let hal = hal()
        hal.holdAttach("mic")
        defer { hal.releaseAttach("mic") }
        let studio = try await studio(hal)
        studio.environment.startLimit = waitBound * 2 + .seconds(10)
        let ends = countAppMonitorTaskEnds(studio)
        try await studio.monitor(armed: ["host", "guest"])
        await until("the microphone attach is not held") { hal.heldAttachCount("mic") == 1 }
        let monitor = try #require(studio.monitorWriter(Self.zoomUID))
        hal.holdLookUps()
        defer { hal.releaseLookUps() }

        let start = await startDuringTheMonitorWait(studio, hal, monitor: monitor)
        #expect(taps(hal) == 0, "\(hal.calls)")
        hal.releaseLookUps()
        try await start.value
        await until("the monitor app task does not end") { ends.withLock { $0 } == 1 }
        await monitor.started()
        await until("no take tap") { taps(hal) >= 1 }
        try await passTakeTime(studio, seconds: 0.3)

        #expect(taps(hal) == 1, "\(hal.calls)")
        #expect(liveTaps(hal) == 1)
        #expect(monitor.finishRecord != nil)
        #expect(studio.liveTracks["guest"]?.state == .recording)
        try await studio.stopRecording()
        await studio.settle()
        _ = folder
    }

    @Test(arguments: StartFault.allCases)
    func aTakeStartThatThrowsLetsTheMonitorTap(fault: StartFault) async throws {
        let hal = hal()
        hal.holdAttach("mic")
        defer { hal.releaseAttach("mic") }
        let studio = try await studio(hal)
        studio.environment.startLimit = waitBound * 2 + .seconds(10)
        try await studio.monitor(armed: ["host", "guest"])
        await until("the microphone attach is not held") { hal.heldAttachCount("mic") == 1 }
        let monitor = try #require(studio.monitorWriter(Self.zoomUID))
        let path = url.path
        switch fault {
        case .diskLow: studio.environment.freeBytes = { _ in 0 }
        case .saveFails: studio.environment.beforeTakeSave = { chmod(path, 0o555) }
        }
        defer { chmod(path, 0o755) }
        hal.holdLookUps()
        defer { hal.releaseLookUps() }

        let start = await startDuringTheMonitorWait(studio, hal, monitor: monitor)
        #expect(taps(hal) == 0, "\(hal.calls)")
        hal.releaseLookUps()
        do {
            try await start.value
            Issue.record("the start did not throw")
        } catch {
            switch (fault, error) {
            case (.diskLow, StudioError.diskLow), (.saveFails, StudioError.file): break
            default: Issue.record("\(fault): \(error)")
            }
        }
        chmod(path, 0o755)
        await until("no monitor tap after the start threw") { taps(hal) == 1 }
        await monitor.started()

        #expect(taps(hal) == 1, "\(hal.calls)")
        #expect(liveTaps(hal) == 1)
        #expect(hal.inputs(Self.zoomUID).count == 1)
        #expect(studio.liveTracks["guest"]?.state == .monitoring)
        #expect(monitor.finishRecord == nil)
        await studio.settle()
        _ = folder
    }

    /// The take ends while the old monitor app task waits for the microphone; the stop makes a new
    /// monitor (the come back). Only the take and the come back tap.
    @Test func aMonitorWaitThatOutlivesTheTakeLeavesOneComeBackTap() async throws {
        let hal = hal()
        hal.holdAttach("mic")
        defer { hal.releaseAttach("mic") }
        let studio = try await studio(hal)
        studio.environment.startLimit = waitBound * 2 + .seconds(10)
        let ends = countAppMonitorTaskEnds(studio)
        try await studio.monitor(armed: ["host", "guest"])
        await until("the microphone attach is not held") { hal.heldAttachCount("mic") == 1 }
        let old = try #require(studio.monitorWriter(Self.zoomUID))

        let start = Task { @MainActor in try await studio.startRecording(armed: ["guest"], playhead: 0) }
        await until("no take tap") { taps(hal) == 1 }
        try await passTakeTime(studio, seconds: 0.3)
        try await studio.stopRecording()
        try await start.value
        let comeBack = try #require(studio.monitorWriter(Self.zoomUID))
        hal.releaseAttach("mic")
        await until("the monitor app tasks do not end") { ends.withLock { $0 } == 2 }
        await old.started()
        await comeBack.started()

        #expect(taps(hal) == 2, "\(hal.calls)")
        #expect(liveTaps(hal) == 1)
        #expect(old.finishRecord != nil)
        await studio.settle()
        _ = folder
    }

    /// A disarm while the monitor app task waits for a take start: the start throws, and the
    /// released writer does not tap.
    @Test func aMonitorWriterReleasedDuringTheStartWaitDoesNotTap() async throws {
        let hal = hal()
        hal.holdAttach("mic")
        defer { hal.releaseAttach("mic") }
        let studio = try await studio(hal)
        studio.environment.startLimit = waitBound * 2 + .seconds(10)
        let ends = countAppMonitorTaskEnds(studio)
        try await studio.monitor(armed: ["host", "guest"])
        await until("the microphone attach is not held") { hal.heldAttachCount("mic") == 1 }
        let monitor = try #require(studio.monitorWriter(Self.zoomUID))
        studio.environment.freeBytes = { _ in 0 }
        hal.holdLookUps()
        defer { hal.releaseLookUps() }

        let start = await startDuringTheMonitorWait(studio, hal, monitor: monitor)
        #expect(studio.startWaiters == 1)
        try await studio.monitor(armed: ["host"])
        hal.releaseLookUps()
        await #expect(throws: StudioError.diskLow) { try await start.value }
        await until("the monitor app task does not end") { ends.withLock { $0 } == 1 }
        await monitor.started()

        #expect(taps(hal) == 0, "\(hal.calls)")
        #expect(liveTaps(hal) == 0)
        #expect(monitor.finishRecord != nil)
        #expect(studio.liveTracks["guest"] == nil)
        await studio.settle()
        _ = folder
    }
}
