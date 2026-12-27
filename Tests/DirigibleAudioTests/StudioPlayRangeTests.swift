import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The agent transport calls of the Studio (run agent-transport, criteria C4 to C11, C14, and
/// C18): a play with an end, a locate, and a stop. The Player renders offline
/// (`CaptureEnvironment.test`). Tolerance: ± 1e-6 per sample (no gain).
@MainActor
struct StudioPlayRangeTests {
    let package: MixPackage
    let mic = usbMic
    let forward = Shuttle(direction: .forward, rate: .one)

    /// Track `t1` on `mic` channel 1, with clip `c1` of the constant 0.5 over frames 0 to 96 000.
    init() throws {
        package = try MixPackage()
        try package.addFile("f1", channels: [[Float](repeating: 0.5, count: 96_000)])
        try package.addTrack("t1", clip: "c1", file: "f1", start: 0, offset: 0, length: 96_000)
        try package.session.setRoute(Route.device(uid: "mic", channels: .mono(1)), track: "t1")
        try package.session.write(to: package.url)
    }

    func studio(_ hal: TestHAL? = nil) async throws -> Studio {
        let studio = try await Studio.open(package.url)
        studio.environment = .test(hal ?? TestHAL([mic]))
        return studio
    }

    func expectSilence(_ out: [[Float]], _ comment: Comment) {
        #expect(out.allSatisfy { $0.allSatisfy { $0 == 0 } }, comment)
    }

    /// Waits until the poll sees the end of the play.
    func untilStopped(_ studio: Studio) async {
        await until("the play did not end") { studio.playback == .stopped }
    }

    /// Waits until an edit reaches the Player: the edit sends the session in a task.
    func untilThePlayerEnds(at end: Frames, _ studio: Studio) async {
        await untilHolds("the edit reaches the Player") { await studio.play.player?.session.end == end }
    }

    // MARK: C4, C9

    /// The worked fixture of C4: F = 24 000, T = 50 000 (not on a chunk edge).
    @Test func aPlayWithAnEndStopsAtTheEnd() async throws {
        let studio = try await studio()

        let outcome = try await studio.play(from: 24_000, to: 50_000)

        #expect(outcome == .state(.playing(from: 24_000, to: 50_000, shuttle: forward)))
        #expect(studio.playback == .playing(forward))
        let out = await studio.renderOffline(frames: 6 * 4800)
        expectMix(slice(out, 0..<26_000), try package.mix(24_000..<50_000), "the mix of F to T")
        expectSilence(slice(out, 26_000..<28_800), "no mix after T")
        await untilStopped(studio)
        #expect(studio.playhead == 50_000)
    }

    // MARK: C4c

    /// `from = E - 1` plays; `from = E` changes nothing.
    @Test(arguments: [95_999, 96_000])
    func aPlayFromTheEndPlaysNothing(from: Int) async throws {
        let studio = try await studio()
        await studio.perform(.seek(.frame(1000)))
        let feed = studio.play.feed

        let outcome = try await studio.play(from: Frames(from), to: nil)

        if from < 96_000 {
            #expect(outcome == .state(.playing(from: 95_999, to: 96_000, shuttle: forward)))
            #expect(studio.playback == .playing(forward))
            await studio.perform(.pause)
        } else {
            #expect(outcome == .pastEnd(start: 96_000, end: .session(96_000)))
            #expect(studio.playback == .stopped && studio.playhead == 1000 && studio.play.feed == feed)
            // A `to` at the session end names the session end; one frame before it names `to`.
            #expect(try await studio.play(from: 96_000, to: 96_000) == .pastEnd(start: 96_000, end: .session(96_000)))
            #expect(try await studio.play(from: 96_000, to: 95_999) == .pastEnd(start: 96_000, end: .to(95_999)))
        }
    }

    /// Stopped at P: `to = P` changes nothing, `to = P + 1` plays. Playing with the polled
    /// playhead H: `to = H` changes nothing, and the play goes on with the same feed number.
    @Test(arguments: [false, true])
    func aToBeforeTheStartPlaysNothing(playing: Bool) async throws {
        let studio = try await studio()
        await studio.perform(.seek(.frame(30_000)))
        if playing {
            await studio.perform(.playStop)
            _ = await studio.renderOffline(frames: 4800)
            await until("no poll after the render") { studio.playhead == 34_800 }
        }
        let (start, feed) = (studio.playhead, studio.play.feed)

        let outcome = try await studio.play(from: nil, to: start)

        #expect(outcome == .pastEnd(start: start, end: .to(start)))
        #expect(studio.play.feed == feed && studio.playhead == start)
        #expect(studio.playback == (playing ? .playing(forward) : .stopped))
        if !playing {
            let next = try await studio.play(from: nil, to: start + 1)
            #expect(next == .state(.playing(from: start, to: start + 1, shuttle: forward)))
        }
        await studio.perform(.pause)
    }

    // MARK: C8

    /// The agent locate and a user seek to 30 000 after a trim of `c1` to 40 000 during a play
    /// with the end 50 000, then an undo: the reply names 40 000, and the play goes on to 50 000.
    @Test(arguments: [false, true])
    func anUndoAfterASeekGivesBackTheEnd(agent: Bool) async throws {
        let studio = try await studio()
        _ = try await studio.play(from: 24_000, to: 50_000)
        _ = await studio.renderOffline(frames: 4800)
        try studio.edit(ripple: false) { session throws(SessionError) in try session.trim("c1", to: 0..<40_000) }

        if agent {
            let outcome = try await studio.locate(30_000)
            #expect(outcome == .state(.playing(from: 30_000, to: 40_000, shuttle: forward)))
        } else {
            await studio.perform(.seek(.frame(30_000)))
        }
        try studio.undo()
        await untilThePlayerEnds(at: 96_000, studio)

        let out = await studio.renderOffline(frames: 6 * 4800)
        expectMix(slice(out, 0..<20_000), try package.mix(30_000..<50_000), "the mix to the end")
        expectSilence(slice(out, 20_000..<6 * 4800), "no mix after the end")
        await untilStopped(studio)
        #expect(studio.playhead == 50_000)
    }

    // MARK: C14, C18

    /// An agent play or a locate to 12 000 during a play from 24 000, with a take start in the
    /// feed end of the call: the call gives `.superseded`, and the take starts at 24 000. The
    /// take task runs at the first await of the call; the gate holds its Player stop.
    @Test(arguments: [false, true])
    func aTakeInTheFeedEndOfACallSupersedesIt(locate: Bool) async throws {
        let studio = try await studio()
        let gate = AsyncGate()
        defer { gate.open() }
        await studio.perform(.seek(.frame(24_000)))
        await studio.perform(.playStop)
        studio.environment.beforePlayerStop = { await gate.wait() }

        let take = Task { @MainActor in
            _ = try await studio.startTake(armed: ["t1"], devices: [mic], hostTimeNanos: takeStart)
        }
        let outcome = try await locate ? studio.locate(12_000) : studio.play(from: 12_000, to: 50_000)

        #expect(outcome == .superseded)
        #expect(studio.playhead == 24_000, "the call moved the playhead in the take start")
        gate.open()
        try await take.value
        #expect(studio.session.recording?.playheadFrame == 24_000, "the take starts at the play position")
        #expect(await studio.play.player?.reading().running != true, "the call played into the take")
        try await studio.stopRecording()
    }

    // MARK: C10, C11

    /// A real take: the three calls throw `.busy`, the take goes on, and it writes the frames
    /// that the device gives after the calls.
    @Test func aTransportCallDuringATakeKeepsTheTake() async throws {
        let hal = TestHAL([mic])
        let studio = try await studio(hal)
        try await studio.startRecording(armed: ["t1"], playhead: 96_000)
        let input = SyntheticInput(hal, "mic")
        var clock = DeviceClock(hostNanos: Double(try #require(studio.session.recording).takeStartHostTimeNanos))
        input.play(clock.run(seconds: 0.5))
        await input.wait()
        let playhead = studio.playhead

        await #expect(throws: StudioError.busy) { try await studio.play(from: 0, to: 1000) }
        await #expect(throws: StudioError.busy) { try await studio.locate(1000) }
        await #expect(throws: StudioError.busy) { try await studio.stopPlayback() }

        #expect(studio.transport == .recording(take: 1) && studio.playhead == playhead)
        input.play(clock.run(seconds: 0.5))
        await input.wait()
        await drained(hal, "mic")
        try await studio.stopRecording()
        let take = studio.session.track("t1")?.clips.first { $0.id != "c1" }
        #expect(take?.length == 48_000, "the take has the frames of both halves")
    }
}
