import AVFoundation
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// Space at or after the session end, 48 000 (run first-episode, C3, C4, C5, and C14): it plays
/// from frame 0, and the playhead stays at its place until that play runs.
extension StudioPlaybackTests {
    /// `start` is the first frame of the play, or nil for no play.
    @Test(
        arguments: [
            (48_000, true, 0), (96_000, true, 0), (24_000, true, 24_000), (0, false, nil),
        ] as [(Frames, Bool, Frames?)])
    func spaceAtTheEndPlaysFromTheStart(playhead: Frames, hasClips: Bool, start: Frames?) async throws {
        let studio = try await studio()
        if !hasClips {
            try studio.edit(ripple: false) { session throws(SessionError) in try session.removeTrack("t1") }
        }
        await studio.perform(.seek(.frame(playhead)))

        await studio.perform(.playStop)

        guard let start else {
            #expect(studio.playback == .stopped && studio.playhead == playhead, "an empty session plays")
            return
        }
        #expect(studio.playback == .playing(Shuttle(direction: .forward, rate: .one)))
        #expect(studio.playhead == start)
        let out = await studio.renderOffline(frames: 4800)
        expectMix(out, try package.mix(start..<start + 4800), "the mix from \(start)")
    }

    @Test func returnAfterAPlayFromTheEndGoesBackToTheEnd() async throws {
        let studio = try await studio()
        await studio.perform(.playStop)
        _ = await studio.renderOffline(frames: 4800)
        try #require(studio.playback != .stopped && studio.playhead < 48_000, "no play from the start")

        await studio.perform(.stopAndReturn)

        #expect(studio.playback == .stopped && studio.playhead == 48_000)
    }

    @Test func aPlayFromTheEndThatFailsKeepsThePlayhead() async throws {
        let studio = try await studio()
        studio.environment.startEngine = { _ in throw NSError(domain: NSOSStatusErrorDomain, code: -10_851) }

        await studio.perform(.playStop)

        #expect(studio.playbackStop == .outputUnavailable(-10_851), "the play did not try to start")
        #expect(studio.playback == .stopped && studio.playhead == 48_000)
    }

    /// Record while the play waits for its media check, or for the start of the engine. The Player
    /// has the position 0 before the engine starts.
    @Test(arguments: [false, true])
    func recordBeforeAPlayFromTheEndIsHeardAppends(inEngineStart: Bool) async throws {
        let (check, engine) = (AsyncGate(), Gate())
        defer {
            check.open()
            engine.open()
        }
        let studio = try await studio()
        if inEngineStart {
            studio.environment.startEngine = {
                engine.waitOnce()
                try $0.start()
            }
        } else {
            studio.environment.beforeMediaCheck = { await check.wait() }
        }
        let play = Task { @MainActor in await studio.perform(.playStop) }
        if inEngineStart { await engine.entered() } else { await check.entered() }

        let take = Task { @MainActor in
            _ = try await studio.startTake(armed: ["t1"], devices: [mic], hostTimeNanos: takeStart)
        }
        await until("the take start did not end the play") { studio.playback == .stopped }
        check.open()
        engine.open()
        try await take.value
        await play.value

        #expect(studio.session.recording?.playheadFrame == 48_000)
        #expect(studio.playback == .stopped && studio.playhead == 48_000)
        #expect(await studio.play.player?.reading().running != true, "the play went into the take")
        try await studio.stopRecording()
    }

    @Test func aSecondSpaceBeforeAPlayFromTheEndIsHeardKeepsThePlayhead() async throws {
        let engine = Gate()
        defer { engine.open() }
        let studio = try await studio()
        studio.environment.startEngine = {
            engine.waitOnce()
            try $0.start()
        }
        let play = Task { @MainActor in await studio.perform(.playStop) }
        await engine.entered()

        let stop = Task { @MainActor in await studio.perform(.playStop) }
        await until("the second Space did not end the play") { studio.playback == .stopped }
        engine.open()
        await stop.value
        await play.value

        #expect(studio.playback == .stopped && studio.playhead == 48_000)
        #expect(try await !reading(studio).running, "the Player plays on")
    }
}
