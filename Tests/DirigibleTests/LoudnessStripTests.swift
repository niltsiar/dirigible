import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The loudness strip and its menu item (run 9b criteria 14, 15, and 18). The strip only formats:
/// `Studio.loudness` gives nil M and S when no 1x forward play runs.
@Suite(.serialized) @MainActor struct LoudnessStripTests {
    let folder: TemporaryFolder
    let preferences = TemporaryDefaults()
    var defaults: UserDefaults { preferences.defaults }

    init() throws {
        folder = try TemporaryFolder()
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    static let playing = LoudnessValues(
        momentary: LUFS(value: -14.2), shortTerm: LUFS(value: -17.44), integrated: LUFS(value: -16.8), truePeak: -0.6,
        seconds: 192)

    func strip() -> LoudnessStrip { LoudnessStrip(frame: NSRect(x: 0, y: 0, width: 1180, height: 28)) }

    /// C6 of run ui-polish-release-10.
    @Test func theValuesUseTheNumberFormat() {
        #expect(LoudnessText.value(-16.8, locale: Locale(identifier: "de_DE")) == "-16,8")
    }

    // MARK: Criterion 14

    /// A window of one track with a clip of silence, and its strip in the window.
    func open(_ app: AppDelegate, name: String = "a") async throws -> (SessionWindow, Studio) {
        let package = folder.url.appending(path: name)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let model = await app.open(try await timelinePackage(in: package, tracks: 1, seconds: 3, audio: true))
        let studio = try #require(await model.opened() ? model.studio : nil)
        await until("the window shows the lanes") { (model.timelineView?.updates ?? 0) > 0 }
        return (model, studio)
    }

    func shown(_ model: SessionWindow) -> Bool { model.loudnessStrip?.window != nil }

    /// The display tick draws the values of `Studio.loudness`; no SwiftUI body runs. Hide
    /// during a play keeps the play; a hidden strip sets no layer and no text.
    @Test func playDrawsTheValuesAndHideKeepsThePlay() async throws {
        let app = AppDelegate(recordings: nil, defaults: defaults)
        let (model, studio) = try await open(app)
        await until("the strip shows") { shown(model) }
        let strip = try #require(model.loudnessStrip)
        let view = try #require(model.timelineView)
        view.linkProxy?.view = nil
        await studio.perform(.seek(.start))
        await studio.perform(.playStop)
        try await Task.sleep(for: .milliseconds(200))
        let bodies = model.bodyRuns
        for tick in 0..<60 {
            var values = Self.playing
            values.momentary = LUFS(value: -30 + Double(tick) / 4)
            studio.loudness = values
            view.displayTick()
        }
        let shortTerm = "-17\(Locale.current.decimalSeparator ?? ".")4"
        #expect(strip.texts.shortTerm == shortTerm, "the tick drew the values: \(strip.texts)")
        #expect(strip.layerChanges > 0, "the bar moved")
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.bodyRuns == bodies, "the ticks ran SwiftUI bodies: \(bodies) to \(model.bodyRuns)")
        // `loudnessTick` on the real clock (`PlayTickBenchmark`): a new short-term text at each
        // tick changes the texts at least once and at most 4 times a second. The two waits put the
        // last text change more than 0.25 s back.
        try await Task.sleep(for: .milliseconds(200))
        let (changes, start) = (strip.textChanges, CACurrentMediaTime())
        for tick in 0..<60 {
            var values = Self.playing
            values.shortTerm = LUFS(value: -20 + Double(tick) / 10)
            studio.loudness = values
            view.displayTick()
        }
        let (changed, elapsed) = (strip.textChanges - changes, CACurrentMediaTime() - start)
        #expect(
            changed >= 1 && changed <= Int(elapsed * 4) + 2, "the strip texts changed \(changed) times in \(elapsed) s")

        model.toggleLoudness()
        await until("the strip goes") { strip.window == nil }
        #expect(studio.playback != .stopped, "Hide keeps the play")
        let (texts, layers) = (strip.textChanges, strip.layerChanges)
        for tick in 0..<60 {
            var values = Self.playing
            values.shortTerm = LUFS(value: -20 - Double(tick))
            values.momentary = LUFS(value: -20 - Double(tick))
            studio.loudness = values
            view.displayTick()
        }
        #expect(
            strip.textChanges == texts && strip.layerChanges == layers,
            "a hidden strip: \(strip.textChanges - texts) texts, \(strip.layerChanges - layers) layers")
        await studio.perform(.playStop)
        await model.close()
    }
}
