import CoreAudio
import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio

/// C20 to C26: the journal lines of the device writers, the app taps, the disk watch, and the
/// recovery of an open (decision 0059). The suite is serialized because its tests hold attaches.
@MainActor @Suite(.serialized)
struct CaptureLogTests {
    let folder: TemporaryFolder
    let logs: URL
    let log: DiagnosticLog
    let mic = InputDevice(
        uid: "mic", name: "USB Mic", nominalRate: 48_000, availableRates: [44_100...44_100, 48_000...48_000],
        channelsPerBuffer: [1], latency: 0)!

    init() throws {
        folder = try TemporaryFolder()
        logs = folder.url.appending(path: "logs")
        log = startLog(in: logs)
    }

    /// A started writer of channel 1 of `device`, which writes to the journal of the test.
    func writer(
        _ device: InputDevice, _ hal: TestHAL, drainInterval: Duration = .milliseconds(50),
        silenceLimit: Duration = noWatchdog, app: String? = nil
    ) -> DeviceWriter {
        let url = folder.url
        let writer = DeviceWriter(
            device: device, tracks: [(arm: 1, channels: .mono(1))], files: TakeFiles(take: 1, folder: { url }),
            hal: hal.hal, log: log, drainInterval: drainInterval, silenceLimit: silenceLimit,
            firstRecordLimit: silenceLimit, app: app)
        writer.start()
        return writer
    }

    /// `<category> <event>` and the fields of each line that is not an `app` line.
    func rows() -> [(event: String, fields: [String: String])] {
        TakeLogTests.lines(log, in: logs).map {
            $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        }
        .filter { $0.count >= 6 && !["app", "category"].contains($0[4]) }
        .map { ("\($0[4]) \($0[5])", fieldValues($0)) }
    }

    func fields(_ event: String) -> [[String: String]] { rows().filter { $0.event == event }.map(\.fields) }

    // MARK: C20

    /// The writer queue is held in the first attach while 500 device-list posts come, so one
    /// handler serves them all. The drain tick is 1 h away, so only the event makes the come-back.
    @Test func eachDeviceEventWritesOneLine() async throws {
        let hal = TestHAL([mic])
        hal.holdAttach("mic")
        defer { hal.releaseAttach("mic") }
        let writer = writer(mic, hal, drainInterval: .seconds(3_600))
        await until("no held attach") { hal.heldAttachCount("mic") == 1 }
        for _ in 0..<500 { writer.post(.devicesChanged, from: nil) }
        hal.releaseAttach("mic")
        await writer.started()
        let current = try #require(hal.current("mic"))
        writer.post(.rate(44_100), from: current)
        writer.post(.layout([1]), from: current)
        writer.post(.alive(true), from: current)
        writer.post(.alive(false), from: current)
        await writer.started()
        writer.post(.devicesChanged, from: nil)
        await writer.started()
        hal.detach(returns: false)
        await writer.finish()

        let rows = rows().filter { $0.event.hasPrefix("device ") && !$0.event.hasPrefix("device attach") }
        #expect(
            rows.map(\.event) == [
                "device devices-changed", "device rate", "device layout", "device alive", "device alive",
                "device lost", "device devices-changed", "device come-back", "device back", "device detach-failed",
            ], "\(rows.map(\.event))")
        #expect(rows.first?.fields["coalesced"] == "500", "\(rows.first?.fields ?? [:])")
        let values = rows.map { $0.fields.filter { $0.key != "device" } }
        #expect(
            values.dropFirst().prefix(5).map { $0 } == [
                ["rate": "44100"], ["channels": "1"], ["alive": "true"], ["alive": "false"], ["cause": "alive"],
            ])
        #expect(
            values.suffix(3).map { $0 } == [
                ["try": "1", "outcome": "attached", "wait_ms": "0.0"], [:], ["count": "1"],
            ])
        #expect(rows.allSatisfy { $0.fields["device"] == "USB Mic" })
    }

    // MARK: C24

    /// The silence warning, then a rebuild for each cause: the silence, a new process, a new
    /// output, and IsAlive false.
    @Test func anAppWriterWritesTheRebuildAndSilenceLines() async throws {
        let uid = AppTakeTests.zoomUID
        let hal = TestHAL([])
        hal.setApp(AppTakeTests.zoom, AppTakeTests.found())
        let device = InputDevice(
            uid: uid, name: "zoom.us", nominalRate: 48_000, availableRates: [48_000...48_000], channelsPerBuffer: [1],
            latency: 0)!
        let writer = writer(device, hal, app: AppTakeTests.zoom)
        await until("no first attach") { hal.inputs(uid).count == 1 }
        let input = SyntheticInput(hal, uid)
        var clock = DeviceClock()
        input.play(clock.run(seconds: 6, value: 0))
        await input.wait()
        await until("no silence rebuild") { hal.inputs(uid).count == 2 }
        hal.setApp(AppTakeTests.zoom, AppTakeTests.found(processes: [41, 42]))
        writer.post(.devicesChanged, from: nil)
        await until("no process rebuild") { hal.inputs(uid).count == 3 }
        hal.setApp(AppTakeTests.zoom, AppTakeTests.found(processes: [41, 42], output: "USBHeadset"))
        writer.post(.devicesChanged, from: nil)
        await until("no output rebuild") { hal.inputs(uid).count == 4 }
        writer.post(.alive(false), from: hal.current(uid))
        await until("no alive rebuild") { hal.inputs(uid).count == 5 }
        await writer.finish()

        #expect(fields("tap silence") == [["app": AppTakeTests.zoom]])
        let causes = ["silence-5s", "processes", "output", "alive"]
        #expect(fields("tap rebuild-begin").map { $0["cause"] } == causes)
        #expect(fields("tap rebuild").map { $0["cause"] } == causes)
    }
}
