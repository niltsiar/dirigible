import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The banner of an import or a paste with VoiceOver and the keyboard (decision 0042, C21,
/// `ui-panel.md` item 7): Command-period is Cancel, and the banner is announced once. The label of
/// the bar is an on-screen check: the accessibility tree of the SwiftUI host is empty in some host
/// states of a test process (BannerTests, A14). The record-over warning is announced once for each
/// key: the tracks of the warning in lane order (run timeline-clarity, L1-S3, C5).
@Suite(.serialized) @MainActor struct SessionBannerAccessibilityTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws {
        folder = try TemporaryFolder()
        let source = try voiceFile(in: folder.url)
        app.chooseImport = { _, done in done(source) }
    }

    /// A window whose import holds at its first block until the test opens `hold`.
    func importing() async throws -> (SessionWindow, Studio, NSWindow, Gate) {
        let package = try await timelinePackage(in: folder.url, tracks: 2, seconds: 2, audio: true)
        let (model, studio, window, _) = try await openLanes(app, package)
        let hold = Gate()
        studio.environment.importStep = { hold.waitOnce() }
        model.run(TimelineCommand.importAudio)
        await until("the import holds") { hold.isHeld }
        return (model, studio, window, hold)
    }

    /// C21a: Command-period ends the run as Cancel does, with the focus on the lanes and in a field.
    @Test(arguments: [false, true])
    func commandPeriodCancelsAnImport(inField: Bool) async throws {
        let (model, studio, window, hold) = try await importing()
        defer { hold.open() }
        let before = studio.session
        if inField { _ = try await focusName(in: window) }

        let event = commandKey(".", code: 47, in: window)
        if !window.performKeyEquivalent(with: event) { window.sendEvent(event) }
        hold.open()
        await until("the import ends") { model.importJob == nil }

        #expect(studio.session == before && model.alert == nil, "Command-period cancels and shows nothing")
        await model.close()
    }

    // MARK: The record-over warning

    /// A window of 20 tracks of 20 s with the display link off and no armed track. The announcements
    /// go to the returned box.
    func warningWindow() async throws -> (SessionWindow, Studio, SessionChrome, TimelineScrollView, Heard) {
        let tracks = TimelineViewTests.tracksThatDoNotFit
        let package = try await timelinePackage(in: folder.url, tracks: tracks, seconds: 20, audio: true)
        let (model, studio, _, view) = try await openLanes(app, package)
        view.viewWillMove(toWindow: nil)
        let chrome = try #require(model.chrome)
        let heard = Heard()
        chrome.announce = { text, priority in heard.lines.append("\(priority.rawValue) \(text)") }
        return (model, studio, chrome, view, heard)
    }

    final class Heard {
        var lines: [String] = []
    }

    /// C5: with t1 and t20 armed, the hidden track decides the key. The top gives [t20], the bottom
    /// [t1], and the top again [t20], which differs from the last announced key [t1].
    @Test func aVerticalScrollWithTwoArmedTracksAnnouncesEachNewKey() async throws {
        let (model, studio, _, view, heard) = try await warningWindow()
        let (first, last) = (TrackID("t1"), TrackID("t\(TimelineViewTests.tracksThatDoNotFit)"))
        func scroll(toBottom: Bool) {
            let clip = view.contentView
            let insets = clip.contentInsets
            let bottom = (view.documentView?.frame.height ?? 0) - clip.bounds.height + insets.bottom
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: toBottom ? bottom : -insets.top))
            view.reflectScrolledClipView(clip)
        }
        scroll(toBottom: false)
        model.armed = [first, last]
        await studio.perform(.seek(.frame(100_000)))
        await until("the warning names t20") {
            model.shown.recordOver.reached.map(\.track) == [last]
        }
        try #require(model.timeline.visible?.lanes.contains(0) == true)
        #expect(heard.lines.count == 1, "the top gives [t20]")

        scroll(toBottom: true)
        await until("the warning names t1") {
            model.shown.recordOver.reached.map(\.track) == [first]
        }
        try #require(model.timeline.visible?.lanes.contains(0) == false)
        #expect(heard.lines.count == 2, "the bottom gives [t1]")

        scroll(toBottom: false)
        await until("the warning names t20 again") {
            model.shown.recordOver.reached.map(\.track) == [last]
        }
        #expect(heard.lines.count == 3, "the top again gives [t20], which differs from [t1]")
        await model.close()
    }
}
