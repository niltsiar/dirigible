import AppKit
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

extension SessionWindow {
    /// Tools > Reduce Noise..., the edit of the sheet, and its Reduce Noise button. It returns
    /// when the render starts.
    func reduceNoiseFromSheet(edit: (inout DenoiseDraft) -> Void = { _ in }) throws {
        run(.reduceNoise)
        var draft = try #require(denoiseDraft, "the item opened no sheet")
        edit(&draft)
        applyDenoise(draft)
    }
}

extension DenoiseDraft {
    static func edited(_ draft: DenoiseDraft, noise: Bool, decibels: Int, hum: Bool, _ frequency: Hum) -> DenoiseDraft {
        var draft = draft
        (draft.noise, draft.decibels, draft.hum, draft.frequency) = (noise, decibels, hum, frequency)
        return draft
    }
}

/// The Reduce Noise sheet (decision 0054, criteria C13, C18, C19, and C21). The tracks t1 (no
/// role), t2 (dialogue), t3 (music), and t4 (effects) each hold the clip c<n> of the noise file
/// `f1` (`ReduceNoiseWindowTests.rolesPackage`).
@Suite(.serialized) @MainActor struct ReduceNoiseSheetTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    func open(_ app: AppDelegate? = nil) async throws -> (SessionWindow, Studio) {
        let package = try await ReduceNoiseWindowTests.rolesPackage(in: folder.url)
        let (model, studio, _, _) = try await openLanes(app ?? self.app, package)
        return (model, studio)
    }

    func draft(
        _ ids: Set<ClipID>, in studio: Studio, defaults: UserDefaults? = nil, region: String = "DE"
    ) -> DenoiseDraft {
        DenoiseDraft(clips: ids, in: studio.session, defaults: defaults, region: Locale.Region(region))
    }

    func path(of clip: ClipID, _ studio: Studio) -> String {
        studio.session.clip(clip).flatMap { studio.session.files[$0.clip.file]?.path } ?? "-"
    }

    /// C18: a cleared Remove hum on a clip stored at hum 50 and 12 dB renders the clip with the
    /// noise reduction alone (fail: "Nothing to change.").
    @Test func clearedBoxRemovesTheStoredEffect() async throws {
        let (model, studio) = try await open()
        model.timeline.selection = set("c1")
        try model.reduceNoiseFromSheet { $0 = DenoiseDraft.edited($0, noise: true, decibels: 12, hum: true, .hz50) }
        await until("the first render ends") { model.importJob == nil }

        try model.reduceNoiseFromSheet { $0.hum = false }
        await until("the second render ends") { model.importJob == nil }

        let effects = studio.session.origins(of: "c1").flatMap(\.treatment.effects)
        #expect(effects == [.noise(.standard)], "\(effects)")
        #expect(model.alert == nil && path(of: "c1", studio) == "f1 NR 2.wav", "\(path(of: "c1", studio))")
        await model.close()
    }

    /// C18: Reduce Noise is off with both check boxes off, and with noise on and music clips
    /// only.
    @Test func applyIsOffWithNothingChecked() async throws {
        let (model, studio) = try await open()
        var voice = draft(["c1"], in: studio)
        #expect(voice.canApply(in: studio.session) && voice.treatment == Treatment(.noise(.standard)))
        voice.noise = false
        #expect(!voice.canApply(in: studio.session) && voice.treatment == nil, "both check boxes off")
        #expect(draft(["c3"], in: studio).canApply(in: studio.session) == false, "noise on, a music clip")
        var music = draft(["c3"], in: studio)
        music.noise = false
        music.hum = true
        #expect(music.canApply(in: studio.session), "hum alone takes a music clip")
        var both = draft(["c4", "c3"], in: studio)
        (both.noise, both.hum) = (false, true)
        #expect(both.previewClip(in: studio.session) == "c3", "hum alone previews in track order")
        model.timeline.selection = set("c1")
        model.run(.reduceNoise)
        var open = try #require(model.denoiseDraft)
        open.noise = false
        model.applyDenoise(open)
        #expect(
            model.importJob == nil && studio.session.clip("c1")?.clip.file == "f1", "Apply ran with nothing checked")
        await model.close()
    }

    /// U46: with noise on, a music clip of the selection is skipped and counted; the dialogue clip
    /// moves, and the music clip keeps its file. With hum on, the same request skips it too.
    @Test func musicIsSkippedWithNoise() async throws {
        let (model, studio) = try await open()
        model.timeline.selection = set("c2", "c3")
        model.run(.reduceNoise)
        let shown = try #require(model.denoiseDraft)
        #expect(shown.skippedCount(in: studio.session) == 1 && shown.accepted(in: studio.session) == ["c2"])

        model.applyDenoise(shown)
        await until("the render ends") { model.importJob == nil }

        #expect(path(of: "c2", studio).hasSuffix(" NR.wav") && path(of: "c3", studio) == "f1.wav")
        #expect(model.denoiseDraft == nil, "Reduce Noise closes the sheet")
        await model.close()
    }

    /// C19: Preview is off when the treatment accepts no clip. It loops the first accepted clip,
    /// and Cancel and Reduce Noise stop it and close the sheet.
    @Test func previewStops() async throws {
        let (model, studio) = try await open()
        model.timeline.selection = set("c3")
        model.run(.reduceNoise)
        let musicOnly = try #require(model.denoiseDraft)
        #expect(musicOnly.previewClip(in: studio.session) == nil, "noise on, a music clip")
        await model.previewDenoise(musicOnly, listen: .result)
        #expect(studio.effectPreviewState == .stopped, "a preview of no clip")
        model.cancelDenoise()

        model.timeline.selection = set("c3", "c2")
        model.run(.reduceNoise)
        let draft = try #require(model.denoiseDraft)
        #expect(draft.previewClip(in: studio.session) == "c2")
        await model.previewDenoise(draft, listen: .removedSound)
        #expect(studio.effectPreviewState == .playing, "\(studio.effectPreviewState)")
        model.cancelDenoise()
        #expect(studio.effectPreviewState == .stopped && model.denoiseDraft == nil, "Cancel")

        model.run(.reduceNoise)
        await model.previewDenoise(try #require(model.denoiseDraft), listen: .result)
        #expect(studio.effectPreviewState == .playing)
        model.applyDenoise(try #require(model.denoiseDraft))
        #expect(studio.effectPreviewState == .stopped && model.denoiseDraft == nil, "Reduce Noise")
        await until("the render ends") { model.importJob == nil }
        await model.close()
    }

    /// Space in the open sheet starts Preview, and the next Space stops it, with no click in the sheet first.
    @Test func spaceStartsAndStopsPreview() async throws {
        let (model, studio) = try await open()
        let window = try #require(model.window)
        model.timeline.selection = set("c2")
        model.run(.reduceNoise)
        await until("the sheet shows") { window.attachedSheet != nil }
        let sheet = try #require(window.attachedSheet)
        await runLoopPass()

        sheet.sendEvent(key(.keyDown, " ", code: 49, in: sheet))
        await until("Space starts Preview") { studio.effectPreviewState == .playing }

        sheet.sendEvent(key(.keyDown, " ", code: 49, in: sheet))
        await until("Space stops Preview") { studio.effectPreviewState == .stopped }
        await model.close()
    }
}
