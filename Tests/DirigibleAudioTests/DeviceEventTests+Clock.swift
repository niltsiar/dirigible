import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio

/// The watchdog clock of a writer: it moves only when a test moves it.
final class WatchdogClock: Sendable {
    private let instant = OSAllocatedUnfairLock(initialState: HangInstant.now)

    var now: @Sendable () -> HangInstant { { [instant] in instant.withLock { $0 } } }

    /// Moves both clocks by `awake`, and the continuous clock also by `asleep`.
    func move(awake: Duration = .zero, asleep: Duration = .zero) {
        instant.withLock {
            $0.awake += awake
            $0.continuous += awake + asleep
        }
    }
}

/// The time that the watchdog counts as silence of a device (C6 and C7 of recording-faults).
extension DeviceEventTests {
    /// The level reports since the first record: each drain of an attached device sends one.
    private var drains: Int { log.all.count { $0.arms?[1]?.hasInput == true } }
    private var isLost: Bool { log.states(arm: 1).contains(.deviceLost) }

    /// The Mac sleeps for 60 s after a record, and the device stays through three ticks. Control:
    /// 2 s awake with no record lose it.
    @Test func aSleepOfTheMacKeepsTheDevice() async throws {
        let hal = TestHAL([mic])
        let watchdog = WatchdogClock()
        let writer = writer(mic, hal, silenceLimit: .seconds(2), now: watchdog.now)
        let input = SyntheticInput(hal, "mic")
        var clock = DeviceClock()
        input.play(run(&clock, 0.01))
        await input.wait()
        await until("no drain of the record") { drains > 0 }

        watchdog.move(asleep: .seconds(60))
        let before = drains
        await until("no three ticks after the sleep") { drains >= before + 3 || isLost }
        #expect(log.states(arm: 1) == [.recording], "a sleep lost the device")

        watchdog.move(awake: .seconds(2))
        await until("2 s awake with no record did not lose the device") { isLost }
        await writer.finish()
    }

    /// The first drain with a record takes 3 s, as a slow disk does. A record that came in that
    /// time keeps the device. Control: with no record in that time, the next tick loses it.
    @Test(arguments: [true, false])
    func aSlowAppendKeepsADeviceThatSends(sends: Bool) async throws {
        let hal = TestHAL([mic])
        let watchdog = WatchdogClock()
        var clock = DeviceClock()
        let records = run(&clock, 0.02)
        let slowed = OSAllocatedUnfairLock(initialState: false)
        let report: @Sendable (Report) -> Void = { [log] report in
            log.closure(report)
            guard report.arms?[1]?.hasInput == true else { return }
            let isFirst = slowed.withLock { done in
                defer { done = true }
                return !done
            }
            guard isFirst else { return }
            watchdog.move(awake: .seconds(3))
            if sends, let ring = hal.current("mic")?.ring { send(records[1], to: ring) }
        }
        let writer = writer(mic, hal, silenceLimit: .seconds(2), now: watchdog.now, report: report)
        let input = SyntheticInput(hal, "mic")
        input.play([records[0]])
        await input.wait()

        await until("no three ticks after the slow append") { drains >= 4 || isLost }
        #expect(isLost != sends)
        await writer.finish()
        #expect(try samples("take1-1-1").count == (sends ? 960 : 480))
    }
}
