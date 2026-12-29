import CoreAudio
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The reading of the Player of `studio`.
@MainActor func reading(_ studio: Studio) async throws -> Player.Reading {
    try #require(await studio.play.player?.reading())
}

/// The Studio transport of decision 0016 (timeline-playback criteria 11, 12, 13, 17, and 21):
/// the playhead, seeks, the end of the material, record at the playhead, and the busy rules. The
/// Player renders offline (`CaptureEnvironment.test`). Tolerance: ± 1e-6 per sample (no gain).
@MainActor
struct StudioPlaybackTests {
    let package: MixPackage
    let mic = usbMic

    /// Track `t1` on `mic` channel 1, with clip `c1` of 48 000 ramp frames at timeline 0.
    init() throws {
        package = try MixPackage()
        try package.addFile("f1", channels: [ramp(frames: 100_000)])
        try package.addTrack("t1", clip: "c1", file: "f1", start: 0, offset: 0, length: 48_000)
        try package.session.setRoute(Route.device(uid: "mic", channels: .mono(1)), track: "t1")
        try package.session.write(to: package.url)
    }

    func studio(_ hal: TestHAL? = nil) async throws -> Studio {
        let studio = try await Studio.open(package.url)
        studio.environment = .test(hal ?? TestHAL([mic]))
        return studio
    }

    // MARK: Criteria 17 and 21

    @Test func homeEndAndClipEdgesMoveThePlayhead() async throws {
        let studio = try await studio()
        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.addTrack("t2", name: "Guest", layout: .mono)
            try session.place(Clip(id: "c2", file: "f1", start: 24_000, offset: 0, length: 48_000), on: "t2")
        }
        #expect(studio.playhead == 48_000, "open: the session end before the edit")

        var visited: [Frames] = []
        for seek: Seek in [.start, .nextClip, .nextClip, .nextClip, .nextClip, .previousClip, .end, .frame(100)] {
            await studio.perform(.seek(seek))
            visited.append(studio.playhead)
        }
        #expect(visited == [0, 24_000, 48_000, 72_000, 72_000, 48_000, 72_000, 100])

        // L at the end: no play, no change.
        await studio.perform(.seek(.end))
        await studio.perform(.forward)
        #expect(studio.playback == .stopped && studio.playhead == 72_000)
    }

    @Test func aReopenedSessionRecordsAfterTheLastClip() async throws {
        let studio = try await studio()
        #expect(studio.playhead == 48_000)

        try await studio.startRecording(armed: ["t1"])

        #expect(studio.session.recording?.playheadFrame == 48_000)
        try await studio.stopRecording()
    }

    // MARK: Criterion 11

    /// Control: the clips end at 48 000, and the take starts at the playhead 96 000.
    @Test func recordStartsAtThePlayhead() async throws {
        let studio = try await studio()
        await studio.perform(.seek(.frame(96_000)))

        try await studio.startRecording(armed: ["t1"])

        #expect(studio.session.recording?.playheadFrame == 96_000)
        try await studio.stopRecording()
    }

    @Test func recordWhilePlayingStopsAndRecordsAtThePosition() async throws {
        let studio = try await studio()
        await studio.perform(.seek(.start))
        await studio.perform(.playStop)
        let out = await studio.renderOffline(frames: 9600)
        for (a, b) in zip(out, try package.mix(0..<9600)) { #expect(maxError(a, b) <= 1e-6, "the mix from 0") }

        try await studio.startRecording(armed: ["t1"])

        #expect(studio.session.recording?.playheadFrame == 9600)
        #expect(studio.playback == .stopped && studio.playhead == 9600)
        #expect(try await !reading(studio).running, "the Player plays into the take")
        try await studio.stopRecording()
    }

    /// A click in a play, then Record (nil), Space, or L before the Player answers. The task of the
    /// second command runs at the first await of the click. The control for a call of an agent is
    /// `aTakeInTheFeedEndOfACallSupersedesIt`.
    @Test(arguments: [nil, .playStop, .forward] as [TransportCommand?])
    func theLastClickWins(next: TransportCommand?) async throws {
        let studio = try await studio()
        await studio.perform(.seek(.start))
        await studio.perform(.playStop)
        _ = await studio.renderOffline(frames: 9600)

        let second = Task { @MainActor in
            if let next {
                await studio.perform(next)
            } else {
                _ = try await studio.startTake(armed: ["t1"], devices: [mic], hostTimeNanos: takeStart)
            }
        }
        await studio.perform(.seek(.frame(24_000)))
        try await second.value

        if next == .forward {
            #expect(studio.playback == .playing(Shuttle(direction: .forward, rate: .two)))
            let mix = try package.mix(24_000..<33_600).map { channel in
                stride(from: 0, to: channel.count, by: 2).map { channel[$0] }
            }
            expectMix(await studio.renderOffline(frames: 4800), mix, "2x from the click")
        } else {
            #expect(studio.playback == .stopped && studio.playhead == 24_000)
        }
        if next == nil {
            #expect(studio.session.recording?.playheadFrame == 24_000)
            try await studio.stopRecording()
        }
    }

    /// Shift-Space and Space in each order, the second one before the Player answers the first. The
    /// play starts at 4800. Control: one Space keeps the heard place.
    @Test(
        arguments: [
            ([.stopAndReturn, .playStop], 4800, true), ([.playStop, .stopAndReturn], 4800, false),
            ([.playStop], 28_800, false),
        ] as [([TransportCommand], Frames, Bool)])
    func aReturnBesideASpaceGoesBack(commands: [TransportCommand], place: Frames, plays: Bool) async throws {
        let studio = try await studio()
        await studio.perform(.seek(.frame(4800)))
        await studio.perform(.playStop)
        _ = await studio.renderOffline(frames: 24_000)

        let second = Task { @MainActor in
            for command in commands.dropFirst() { await studio.perform(command) }
        }
        await studio.perform(commands[0])
        await second.value

        #expect(try await reading(studio).running == plays)
        if plays {
            let out = await studio.renderOffline(frames: 4800)
            expectMix(out, try package.mix(place..<place + 4800), "the second play starts at the start point")
        } else {
            #expect(studio.playback == .stopped && studio.playhead == place)
        }
    }

    /// Record holds the Player stop in a gate. Space and L in the gap do nothing, and a settle
    /// in the gap waits for the take start (plan gate 1 item 3, gate 2 item 2). Both take paths.
    /// The test waits until the settle waits for the end of the start (`startsQueued()`). 100 main-actor
    /// yields each waited for a job of another suite, so under load the gate limit of 30 s passed
    /// (the timeline-scroll run).
    @Test(arguments: [false, true])
    func noPlayStartsInTheRecordGap(seam: Bool) async throws {
        let gate = AsyncGate()
        defer { gate.open() }
        let studio = try await studio()
        await studio.perform(.seek(.start))
        await studio.perform(.playStop)
        _ = await studio.renderOffline(frames: 4800)
        studio.environment.beforePlayerStop = { await gate.wait() }

        let take = Task { @MainActor in
            if seam {
                _ = try await studio.startTake(armed: ["t1"], devices: [mic], hostTimeNanos: takeStart)
            } else {
                try await studio.startRecording(armed: ["t1"])
            }
        }
        await gate.entered()
        var settled = false
        let settle = Task { @MainActor in
            await studio.settle()
            settled = true
        }
        await until("the settle waits for the take start") { studio.startWaiters == 1 }
        await studio.perform(.playStop)
        await studio.perform(.forward)
        #expect(!settled, "settle returned before the take start")
        gate.open()
        try await take.value
        await until("settle did not return") { settled }
        await settle.value

        // The settle started before Space and L, so it does not stop a play that they started.
        #expect(studio.playback == .stopped)
        #expect(try await !reading(studio).running, "a play started in the gap")
        #expect(studio.lastTake?.take == 1, "settle did not stop the take")
        #expect(try Session(contentsOf: package.url).track("t1")?.clips.count == 1)
        #expect(studio.session.recording == nil && studio.playhead == 4800)
    }

    /// Holds the first save of `studio` from now on until the gate opens.
    private func holdASave(_ studio: Studio) -> AsyncGate {
        let (save, gate) = (studio.environment.saveSession, AsyncGate())
        studio.environment.saveSession = { session, lock throws(SessionFileError) in
            await gate.wait()
            return try await save(session, lock)
        }
        return gate
    }

    /// The take start waits for the save of an edit, and the Player stops before that.
    @Test func recordStopsTheSoundBeforeTheWrites() async throws {
        let studio = try await studio()
        await studio.perform(.seek(.start))
        await studio.perform(.playStop)
        _ = await studio.renderOffline(frames: 9600)
        let save = holdASave(studio)
        defer { save.open() }
        try halve(studio)
        await save.entered()

        let take = Task { @MainActor in
            _ = try await studio.startTake(armed: ["t1"], devices: [mic], hostTimeNanos: takeStart)
        }
        await untilHolds("the sound goes on while the save waits") {
            await studio.play.player?.reading().running == false
        }
        #expect(studio.session.recording == nil, "the take start did not wait for the save")
        save.open()
        try await take.value

        #expect(studio.session.recording?.playheadFrame == 9600)
        try await studio.stopRecording()
    }

    /// The close waits for a held save, and Space starts nothing. Then it waits for a held export
    /// while a play sounds, and Space stops the play. Control: Space after the close plays.
    @Test func aSpaceInAClosingWindowPlaysNothing() async throws {
        let studio = try await studio()
        await studio.perform(.seek(.start))
        await studio.perform(.playStop)
        let save = holdASave(studio)
        defer { save.open() }
        try halve(studio)
        await save.entered()
        let firstClose = Task { @MainActor in await studio.settle() }
        await until("the close did not stop the play") { studio.settling && studio.playback == .stopped }

        await studio.perform(.playStop)
        #expect(studio.settling && studio.playback == .stopped, "Space started a play in the close")
        save.open()
        await firstClose.value
        #expect(studio.playback == .stopped)
        #expect(try await !reading(studio).running, "the Player plays after the close")
        await studio.perform(.playStop)
        #expect(studio.playback == .playing(Shuttle(direction: .forward, rate: .one)))

        let chunk = Gate()
        defer { chunk.open() }
        studio.environment.exportChunk = { chunk.waitOnce() }
        let source = try #require(ExportSource(range: 0..<48_000))
        let out = package.folder.url.appending(path: "mix.caf")
        let export = Task { try await studio.export(source, .render, to: out, replacing: nil) }
        await chunk.entered()
        let secondClose = Task { @MainActor in await studio.settle() }
        await until("the close did not start") { studio.settling }
        #expect(studio.playback != .stopped, "the close stopped the play before the export ended")

        await studio.perform(.playStop)
        #expect(studio.settling && studio.playback == .stopped, "Space did not stop the play in the close")
        #expect(try await !reading(studio).running, "the Player plays on in the close")
        chunk.open()
        await secondClose.value
        _ = try? await export.value
    }

    // MARK: Criterion 12

    /// Control: a finalize that fails (no `Capture/`) leaves the playhead.
    @Test(arguments: [false, true])
    func thePlayheadGoesToTheEndOfTheTake(finalizeFails: Bool) async throws {
        let hal = TestHAL([mic])
        let studio = try await studio(hal)
        let capture = package.url.appending(path: "Capture")
        studio.environment.beforeFinalize = {
            if finalizeFails { try? FileManager.default.removeItem(at: capture) }
        }
        _ = try await studio.startTake(armed: ["t1"], devices: [mic], hostTimeNanos: takeStart)
        let input = SyntheticInput(hal, "mic")
        input.play(records([sine(seconds: 1, rate: 48_000)], layout: [1], rate: 48_000, hostStart: takeStart))
        await input.wait()

        try? await studio.stopRecording()

        if finalizeFails {
            #expect(studio.takeError != nil && studio.playhead == 48_000)
        } else {
            let take = try #require(studio.session.track("t1")?.clips.last)
            #expect(take.start == 48_000 && take.length == 48_000)
            #expect(studio.playhead == 96_000)
        }
    }

    // MARK: Criterion 13

    /// Every command but Space does nothing while a take starts or records. Space stops a
    /// take.
    @Test func transportCommandsDoNothingDuringATake() async throws {
        let hal = TestHAL([mic])
        hal.holdLookUps()
        defer { hal.releaseLookUps() }
        let studio = try await studio(hal)
        await studio.perform(.seek(.frame(1000)))
        let commands: [TransportCommand] = [
            .playStop, .forward, .reverse, .slowForward, .slowReverse, .pause, .stopAndReturn, .seek(.start),
            .seek(.frame(5)), .seek(.nextClip),
        ]

        let start = Task { @MainActor in try await studio.startRecording(armed: ["t1"]) }
        await hal.lookUpHeld()
        for command in commands { await studio.perform(command) }
        #expect(studio.playback == .stopped && studio.playhead == 1000, "a command acted during the start")
        hal.releaseLookUps()
        try await start.value

        for command in commands.dropFirst() { await studio.perform(command) }
        #expect(studio.playback == .stopped && studio.playhead == 1000, "a command acted during the take")
        #expect(studio.play.player == nil)
        await studio.perform(.playStop)
        #expect(studio.transport == .idle && studio.pendingTake == nil, "Space did not stop the take")
    }
}
