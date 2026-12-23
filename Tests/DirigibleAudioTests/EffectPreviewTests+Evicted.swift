import Foundation
import Testing
import os

@testable import DirigibleAudio
@testable import DirigibleCore

/// Each effect Preview refuses a file that iCloud removed from this Mac before it reads one (decision
/// 0054), criterion C5 d and e of run 2026-12-23-release-9-hardening.
extension EffectPreviewTests {
    /// C5 d: the bleed Preview refuses an evicted reference with no scratch folder, and the next call,
    /// with the file back on this Mac, plays.
    @Test func aBleedPreviewRefusesAnEvictedReference() async throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let session = fixture.session
        let window = try Self.window(session, in: package)
        let evicted = OSAllocatedUnfairLock<Set<String>>(initialState: ["take1-2-1.wav"])
        let preview = EffectPreview(
            package: { package }, output: .offline, rate: Level.rate,
            isDownloaded: { url in evicted.withLock { !$0.contains(url.lastPathComponent) } }, ended: { _ in })

        preview.supersede(1)
        await #expect(throws: StudioError.clipRender(.notDownloaded(file: "take1-2-1.wav"))) {
            try await preview.play(window, of: session, listen: .result, number: 1)
        }
        let folders = try Level.scratchFolders(package)
        evicted.withLock { $0 = [] }
        preview.supersede(2)
        let played = try await preview.play(window, of: session, listen: .result, number: 2)

        #expect(folders.isEmpty && played, "\(folders)")
        await preview.removeAnalysis(2)
    }

    /// C5 e: the window render of Reduce Noise and Repair Sound refuses, and so does the Preview.
    @Test func aNoisePreviewRefusesAnEvictedFile() async throws {
        let fixture = try fixture()
        let (session, url) = (fixture.package.session, fixture.package.url)
        let window = try previewWindow(of: "c1", among: ["c1"], request: twelve, playhead: .zero, in: session)
        let preview = EffectPreview(
            package: { url }, output: .offline, rate: 48_000, isDownloaded: { _ in false }, ended: { _ in })

        #expect(throws: ClipRenderError.notDownloaded(file: "f1.wav")) {
            _ = try renderPreview(
                window, of: session, in: url, readFault: nil, isDownloaded: { _ in false }, isCancelled: { false })
        }
        preview.supersede(1)
        await #expect(throws: StudioError.clipRender(.notDownloaded(file: "f1.wav"))) {
            try await preview.play(window, of: session, listen: .result, number: 1)
        }
    }
}
