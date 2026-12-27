import CoreAudio
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// A silent, replaced, or lost device (criteria 19 and 20).
extension DeviceEventTests {
    // MARK: Criterion 19: a silent or replaced device

    /// Control of the watchdog: records with no pause keep the device, also when `finish()` comes
    /// late. The silence limit is 10 s, far above the stall of a producer on a loaded Mac (1.5 s lost
    /// the device at a limit of 1 s), and the test runs 12 s, so a watchdog that does not restart
    /// its clock at each record loses the device. The producer sends until the detach of
    /// `finish()`, for up to the hang bound, so a late `finish()` finds a device that still sends.
    @Test func aDeviceWithNoPauseKeepsItsFirstAttach() async throws {
        let hal = TestHAL([mic])
        let input = SyntheticInput(hal, "mic")
        var clock = DeviceClock()
        input.play(run(&clock, 12 + waitBound / .seconds(1)), pace: .realTime)
        let writer = writer(mic, hal, silenceLimit: .seconds(10))

        try await Task.sleep(for: .seconds(12))
        let gaps = await writer.finish()
        await input.wait()

        #expect(hal.tries("mic").count == 1)
        #expect(try stems() == ["take1-1-1"])
        #expect(gaps == [:])
    }

    /// After the first record of an appearance, the silence limit replaces the first-record
    /// limit, and a new attach uses the first-record limit again. Each producer starts 3 s
    /// after its attach: the second producer gives a segment only when attach 2 waits 10 s.
    /// A slow test: 8.8 s alone in a debug build, over the 5 s of a fast test.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func theSilenceLimitFollowsTheFirstRecord() async throws {
        let hal = TestHAL([mic])
        let input = SyntheticInput(hal, "mic")
        var clock = DeviceClock()
        input.play(run(&clock, 0.5), pace: .realTime, delay: .seconds(3))
        clock.sampleTime = 0
        input.play(run(&clock, 0.5), pace: .realTime, attach: 2, delay: .seconds(3))
        let writer = writer(mic, hal, silenceLimit: .seconds(1), firstRecordLimit: .seconds(10))

        await until("no second segment") { (try? stems()) == ["take1-1-1", "take1-1-2"] }
        let gaps = await writer.finish()
        await input.wait()

        #expect(hal.tries("mic").count >= 2)
        #expect(gaps == [1: .deviceLost])
    }

    /// A late IsAlive event of the old appearance does nothing. Control: the same event from the
    /// current appearance is a loss, and the back gives a third segment.
    @Test(arguments: [false, true])
    func anEventFromAnOldAppearanceDoesNothing(fromCurrent: Bool) async throws {
        let hal = TestHAL([])
        hal.set("mic", id: 7, device: mic)
        let writer = writer(mic, hal)
        let input = SyntheticInput(hal, "mic")
        var clock = DeviceClock()
        input.play(run(&clock, 0.3))
        await input.wait()
        hal.set("mic", id: 8)
        writer.post(.devicesChanged, from: nil)
        await until("no attach for object 8") { hal.inputs("mic").last?.id == 8 }
        clock.sampleTime = 0
        input.play(run(&clock, 0.3))
        await input.wait()

        let inputs = hal.inputs("mic")
        writer.post(.alive(false), from: fromCurrent ? inputs[1] : inputs[0])
        writer.post(.devicesChanged, from: nil)
        if fromCurrent {
            await until("no second attach for object 8") { hal.inputs("mic").count == 3 }
            clock.sampleTime = 0
        }
        input.play(run(&clock, 0.2))
        await input.wait()
        await writer.finish()

        #expect(hal.inputs("mic").map(\.id) == (fromCurrent ? [7, 8, 8] : [7, 8]))
        #expect(
            try stems() == (fromCurrent ? ["take1-1-1", "take1-1-2", "take1-1-3"] : ["take1-1-1", "take1-1-2"]))
    }
}
