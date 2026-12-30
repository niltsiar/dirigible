import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// What other work does to an open correction.
extension TranscriptCorrectionTests {
    /// An agent changes the word of the popover: Return changes nothing. A change of another word stops no Return.
    @Test(arguments: [true, false]) func anAgentEditWhileThePopoverIsOpen(ofTheSameWord same: Bool) async throws {
        let (model, studio, window, pane) = try await find.open()
        let editor = try start("one", typing: "won", model, window, pane)
        try find.correct(same ? "one" : "two", to: "agent", studio)
        await find.settle(model)

        press("\r", 36, editor)

        #expect(words(studio)[1] == (same ? "agent" : "won"))
        if same {
            #expect(model.transcriptCorrection?.note == L10n.errorCorrectChanged.text && editor.string == "won")
        } else {
            #expect(model.transcriptCorrection == nil && words(studio)[3] == "agent")
        }
        await model.close()
    }

    /// The agent import saves the drafts of the window, then keeps the session busy.
    @Test func aLongAgentJobKeepsTheTypedText() async throws {
        let (model, studio, window, pane) = try await find.open()
        var editor = try start("one", typing: "won", model, window, pane)
        let hold = Gate.afterFirstBlock()
        defer { hold.open() }
        studio.environment.importStep = { hold.waitOnce() }
        let source = try voiceFile(in: find.base.folder.url) { Float(0.1 * sin(Double($0) / 8)) }
        try #require(app.agentTargets().first).commit()
        let job = Task {
            try await studio.importAudio(
                source, to: ImportTarget(track: nil, start: 0), agent: AgentName(title: "Test Agent", clientName: nil)
            ) { _ in }
        }
        await until("the import holds") { hold.isHeld }
        #expect(!studio.canUndo && words(studio)[1] == "one", "the start of the job applied the text")

        press("\r", 36, editor)
        #expect(model.transcriptCorrection?.note == L10n.errorCorrectBusy.text && editor.string == "won")
        // The text also stays when its pane goes and comes back.
        model.selectInspectorTab(.clip)
        await until("the pane goes") {
            window.contentView?.layoutSubtreeIfNeeded()
            return pane.window == nil
        }
        #expect(editor.window?.isVisible != true, "the popover stays with no pane")
        model.showTranscript()
        await until("the popover comes back") {
            window.contentView?.layoutSubtreeIfNeeded()
            return model.transcriptCorrection?.popover?.editor.window?.isVisible == true
        }
        editor = try #require(model.transcriptCorrection?.popover?.editor)
        #expect(editor.string == "won")

        hold.open()
        _ = try await job.value
        press("\r", 36, editor)
        #expect(words(studio)[1] == "won" && model.transcriptCorrection == nil)
        await model.close()
    }

    enum Closing: CaseIterable { case tab, inspector }

    @Test(arguments: Closing.allCases) func aTextAppliesWhenThePaneCloses(_ closing: Closing) async throws {
        let (model, studio, window, pane) = try await find.open()
        _ = try start("one", typing: "won", model, window, pane)
        switch closing {
        case .tab: model.selectInspectorTab(.clip)
        case .inspector: model.toggleInspector()
        }
        #expect(words(studio)[1] == "won" && model.transcriptCorrection == nil)
        await model.close()
    }

    // MARK: A take, a close, and Quit

    /// Routes t1 to the device of the test, and starts and stops a take.
    func take(_ model: SessionWindow, _ studio: Studio, _ hal: CountingHAL, during: () -> Void) async throws {
        studio.environment = hal.environment
        #expect(await model.startTake(armed: ["t1"], playhead: nil) == .started(take: 1))
        during()
        await hal.feed(seconds: 0.5)
        await model.stop()
        await until("the take finalizes") { studio.transport == .idle }
    }

    func route(_ studio: Studio) throws {
        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.setRoute(Route.device(uid: "duo", channels: .mono(1)), track: "t1")
        }
    }

    @Test func aTakeStartSavesAChangedText() async throws {
        let (model, studio, window, pane) = try await find.open()
        try route(studio)
        await find.settle(model)
        _ = try start("two", typing: "too", model, window, pane)

        try await take(model, studio, CountingHAL()) {
            #expect(words(studio)[3] == "too" && model.transcriptCorrection == nil)
            #expect(!model.canCorrectWords, "the command is on during a take")
        }
        await model.close()
    }

    @Test func anEmptyFieldAtATakeStartRemovesNothing() async throws {
        let (model, studio, window, pane) = try await find.open()
        try route(studio)
        await find.settle(model)
        let editor = try start("two", typing: "", model, window, pane)
        press("\u{7f}", 51, editor)
        try #require(editor.string.isEmpty)

        try await take(model, studio, CountingHAL()) {
            #expect(words(studio)[3] == "two" && model.transcriptCorrection == nil)
        }
        await model.close()
    }

    @Test func aWindowCloseSavesAChangedText() async throws {
        let (model, studio, window, pane) = try await find.open()
        let url = studio.url
        _ = try start("one", typing: "won", model, window, pane)
        await model.close()
        #expect(try Session(contentsOf: url).words().map(\.text)[1] == "won")
    }

    /// The first text comes before Quit, and the second one after the settle of the window, while Quit waits.
    @Test func quitSavesAChangedText() async throws {
        let (model, studio, window, pane) = try await find.open()
        let url = studio.url
        app.copyWaitLimit = waitBound
        app.secondCopyWriters.join()
        var asked = false
        app.confirmWaitForCopy = {
            asked = true
            return true
        }
        var (reply, saved): (Bool?, [String]) = (nil, [])
        app.replyToTerminate = {
            saved = (try? Session(contentsOf: url).words().map(\.text)) ?? []
            reply = $0
        }
        _ = try start("one", typing: "won", model, window, pane)

        #expect(app.applicationShouldTerminate(NSApp) == .terminateLater)
        await until("Quit waits for the copy") { asked }
        #expect(words(studio)[1] == "won" && model.transcriptCorrection == nil)
        await find.settle(model)
        _ = try start("two", typing: "too", model, window, pane)
        app.secondCopyWriters.leave()

        await until("Quit replies") { reply != nil }
        #expect(reply == true && saved == ["Word", "won", "word,", "too", "keyword", "end"])
        await model.close()
    }

    // MARK: Off

    @Test func theCommandIsOffWithNoWordAndOverTheLimit() async throws {
        let (model, _, window, pane) = try await find.base.scrolling("limit")
        let units = try #require(pane.shown).text.units
        pane.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(!model.canCorrectWords, "the command is on in a header")
        for (count, on) in [(Session.correctionLimit, true), (Session.correctionLimit + 1, false)] {
            let range = units[0].text.lowerBound..<units[count - 1].text.upperBound
            pane.setSelectedRange(NSRange(range))
            #expect(model.canCorrectWords == on, "\(count) words")
        }
        var beeps = 0
        model.beep = { beeps += 1 }
        pressReturn(in: window)
        #expect(beeps == 1 && model.transcriptCorrection == nil && model.renamingTrack == nil)
        model.toggleInspector()
        #expect(!model.canCorrectWords)
        await model.close()
    }
}
