import Foundation
import Testing
import os

@testable import DirigibleAudio
@testable import DirigibleCore

/// A stop, a close, and a second call while a debleed Preview call resolves its request (criterion C8 c
/// and e of the release-9-hardening run). The first call of a studio has no engine yet in its resolve.
extension EffectPreviewTests {
    /// C8 e: a call that resolves is a Preview that updates, so a change of the sheet starts its new
    /// request, and a second Preview press stops it. Fail: `.stopped` in the resolve.
    @MainActor @Test func aCallThatResolvesIsUpdating() async throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let studio = try await Self.studio(fixture.session, package)
        let states = OSAllocatedUnfairLock<[EffectPreviewState]>(initialState: [])
        studio.environment.effectPreviewResolved = { [weak studio] in
            guard let studio else { return }
            let resolving = studio.effectPreviewState
            studio.stopEffectPreview()
            let stopped = studio.effectPreviewState
            states.withLock { $0 += [resolving, stopped] }
        }

        try await studio.startEffectPreview(Level.request(), of: "take1-1-1", among: ["take1-1-1"], listen: .result)

        let seen = states.withLock { $0 }
        #expect(seen == [.updating, .stopped], "\(seen)")
        await studio.settle()
    }

    /// C4 of the sound-preview run: a change of the sound while the first call of a studio resolves reaches
    /// the loop. Fail: the loop plays Removed Sound, the sound of the call.
    @MainActor @Test func aChangeOfTheSoundInAResolveReachesTheLoop() async throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let studio = try await Self.studio(fixture.session, package)
        studio.environment.effectPreviewResolved = { [weak studio] in studio?.setEffectPreviewListen(.before) }

        try await studio.startEffectPreview(
            Level.request(), of: "take1-1-1", among: ["take1-1-1"], listen: .removedSound)
        let engine = try #require(studio.effectPreview.engine)
        let out = await engine.renderOffline(frames: 10 * Level.rate)

        let mic = Array(Level.bleed.mic.prefix(10 * Level.rate))
        #expect(mic.contains { abs($0) > 0.01 }, "the window has no sound")
        expectMix(out, [mic, mic], tolerance: Level.step, "the loop does not play the sound of the change")
        await studio.settle()
    }

    /// C8 e: a debleed call whose window throws after the resolve ends the Preview. Fail: `.updating` with no
    /// call that runs.
    @MainActor @Test func aWindowThatThrowsAfterTheResolveStopsThePreview() async throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let studio = try await Self.studio(fixture.session, package)

        await #expect(throws: StudioError.clipRender(.session(.unknownClip("gone")))) {
            try await studio.startEffectPreview(Level.request(), of: "gone", among: ["take1-1-1"], listen: .result)
        }

        #expect(studio.effectPreviewState == .stopped)
        await studio.settle()
    }

    /// C8 e: the window of an older call that ends while a newer call resolves starts no loop, and the
    /// newer call plays. The gate holds the render of the older window until the newer call has its
    /// number, and the resolve of the newer call waits for the end of the older call. Fail: the older
    /// window loops.
    @MainActor @Test func anOlderWindowStartsNoLoopInALaterResolve() async throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let studio = try await Self.studio(fixture.session, package)
        let gate = Gate()
        defer { gate.open() }
        let looped = LockedBox<Bool>()
        studio.environment.clipRenderRead = ReadFault(stem: "take1-1-1", block: 0) { gate.waitOnce() }

        let older = Self.startPreview(studio)
        await gate.entered()
        studio.environment.effectPreviewResolved = { [weak studio] in
            gate.open()
            _ = await older.result
            looped.value = await studio?.effectPreview.engine?.rendersManually
        }
        try await Self.startPreview(studio).value
        try await older.value

        #expect(looped.value == false, "the older window loops in the resolve of the newer call")
        #expect(studio.effectPreviewState == .playing)
        await studio.settle()
    }

    /// C8 e, near input: a call that starts right after a close, and that stops in its resolve, leaves the
    /// number of the close the newest of the engine, so the close still removes the folder.
    @MainActor @Test func aCallThatStopsAfterACloseKeepsNoFolder() async throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let studio = try await Self.studio(fixture.session, package)
        try await studio.startEffectPreview(Level.request(), of: "take1-1-1", among: ["take1-1-1"], listen: .result)
        #expect(try Level.scratchFolders(package).count == 1, "the Preview keeps its analysis")
        studio.environment.effectPreviewResolved = { [weak studio] in studio?.stopEffectPreview() }

        let close = Task { await studio.closeEffectPreview() }
        _ = await Self.untilOnMain("the close did not stop the Preview") { studio.effectPreviewState == .stopped }
        try await studio.startEffectPreview(Level.request(), of: "take1-1-1", among: ["take1-1-1"], listen: .result)
        await close.value

        #expect(try Level.scratchFolders(package).isEmpty, "the later call kept the folder of the closed Preview")
        await studio.settle()
    }

    /// C8 c: a stop during the resolve of the first Preview of a studio ends the call with no throw and
    /// no analysis. Fail: the Preview plays with no sheet.
    @MainActor @Test func aStopDuringTheFirstResolveStartsNoAnalysis() async throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let studio = try await Self.studio(fixture.session, package)
        studio.environment.effectPreviewResolved = { [weak studio] in studio?.stopEffectPreview() }

        try await studio.startEffectPreview(Level.request(), of: "take1-1-1", among: ["take1-1-1"], listen: .result)
        let analyses = await studio.effectPreview.engine?.analyses ?? 0

        #expect(
            studio.effectPreviewState == .stopped && analyses == 0, "the Preview went on after a stop in its resolve")
        #expect(try Level.scratchFolders(package).isEmpty)
        await studio.settle()
    }

    /// C8 c: the same with an engine, after a Preview that played and stopped: no second window.
    @MainActor @Test func aStopDuringALaterResolveStartsNoWindow() async throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let studio = try await Self.studio(fixture.session, package)
        try await studio.startEffectPreview(Level.request(), of: "take1-1-1", among: ["take1-1-1"], listen: .result)
        try #require(studio.effectPreviewState == .playing)
        studio.stopEffectPreview()
        studio.environment.effectPreviewResolved = { [weak studio] in studio?.stopEffectPreview() }

        try await studio.startEffectPreview(Level.request(), of: "take1-1-1", among: ["take1-1-1"], listen: .result)
        let windows = await studio.effectPreview.engine?.windows

        #expect(studio.effectPreviewState == .stopped && windows == 1, "the later Preview went on after a stop")
        await studio.settle()
    }

    /// C8 c, near input: a stop right after a close starts leaves the number of the close the newest of
    /// the engine, so the close still removes the folder of the analysis.
    @MainActor @Test func aStopRightAfterACloseKeepsNoFolder() async throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let studio = try await Self.studio(fixture.session, package)
        try await studio.startEffectPreview(Level.request(), of: "take1-1-1", among: ["take1-1-1"], listen: .result)
        #expect(try Level.scratchFolders(package).count == 1, "the Preview keeps its analysis")

        let close = Task { await studio.closeEffectPreview() }
        _ = await Self.untilOnMain("the close did not stop the Preview") { studio.effectPreviewState == .stopped }
        studio.stopEffectPreview()
        await close.value

        #expect(try Level.scratchFolders(package).isEmpty, "the stop kept the folder of the closed Preview")
        await studio.settle()
    }
}
