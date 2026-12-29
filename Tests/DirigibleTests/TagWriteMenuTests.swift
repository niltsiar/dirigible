import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The export items of a session window while an agent writes tags to a finished MP3 (run complete-tags,
/// C16).
@Suite(.serialized) @MainActor struct TagWriteMenuTests {
    @Test func exportIsOffDuringATagWrite() async throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        let folder = try TemporaryFolder()
        let app = AppDelegate(recordings: nil)
        let model = await app.open(try await timelinePackage(in: folder.url, tracks: 1, seconds: 10, audio: true))
        let studio = try #require(await model.opened() ? model.studio : nil)
        let url = folder.url.appending(path: "show.mp3")
        try silentMP3.write(to: url)
        var episode = Episode()
        episode.title = try EpisodeLine("New")
        let items: [TimelineCommand] = [.export, .exportStems, .exportPresets]
        #expect(items.allSatisfy { model.isOn($0) }, "before the write")
        let gate = Gate()
        defer { gate.open() }
        studio.environment.exportChunk = { gate.waitOnce() }
        let write = Task { try await studio.writeTags(episode, toMP3: url) }
        await gate.entered()

        for item in items { #expect(!model.isOn(item), "\(item) during the write") }
        #expect(!model.showsExportSheet && !model.dialogShowing)

        gate.open()
        _ = try await write.value
        #expect(items.allSatisfy { model.isOn($0) }, "after the write")
        await model.close()
    }
}
