import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// A stop while a debleed Preview call resolves its request (criterion C8 c of the release-9-hardening
/// run). The state is `.stopped` during that resolve, and the first call of a studio has no engine yet.
extension EffectPreviewTests {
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
