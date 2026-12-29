import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The No signal warning of a device track (run first-episode, C8): the pure check by record host
/// time, and the state and the result of a take.
@MainActor
struct SignalTests {
    /// The steps that show No signal, and the fact of the take result.
    struct Outcome: Equatable {
        var shown: [Double]
        var isSilentTake: Bool
    }

    /// The steps of 50 ms from `first` to `last` seconds.
    static func times(_ first: Double, _ last: Double) -> [Double] {
        (Int((first * 20).rounded())...Int((last * 20).rounded())).map { Double($0) / 20 }
    }

    /// A check fed one drain each 50 ms from 0 to `seconds`: zeros, a sound in `sound`, and no
    /// record in `hole`. The device comes back before the drain at `comeBack`.
    static func run(
        _ seconds: Double, sound: ClosedRange<Double>? = nil, hole: Range<Double>? = nil, comeBack: Double? = nil
    ) -> Outcome {
        var check = SignalCheck()
        let shown = times(0, seconds).filter { time in
            if time == comeBack { check.comeBack() }
            if hole?.contains(time) == true { return check.take(nil, heard: false) }
            let host = takeStart + UInt64((time * 1e9).rounded())
            return check.take(SignalCheck.Span(nil, adding: host), heard: sound?.contains(time) == true)
        }
        return Outcome(shown: shown, isSilentTake: check.isSilentTake)
    }

    @Test func zerosFromTheStartWarn() {
        func expect(_ outcome: Outcome, _ shown: [Double], isSilentTake: Bool, _ name: Comment) {
            #expect(outcome == Outcome(shown: shown, isSilentTake: isSilentTake), name)
        }
        let times = Self.times
        expect(Self.run(4.9), [], isSilentTake: false, "4.9 s of zeros")
        expect(Self.run(5), [5], isSilentTake: true, "5.0 s of zeros")
        expect(Self.run(64, sound: 4...4), [], isSilentTake: false, "a sound before the limit")
        expect(Self.run(68, sound: 8...8), times(5, 7.95), isSilentTake: false, "a sound ends the warning for good")

        expect(Self.run(16, hole: 3.05..<13), [], isSilentTake: false, "3 s of zeros on each side of a hole")
        expect(Self.run(17, hole: 6.05..<16), times(5, 17), isSilentTake: true, "a hole keeps the warning")
        expect(Self.run(10, hole: 0..<11), [], isSilentTake: false, "no record")

        let warned = times(5, 5.95)
        expect(Self.run(9, comeBack: 6), warned, isSilentTake: true, "a come back starts the check again")
        expect(Self.run(12, comeBack: 6), warned + times(11, 12), isSilentTake: true, "5.0 s after the come back")
        expect(
            Self.run(12, sound: 0...5.95, comeBack: 6), times(11, 12), isSilentTake: false,
            "a sound before the come back")
    }

    /// One channel of a device can be dead while the other one has sound.
    @Test func oneDeadChannelOfTwoNamesItsTrack() async throws {
        let folder = try TemporaryFolder()
        let url = try writeShow(
            in: folder, host: .device(uid: "duo", channels: .mono(1)),
            guest: (.mono, .device(uid: "duo", channels: .mono(2))))
        let hal = TestHAL([duoInput])
        let studio = try await Studio.open(url)
        studio.environment = .test(hal)
        try await studio.startRecording(armed: ["t1", "t2"], playhead: 0)

        let samples: [Float] = sine(seconds: 6, rate: 48_000).flatMap { [$0, 0] }
        let input = SyntheticInput(hal, "duo")
        input.play(records([samples], layout: [2], rate: 48_000), takeStartIn: url)
        await input.wait()
        await drained(hal, "duo")
        await until("no warning") { studio.liveTracks["t2"]?.state == .noSignal }
        #expect(studio.liveTracks["t1"]?.state == .recording)
        try await studio.stopRecording()

        #expect(studio.lastTake?.noSignal == ["t2"])
    }

    /// The device was attached for 2 s at the finish and sent no record. Controls: an attach of 1 s,
    /// with a late read of the result, one record with a sound, and a device that was lost and came
    /// back. The drain tick is 1 h away, so the finish drains the record.
    @Test(arguments: [
        (2, false, false, true), (1, false, false, false), (2, true, false, false), (2, false, true, false),
    ])
    func aDeviceWithNoRecordGetsNoSignal(seconds: Int, sends: Bool, isLost: Bool, isNamed: Bool) async throws {
        let folder = try TemporaryFolder()
        let url = folder.url
        let hal = TestHAL([usbMic])
        let watchdog = WatchdogClock()
        let writer = DeviceWriter(
            device: usbMic, tracks: [(arm: 1, channels: .mono(1))], files: TakeFiles(take: 1, folder: { url }),
            hal: hal.hal, drainInterval: .seconds(3_600), silenceLimit: .seconds(2), firstRecordLimit: .seconds(10),
            now: watchdog.now)
        writer.start()
        await writer.started()
        if sends {
            let input = SyntheticInput(hal, "mic")
            var clock = DeviceClock()
            input.play(clock.run(seconds: 0.01))
            await input.wait()
        }
        if isLost {
            writer.post(.alive(false), from: hal.current("mic"))
            writer.post(.devicesChanged, from: nil)
            await writer.started()
        }
        #expect(hal.inputs("mic").count == (isLost ? 2 : 1))

        watchdog.move(awake: .seconds(seconds))
        await writer.finish()
        watchdog.move(awake: .seconds(60))

        #expect(await writer.noSignalArms() == (isNamed ? [1] : []))
    }

    /// The levels come in each drain. They do not hide a write error, and the warning is back
    /// after it. The test does not suspend between the reports, so no drain of the writer comes in.
    @Test func noSignalShowsAgainAfterAWriteError() async throws {
        let folder = try TemporaryFolder()
        let url = try writeShow(in: folder)
        let studio = try await Studio.open(url)
        studio.environment = .test(TestHAL([usbMic]))
        try await studio.startRecording(armed: ["t1"], playhead: 0)
        guard case .recording(let take) = studio.transport else {
            Issue.record("no take")
            return
        }
        func level(noSignal: Bool) -> LiveTrack.State? {
            studio.apply(
                .levels(take: take, arms: [1: ArmLevel(noSignal: noSignal)], latencyNanos: 0, droppedFrames: 0),
                generation: studio.generation)
            return studio.liveTracks["t1"]?.state
        }

        studio.apply(.state(take: take, arm: 1, .writeFailed, status: nil), generation: studio.generation)
        #expect(level(noSignal: true) == .writeFailed)
        #expect(level(noSignal: false) == .writeFailed)
        studio.apply(.state(take: take, arm: 1, .recording, status: nil), generation: studio.generation)
        #expect(level(noSignal: true) == .noSignal)
        #expect(level(noSignal: false) == .recording)
        try await studio.stopRecording()
    }
}
