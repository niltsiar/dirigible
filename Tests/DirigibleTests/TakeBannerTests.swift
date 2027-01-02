import AppKit
import DirigibleCore
import DirigibleMCP
import Foundation
import Testing
import os

@testable import DirigibleApp
@testable import DirigibleAudio

/// Run 2026-10-16-observation-hang C6 and C7: the periodic content of the take banner reads no
/// model. On macOS 14 a registration that each tick makes again can stay until the next change
/// of its key path, and that change then cancels all of them on the main thread.
@Suite(.serialized) @MainActor struct TakeBannerTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        folder = try TemporaryFolder()
    }

    /// C6: each periodic update of a user take makes no registration on the agent take or the take
    /// start. The registrations are counted after each update, as the live ones of the rows are. Another view can run
    /// one time in the test, so only a registration in each of the 3 updates is a fault.
    @Test func aPeriodicUpdateReadsNoModel() async throws {
        let (model, studio, window, _) = try await openLanes(
            app, try await timelinePackage(in: folder.url, tracks: 1, seconds: 5))
        model.bannerTick = 0.05
        studio.recordingSince = .now
        studio.transport = .recording(take: 1)
        /// Waits until the run count of the banner is over `runs`. Each poll lays out the window, so
        /// the wait needs no display cycle of the window.
        func update(after runs: Int) async {
            await until("the banner runs update \(runs + 1)") {
                window.contentView?.layoutSubtreeIfNeeded()
                return model.bannerRuns > runs
            }
        }
        await update(after: 0)
        var made: [String: Int] = [:]
        for _ in 1...3 {
            let runs = model.bannerRuns
            let modelBefore = try #require(registrations(of: model))
            let studioBefore = try #require(registrations(of: studio))
            await update(after: runs)
            let modelAfter = try #require(registrations(of: model))
            let studioAfter = try #require(registrations(of: studio))
            let paths: [AnyKeyPath] = [\SessionWindow.agentRecord, \Studio.recordingSince]
            let seen = [modelAfter.made(since: modelBefore.next), studioAfter.made(since: studioBefore.next)]
            for path in seen.flatMap(\.keys) where paths.contains(path) { made["\(path)", default: 0] += 1 }
        }
        let quiet = !made.values.contains(3)
        #expect(quiet, "C6: the updates of 3 with a new registration: \(made.sorted { $0.key < $1.key })")
        studio.transport = .idle
        window.close()
        await model.close()
    }

    // MARK: A stop before T (C6 of run record-selection)

    /// A window in a pre-roll take at T = 2 s on the device "duo", with the host clock before T. `change` sets the
    /// environment of the take.
    private func preRollTake(
        _ change: (inout CaptureEnvironment) -> Void
    ) async throws -> (SessionWindow, Studio, LockedClock) {
        let package = try await timelinePackage(in: folder.url, tracks: 1, seconds: 6, audio: true, device: "duo")
        let (model, studio, _, _) = try await openLanes(app, package)
        let clock = LockedClock(hostNanosNow())
        var environment = CountingHAL().environment
        environment.hostNanos = { clock.value }
        change(&environment)
        studio.environment = environment
        try await studio.startRecording(armed: ["t1"], playhead: 96_000, preRoll: 1)
        return (model, studio, clock)
    }

    private func warnings(_ studio: Studio) -> [String] {
        takeWarnings(studio.lastTake, studio.rangeReports, order: ["t1"], sampleRate: studio.session.sampleRate)
    }

    enum Fault: CaseIterable { case notAttached, noRecord }

    /// The journal has the fault of the device also when the user stops before T.
    @Test(arguments: Fault.allCases, [true, false])
    func aCancelShowsNoRow(fault: Fault, beforeT: Bool) async throws {
        let logs = folder.url.appending(path: "logs")
        let log = DiagnosticLog.start(.app, folder: logs, version: "0", commit: "test")
        let attach = Gate()
        defer { attach.open() }
        let (model, studio, clock) = try await preRollTake { environment in
            environment.log = log
            // A device with no record is silent at once.
            environment.silenceLimit = .zero
            let live = environment.hal.attach
            environment.hal.attach = { input throws(HALError) in
                attach.waitOnce(when: fault == .notAttached)
                return try live(input)
            }
        }
        switch fault {
        case .notAttached: await until("the device does not start its attach") { attach.isHeld }
        case .noRecord: await studio.writer("duo")?.started()
        }
        var heard: [String] = []
        let chrome = try #require(model.chrome)
        chrome.announce = { text, _ in heard.append(text) }
        if !beforeT { clock.value = try #require(studio.session.recording?.takeStartHostTimeNanos) }

        try await studio.stopRecording()

        await until("VoiceOver does not hear the end of the take") { heard.contains(L10n.takeEnded.format(1)) }
        let row = (fault == .notAttached ? L10n.takeGapDeviceLost : .takeNoSignal).text
        let rows = takeRows(studio.lastTake, studio.rangeReports, in: studio.session)
        #expect(rows == (beforeT ? [] : [row]))
        #expect(heard.contains(row) == !beforeT, "\(heard)")
        #expect(warnings(studio).count == (beforeT ? 0 : 1), "\(warnings(studio))")
        let fact = fault == .notAttached ? "gaps=1:deviceLost" : "no_signal=1:true"
        let lines = MicrophoneRequestLogTests.lines(log, in: logs)
        #expect(lines.contains { $0.contains("\tfinalized\t") && $0.contains(fact) }, "\(lines)")
        attach.open()
        await model.close()
    }

    /// The user did not ask for this end.
    @Test func aLowDiskBeforeTShowsItsRow() async throws {
        let free = OSAllocatedUnfairLock(initialState: Int64.max)
        let (model, studio, _) = try await preRollTake { environment in
            environment.freeBytes = { _ in free.withLock { $0 } }
            environment.diskCheckInterval = .milliseconds(20)
        }
        await studio.writer("duo")?.started()

        free.withLock { $0 = 0 }

        await until("the low disk does not end the take") {
            studio.lastTake?.end == .diskLow && studio.transport == .idle
        }
        #expect(takeRows(studio.lastTake, studio.rangeReports, in: studio.session) == [L10n.takeEndedDiskLow.text])
        #expect(warnings(studio) == ["the take stopped early because the disk is almost full."])
        await model.close()
    }
}
