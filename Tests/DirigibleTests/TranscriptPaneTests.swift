import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The Transcript tab of the inspector in a real session window (run transcript-1, landing 2,
/// criteria P1, P12, P17, P19). Track t1 "Host" has three paragraphs: "Hello there" at 1 s,
/// "Second part" at 6 s, and "Third" at 11 s of a 20 s clip.
@Suite(.serialized) @MainActor struct TranscriptPaneTests {
    let folder: TemporaryFolder
    let preferences = TemporaryDefaults()
    var defaults: UserDefaults { preferences.defaults }
    /// The board for the text of Copy and Cut in a pane (P16).
    let paneBoard = TemporaryPasteboard()
    let app: AppDelegate

    init() throws {
        folder = try TemporaryFolder()
        app = AppDelegate(recordings: nil, defaults: preferences.defaults)
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    /// The start frame of "Second" and the start of the gap after "part".
    static let second: Frames = 288_000
    static let afterSecond: Frames = 400_000

    /// A package with the track and the clip, and with the transcript when `spoken` is true.
    func package(
        spoken: Bool = true, name: String = "a", trackName: String = "Host",
        words custom: [(Double, Double, String)]? = nil
    ) async throws -> URL {
        let url = folder.url.appending(path: "\(name).dirigible")
        try await Task.detached {
            try Session.create(at: url, sampleRate: 48_000)
            var session = Session(sampleRate: 48_000)
            try session.addFile(AudioFile(id: "f1", path: "f1.wav", layout: .mono, length: 960_000))
            try session.addTrack("t1", name: trackName, layout: .mono)
            try session.setRoute(Route.device(uid: "mic", channels: .mono(1)), track: "t1")
            try session.place(Clip(id: "A", file: "f1", start: 0, offset: 0, length: 960_000), on: "t1")
            if spoken {
                let words: [(Double, Double, String)] =
                    custom ?? [
                        (1, 1.5, "Hello"), (1.5, 2, "there"), (6, 6.5, "Second"), (6.5, 7, "part"), (11, 11.5, "Third"),
                    ]
                let file = try TranscriptSelectionTests.transcript(words)
                try session.importTranscript(file, name: "Host", track: "t1", at: 0)
            }
            try session.write(to: url)
        }.value
        return url
    }

    func open(_ url: URL, shown: Bool = false) async throws -> (SessionWindow, Studio, NSWindow, TimelineScrollView) {
        let opened = try await openLanes(app, url)
        #expect(opened.2.makeFirstResponder(opened.3.lanes))
        if shown && !opened.0.showsInspector { opened.0.toggleInspector() }
        return opened
    }

    /// The text view of the pane, once the tab shows it.
    func pane(_ window: NSWindow) -> TranscriptTextView? { Self.find(window.contentView) }

    static func find(_ view: NSView?) -> TranscriptTextView? {
        guard let view else { return nil }
        if let found = view as? TranscriptTextView { return found }
        return view.subviews.lazy.compactMap { find($0) }.first
    }

    func waitForPane(_ window: NSWindow, focused: Bool = true) async throws -> TranscriptTextView {
        await until("the pane shows and takes the focus") {
            window.contentView?.layoutSubtreeIfNeeded()
            guard let pane = pane(window), pane.shownRevision == pane.builtRevision else { return false }
            return !focused || window.firstResponder === pane
        }
        return try #require(pane(window))
    }

    /// Types `text` into the Title field of the Episode pane as a person does, so the field editor
    /// holds it: a field that the tab change removes sends its own text. The field editor is one
    /// object for all windows of the test process, so the wait gives the focus back to the field.
    func type(_ text: String, intoTitleOf window: NSWindow, _ model: SessionWindow) async throws {
        func fields(_ view: NSView?) -> [NSTextField] {
            guard let view else { return [] }
            return ((view as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? []) + view.subviews.flatMap(fields)
        }
        func title() -> NSTextField? {
            window.contentView?.layoutSubtreeIfNeeded()
            let edge = window.contentLayoutRect.width - InspectorWidth.standard.points
            return fields(window.contentView).filter { $0.convert($0.bounds, to: nil).minX >= edge }
                .max { $0.convert($0.bounds, to: nil).minY < $1.convert($1.bounds, to: nil).minY }
        }
        await until("the Title field has the focus") {
            guard let field = title() else { return false }
            if (window.firstResponder as? NSTextView)?.delegate !== field { window.makeFirstResponder(field) }
            return model.episodeFocus == .title && (window.firstResponder as? NSTextView)?.delegate === field
        }
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
    }

    func seek(_ studio: Studio, to frame: Frames) async {
        await studio.perform(.seek(.frame(frame)))
        await until("the playhead is at the frame") { studio.playhead == frame }
    }

    // MARK: The empty tab

    /// The buttons of the inspector, from the top.
    private func inspectorButtons(_ model: SessionWindow) -> [NSButton] {
        func buttons(_ view: NSView) -> [NSButton] {
            ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap(buttons)
        }
        guard let window = model.window, let content = window.contentView else { return [] }
        content.layoutSubtreeIfNeeded()
        let edge = window.contentLayoutRect.width - model.shownInspectorWidth
        return buttons(content)
            .filter { !($0 is NSPopUpButton) && $0.convert($0.bounds, to: nil).minX >= edge }
            .sorted { $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY }
    }

    /// The empty tab has Transcribe over Import Transcript, each with the state of its command.
    @Test func theEmptyTabOffersBoth() async throws {
        let (model, studio, window, _) = try await open(try await package(spoken: false), shown: true)
        model.transcribe.modelFolder = { [folder] in folder.url }
        model.showTranscript()
        func wait(_ on: [Bool], _ state: String, of shown: SessionWindow? = nil) async {
            await until(state) { inspectorButtons(shown ?? model).map(\.isEnabled) == on }
        }
        await wait([true, true], "with a clip, both buttons are on")
        try #require(inspectorButtons(model).count == 2)
        inspectorButtons(model)[0].performClick(nil)
        #expect(model.transcribe.draft != nil, "the first button opens the Transcribe sheet")
        model.cancelTranscribeSheet()
        await until("the sheet goes") { window.attachedSheet == nil }

        // The two commands differ in this state only: a job with no words yet shows the empty tab.
        studio.transcriptionShown = TranscriptionShown(names: ["Host"], since: .now)
        await wait([false, true], "a job of an agent turns Transcribe off")
        studio.transcriptionShown = nil
        studio.transport = .recording(take: 1)
        await wait([false, false], "a take turns both off")
        studio.transport = .idle
        await model.close()

        let url = folder.url.appending(path: "none.dirigible")
        try await Task.detached { try Session.create(at: url, sampleRate: 48_000) }.value
        let empty = await app.open(url)
        try #require(await empty.opened())
        empty.showTranscript()
        await wait([false, false], "with no track, both buttons are off", of: empty)
        await empty.close()
    }

    // MARK: P22

    static func segmented(_ view: NSView?) -> NSSegmentedControl? {
        guard let view else { return nil }
        if let found = view as? NSSegmentedControl { return found }
        return view.subviews.lazy.compactMap { segmented($0) }.first
    }

    // MARK: P4b, P14

    /// P4b: the pane builds its text only when the session revision changes. A play tick and a seek
    /// build nothing, a gain edit builds once and replaces no storage, because no unit changes, and
    /// the ripple delete of "Second part" (two units gone, the later header moved) replaces it once.
    @Test func buildsOnlyOnANewRevision() async throws {
        let (model, studio, window, _) = try await open(try await package())
        model.showTranscript()
        let pane = try await waitForPane(window)
        let (builds, replacements) = (pane.builds, pane.replacements)
        #expect(builds >= 1 && replacements == 1, "the first build fills the storage")
        for n in 1...20 { await seek(studio, to: Frames(n * 1_000)) }
        #expect(pane.builds == builds, "a seek builds nothing")
        try studio.edit(ripple: false) { s throws(SessionError) in try s.setGains(["A": Gain(dB: -3)!]) }
        await until("the pane applies the new revision") {
            pane.builds == builds + 1 && pane.shownRevision == pane.builtRevision
        }
        #expect(pane.replacements == replacements, "a gain edit replaces no storage")
        try studio.edit(ripple: true) { s throws(SessionError) in
            try s.rippleDelete(288_000..<336_000, on: ["t1"], naming: [])
        }
        await until("the pane applies again") { pane.builds == builds + 2 && pane.shownRevision == pane.builtRevision }
        #expect(pane.replacements == replacements + 1, "a ripple delete replaces the storage once")
        #expect(!pane.string.contains("Second"), "the cut words are gone")
        await model.close()
    }
}
