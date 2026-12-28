import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The effect preview of a studio (decision 0054, C19): Play and the preview stop each other, and
/// a take start, an import, and a configuration change of the preview output stop the preview.
/// The Player and the preview render offline (`CaptureEnvironment.test`).
@MainActor
struct StudioPreviewTests {
    let package: MixPackage
    let mic = usbMic

    /// Track `t1` on `mic` channel 1, with clip `c1` of 2 s of noise at timeline 0.
    init() throws {
        package = try MixPackage()
        try package.addFile("f1", channels: [seededNoise(frames: 200_000, level: 0.05, seed: 3)])
        try package.addTrack("t1", clip: "c1", file: "f1", start: 0, offset: 0, length: 96_000)
        try package.session.setRoute(Route.device(uid: "mic", channels: .mono(1)), track: "t1")
        try package.session.write(to: package.url)
    }

    /// Code gate 2 item 3: a configuration change while a new window renders stops the preview,
    /// and that render starts no loop (fail: `.playing` after the render ends).
    @Test func outputChangeDuringARenderStops() async throws {
        let studio = try await Studio.open(package.url)
        studio.environment = .test(TestHAL([mic]))
        let (armed, gate) = (LockedBox<Bool>(), Gate())
        defer { gate.open() }
        studio.environment.clipRenderRead = ReadFault(stem: "f1", block: 0) {
            if armed.value == true { gate.waitOnce() }
        }
        await studio.perform(.seek(.start))
        try await studio.startEffectPreview(
            ClipRenderRequest(Treatment(.noise(.standard))), of: "c1", among: ["c1"], listen: .result)
        try #require(studio.effectPreviewState == .playing)
        armed.value = true
        let twenty = ClipRenderRequest(Treatment(.noise(NoiseReduction(decibels: 20)!)))
        let started = Task { try await studio.startEffectPreview(twenty, of: "c1", among: ["c1"], listen: .result) }
        await gate.entered()
        try #require(studio.effectPreviewState == .updating)

        await studio.effectPreview.engine?.postConfigurationChange()
        await until("the output change did not stop the preview") {
            studio.effectPreviewState == .stopped
        }
        gate.open()
        try await started.value

        #expect(studio.effectPreviewState == .stopped)
        let engine = try #require(studio.effectPreview.engine)
        let looped = await engine.renderOffline(frames: 48_000)
        #expect(looped.allSatisfy { $0.allSatisfy { $0 == 0 } }, "the new window loops")
        await studio.settle()
    }

    /// C3 and C4 of the sound-preview run: three changes of the sound while the first window renders
    /// give one render, and the loop starts on the last one. A change in the play keeps the place and
    /// the state. Fail: the loop starts on the sound of the call, Result.
    @Test func aSwitchDuringAnUpdatePlaysTheLastSound() async throws {
        let studio = try await Studio.open(package.url)
        studio.environment = .test(TestHAL([mic]))
        let gate = Gate()
        defer { gate.open() }
        studio.environment.clipRenderRead = ReadFault(stem: "f1", block: 0) { gate.waitOnce() }
        await studio.perform(.seek(.start))
        let request = ClipRenderRequest(Treatment(.rumble(.standard)))
        let started = Task { try await studio.startEffectPreview(request, of: "c1", among: ["c1"], listen: .result) }
        await gate.entered()
        for listen in [Listen.removedSound, .result, .removedSound] { studio.setEffectPreviewListen(listen) }
        try #require(studio.effectPreviewState == .updating)
        gate.open()
        try await started.value

        let engine = try #require(studio.effectPreview.engine)
        let window = try previewWindow(
            of: "c1", among: ["c1"], request: request, playhead: .zero, in: studio.session)
        let audio = try renderPreview(window, of: studio.session, in: package.url, readFault: nil) { false }
        #expect(studio.effectPreviewState == .playing)
        expectMix(
            await engine.renderOffline(frames: 4_800), loopFrames(audio.removed, from: 0, count: 4_800),
            "the loop is not the last sound")

        studio.setEffectPreviewListen(.result)
        #expect(studio.effectPreviewState == .playing)
        var place = 4_800
        await untilHolds("the change did not reach the loop") {
            let out = await engine.renderOffline(frames: 4_096)
            let expected = loopFrames(audio.result, from: place, count: 4_096)
            place += 4_096
            return maxError(out[0], expected[0]) <= 1e-6
        }
        #expect(studio.effectPreviewState == .playing)
        #expect(await engine.windows == 1, "a change rendered a window")
        await studio.settle()
    }

    /// C4 of the sound-preview run: the first preview of a studio and a later one start on the sound of
    /// their call. Fail: the first one starts on Result, and the later one on the sound of the first.
    @Test func eachPreviewStartsOnTheSoundOfItsCall() async throws {
        let studio = try await Studio.open(package.url)
        studio.environment = .test(TestHAL([mic]))
        await studio.perform(.seek(.start))
        let request = ClipRenderRequest(Treatment(.rumble(.standard)))
        let window = try previewWindow(
            of: "c1", among: ["c1"], request: request, playhead: .zero, in: studio.session)
        let audio = try renderPreview(window, of: studio.session, in: package.url, readFault: nil) { false }
        // The first frames of the file f1.
        let file = seededNoise(frames: 4_096, level: 0.05, seed: 3)

        let sounds = [(Listen.before, [file, file]), (Listen.removedSound, slice(audio.removed, 0..<4_096))]
        for (listen, sound) in sounds {
            try await studio.startEffectPreview(request, of: "c1", among: ["c1"], listen: listen)
            let engine = try #require(studio.effectPreview.engine)
            expectMix(
                await engine.renderOffline(frames: 4_096), sound, tolerance: DebleedLevelTests.step,
                "the preview does not start on \(listen)")
            await studio.closeEffectPreview()
        }
        await studio.settle()
    }

    /// C2 of the sound-preview run: the stop of a play moves the playhead after the first window is
    /// chosen, and a change of the request still keeps the place in the loop. Fail: the second window
    /// comes from the new playhead, at its frame 0. Near input: a preview after a close takes the new
    /// playhead, with no crossfade from the closed one.
    @Test func aChangeAfterAStartInAPlayKeepsThePlace() async throws {
        let package = try MixPackage()
        try package.addFile("f1", channels: [seededNoise(frames: 960_000, level: 0.05, seed: 3)])
        try package.addTrack("t1", clip: "c1", file: "f1", start: 0, offset: 0, length: 960_000)
        try package.session.write(to: package.url)
        let studio = try await Studio.open(package.url)
        studio.environment = .test(TestHAL([mic]))
        func result(_ request: ClipRenderRequest, from playhead: Frames) throws -> [[Float]] {
            let window = try previewWindow(
                of: "c1", among: ["c1"], request: request, playhead: playhead, in: studio.session)
            return try renderPreview(window, of: studio.session, in: package.url, readFault: nil) { false }.result
        }
        let first = ClipRenderRequest(Treatment(.rumble(.standard)))
        let second = ClipRenderRequest(Treatment(.rumble(Rumble(hertz: 200)!)))
        await studio.perform(.seek(.start))
        await studio.perform(.playStop)
        _ = await studio.renderOffline(frames: 9_600)
        // The last poll of a play is before the frame at which the Player stops.
        studio.play.playhead = 4_800

        try await studio.startEffectPreview(first, of: "c1", among: ["c1"], listen: .result)
        try #require(studio.playhead == 9_600, "the stop did not move the playhead")
        let engine = try #require(studio.effectPreview.engine)
        _ = await engine.renderOffline(frames: 1_000)
        try await studio.startEffectPreview(second, of: "c1", among: ["c1"], listen: .result)
        let changed = await engine.renderOffline(frames: 4_096)
        // A close waits for the engine. A stop can come after the start, and then the old loop goes on.
        await studio.closeEffectPreview()
        try await studio.startEffectPreview(second, of: "c1", among: ["c1"], listen: .result)
        let restarted = await engine.renderOffline(frames: 4_096)

        // A crossfade from the old loop has 240 frames.
        try #require(changed[0].count == 4_096 && restarted[0].count == 4_096)
        expectMix(
            slice(changed, 240..<4_096), loopFrames(try result(second, from: 4_800), from: 1_240, count: 3_856),
            "the change did not keep the place")
        expectMix(
            restarted, loopFrames(try result(second, from: 9_600), from: 0, count: 4_096),
            "a new preview did not start at the new playhead")
        await studio.settle()
    }
}
