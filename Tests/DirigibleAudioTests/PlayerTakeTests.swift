import AVFoundation
import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio

extension Player {
    /// The first frame of the running feed.
    var feedAnchor: Frames? { feed?.anchor }
}

/// A host clock that the test sets: each read gives the time, then moves it by the next step. The
/// last step repeats.
final class HostClock: Sendable {
    private let state: OSAllocatedUnfairLock<(now: UInt64, steps: [UInt64])>

    init(_ now: UInt64) { state = OSAllocatedUnfairLock(initialState: (now, [0])) }

    func set(_ now: UInt64, steps: [UInt64] = [0]) { state.withLock { $0 = (now, steps) } }

    func read() -> UInt64 {
        state.withLock { clock in
            defer {
                clock.now += clock.steps[0]
                if clock.steps.count > 1 { clock.steps.removeFirst() }
            }
            return clock.now
        }
    }
}

/// Criteria P18, P28, and P32 (run 2026-10-28-pre-roll): a take play starts through `apply` at a
/// host time that keeps the lead, `Reading` gives that start and the output term, and an underrun
/// of a take feed keeps the map from host time to frame.
struct PlayerTakeTests {
    let package: MixPackage
    let forward = Shuttle(direction: .forward, rate: .one)
    /// A host time far from 0, so no sum wraps.
    let h0: UInt64 = 1_000_000_000_000
    /// The host times that the start-time seam got, nil for a start at once.
    let starts = OSAllocatedUnfairLock<[UInt64?]>(initialState: [])

    /// A mono track with one clip of 96000 distinct frames at timeline 0, at 48 kHz.
    init() throws {
        package = try MixPackage()
        try package.addFile("f1", channels: [ramp(frames: 100_000)])
        try package.addTrack("t1", clip: "c1", file: "f1", start: 0, offset: 0, length: 96_000)
    }

    /// A Player whose host clock is `host`, or the real one when nil.
    func player(
        output: Player.Output = .offline, host: HostClock? = nil,
        start: @escaping @Sendable (AVAudioEngine) throws -> Void = { try $0.start() },
        open: @escaping MediaOpen = openMedia, readTerm: OutputTermRead? = nil,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }
    ) -> Player {
        let (url, starts) = (package.url, starts)
        return Player(
            package: { url }, output: output, session: package.session, start: start, open: open, speedUnit: { nil },
            readTerm: readTerm, now: now, hostNanos: { host?.read() ?? hostNanosNow() },
            startNode: { node, at in
                starts.withLock { $0.append(at) }
                node.play()
            })
    }

    func take(span: Frames) -> Player.Command {
        .play(from: 2400, shuttle: forward, take: Player.TakeStart(span: span))
    }

    /// The open of the first refill takes 150 ms: the start host time is 100 ms or more after it.
    @Test func slowFirstRefillKeepsTheStartAhead() async throws {
        let opened = OSAllocatedUnfairLock<UInt64>(initialState: 0)
        let player = player(open: { file, clips, rate throws(POSIXError) in
            Thread.sleep(forTimeInterval: 0.15)
            defer { opened.withLock { $0 = hostNanosNow() } }
            return try openMedia(file, in: clips, rate: rate)
        })
        await player.apply(take(span: 96_000), number: 1)
        let start = try #require(await player.reading().realStart)
        let ahead = Int64(start) - Int64(opened.withLock { $0 })
        #expect(ahead >= 100_000_000, "the start is \(ahead) ns after the open")
    }

    /// A take started at H0 + 0.1 s from frame 2400 runs dry, and the refill reads H0 + 1 s: the
    /// restart starts at H0 + 1.1 s, at the frame due then, 2400 + 1.0 s x 48 kHz. A second
    /// underrun at H0 + 1.5 s counts from the take start too: 74400, not 50400 + 1.5 s x 48 kHz.
    @Test func secondUnderrunKeepsTheBase() async throws {
        let clock = HostClock(h0)
        let player = player(host: clock)
        await player.apply(take(span: 96_000), number: 1)
        for (now, anchor) in [(h0 + 1_000_000_000, Frames(50_400)), (h0 + 1_500_000_000, 74_400)] {
            clock.set(now)
            _ = await player.renderOffline(frames: 5 * 4800, starve: true)
            await player.refill()
            #expect(await player.feedAnchor == anchor)
            let out = await player.renderOffline(frames: 4800)
            let due = try package.mix(anchor..<anchor + 4800)[0]
            #expect(maxError(out[0], due) <= 1e-6, "the frames due at the restart")
        }
        #expect(starts.withLock { $0 } == [h0 + 100_000_000, h0 + 1_100_000_000, h0 + 1_600_000_000])
    }

    /// The schedule of the restart takes 150 ms of the host clock, so the pick at H0 + 1.1 s is
    /// late. The next pick is 100 ms + 150 ms after the check at H0 + 1.15 s: H0 + 1.4 s, at frame
    /// 2400 + 1.3 s x 48 kHz.
    @Test func slowRestartRefillPicksAgain() async throws {
        let clock = HostClock(h0)
        let player = player(host: clock)
        await player.apply(take(span: 96_000), number: 1)
        clock.set(h0 + 1_000_000_000, steps: [150_000_000])
        _ = await player.renderOffline(frames: 4 * 4800, starve: true)
        await player.refill()
        #expect(await player.feedAnchor == 64_800)
        #expect(starts.withLock { $0 } == [h0 + 100_000_000, h0 + 1_400_000_000])
        let out = await player.renderOffline(frames: 4800)
        #expect(maxError(out[0], try package.mix(64_800..<69_600)[0]) <= 1e-6, "the frames of the second pick")
    }
}
