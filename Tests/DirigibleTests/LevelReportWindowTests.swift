import AppKit
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

/// Run 2026-10-12-autolevel-fader C2, C5, C11, C12: the result banner of Auto Level on a real
/// session window. The tests are in the serialized suite `AutoLevelWindowTests` and use its
/// fixture.
extension AutoLevelWindowTests {
    static let oneSecondOnT1 = Marks(inPoint: 48_000, outPoint: 96_000, tracks: ["t1"])

    /// The level banner that the window shows now, or nil.
    func levelBanner(_ model: SessionWindow) -> WindowBanner? {
        model.shown.banners.first { $0.key.hasPrefix("levelReport") }
    }

    /// C9 (d): an Auto Level that changes 3 clips, none at the limit, shows no banner, because the
    /// lanes show the new gains. VoiceOver hears the count once.
    @Test func autoLevelWithNoWarningShowsNoBannerAndIsAnnounced() async throws {
        let (model, studio, _, _) = try await open()
        var heard: [String] = []
        model.chrome?.announce = { text, _ in heard.append(text) }
        model.timeline.marks = Marks(inPoint: 48_000, outPoint: 96_000)

        await model.level(.eachClip)

        let clips: [ClipID] = ["c1", "c2", "c3"]
        let leveled = clips.filter { studio.session.clip($0)?.clip.gain != .zero }
        #expect(leveled == clips, "the level changed \(leveled)")
        let text = L10n.announceLevelChanged.format(3)
        #expect(heard.count(where: { $0 == text }) == 1, "VoiceOver hears the count once: \(heard)")
        let banners = ChromeState.reportBanners(model, studio)
        #expect(!banners.contains { $0.key.hasPrefix("levelReport") }, "a plain change has no banner: \(banners)")
        await model.close()
    }

    /// C9 (d), near input: a clip that needs more than the 20 dB limit gets the limit, so the banner
    /// asks for a check, as a warning. VoiceOver hears the count and then the banner.
    @Test func autoLevelWithAClipAtTheLimitShowsTheWarning() async throws {
        let (model, studio, _, _) = try await openLanes(app, try await Self.quietPackage(in: folder.url))
        var heard: [String] = []
        model.chrome?.announce = { text, _ in heard.append(text) }
        model.timeline.selection = ClipSet(["q"]).map { Selection.clips($0) } ?? .none

        await model.level(.eachClip)

        await until("the banner shows") { levelBanner(model) != nil }
        let banner = try #require(levelBanner(model))
        #expect(banner.kind == .warning && banner.text == L10n.bannerLevelLimitOne.text, "\(banner)")
        #expect((studio.session.clip("q")?.clip.gain.dB ?? 0) > 19, "the gain goes up to the limit")
        #expect(heard.contains(L10n.announceLevelChangedOne.text), "VoiceOver hears the count: \(heard)")
        await model.close()
    }

    /// `tracks` tracks of 3 s noise clips, and a 3 s clip `clip` on one more track whose file holds
    /// a sine of `peak`. Auto Level needs more than 20 dB for the default peak (about -57 dBFS).
    @concurrent nonisolated static func quietPackage(
        in folder: URL, tracks: Int = 1, clip: ClipID = "q", peak: Float = 0.002
    ) async throws -> URL {
        let url = try await timelinePackage(in: folder, tracks: tracks, seconds: 3, noise: true)
        var session = try Session(contentsOf: url)
        let frames = 48_000 * 3
        try writeClip("f2.wav", (0..<frames).map { peak * Float(sin(Double($0) * 0.1)) }, in: url)
        try session.addFile(AudioFile(id: "f2", path: "f2.wav", layout: .mono, length: Frames(frames)))
        let track = TrackID("t\(tracks + 1)")
        try session.addTrack(track, name: "T\(tracks + 1)", layout: .mono)
        try session.place(Clip(id: clip, file: "f2", start: 0, offset: 0, length: Frames(frames)), on: track)
        try session.write(to: url)
        return url
    }
}
