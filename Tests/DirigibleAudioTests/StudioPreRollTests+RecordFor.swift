import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio

/// The timed pre-roll take of `dirigible record` and the `record` tool (decision 0070, criterion
/// P14), on the host clock.
extension StudioPreRollTests {
    /// A take of 2 s at T = 2 s. The input runs from H_T - 0.5 s for 3 s, and `mic` delivers each
    /// record 100 ms after its host time, 150 ms under the stop margin. The clip is the 2 s from T,
    /// so the stop waits for H_T, not for 2 s from the start return, and for the frames in flight.
    @Test(arguments: [1, 2])
    func recordForCountsFromT(preRoll: Int) async throws {
        let studio = try await studio()
        studio.environment.hostNanos = hostNanosNow
        let input = SyntheticInput(hal, "mic")
        input.play(
            records(
                [sine(seconds: 3, rate: 48_000)], layout: [1], rate: 48_000, frames: 480,
                hostStart: takeStart - 500_000_000),
            pace: .lagging(nanos: 100_000_000), takeStartIn: package.url)

        let result = try await studio.record(armed: ["t1"], playhead: 96_000, for: .open(.seconds(2)), preRoll: preRoll)
        await input.wait()

        #expect(result.end == .requested && result.gaps == [:])
        let clip = try #require(takeClip(studio))
        #expect(clip.start == 96_000 && clip.offset == 24_000 && clip.length == 96_000, "\(clip)")
    }

    /// A take of 2 s at T = 2 s on `mic` (`t1`, latency 0) and `box` (`t2`, latency 300 ms). Each
    /// device delivers each record 100 ms after its host time. The sound of H_T + 2 s has the host
    /// time H_T + 2.3 s on `box`, so its last record comes 140 ms after the margin of `mic` alone.
    /// The stop waits for it, and each clip is the 2 s from T.
    @Test func timedTakeKeepsTheTailOfTheSlowestDevice() async throws {
        let box = try #require(
            InputDevice(
                uid: "box", name: "Slow Box", nominalRate: 48_000, availableRates: [48_000...48_000],
                channelsPerBuffer: [1], latency: 14_400))
        let hal = TestHAL([Self.mic, box])
        try package.session.setRoute(Route.device(uid: "box", channels: .mono(1)), track: "t2")
        try package.session.write(to: package.url)
        let studio = try await Studio.open(package.url)
        studio.environment = .test(hal)
        studio.environment.outputTerm = { _ in .success(.builtIn) }
        studio.environment.hostNanos = hostNanosNow
        let inputs = [("mic", UInt64(0)), ("box", UInt64(300_000_000))].map { uid, latency in
            let input = SyntheticInput(hal, uid)
            input.play(
                records(
                    [sine(seconds: 3, rate: 48_000)], layout: [1], rate: 48_000, frames: 480,
                    hostStart: takeStart - 500_000_000 + latency),
                pace: .lagging(nanos: 100_000_000), takeStartIn: package.url)
            return input
        }

        let result = try await studio.record(
            armed: ["t1", "t2"], playhead: 96_000, for: .open(.seconds(2)), preRoll: 1)
        for input in inputs { await input.wait() }

        #expect(result.end == .requested && result.gaps == [:] && result.lateStarts.isEmpty)
        let clip = try #require(takeClip(studio))
        #expect(clip.start == 96_000 && clip.offset == 24_000 && clip.length == 96_000, "\(clip)")
        let slow = try #require(studio.session.track("t2")?.clips.first { $0.id == "take1-2-1" })
        #expect(slow.start == 96_000 && slow.offset == 24_000 && slow.length == 96_000, "\(slow)")
    }

    /// C15: a take over the range from 2 s to 3 s stops by itself. Its clip ends at the end of the range, its file
    /// has 2 s more, and the old audio after the range stays in its place, with a crossfade at the join.
    @Test func aTakeOverARangeEndsItsClipAtTheEndOfTheRange() async throws {
        let studio = try await studio()
        studio.environment.hostNanos = hostNanosNow
        let input = SyntheticInput(hal, "mic")
        input.play(
            records(
                [sine(seconds: 4, rate: 48_000)], layout: [1], rate: 48_000, frames: 480,
                hostStart: takeStart - 500_000_000),
            pace: .lagging(nanos: 100_000_000), takeStartIn: package.url)

        let result = try await studio.record(armed: ["t1"], playhead: 96_000, for: .fixed(until: 144_000), preRoll: 1)
        await input.wait()

        #expect(result.end == .requested && result.gaps == [:])
        let clip = try #require(takeClip(studio))
        #expect(clip.start == 96_000 && clip.offset == 24_000 && clip.length == 48_000, "\(clip)")
        #expect(studio.session.files[clip.file]?.length == 168_000)
        let later = try #require(studio.session.track("t1")?.clips.last)
        #expect(later.start == 144_000 && later.offset == 144_000 && later.crossfades.start == 480, "\(later)")
    }

    /// A timed pre-roll take on a host clock in another base than `hostNanosNow`: the stop waits on
    /// that clock, so the take records its whole length after H_T.
    @Test func timedTakeWaitsOnTheTakeClock() async throws {
        let studio = try await studio()
        let shift = hostNanosNow() / 2
        studio.environment.hostNanos = { hostNanosNow() - shift }
        let take = try await studio.startRecording(armed: ["t1"], playhead: 96_000, for: .open(.seconds(1)), preRoll: 1)
        let start = try #require(studio.session.recording?.takeStartHostTimeNanos)

        await until("the take stops") { studio.transport != .recording(take: take) }
        let end = studio.environment.hostNanos()
        #expect(end >= start + 1_000_000_000, "the take ended \(Int64(bitPattern: end &- start)) ns after H_T")
        await until("the take finalizes") { studio.transport == .idle }
    }

    /// A system sleep stops the host clock and not the sleep clock. A timed pre-roll take whose host
    /// clock stands still before the stop records on after each wake of the stop wait, and stops
    /// after the clock reaches the stop.
    @Test func timedTakeOutlastsAHostClockThatStandsStill() async throws {
        let studio = try await studio()
        let clock = SleepingHostClock()
        studio.environment.hostNanos = { clock.read() }
        let (wait, waitReads) = (studio.environment.takeStop, OSAllocatedUnfairLock(initialState: 0))
        studio.environment.takeStop = { stop, read in
            await wait(stop) {
                waitReads.withLock { $0 += 1 }
                return read()
            }
        }
        let take = try await studio.startRecording(
            armed: ["t1"], playhead: 96_000, for: .open(.milliseconds(500)), preRoll: 1)
        let start = try #require(studio.session.recording?.takeStartHostTimeNanos)
        let stop = timedTakeStop(end: start + 500_000_000, devices: [Self.mic])

        await until("the stop wait reads the clock after a sleep") {
            waitReads.withLock { $0 } >= 2
        }
        #expect(
            studio.transport == .recording(take: take),
            "the take stopped at the host clock \(clock.read()), before \(stop)")
        clock.go()
        await until("the take stops") { studio.transport != .recording(take: take) }
        let end = clock.read()
        #expect(end >= start + 500_000_000, "the take ended \(Int64(bitPattern: end &- start)) ns after H_T")
        await until("the take finalizes") { studio.transport == .idle }
    }
}

/// A host clock that stands still at its first read until `go()`, as in a system sleep, and then
/// reads the host clock. H_T is at least 100 ms after a read of the clock (the take start of the
/// Player), so the clock stands still before the stop of a take on every schedule.
private final class SleepingHostClock: Sendable {
    private struct State {
        var still: UInt64?
        var awake = false
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    func read() -> UInt64 {
        state.withLock { state in
            if state.awake { return hostNanosNow() }
            let still = state.still ?? hostNanosNow()
            state.still = still
            return still
        }
    }

    func go() { state.withLock { $0.awake = true } }
}
