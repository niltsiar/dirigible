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
}
