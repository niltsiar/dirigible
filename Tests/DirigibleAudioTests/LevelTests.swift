import CoreAudio
import DirigibleCore
import Foundation
import Observation
import Testing

@testable import DirigibleAudio

/// The meter feed of decision 0014 (record-ui criteria 4, 5, and 6): the drain sends the peak of
/// each track and the dropped frames, and `Studio` is observable.
@MainActor
struct LevelTests {
    let folder: TemporaryFolder
    let url: URL
    let duo = duoInput

    /// Track `t1` on channel 1 and track `t2` on channel 2 of `duo`.
    init() throws {
        folder = try TemporaryFolder()
        url = try writeShow(
            in: folder, host: .device(uid: "duo", channels: .mono(1)),
            guest: (layout: .mono, route: .device(uid: "duo", channels: .mono(2))))
    }

    func studio(_ hal: TestHAL, ringSeconds: Double = 10) async throws -> Studio {
        let studio = try await Studio.open(url)
        studio.environment = .test(hal)
        studio.environment.ringSeconds = ringSeconds
        return studio
    }

    /// `seconds` of 10 ms records after now: a sine with amplitude 0.5 on channel 1 and silence on
    /// channel 2.
    func toneOnChannelOne(seconds: Double) -> [InputRecord] {
        let tone = sine(seconds: seconds, rate: 48_000)
        let interleaved = tone.flatMap { sample -> [Float] in [sample, 0] }
        let now = AudioConvertHostTimeToNanos(AudioGetCurrentHostTime()) + 100_000_000
        return records([interleaved], layout: [2], rate: 48_000, frames: 480, hostStart: now)
    }

    // MARK: Criterion 5

    /// A ring of 0.1 s gets 3 s of records at once, so it drops. Control: a ring of 10 s drops
    /// nothing.
    @Test(arguments: [0.1, 10])
    func droppedFramesReachTheStoredState(ringSeconds: Double) async throws {
        let hal = TestHAL([duo])
        let studio = try await studio(hal, ringSeconds: ringSeconds)
        try await studio.startRecording(armed: ["t1", "t2"], playhead: 0)
        let input = SyntheticInput(hal, "duo")
        input.play(toneOnChannelOne(seconds: 3), pace: .ignoreRoom)
        await input.wait()

        if ringSeconds < 1 {
            await until("no dropped frames reached t1") {
                (studio.liveTracks["t1"]?.droppedFrames ?? 0) > 0
            }
        } else {
            // The report of the last written frames also brings the counter.
            await until("no report of the 3 s of t1") {
                (studio.livePeaks(of: "t1")?.covered.last?.upperBound ?? 0) >= 144_000
            }
            #expect(studio.liveTracks["t1"]?.droppedFrames == 0)
        }
        try await studio.stopRecording()

        #expect(((studio.lastTake?.droppedFrames["t1"]) ?? 0 > 0) == (ringSeconds < 1))
    }

    // MARK: The written span and the RMS of each arm (live take view C1, C2, C3)

    /// A mono device with a latency of 512 frames.
    let late = InputDevice(
        uid: "late", name: "Late", nominalRate: 48_000, availableRates: [48_000...48_000], channelsPerBuffer: [1],
        latency: 512)!

    /// A started writer of `tracks` on `device` that sends its reports to `log`. With `oneDrain`,
    /// the drain timer does not fire in one day, so the only drain is the drain of `finish`.
    func writer(
        _ device: InputDevice, _ hal: TestHAL, tracks: [(arm: Int, channels: Route.Channels)] = [(1, .mono(1))],
        log: ReportLog, oneDrain: Bool = false
    ) -> DeviceWriter {
        let url = folder.url
        let writer = DeviceWriter(
            device: device, tracks: tracks, files: TakeFiles(take: 1, folder: { url }), hal: hal.hal,
            report: log.closure, drainInterval: oneDrain ? .seconds(86_400) : .milliseconds(50),
            silenceLimit: noWatchdog, firstRecordLimit: noWatchdog)
        writer.start()
        return writer
    }

    /// The third record of one drain has a host time 50 ms before the first record. The span
    /// takes the smallest start and the largest end, and nothing traps.
    @Test func aHostTimeThatGoesBackDoesNotTrap() async throws {
        let hal = TestHAL([late])
        let log = ReportLog()
        let writer = writer(late, hal, log: log, oneDrain: true)
        let input = SyntheticInput(hal, "late")
        var clock = DeviceClock()
        var records = clock.run(seconds: 0.03)
        records[2] = InputRecord(
            sampleTime: records[2].sampleTime, hostTimeNanos: takeStart - 50_000_000, frameCount: 480,
            nominalRate: 48_000, buffers: records[2].buffers)!

        input.play(records)
        await input.wait()
        await writer.finish()

        let spans = log.all.compactMap { $0.arms?[1]?.written }
        let written = try #require(spans.first, "no written span when a host time goes back")
        #expect(
            abs(nanos(from: takeStart - 50_000_000, to: written.lowerBound)) <= 1000,
            "the span does not start at the smallest host time")
        #expect(
            abs(nanos(from: takeStart + 20_000_000, to: written.upperBound)) <= 1000,
            "the span does not end at the largest record end")
    }
}

/// A flag that any thread can set.
final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var isSet = false

    var value: Bool { lock.withLock { isSet } }
    func set() { lock.withLock { isSet = true } }
}
