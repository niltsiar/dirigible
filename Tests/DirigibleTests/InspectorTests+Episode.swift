import AppKit
import DirigibleCore
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleTimeline

/// The Episode pane (decision 0045, criteria C9 and C10) in the window of `InspectorTests`.
extension InspectorTests {
    /// The editable fields of the Episode pane, top first: Title is the first.
    func episodeFields(_ window: NSWindow) async throws -> [NSTextField] {
        await until("the Episode pane shows its fields") { shownFields(window).count >= 8 }
        return shownFields(window)
    }

    func textViews(in view: NSView?) -> [NSTextView] {
        guard let view else { return [] }
        return ((view as? NSTextView).map { [$0] } ?? []) + view.subviews.flatMap { textViews(in: $0) }
    }

    /// C10, gate item 1: the lanes keep the whole session, so a trim commit from their session
    /// keeps the episode and is one undo entry.
    @Test func aTrimWithAnEpisodeKeepsTheEpisode() async throws {
        let (model, studio, window, view) = try await open(try await package())
        model.showEpisodeInfo()
        _ = try await episodeFields(window)
        model.typeEpisode("Episode 1", in: .title)
        model.commitEpisode()
        let episode = studio.session.episode
        await until("the lanes take the episode") { view.lanes.inputs?.session == studio.session }
        let base = try #require(view.lanes.inputs?.session)
        var result = base
        try result.trim("A", to: 12_000..<48_000)
        model.apply([.commit(GestureCommit(base: base, result: result, selection: nil, marker: nil, ripple: false))])
        #expect(studio.session.clip("A")?.clip.start == 12_000, "the trim is in the session")
        #expect(studio.session.episode == episode && !episode.isEmpty, "the trim keeps the episode")
        #expect(undoAll(model, studio) == 2, "the trim is one entry")
        await model.close()
    }

    /// C9: Choose… or a drop copies the image as one entry; Remove clears it as one entry and
    /// keeps the file.
    @Test func artworkSetAndRemoveAreOneUndoEntryEach() async throws {
        let (model, studio, _, _) = try await open(try await package())
        model.showEpisodeInfo()
        let image = folder.url.appending(path: "cover.png")
        let context = try #require(
            CGContext(
                data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let destination = try #require(
            CGImageDestinationCreateWithURL(image as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(destination))

        model.setArtwork(image)
        await model.importJob?.task?.value
        let name = try #require(studio.session.episode.artwork)
        model.removeArtwork()
        #expect(studio.session.episode.artwork == nil)
        #expect(FileManager.default.fileExists(atPath: studio.url.appending(path: name.path).path), "the file stays")
        #expect(undoAll(model, studio) == 2, "one entry each")
        await model.close()
    }

    /// Code gate item 1: a close saves a typed episode field.
    @Test func aTypedTitleIsSavedAtClose() async throws {
        let url = try await package()
        let (model, _, _, _) = try await open(url)
        model.showEpisodeInfo()
        model.typeEpisode("Typed title", in: .title)
        await model.close()
        #expect(try Session(contentsOf: url).episode.title?.text == "Typed title")
    }

    /// Code gate item 1: a tab change commits the typed text of both panes.
    @Test func aTabChangeKeepsTheTypedText() async throws {
        let (model, studio, window, _) = try await open(try await package())
        model.showEpisodeInfo()
        _ = try await episodeFields(window)
        model.typeEpisode("Typed title", in: .title)
        model.selectInspectorTab(.clip)
        #expect(studio.session.episode.title?.text == "Typed title" && model.inspectorTab == .clip)

        model.timeline.marks = overA
        _ = try await paneFields(window)
        model.type("-3", in: .clip(.gain))
        model.selectInspectorTab(.episode)
        #expect(gain(studio, "A") == -3 && model.inspectorTab == .episode)
        await model.close()
    }
}
