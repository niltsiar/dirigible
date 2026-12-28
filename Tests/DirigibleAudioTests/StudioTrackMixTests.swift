import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// C2, C4, C8, C10, and C13 of run record-monitor-fader: the gain, mute, and solo of a track change
/// while a take records (decisions 0039 and 0018 **Markers**). The monitor tests use the fixture
/// of `StudioListenMixTests`: 0.5 on channel 1 of `duo`, where `t1` is mono. The other tests
/// record `t1` on `mic` at frame 96 000; `t2` is on `box`, and `t3` has no route.
@MainActor
struct StudioTrackMixTests {
    let monitorFixture = StudioListenMixTests()
    static let mic = usbMic
    static let box = InputDevice(
        uid: "box", name: "Box", nominalRate: 48_000, availableRates: [48_000...48_000], channelsPerBuffer: [1],
        latency: 0)!

    func dB(_ value: Double) -> Gain { Gain(dB: value)! }

    /// A studio of the monitor fixture with a take of `t1` on `duo` that records.
    func monitorInTake() async throws -> StudioListenMixTests.Monitor {
        let monitor = try await monitorFixture.openMonitor(.stopped)
        try await monitor.studio.startRecording(armed: ["t1"], playhead: 0)
        try #require(monitor.studio.transport == .recording(take: 1), "the take records")
        return monitor
    }

    /// A package with `t1` (a clip, `mic`), `t2` (a clip, `box`), and `t3` (no route), opened
    /// with a test HAL.
    func openTakeStudio() async throws -> TakeStudio {
        let package = try MixPackage()
        try package.addFile("f1", channels: tone([(3, -24)], layout: .mono))
        try package.addFile("f2", channels: tone([(3, -30)], layout: .mono))
        try package.addTrack("t1", clip: "c1", file: "f1", start: 0, offset: 0, length: 144_000)
        try package.addTrack("t2", clip: "c2", file: "f2", start: 0, offset: 0, length: 144_000)
        try package.session.addTrack("t3", name: "Cohost", layout: .mono)
        try package.session.setRoute(Route.device(uid: "mic", channels: .mono(1)), track: "t1")
        try package.session.setRoute(Route.device(uid: "box", channels: .mono(1)), track: "t2")
        try package.session.write(to: package.url)
        let hal = TestHAL([Self.mic, Self.box])
        let studio = try await Studio.open(package.url)
        studio.environment = .test(hal)
        studio.environment.listenOutput = .offline()
        return TakeStudio(package: package, studio: studio, hal: hal)
    }

    /// The package folder goes when `package` is released, so each test reads `studio` through it.
    struct TakeStudio {
        let package: MixPackage
        let studio: Studio
        let hal: TestHAL
    }

    func startTake(_ studio: Studio) async throws {
        _ = try await studio.startTake(
            armed: ["t1"], devices: [Self.mic, Self.box], playhead: 96_000, hostTimeNanos: takeStart)
        try #require(studio.transport == .recording(take: 1), "the take records")
    }

    /// Plays 1 s at `dBFS` on `mic` from the take start, then waits until the writer drained it.
    func play(_ hal: TestHAL, dBFS: Double) async {
        let input = SyntheticInput(hal, "mic")
        input.play(records(tone([(1, dBFS)], layout: .mono), layout: [1], rate: 48_000, hostStart: takeStart))
        await input.wait()
        await drained(hal, "mic")
    }

    /// The gain, mute, solo, and pan of each track.
    func mix(_ session: Session) -> [TrackID: [Double]] {
        Dictionary(
            uniqueKeysWithValues: session.tracks.map {
                ($0.id, [$0.gain.dB, $0.isMuted ? 1 : 0, $0.isSoloed ? 1 : 0, Double($0.pan.position)])
            })
    }

    // MARK: C4

    @Test func muteDuringATakeSilencesTheMonitorAndKeepsTheTake() async throws {
        let monitor = try await monitorInTake()
        let studio = monitor.studio
        let armed = studio.armed.map(\.id)
        await monitorFixture.untilLevel(monitor, 0.5, "C4: the take start plays the session gain")
        #expect(studio.canChangeMix, "C4: the mix can change while the take records")

        let before = studio.history.entries.count
        try studio.changeMix(.muted(true, tracks: ["t1"]))
        #expect(studio.session.track("t1")?.isMuted == true, "C4: M sets the flag during the take")
        await monitorFixture.untilLevel(monitor, 0, "C4: a muted track plays zeros")
        try studio.changeMix(.muted(false, tracks: ["t1"]))
        #expect(studio.session.track("t1")?.isMuted == false, "C4: M off clears the flag")
        await monitorFixture.untilLevel(monitor, 0.5, "C4: M off plays the fader level again")

        #expect(studio.history.entries.count == before + 2, "C4: each click is one undo entry")
        #expect(studio.transport == .recording(take: 1), "C4: the take goes on: \(studio.transport)")
        #expect(studio.armed.map(\.id) == armed, "C4: the arm set stays")
        await monitor.studio.settle()
    }

    // MARK: C8

    /// The take clip samples of a take of 1 s of a -20 dBFS tone on `t1`. With `changes`, the
    /// gain goes to -12 dB, M goes on, and `t3` is soloed during the take.
    func takeSamples(changes: Bool) async throws -> [Float] {
        let take = try await openTakeStudio()
        let (package, studio, hal) = (take.package, take.studio, take.hal)
        try await studio.listen(to: ["t1"])
        try await startTake(studio)
        if changes {
            try studio.changeMix(.gains(["t1": dB(-12)]))
            try studio.changeMix(.muted(true, tracks: ["t1"]))
            try studio.changeMix(.soloed(true, tracks: ["t3"]))
            let track = try #require(studio.session.track("t1"))
            #expect(track.gain == dB(-12) && track.isMuted, "C8 control: the changes reached the session")
        }
        await play(hal, dBFS: -20)
        try await studio.stopRecording()
        await studio.settle()
        return try readAudio(package.url.appending(path: "Clips/take1-1-1.wav")).samples
    }

    @Test func theMixNeverChangesTheTakeFile() async throws {
        let plain = try await takeSamples(changes: false)
        let changed = try await takeSamples(changes: true)

        #expect(plain.count >= 48_000, "C8 control: the plain take has 1 s: \(plain.count)")
        #expect(plain.contains { abs($0) > 0.05 }, "C8 control: the plain take has the tone")
        let same = plain == changed
        #expect(same, "C8: the mix changed the take file")
    }

    // MARK: C10

    @Test func aMixChangeDuringATakeIsAnUndoEntryBeforeTheTake() async throws {
        let take = try await openTakeStudio()
        let (studio, hal) = (take.studio, take.hal)
        try await startTake(studio)
        try studio.changeMix(.muted(true, tracks: ["t2"]))
        await play(hal, dBFS: -.infinity)
        try await studio.stopRecording()
        try #require(!studio.clipIDs(ofTake: 1).isEmpty, "the take placed its clip")

        try studio.undo()
        #expect(studio.clipIDs(ofTake: 1).isEmpty, "C10: the first undo removes the take")
        #expect(studio.session.track("t2")?.isMuted == true, "C10: the first undo keeps the mute")
        try studio.undo()
        #expect(studio.session.track("t2")?.isMuted == false, "C10: the second undo removes the mute")
        #expect(!studio.canUndo, "C10: more entries than the take and the mute")
        await take.studio.settle()
    }

    // MARK: C13

    @Test func anAgentMuteDuringATakeStaysRefused() async throws {
        let take = try await openTakeStudio()
        let (studio, hal) = (take.studio, take.hal)
        try await startTake(studio)
        let agent = AgentName(title: "Agent", clientName: nil)
        let (session, entries) = (studio.session, studio.history.entries.count)

        #expect(throws: StudioError.busy, "C13: an agent mute during a take") {
            try studio.edit(ripple: false, agent: agent) { session throws(SessionError) in
                try session.setMuted(true, tracks: ["t1"])
            }
        }
        let same = studio.session == session
        #expect(same, "C13: the refused agent call changed the session")
        #expect(studio.history.entries.count == entries, "C13: the refused agent call made an undo entry")
        try studio.changeMix(.muted(true, tracks: ["t2"]))
        #expect(studio.session.track("t2")?.isMuted == true, "control: the app mute acts in the same take")

        await play(hal, dBFS: -.infinity)
        try await studio.stopRecording()
        try studio.edit(ripple: false, agent: agent) { session throws(SessionError) in
            try session.setMuted(true, tracks: ["t1"])
        }
        #expect(studio.session.track("t1")?.isMuted == true, "control: the agent mute acts after the take")
        await take.studio.settle()
    }

    // MARK: Refusals

    /// One refused change in state `label`: `.busy`, and no change of the session or the undo stack.
    func expectBusy(_ studio: Studio, _ label: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let (session, entries) = (studio.session, studio.history.entries.count)
        #expect(!studio.canChangeMix, "\(label): canChangeMix is true", sourceLocation: sourceLocation)
        #expect(throws: StudioError.busy, "\(label)", sourceLocation: sourceLocation) {
            try studio.changeMix(.muted(true, tracks: ["t2"]))
        }
        #expect(throws: StudioError.busy, "\(label): drag step", sourceLocation: sourceLocation) {
            try studio.preview(.gain(Gain(dB: -6)!), track: "t2")
        }
        let same = studio.session == session && studio.history.entries.count == entries
        #expect(same, "\(label): the refused change changed the session", sourceLocation: sourceLocation)
    }

    @Test func aMixChangeDuringATakeStartOrAFinalizeIsBusy() async throws {
        let take = try await openTakeStudio()
        let (studio, hal) = (take.studio, take.hal)
        let startHold = AsyncGate()
        let hold = Task { await studio.serialized { await startHold.wait() } }
        await startHold.entered()
        let starting = Task { try await startTake(studio) }
        await until("the take start did not begin") { studio.isStarting }
        expectBusy(studio, "take start")
        startHold.open()
        await hold.value
        try await starting.value

        #expect(studio.canChangeMix, "recording: canChangeMix is false")
        await play(hal, dBFS: -.infinity)
        let finalizeHold = AsyncGate()
        studio.environment.beforeFinalize = { await finalizeHold.wait() }
        let stopping = Task { try await studio.stopRecording() }
        await finalizeHold.entered()
        #expect(studio.transport == .finalizing(take: 1), "finalize hold: \(studio.transport)")
        expectBusy(studio, "finalize")
        finalizeHold.open()
        try await stopping.value
        #expect(studio.canChangeMix, "idle: canChangeMix is false")
        await take.studio.settle()
    }
}
