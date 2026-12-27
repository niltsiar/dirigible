import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio

/// The last frames that a device writer keeps on a device with an input latency (decision 0004,
/// **Timing**), and the tail of its finish (decision 0013, **Device events**).
@MainActor
struct StopTailTests {
    let folder: TemporaryFolder
    /// The latency is 300 ms at 48 kHz.
    let box = InputDevice(
        uid: "box", name: "Slow Box", nominalRate: 48_000, availableRates: [24_000...24_000, 48_000...48_000],
        channelsPerBuffer: [1], latency: 14_400)!

    init() throws { folder = try TemporaryFolder() }

    /// A writer of arm 1 on `device` that did not start. The limit of its tail is 1 h, longer than
    /// each wait of a test, unless a test sets it.
    func writer(
        _ device: InputDevice, _ hal: TestHAL, monitor: Bool = false, app: String? = nil,
        inputTail: @escaping @Sendable (UInt64) -> UInt64 = { _ in 3_600_000_000_000 }
    ) -> DeviceWriter {
        let url = folder.url
        return DeviceWriter(
            device: device, tracks: [(arm: 1, channels: .mono(1))],
            files: monitor ? nil : TakeFiles(take: 1, folder: { url }), hal: hal.hal, silenceLimit: noWatchdog,
            firstRecordLimit: noWatchdog, app: app, inputTail: inputTail)
    }

    /// Sends 0.5 s of records at `rate` that end at the host time of the call.
    func play(_ hal: TestHAL, _ uid: String, rate: Double = 48_000) async {
        let input = SyntheticInput(hal, uid)
        var clock = DeviceClock(hostNanos: Double(hostNanosNow() - 500_000_000), headerRate: rate, realRate: rate)
        input.play(clock.run(seconds: 0.5))
        await input.wait()
    }

    /// The phase after the queue ran each call and each event before this one.
    func phase(_ writer: DeviceWriter) -> DeviceWriter.Phase { writer.queue.sync { writer.phase } }

    /// The gaps that each of `calls` calls of `finish()` returns. A call that does not return fails
    /// at the hang bound.
    func finish(_ writer: DeviceWriter, calls: Int = 1) async -> [[Int: TakeResult.Gap]] {
        let returned = OSAllocatedUnfairLock(initialState: [[Int: TakeResult.Gap]]())
        for _ in 0..<calls {
            Task {
                let gaps = await writer.finish()
                returned.withLock { $0.append(gaps) }
            }
        }
        await until("a finish did not return") { returned.withLock { $0.count } == calls }
        return returned.withLock { $0 }
    }

    /// The frames of the segment file `stem`.
    func frames(_ stem: String) throws -> Int {
        try readAudio(folder.url.appending(path: "\(stem).caf")).samples.count
    }

    /// The rate drops to 24 kHz 0.5 s before the end, so the latency frames last 600 ms there: the
    /// second segment has 1.1 s. The latency at the rate of the device gives 19,200 frames.
    @Test func theEndUsesTheLatencyAtTheRateOfTheRecord() async throws {
        let hal = TestHAL([box])
        let writer = writer(box, hal)
        writer.end(atHostNanos: takeStart + 1_000_000_000)
        writer.start()
        let input = SyntheticInput(hal, "box")
        var clock = DeviceClock()
        var records = clock.run(seconds: 0.5)
        clock.headerRate = 24_000
        clock.realRate = 24_000
        records += clock.run(seconds: 1.5)

        input.play(records)
        await input.wait()
        let gaps = await writer.finish()

        #expect(gaps == [:])
        #expect(try frames("take1-1-1") == 24_000)
        #expect(try frames("take1-1-2") == 26_400)
    }

    /// `box` delivers each record 400 ms after its host time, so 700 ms of the take are in flight at
    /// the end. The finish keeps them, and at most one record more. A device-list event in the tail
    /// that finds the attached device does not end the tail.
    @Test(arguments: [false, true])
    func aFinishKeepsTheFramesInFlight(listEvent: Bool) async throws {
        let hal = TestHAL([box])
        let writer = writer(box, hal)
        writer.start()
        let start = hostNanosNow()
        let input = SyntheticInput(hal, "box")
        var clock = DeviceClock(hostNanos: Double(start))
        input.play(clock.run(seconds: waitBound / .seconds(1)), pace: .lagging(nanos: 400_000_000))
        await until("no record came") { writer.wavBytes > 0 }

        let end = hostNanosNow()
        writer.end(atHostNanos: end)
        writer.finishLater()
        if listEvent { writer.post(.devicesChanged, from: nil) }
        let gaps = await finish(writer)
        await input.wait()

        #expect(gaps == [[:]])
        #expect(hal.tries("box").count == 1)
        let held = try UInt64(frames("take1-1-1")) * 1_000_000_000 / 48_000
        let take = end - start + 300_000_000
        // A host time in ticks loses less than 1 µs.
        #expect(held >= take && held <= take + 10_001_000, "the file has \(held) ns of the \(take) ns of the take")
    }

    /// The device stops its frames before the end. Its last records have the rate 24 kHz, so the
    /// limit gets a latency of 600 ms. Each finish waits for the limit, 200 ms after the end.
    @Test func aSilentDeviceEndsTheTailAtItsLimit() async throws {
        let hal = TestHAL([box])
        let latency = LockedBox<UInt64>()
        let writer = writer(box, hal) { nanos in
            latency.value = nanos
            return 200_000_000
        }
        writer.start()
        await play(hal, "box", rate: 24_000)

        let end = hostNanosNow()
        writer.end(atHostNanos: end)
        let gaps = await finish(writer, calls: 2)
        let finished = hostNanosNow()

        #expect(finished >= end + 200_000_000, "the finish ended \(finished - end) ns after the end")
        #expect(latency.value == 600_000_000)
        #expect(gaps == [[:], [:]])
        #expect(try frames("take1-1-1") == 12_000)
    }

    enum Loss: CaseIterable, Sendable { case notAlive, removed, replaced, appNotAlive }

    /// The device is silent in the tail, so only an event can end it before its limit. An app writer
    /// ignores each device-list event, also one that shows a new process of the app.
    @Test(arguments: Loss.allCases)
    func onlyTheLossOfItsDeviceEndsTheTail(loss: Loss) async throws {
        let hal = TestHAL([box])
        let app = AppTakeTests.found(latency: 14_400)
        hal.setApp(AppTakeTests.zoom, app)
        let isApp = loss == .appNotAlive
        let uid = isApp ? AppTakeTests.zoomUID : "box"
        let writer = writer(isApp ? app.device : box, hal, app: isApp ? AppTakeTests.zoom : nil)
        writer.start()
        await play(hal, uid)
        let input = try #require(hal.current(uid))
        writer.end(atHostNanos: hostNanosNow())
        writer.finishLater()

        hal.setApp(AppTakeTests.zoom, AppTakeTests.found(processes: [41, 42], latency: 14_400))
        writer.post(.devicesChanged, from: nil)
        writer.post(.rate(192_000), from: input)
        writer.post(.layout([2]), from: input)
        writer.post(.alive(true), from: input)
        #expect(phase(writer) == .ending, "an event that is no loss ended the tail")

        switch loss {
        case .notAlive, .appNotAlive: writer.post(.alive(false), from: input)
        case .removed:
            hal.set("box", id: nil)
            writer.post(.devicesChanged, from: nil)
        case .replaced:
            hal.set("box", id: 9)
            writer.post(.devicesChanged, from: nil)
        }
        let gaps = await finish(writer)

        #expect(gaps == [[:]])
        #expect(hal.tries(uid).count == 1)
        #expect(try frames("take1-1-1") == 24_000)
    }

    /// The writer keeps the package lock, so nothing may keep the writer after a tail that ended
    /// before its limit.
    @Test func aWriterGoesAfterItsTail() async throws {
        let hal = TestHAL([box])
        var writer: DeviceWriter? = writer(box, hal)
        weak let released = writer
        writer?.start()
        await play(hal, "box")
        writer?.end(atHostNanos: hostNanosNow())
        writer?.finishLater()
        #expect(writer.map(phase) == .ending)

        writer?.post(.alive(false), from: hal.current("box"))
        writer = nil

        await until("the finished writer did not go") { released == nil }
    }

    enum NoTail: CaseIterable, Sendable { case noLatency, monitor, noRecord, lost, notStarted, finished }

    /// The control of the tail: a writer with no frame in flight finishes at once, and a `finish()`
    /// after `finishLater()` returns.
    @Test(arguments: NoTail.allCases)
    func aWriterWithNoFrameInFlightHasNoTail(state: NoTail) async throws {
        let hal = TestHAL([box, usbMic])
        let device = state == .noLatency ? usbMic : box
        let writer = writer(device, hal, monitor: state == .monitor)
        if state != .notStarted { writer.start() }
        if state != .notStarted, state != .noRecord { await play(hal, device.uid) }
        if state == .lost {
            let input = try #require(hal.current("box"))
            hal.set("box", id: nil)
            writer.post(.alive(false), from: input)
            #expect(phase(writer) == .lost)
        }
        // With no end, this finish has no tail.
        if state == .finished { _ = await finish(writer) }
        // A monitor gets no end.
        if state != .monitor { writer.end(atHostNanos: hostNanosNow()) }

        writer.finishLater()
        #expect(phase(writer) == .finished)
        let gaps = await finish(writer)

        let expected: [Int: TakeResult.Gap] = state == .lost ? [1: .deviceLost] : [:]
        #expect(gaps == [expected])
    }
}
