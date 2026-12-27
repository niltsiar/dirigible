import AppKit
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

/// Tools > Reduce Noise in the session window (decision 0054, criteria C13 and C14). The tracks
/// t1 (no role), t2 (dialogue), t3 (music), and t4 (effects) each hold the clip c<n> of 3 s of the
/// noise file `f1`.
@Suite(.serialized) @MainActor struct ReduceNoiseWindowTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    /// The writes run off the main actor.
    @concurrent nonisolated static func rolesPackage(in folder: URL) async throws -> URL {
        let url = try await timelinePackage(in: folder, tracks: 4, seconds: 3, noise: true)
        var session = try Session(contentsOf: url)
        try session.setRole(.dialogue, tracks: ["t2"])
        try session.setRole(.music, tracks: ["t3"])
        try session.setRole(.effects, tracks: ["t4"])
        try session.write(to: url)
        return url
    }

    func open() async throws -> (SessionWindow, Studio, NSWindow) {
        let (model, studio, window, _) = try await openLanes(app, try await Self.rolesPackage(in: folder.url))
        return (model, studio, window)
    }

    func fileOf(_ clip: ClipID, _ studio: Studio) -> FileID? { studio.session.clip(clip)?.clip.file }

    /// C13 and C14: a dialogue clip and a music clip. Only the dialogue clip moves to a new file, and
    /// one undo and one redo swap the clip back and forth.
    @Test func mixedSelectionKeepsMusic() async throws {
        let (model, studio, _) = try await open()
        let before = studio.session
        model.timeline.selection = set("c2", "c3")

        try model.reduceNoiseFromSheet()
        await until("the render ends") { model.importJob == nil }

        let (file, music) = (fileOf("c2", studio), fileOf("c3", studio))
        #expect(
            file != "f1" && music == "f1", "dialogue \(String(describing: file)), music \(String(describing: music))")
        #expect(model.alert == nil)
        let after = studio.session
        try studio.undo()
        #expect(studio.session == before, "one undo step")
        try studio.redo()
        #expect(studio.session == after, "redo")
        await model.close()
    }

    /// C14: the banner Cancel changes no clip, adds no file and no undo step, shows no alert, and
    /// VoiceOver reads the cancel text once.
    @Test func cancelChangesNoClip() async throws {
        let (model, studio, _) = try await open()
        var heard: [String] = []
        model.chrome?.announce = { text, _ in heard.append(text) }
        let hold = Gate.afterFirstBlock()
        defer { hold.open() }
        studio.environment.importStep = { hold.waitOnce() }
        let before = studio.session
        model.timeline.selection = set("c1")

        try model.reduceNoiseFromSheet()
        await until("the render holds") { hold.isHeld }
        model.cancelImport()
        hold.open()
        await until("the render ends") { model.importJob == nil }

        let clips = studio.url.appending(path: clipsFolderName)
        #expect(studio.session == before && !studio.canUndo && model.alert == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: clips.path) == ["f1.wav"], "a new file stays")
        #expect(heard == [L10n.denoiseCanceled.text], "\(heard)")
        #expect(model.denoiseReport == nil)
        await model.close()
    }

    /// C10 and C14: each render error shows its key, a full disk the space text, a transcript that
    /// did not load the text that names it, and another session refusal the session text.
    @Test func eachRenderErrorShowsItsKey() {
        let cases: [(ClipRenderError, String)] = [
            (.space(needed: 2, free: 1), L10n.errorDenoiseSpace.text),
            (.write(file: "Clips/f1 NR.wav", errno: ENOSPC), L10n.errorDenoiseSpace.text),
            (.write(file: "Clips/f1 NR.wav", errno: EIO), L10n.errorDenoiseWrite.format(Int(EIO))),
            (.sourceUnreadable(file: "f1.wav", errno: EIO), L10n.errorDenoiseUnreadable.format("f1.wav", Int(EIO))),
            (.sourceMissing(file: "f1.wav"), L10n.errorDenoiseMissing.format("f1.wav")),
            (.notDownloaded(file: "f1.wav"), L10n.errorDenoiseNotDownloaded.format("f1.wav")),
            (.trackRole(clip: "c1", role: .music), L10n.errorDenoiseTrackRole.text),
            (.mixedTreatments(clips: ["a", "b"]), L10n.errorDenoiseMixed.text),
            (.effectUnavailable(status: -3000), L10n.errorDenoiseUnavailable.format(-3000)),
            (.engine(status: -10868), L10n.errorDenoiseEngine.format(-10868)),
            (.stillOverFullScale(file: "Clips/f1 NR.wav"), L10n.errorDenoiseOverFullScale.format("Clips/f1 NR.wav")),
            (.session(.transcriptNotLoaded([TranscriptID(1)])), L10n.errorTranscriptUnloaded.text),
            (.session(.unknownClip("c1")), L10n.errorSessionOther.text),
        ]
        for (error, text) in cases {
            #expect(L10n.message(for: .clipRender(error)) == text, "\(error)")
        }
        #expect(L10n.message(for: .clipRenderYielded) == L10n.errorDenoiseYielded.text)
    }
}
