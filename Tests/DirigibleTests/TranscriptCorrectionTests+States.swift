import AppKit
import DirigibleCore
import DirigibleMCP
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
            press("\u{1b}", 53, editor)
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

    /// Waits until the popover shows again with the refused text of `refuse`, and gives its field.
    func waitForRefusedText(_ model: SessionWindow, _ window: NSWindow) async throws -> NSTextView {
        try #require(model.transcriptCorrection != nil, "the refused text is gone")
        await until("the popover shows") {
            window.contentView?.layoutSubtreeIfNeeded()
            return model.transcriptCorrection?.popover?.editor.window?.isVisible == true
        }
        let editor = try editor(model)
        #expect(editor.string == "a\u{1}b" && model.transcriptCorrection?.note == L10n.errorCorrectText.text)
        return editor
    }

    @Test(arguments: Closing.allCases) func aRefusedTextComesBackWithThePane(_ closing: Closing) async throws {
        let (model, studio, window, pane) = try await find.open()
        _ = try refuse(model, window, pane)
        switch closing {
        case .tab: model.selectInspectorTab(.clip)
        case .inspector: model.toggleInspector()
        }
        await until("the pane goes") {
            window.contentView?.layoutSubtreeIfNeeded()
            return pane.window == nil
        }
        clickOutside(window)

        model.showTranscript()

        press("\u{1b}", 53, try await waitForRefusedText(model, window))
        #expect(model.transcriptCorrection == nil && !studio.canUndo)
        await model.close()
    }

    /// An Undo of the agent edit makes the refused text possible, but the user does not see it.
    @Test func aClickAppliesNoRefusedTextThatIsHidden() async throws {
        let (model, studio, window, pane) = try await find.open()
        var editor = try start("one", typing: "won", model, window, pane)
        try find.correct("one", to: "agent", studio)
        await find.settle(model)
        press("\r", 36, editor)
        try #require(model.transcriptCorrection?.note == L10n.errorCorrectChanged.text)
        model.selectInspectorTab(.clip)
        await until("the pane goes") {
            window.contentView?.layoutSubtreeIfNeeded()
            return pane.window == nil
        }
        try studio.undo()

        clickOutside(window)

        #expect(words(studio)[1] == "one" && model.transcriptCorrection != nil, "the click applied a hidden text")
        model.showTranscript()
        await until("the popover comes back") {
            window.contentView?.layoutSubtreeIfNeeded()
            return model.transcriptCorrection?.popover?.editor.window?.isVisible == true
        }
        editor = try self.editor(model)
        press("\r", 36, editor)
        #expect(words(studio)[1] == "won" && model.transcriptCorrection == nil)
        await model.close()
    }

    enum Stopped: CaseIterable { case close, quit, archive }

    @Test(arguments: Stopped.allCases) func aRefusedTextStops(_ stopped: Stopped) async throws {
        let (model, studio, window, pane) = try await find.open()
        _ = try refuse(model, window, pane)
        model.selectInspectorTab(.clip)

        switch stopped {
        case .close: await model.close()
        case .quit: #expect(app.applicationShouldTerminate(NSApp) == .terminateCancel)
        case .archive:
            let archive = Task { await model.confirmArchive(studio) }
            await until("the command stops, or its question shows") {
                model.inspectorTab == .transcript || window.attachedSheet != nil
            }
            if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .cancel) }
            await archive.value
        }

        try #require(!app.windows.isEmpty && model.inspectorTab == .transcript, "the command went on")
        press("\u{1b}", 53, try await waitForRefusedText(model, window))
        await model.close()
        #expect(app.windows.isEmpty, "the close stops with no refused text")
    }

    // MARK: A take, a close, and Quit

    enum TakeStart: CaseIterable { case record, consentClick, grant }

    static let route = Route.device(uid: "duo", channels: .mono(1))

    /// Opens the session with t1 on the device of `hal`.
    func openForTake(_ hal: CountingHAL) async throws -> (SessionWindow, Studio, NSWindow, TranscriptTextView) {
        let (model, studio, window, pane) = try await find.open()
        try studio.edit(ripple: false) { s throws(SessionError) in try s.setRoute(Self.route, track: "t1") }
        await find.settle(model)
        studio.environment = hal.environment
        model.attention = ConsentAttention(isActive: { true }, request: { 0 }, cancel: { _ in })
        model.notice = AgentTakeNotice(authorize: {}, post: { _, _, _, _ in }, remove: { _ in })
        model.agentRecord.clickDelay = .zero
        return (model, studio, window, pane)
    }

    /// Starts take 1 on t1. Record and the click on the sheet are the user, and a grant take is the agent.
    func startTake(_ start: TakeStart, _ model: SessionWindow, _ studio: Studio) async throws {
        let connection = AgentConnection(serial: 7)
        if start == .record {
            model.armed = ["t1"]
            await model.record()
        } else {
            if start == .grant {
                model.agentRecord.grant = ConsentGrant(
                    connection: connection, routes: ["t1": Self.route], end: .now + .seconds(3600),
                    wallEnd: .now + 3600)
            }
            let answer = Task {
                await model.askRecord(
                    RecordRequest(armed: ["t1"], timed: .open(.seconds(30)), playhead: 960_000),
                    agent: AgentName(title: "Test Agent", clientName: nil), connection: connection)
            }
            if start == .consentClick {
                await until("the question waits") { model.consent?.phase == .waiting }
                await model.answerConsent(record: true)
            }
            _ = await answer.value
        }
        try #require(studio.transport == .recording(take: 1), "no take started")
    }

    func endTake(_ model: SessionWindow, _ studio: Studio, _ hal: CountingHAL) async {
        await hal.feed(seconds: 0.5)
        await model.stop()
        await until("the take finalizes") { studio.transport == .idle }
    }

    /// Types a text that the session refuses over "two", and presses Return.
    func refuse(_ model: SessionWindow, _ window: NSWindow, _ pane: TranscriptTextView) throws -> NSTextView {
        select("two", pane)
        pressReturn(in: window)
        let editor = try editor(model)
        editor.insertText("a\u{1}b", replacementRange: NSRange(location: 0, length: 3))
        press("\r", 36, editor)
        try #require(model.transcriptCorrection?.refusal == L10n.errorCorrectText.text)
        return editor
    }

    @Test(arguments: [false, true]) func aTakeOfAnAgentKeepsTheTypedText(refused: Bool) async throws {
        let hal = CountingHAL()
        let (model, studio, window, pane) = try await openForTake(hal)
        let editor = try refused ? refuse(model, window, pane) : start("two", typing: "to", model, window, pane)
        let typed = editor.string

        try await startTake(.grant, model, studio)

        try #require(model.transcriptCorrection != nil, "the take of the agent closed the popover")
        #expect(words(studio)[3] == "two" && editor.string == typed && editor.window?.isVisible == true)
        press("\r", 36, editor)
        #expect(model.transcriptCorrection?.note == L10n.errorCorrectBusy.text && editor.string == typed)
        await endTake(model, studio, hal)
        press(refused ? "\u{1b}" : "\r", refused ? 53 : 36, try #require(model.transcriptCorrection?.popover?.editor))
        #expect(words(studio)[3] == (refused ? "two" : "to") && model.transcriptCorrection == nil)
        await model.close()
    }

    @Test(arguments: [TakeStart.record, .consentClick])
    func aTakeOfTheUserKeepsARefusedText(_ start: TakeStart) async throws {
        let hal = CountingHAL()
        let (model, studio, window, pane) = try await openForTake(hal)
        let editor = try refuse(model, window, pane)

        try await startTake(start, model, studio)

        try #require(model.transcriptCorrection != nil, "the take dropped the refused text")
        #expect(editor.string == "a\u{1}b" && words(studio)[3] == "two")
        await endTake(model, studio, hal)
        model.cancelCorrection()
        await model.close()
    }

    @Test(arguments: [TakeStart.record, .consentClick])
    func aTakeOfTheUserSavesAChangedText(_ start: TakeStart) async throws {
        let hal = CountingHAL()
        let (model, studio, window, pane) = try await openForTake(hal)
        _ = try self.start("two", typing: "too", model, window, pane)

        try await startTake(start, model, studio)

        #expect(words(studio)[3] == "too" && model.transcriptCorrection == nil)
        #expect(!model.canCorrectWords, "the command is on during a take")
        await endTake(model, studio, hal)
        await model.close()
    }

    @Test func anEmptyFieldAtATakeStartRemovesNothing() async throws {
        let hal = CountingHAL()
        let (model, studio, window, pane) = try await openForTake(hal)
        let editor = try start("two", typing: "", model, window, pane)
        press("\u{7f}", 51, editor)
        try #require(editor.string.isEmpty)

        try await startTake(.record, model, studio)

        #expect(words(studio)[3] == "two" && model.transcriptCorrection == nil)
        await endTake(model, studio, hal)
        await model.close()
    }

    /// With no word left, the tab has no text to show the popover at.
    @Test func aRefusedTextStopsNoCloseWithNoTranscript() async throws {
        let (model, studio, window, pane) = try await find.open()
        _ = try refuse(model, window, pane)
        try studio.edit(ripple: false) { s throws(SessionError) in
            _ = try s.correctWords(s.words().map(\.occurrence), to: CorrectedText(""))
        }
        await until("the pane goes") {
            window.contentView?.layoutSubtreeIfNeeded()
            return pane.window == nil
        }

        await model.close()

        #expect(app.windows.isEmpty, "the close stops on a text that cannot show")
    }

    @Test func aRefusedTextStopsNoCloseInATake() async throws {
        let hal = CountingHAL()
        let (model, studio, window, pane) = try await openForTake(hal)
        let editor = try refuse(model, window, pane)
        try await startTake(.record, model, studio)

        await model.close()

        #expect(app.windows.isEmpty && editor.window?.isVisible != true, "the window or its popover stays")
        await until("the device is free") { hal.isFree }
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
