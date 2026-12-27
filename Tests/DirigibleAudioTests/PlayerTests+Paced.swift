import AVFoundation
import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio

/// A clock that only the test moves: the paced Player pulls no frame until the test advances it.
final class FrozenClock: @unchecked Sendable {
    private let lock = NSLock()
    private let start = ContinuousClock.now
    private var offset = Duration.zero

    var now: ContinuousClock.Instant { lock.withLock { start + offset } }
    func advance(_ by: Duration) { lock.withLock { offset += by } }
}

extension Player {
    /// True when the engine renders manually, so it binds no output device.
    var rendersManually: Bool { graph?.engine.isInManualRenderingMode == true }
}

/// The paced output of the Player (decision 0016, amended): the engine renders offline, and the
/// tick pulls frames at the pace of the host clock, as a device output does.
extension PlayerTests {
    /// A package with a track of `seconds` of ramp.
    func longPackage(seconds: Int) throws -> MixPackage {
        let frames = seconds * 48_000
        let long = try MixPackage()
        try long.addFile("f1", channels: [ramp(frames: frames)])
        try long.addTrack("t1", clip: "c1", file: "f1", start: 0, offset: 0, length: Frames(frames))
        return long
    }

    @Test func aRefillStopEndsThePacedPull() async throws {
        let long = try longPackage(seconds: 30)
        defer { withExtendedLifetime(long) {} }
        let url = long.url
        let gone = OSAllocatedUnfairLock(initialState: false)
        let clock = FrozenClock()
        let player = Player(
            package: {
                if gone.withLock({ $0 }) { throw CocoaError(.fileNoSuchFile) }
                return url
            }, output: .paced, session: long.session, now: { clock.now })
        await player.apply(.play(from: 0, shuttle: forward), number: 1)
        gone.withLock { $0 = true }
        clock.advance(.seconds(1))
        let stopped = await untilHolds("the refill finds no package") {
            await player.reading().stop == .packageUnavailable
        }
        #expect(stopped, "the refill found no package")
        let pulled = await player.pacedPulled
        let chunk = long.session.sampleRate / 10
        #expect(pulled <= 2 * chunk, "the pull rendered \(pulled) frames, more than two chunks")
    }
}
