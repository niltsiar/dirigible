import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// File > Import Session in the window (decision 0075; C12, C14, C15, C16). The target is a
/// `timelinePackage` with tracks T1 to Tn; the source is one with 3 tracks of 2 s of audio in its
/// own folder, so its session name is "timeline".
@MainActor struct SessionImportWindowTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        folder = try TemporaryFolder()
    }

    /// A source package with `tracks` tracks, each with one clip of 2 s from frame 0.
    func source(tracks: Int = 3) async throws -> URL {
        let parent = folder.url.appending(path: "source")
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let url = try await timelinePackage(in: parent, tracks: tracks, seconds: 2, audio: true)
        FileManager.default.createFile(atPath: url.appending(path: ".lock").path, contents: nil)
        return url
    }

    func open(tracks: Int) async throws -> (SessionWindow, Studio) {
        let model = await app.open(try await timelinePackage(in: folder.url, tracks: tracks, seconds: 2, audio: true))
        let studio = try #require(await model.opened() ? model.studio : nil)
        await until("the window shows the lanes") { model.timelineView?.window != nil && model.timeline.visible != nil }
        return (model, studio)
    }

    func imported(_ model: SessionWindow, from source: URL) async {
        model.startSessionImport(source, markers: false)
        await model.importJob?.task?.value
    }

    /// C12: the panel takes session packages and says that the tracks are added; an import of the open
    /// session itself shows the plain refusal and changes nothing.
    @Test func thePanelMessageAndTheSameSessionRefusal() async throws {
        let panel = SessionImportPanel.make(defaults: nil).panel
        #expect(panel.message == L10n.importSessionPanelMessage.text)
        #expect(panel.allowedContentTypes == [AppDelegate.sessionType] && !panel.allowsMultipleSelection)

        let (model, studio) = try await open(tracks: 2)
        let before = studio.session
        await imported(model, from: studio.url)

        guard case .error(let error) = model.alert else {
            Issue.record("no alert: \(String(describing: model.alert))")
            return
        }
        #expect(error == .sessionImport(.sameSession, source: "timeline"), "\(error)")
        #expect(L10n.message(for: error) == L10n.errorImportSessionSame.text)
        #expect(studio.session == before && !studio.canUndo)
        await model.close()
    }

    /// C15: with 2 old tracks and 3 new ones, the new tracks are the last ones and the selected
    /// ones, and the selection holds the new clips, so the move and nudge keys act on them.
    @Test func theNewTracksAreLastAndSelected() async throws {
        let (model, studio) = try await open(tracks: 2)
        model.timeline.selection = .range(Marks(tracks: ["t1"]))

        await imported(model, from: try await source())

        let ids = studio.session.tracks.map(\.id)
        #expect(ids.count == 5 && studio.session.tracks.map(\.name).prefix(2) == ["T1", "T2"])
        let new = Array(ids.suffix(3))
        #expect(model.timeline.selection.headerTracks(in: studio.session) == new, "\(model.timeline.selection)")
        #expect(model.timeline.selection.marks?.trackSource == .pasted, "the import chose them, not the user")
        let clips = Set(new.flatMap { studio.session.track($0)?.clips.map(\.id) ?? [] })
        let selected = Set(model.timeline.selection.selectedClips(in: studio.session).map(\.clip.id))
        #expect(clips.count == 3 && selected == clips, "\(selected)")
        await model.close()
    }
}
