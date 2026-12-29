import CoreAudio
import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio

/// The process set and output events of an app writer (A7, A8): a found set with a new process
/// or a new output rebuilds the tap into a new segment; a set that only loses processes keeps it.
/// Each "no rebuild" case also proves that the event reached the writer: a new lookup.
@MainActor
struct AppEventTests {
    static let zoom = "us.zoom.xos"
    static let uid = "app:us.zoom.xos"
    let folder: TemporaryFolder
    let log = ReportLog()
    let hal = TestHAL([])

    init() throws { folder = try TemporaryFolder() }

    /// `output` is the output that a matched process reports (nil: none); `main` is the main
    /// sub-device, the reported output or else the default output.
    func found(_ processes: [AudioObjectID], output: String? = "BuiltInSpeakerDevice", main: String? = nil)
        -> AppFound
    {
        AppFound(
            key: AppKey(processes: processes, output: output), output: main ?? output ?? "BuiltInSpeakerDevice",
            device: InputDevice(
                uid: Self.uid, name: Self.zoom, nominalRate: 48_000, availableRates: [48_000...48_000],
                channelsPerBuffer: [1], latency: 0)!,
            playing: !processes.isEmpty)
    }

    /// A started app writer of arm 1 (mono) whose app has `processes` now.
    func writer(_ processes: [AudioObjectID], output: String? = "BuiltInSpeakerDevice") async -> DeviceWriter {
        hal.setApp(Self.zoom, found(processes, output: output, main: "BuiltInSpeakerDevice"))
        let writer = AppTakeTests.appWriter(hal, folder: folder, log: log)
        await until("no first attach") { hal.inputs(Self.uid).count == 1 }
        return writer
    }

    /// The app has `processes` now, and the writer gets a list event. Waits for its lookup.
    func change(
        _ writer: DeviceWriter, to processes: [AudioObjectID], output: String? = "BuiltInSpeakerDevice",
        main: String? = nil
    ) async {
        hal.setApp(Self.zoom, found(processes, output: output, main: main))
        let lookups = hal.calls.count { $0.hasPrefix("lookUpApp") }
        writer.post(.devicesChanged, from: nil)
        await until("the event did not reach the writer") { hal.calls.count { $0.hasPrefix("lookUpApp") } > lookups }
    }

    /// Sends 0.2 s of records of `clock` into the current tap and waits for the drain.
    func play(_ clock: inout DeviceClock) async {
        let input = SyntheticInput(hal, Self.uid)
        input.play(clock.run(seconds: 0.2))
        await input.wait()
        await drained(hal, Self.uid)
    }

    func stems() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.url.path)
            .filter { $0.hasSuffix(".caf") }.map { String($0.dropLast(4)) }.sorted()
    }

    var taps: Int { hal.calls.count { $0.hasPrefix("makeTap") } }

    /// Code gate 3 H1: no process reports an output, and the main sub-device of the aggregate
    /// leaves the device list: a rebuild on the new default output. Control: an event while it is
    /// there keeps the tap.
    @Test func aGoneMainSubDeviceRebuildsTheTap() async throws {
        let writer = await writer([41], output: nil)
        await change(writer, to: [41], output: nil)
        #expect(taps == 1, "control: the main sub-device is there")
        hal.removeOutput("BuiltInSpeakerDevice")
        await change(writer, to: [41], output: nil, main: "USBHeadset")
        await until("no rebuild") { hal.inputs(Self.uid).count == 2 }
        await writer.finish()

        #expect(taps == 2, "a gone main sub-device rebuilds")
    }

    /// The app quits while its track has a write error. The track shows the error until its next
    /// segment opens, after 1 s of frames, and then that it waits for the app.
    @Test func aReopenKeepsWaitingForApp() async throws {
        let writer = await writer([41])
        try FileManager.default.createDirectory(
            at: folder.url.appending(path: "take1-1-1.sidecar"), withIntermediateDirectories: true)
        var clock = DeviceClock()
        await play(&clock)
        await until("no write error") { log.states(arm: 1).last == .writeFailed }
        await change(writer, to: [])

        let input = SyntheticInput(hal, Self.uid)
        input.play(clock.run(seconds: 1.2))
        await input.wait()
        await writer.finish()

        #expect(try stems().contains("take1-1-2"), "no segment opened after the error")
        #expect(log.states(arm: 1) == [.recording, .writeFailed, .waitingForApp])
    }

    /// The rebuild rule (W1, code gate 2 F2): a found process that the tap lacks, or a reported
    /// output that is not the main sub-device of the running aggregate (`out` here). No reported
    /// output, or the same device, keeps the tap.
    @Test(
        arguments: [
            ([41], [41], "out", false), ([41], [41, 42], "out", true), ([41, 42], [41], "out", false),
            ([41], [], "out", false), ([], [41], "out", true), ([41], [42], "out", true), ([41], [41], "usb", true),
            ([42, 41], [41, 42], "out", false), ([41], [41], nil, false),
        ] as [([AudioObjectID], [AudioObjectID], String?, Bool)])
    func theRebuildRule(current: [AudioObjectID], found: [AudioObjectID], output: String?, rebuild: Bool) {
        #expect(
            needsRebuild(AppKey(processes: current, output: "out"), AppKey(processes: found, output: output))
                == rebuild, "the rebuild rule")
    }

    /// F2: a process that starts or stops reporting the output that the aggregate already runs on
    /// keeps the tap; a reported other output rebuilds it.
    @Test(.tags(.goodTest)) func aReportOfTheTapOutputKeepsTheTap() async throws {
        let writer = await writer([41], output: nil)
        await change(writer, to: [41], output: "BuiltInSpeakerDevice")
        #expect(taps == 1, "nil to the same main: no rebuild")
        await change(writer, to: [41], output: nil, main: "BuiltInSpeakerDevice")
        #expect(taps == 1, "the same main to nil: no rebuild")
        await change(writer, to: [41], output: "BuiltInSpeakerDevice")
        #expect(taps == 1, "nil to the same main again: no rebuild")
        await change(writer, to: [41], output: "USBHeadset")
        await until("no rebuild") { hal.inputs(Self.uid).count == 2 }
        await writer.finish()

        #expect(taps == 2, "nil to another device: a rebuild")
    }
}

// MARK: U15 of record-start-hang: the events of a failed app attach

extension AppEventTests {
    /// Each tap aggregate create and destroy posts a device-list event (probe P1), and each attach
    /// throws `.undone`. The events of a failed try wait for the backoff window, so each try comes
    /// 250 ms or more after the one before, not at once for each event of the last try.
    @Test func aFailingAppAttachDoesNotFeedItself() async throws {
        hal.watchers.postAggregateEvents()
        let times = OSAllocatedUnfairLock(initialState: [ContinuousClock.Instant]())
        hal.failAttach { _, _ in
            times.withLock { $0.append(.now) }
            return .undone(kAudioHardwareUnspecifiedError)
        }
        hal.setApp(Self.zoom, found([41]))
        let url = folder.url
        let writer = DeviceWriter(
            device: found([41]).device, tracks: [(arm: 1, channels: .mono(1))],
            files: TakeFiles(take: 1, folder: { url }), hal: hal.hal, report: log.closure, silenceLimit: noWatchdog,
            firstRecordLimit: noWatchdog, app: Self.zoom)
        writer.start()
        await until("no two tries after the start") { times.withLock { $0.count } >= 3 }
        await writer.finish()
        let tries = times.withLock { $0 }

        let gaps = zip(tries, tries.dropFirst()).map { $1 - $0 }
        #expect(gaps.allSatisfy { $0 >= .milliseconds(250) }, "tries \(tries.count), gaps \(gaps)")
    }
}
