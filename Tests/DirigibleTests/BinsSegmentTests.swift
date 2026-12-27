import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The Bins segment of the leading pane (F22). The session has tracks Host and Guest, the clips a (Host,
/// 0 to 96,000), b (Guest, 48,000 to 144,000), and c (Host, 192,000 to 288,000) of three WAVs on disk, and
/// the bin Music with the item Jingle: the range 0 to 96,000 of Host, so the clip a.
@Suite(.serialized) @MainActor struct BinsSegmentTests {
    let folder: TemporaryFolder
    let preferences = TemporaryDefaults()
    var defaults: UserDefaults { preferences.defaults }
    let app: AppDelegate

    init() throws {
        folder = try TemporaryFolder()
        app = AppDelegate(recordings: nil, defaults: preferences.defaults)
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func package(bins: Bool) async throws -> URL {
        let url = folder.url.appending(path: "b-\(UUID().uuidString).dirigible")
        try await Task.detached {
            try Session.create(at: url, sampleRate: 48_000)
            var session = Session(sampleRate: 48_000)
            for id in ["fa", "fb", "fc"] {
                try writeClip("\(id).wav", Array(repeating: 0, count: 480_000), in: url)
                try session.addFile(AudioFile(id: FileID(id), path: "\(id).wav", layout: .mono, length: 480_000))
            }
            try session.addTrack("t1", name: "Host", layout: .mono)
            try session.addTrack("t2", name: "Guest", layout: .mono)
            try session.place(Clip(id: "a", file: "fa", start: 0, offset: 0, length: 96_000), on: "t1")
            try session.place(Clip(id: "b", file: "fb", start: 48_000, offset: 0, length: 96_000), on: "t2")
            try session.place(Clip(id: "c", file: "fc", start: 192_000, offset: 0, length: 96_000), on: "t1")
            if bins {
                try session.addBin("bin1", named: "Music")
                try session.addItem(
                    try session.excerpt(of: 0..<96_000, on: ["t1"]), named: "Jingle", to: "bin1", id: "item1")
            }
            try session.write(to: url)
        }.value
        return url
    }

    /// The window, with the pane at `segment`, or hidden for nil, in `app` or the app of the suite.
    func open(_ segment: PaneSegment? = .bins, bins: Bool = true, in app: AppDelegate? = nil) async throws -> (
        SessionWindow, Studio, NSWindow
    ) {
        let (model, studio, window, _) = try await openLanes(app ?? self.app, try await package(bins: bins))
        switch segment {
        case .bins?: model.toggleBins()
        case .index?: model.toggleIndex()
        case nil: break
        }
        await until("the window lays out") {
            window.contentView?.layoutSubtreeIfNeeded()
            return switch segment {
            case .bins?: !bins || model.leadingPane.binsTable != nil
            case .index?: model.leadingPane.table != nil
            case nil: !model.leadingPane.shown
            }
        }
        return (model, studio, window)
    }

    @Test func theToolbarItemNamesTheSidebar() async throws {
        let english = try stringsTable("en")
        let text: (L10n) -> String = { english[$0.rawValue] ?? $0.rawValue }
        #expect(text(ToolbarItemID.index.label) == "Sidebar")
        #expect(indexTooltip(shown: false, text: text) == "Show Sidebar")
        #expect(indexTooltip(shown: true, text: text) == "Hide Sidebar")

        let (model, _, _) = try await open(.index)
        let chrome = try #require(model.chrome)
        let item = try #require(chrome.toolbar.items.first { $0.itemIdentifier == ToolbarItemID.index.identifier })
        let button = try #require(item.view as? NSButton)
        await until("the item shows the pane") { button.state == .on && item.toolTip == indexTooltip(shown: true) }
        model.selectSegment(.bins)
        await runLoopPass()
        #expect(item.toolTip == indexTooltip(shown: true) && button.accessibilityLabel() == indexTooltip(shown: true))
        #expect(item.label == ToolbarItemID.index.label.text, "a segment switch changed the label")
        await model.close()
    }

    @Test func addToBinSubmenuListsBins() async throws {
        let (model, studio, _) = try await open(nil)
        model.edit(ripple: false) { session throws(SessionError) in _ = try session.addBin("bin0", named: "Ads") }
        try studio.edit(ripple: false) { session throws(SessionError) in try session.moveBin("bin0", to: 0) }
        #expect(model.addToBinItems.map(\.title) == ["Ads", "Music"], "the submenu is out of bin order")
        model.timeline.selection = .range(Marks(inPoint: 0, outPoint: 48_000, tracks: ["t1"]))
        model.addToBin("bin1")
        #expect(studio.session.bins.map { $0.items.count } == [0, 2], "the item went to another bin")
        model.finishBinRename(save: false)
        model.addToBin(nil)
        #expect(studio.session.bins.map(\.name) == ["Ads", "Music", L10n.binsNewName.format(3)], "New Bin made no bin")
        #expect(studio.session.bins.last?.items.count == 1, "New Bin added nothing")
        await model.close()
    }

    @Test func templateLineCountsBinClips() async throws {
        let url = try await package(bins: true)
        var session = try Session(contentsOf: url)
        try session.removeClips(["a", "b", "c"])
        let episode = try session.newEpisode()
        let keeps = await templateKeeps(of: episode, in: url)
        let size = try FileManager.default.attributesOfItem(atPath: url.appending(path: "Clips/fa.wav").path)[.size]
        #expect(keeps.clips == 1, "the bin clip is not counted")
        #expect(keeps.bytes == (size as? NSNumber)?.int64Value, "the size is not that of the bin WAV")
    }
}
