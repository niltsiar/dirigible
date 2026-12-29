import AppKit
import DirigibleCore
import DirigibleMCP
import Foundation
import Testing
import os

@testable import DirigibleApp
@testable import DirigibleAudio

/// A take start that waits for the microphone prompt (decisions 0014 and 0048): one start at a time, and
/// a Close or a Quit drops it, also when the user then cancels it.
extension ConsentTests {
    enum Starter: CaseIterable { case user, click, grant }

    /// Each microphone prompt of the window waits for `gate` and then grants the access. `asks` counts
    /// the prompts, and `answers` the prompts that ended.
    @MainActor final class Prompts {
        let gate = EventGate()
        var (asks, answers) = (0, 0)
    }

    func holdPrompts(_ model: SessionWindow, _ studio: Studio) -> Prompts {
        let (prompts, granted) = (Prompts(), OSAllocatedUnfairLock(initialState: false))
        studio.environment.microphoneAccess = { granted.withLock { $0 } ? nil : .notDetermined }
        model.requestMicrophoneAccess = {
            prompts.asks += 1
            await prompts.gate.wait()
            granted.withLock { $0 = true }
            prompts.answers += 1
            return true
        }
        return prompts
    }

    /// Starts a take that waits at the prompt. The task gives the answer of the agent, or nil for the user.
    func startAtThePrompt(_ starter: Starter, _ model: SessionWindow, _ prompts: Prompts) async throws
        -> Task<RecordAnswer?, Never>
    {
        model.armed = ["t1"]
        let started: Task<RecordAnswer?, Never>
        switch starter {
        case .user:
            started = Task {
                await model.record()
                return nil
            }
        case .click, .grant:
            // A take from 2 s records over no clip of an earlier take.
            let answer = ask(model, playhead: 96_000, connection: starter == .grant ? Self.seven : nil)
            started = Task { await answer.value }
            if starter == .click { try click(record: true, in: try await sheet(model)) }
        }
        await until("the prompt does not show") { prompts.asks == 1 }
        return started
    }

    /// A close that the user cancels at "Close anyway?" drops the start. The window is free again before
    /// the user answers the prompt. Control: with no close, the take records.
    @Test(arguments: Starter.allCases, [true, false])
    func aCancelledCloseEndsAWaitingStart(starter: Starter, closes: Bool) async throws {
        let (model, studio) = try await window()
        if starter == .grant { try await giveGrant(model, studio) }
        let prompts = holdPrompts(model, studio)
        defer { prompts.gate.open() }
        let started = try await startAtThePrompt(starter, model, prompts)
        #expect(!model.canRecord, "a second start waits for the first one")
        if closes {
            let save = studio.environment.saveSession
            studio.environment.saveSession = { _, _ throws(SessionFileError) in
                throw .writeFailed(step: "test", errno: EIO)
            }
            try studio.edit(ripple: false) { s throws(SessionError) in try s.renameTrack("t2", to: "Bed") }
            await model.close()
            try #require(model.alert == .confirmUnsavedClose)
            model.cancelUnsavedClose()
            studio.environment.saveSession = save
            #expect(model.consent == nil && model.canRecord, "the window still waits for the prompt")
            if starter == .click { #expect(await started.value == .closed, "the agent waits for the prompt") }
        }

        prompts.gate.open()

        let answer = await started.value
        // The end of the prompt and the second test of the start are one turn of the main actor.
        await until("the prompt does not end") { prompts.answers == 1 }
        if closes {
            #expect(studio.isIdle, "the take of a closed start records")
            #expect(answer == (starter == .user ? nil : .closed))
        } else {
            #expect(studio.transport == .recording(take: starter == .grant ? 2 : 1))
            await model.stop()
        }
        await model.close()
    }

    /// The user records again after the cancelled close, and then answers both prompts: one take, of the
    /// second Record.
    @Test func aRecordAfterACancelledCloseGivesOneTake() async throws {
        let (model, studio) = try await window()
        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.setRoute(.device(uid: "duo", channels: .stereo(1, 2)), track: "t2")
        }
        let prompts = holdPrompts(model, studio)
        defer { prompts.gate.open() }
        let first = try await startAtThePrompt(.user, model, prompts)
        studio.environment.saveSession = { _, _ throws(SessionFileError) in
            throw .writeFailed(step: "test", errno: EIO)
        }
        try studio.edit(ripple: false) { s throws(SessionError) in try s.renameTrack("t2", to: "Bed") }
        await model.close()
        model.cancelUnsavedClose()
        studio.environment.saveSession = hal.environment.saveSession
        model.armed = ["t2"]
        let second = Task { await model.record() }
        await until("the second prompt does not show") { prompts.asks == 2 }

        prompts.gate.open()
        _ = await first.value
        await second.value

        #expect(studio.transport == .recording(take: 1))
        #expect(studio.session.recording?.armedTracks == ["t2"], "the take of the first Record records")
        await model.stop()
        await model.close()
    }

    /// Cancel in the question of a Quit, while another window records, drops a start that waits.
    @Test func aCancelledQuitEndsAWaitingStart() async throws {
        let (other, recording) = try await window("other")
        other.armed = ["t1"]
        await other.record()
        try #require(recording.transport == .recording(take: 1))
        let (model, studio) = try await window()
        let prompts = holdPrompts(model, studio)
        defer { prompts.gate.open() }
        let started = try await startAtThePrompt(.user, model, prompts)
        app.confirmQuit = { _, _, _ in false }

        #expect(app.applicationShouldTerminate(NSApp) == .terminateCancel)
        prompts.gate.open()
        _ = await started.value

        #expect(studio.transport == .idle, "the take of a start before the Quit records")
        #expect(recording.transport == .recording(take: 1), "the other take goes on")
        await other.stop()
        await model.close()
        await other.close()
    }

    /// The first Studio start finds no microphone access, and then the prompt shows. A Quit that the user
    /// cancels in that start keeps the Record.
    @Test func aCancelledQuitKeepsARecordThatStarts() async throws {
        let (model, studio) = try await window()
        model.armed = ["t1"]
        let (gate, reached) = holdStart(.lookup, model, studio)
        defer { gate.open() }
        let started = Task { await model.record() }
        await until("the start does not hold") { reached() }
        app.confirmQuit = { _, _, _ in false }

        #expect(app.applicationShouldTerminate(NSApp) == .terminateCancel)
        gate.open()
        await started.value

        #expect(studio.transport == .recording(take: 1), "the Record that the user kept gives no take")
        await model.stop()
        await model.close()
    }

    enum Stage: CaseIterable { case check, sheet, click, grant }

    /// Types an episode number that its field refuses.
    func refuseAText(_ model: SessionWindow) {
        if !model.showsInspector { model.toggleInspector() }
        model.selectInspectorTab(.episode)
        model.typeEpisode("0", in: .number)
        model.commitEpisode()
    }

    /// A Close or a Quit that stops on a refused text ends the grant and the request, as one that the user
    /// cancels. In each phase of the request, the answer has the cause of that end.
    @Test(arguments: Stage.allCases, [false, true])
    func anEndThatARefusedTextStopsGivesItsCause(at stage: Stage, quit: Bool) async throws {
        let (model, studio) = try await window()
        if stage == .grant { try await giveGrant(model, studio) }
        let (prompts, read) = (holdPrompts(model, studio), AsyncGate())
        defer {
            prompts.gate.open()
            read.open()
        }
        let started: Task<RecordAnswer?, Never>
        switch stage {
        case .check:
            model.agentRecord.readRecordTime = { _, _ in
                await read.wait()
                return nil
            }
            let answer = ask(model)
            started = Task { await answer.value }
            await read.entered()
        case .sheet:
            let answer = ask(model)
            started = Task { await answer.value }
            _ = try await sheet(model)
        case .click: started = try await startAtThePrompt(.click, model, prompts)
        case .grant: started = try await startAtThePrompt(.grant, model, prompts)
        }
        refuseAText(model)

        if quit { #expect(app.applicationShouldTerminate(NSApp) == .terminateCancel) } else { await model.close() }

        try #require(!app.windows.isEmpty && model.episodeDraft?.refused == true, "the text did not stop the end")
        #expect(model.agentRecord.grant == nil && model.consent == nil, "the request outlives the end")
        prompts.gate.open()
        read.open()
        let (answer, cause) = (await started.value, quit ? RecordAnswer.busy(.quit) : .closed)
        #expect(answer == cause, "\(String(describing: answer))")
        #expect(studio.transport == .idle, "the take of a stopped end records")
        model.episodeDraft = nil
        await model.close()
    }

    /// The rules of a start hold also after the prompt: no take starts under a save panel, and the panel
    /// then writes its file.
    @Test(arguments: Starter.allCases) func aPanelDuringThePromptStartsNoTake(starter: Starter) async throws {
        let (model, studio) = try await window()
        if starter == .grant { try await giveGrant(model, studio) }
        // A take with sound: an export needs a clip.
        model.armed = ["t1"]
        await model.record()
        await hal.feed(seconds: 0.5)
        await model.stop()
        await until("the first take ends") { studio.transport == .idle }
        var answerPanel: (@MainActor (ExportTarget?) -> Void)?
        app.chooseExport = { _, _, _, _, _, _, done in answerPanel = done }
        var beeps = 0
        model.beep = { beeps += 1 }
        let prompts = holdPrompts(model, studio)
        defer { prompts.gate.open() }
        let started = try await startAtThePrompt(starter, model, prompts)
        await model.export(.session)
        let panel = try #require(answerPanel, "the save panel did not open")

        prompts.gate.open()

        #expect(await started.value == (starter == .user ? nil : .busy(.dialog)))
        #expect(studio.transport == .idle, "a take records under the save panel")
        #expect(beeps == (starter == .click ? 0 : 1) && model.alert == nil)
        #expect((model.consentExpired != nil) == (starter == .click), "the click has no sign")
        let out = folder.url.appending(path: "mix.wav")
        panel(ExportTarget(url: out, options: ExportWindowTests.options, confirmed: nil))
        await until("the panel wrote no file") {
            FileManager.default.fileExists(atPath: out.path) && studio.exportProgress == nil
        }
        await model.close()
    }

    /// A close while the sheet waits ends the request.
    @Test func aCloseEndsAWaitingRequest() async throws {
        let (model, studio) = try await window()
        let answer = ask(model)
        _ = try await sheet(model)

        await model.close()

        #expect(await answer.value == .closed)
        #expect(studio.transport == .idle && studio.session.recording == nil)
    }

    /// An agent request during a start of the user gets busy and shows no sheet over the prompt.
    @Test func noSheetShowsWhileATakeStarts() async throws {
        let (model, _) = try await window()
        model.consentWait = { _ in }
        let prompts = holdPrompts(model, try #require(model.studio))
        defer { prompts.gate.open() }
        let started = try await startAtThePrompt(.user, model, prompts)

        #expect(await ask(model).value == .busy(.task))

        #expect(model.consent == nil && model.window?.attachedSheet == nil)
        prompts.gate.open()
        _ = await started.value
        #expect(model.studio?.transport == .recording(take: 1), "the take of the user does not start")
        await model.stop()
        await model.close()
    }

    /// A drag that starts while the app reads the disk room refuses the request: its sheet would cut the
    /// drag.
    @Test func noSheetShowsDuringADrag() async throws {
        let package = try await timelinePackage(in: folder.url, tracks: 1, seconds: 20)
        let (model, studio, _, view) = try await openLanes(app, package)
        let track = try #require(studio.session.tracks.first?.id)
        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.setRoute(.device(uid: "duo", channels: .mono(1)), track: track)
        }
        model.attention = ConsentAttention(isActive: { true }, request: { 0 }, cancel: { _ in })
        model.consentWait = { _ in }
        let gate = AsyncGate()
        defer { gate.open() }
        model.agentRecord.readRecordTime = { _, _ in
            await gate.wait()
            return nil
        }
        let answer = ask(model, [track])
        await gate.entered()
        view.viewWillMove(toWindow: nil)
        view.lanes.mouseDown(with: try mouse(.leftMouseDown, NSPoint(x: 100, y: 20), in: view))
        try #require(view.gesture.isActive, "a lane gesture")

        gate.open()

        #expect(await answer.value == .busy(.drag))
        #expect(model.window?.attachedSheet == nil)
        _ = view.cancelGesture()
        await model.close()
    }

    enum ClipChange: CaseIterable { case newClip, newName, earlierClip, removedClip }

    /// The sheet names the tracks that the take records over, so a clip that comes after the start behind the
    /// sheet starts no take. Controls: a new name, a clip before the start, and a clip that goes.
    @Test(arguments: ClipChange.allCases) func aNewClipBeforeTheStartStartsNoTake(_ change: ClipChange) async throws {
        let (model, studio) = try await window()
        func place(_ id: ClipID, at start: Frames) throws {
            try studio.edit(ripple: false) { s throws(SessionError) in
                try s.addFile(AudioFile(id: "f", path: "f.wav", layout: .mono, length: 48_000))
                try s.place(Clip(id: id, file: "f", start: start, offset: 0, length: 48_000), on: "t1")
            }
        }
        if change == .newName || change == .removedClip { try place("c", at: 96_000) }
        let prompts = holdPrompts(model, studio)
        defer { prompts.gate.open() }
        let started = try await startAtThePrompt(.click, model, prompts)

        switch change {
        case .newClip: try place("c", at: 96_000)
        case .earlierClip: try place("c", at: 0)
        case .newName: try studio.edit(ripple: false) { s throws(SessionError) in try s.renameTrack("t1", to: "Ana") }
        case .removedClip: try studio.edit(ripple: false) { s throws(SessionError) in try s.removeClips(["c"]) }
        }
        prompts.gate.open()

        let answer = try #require(await started.value)
        if change == .newClip {
            #expect(answer == .grantChanged, "\(answer)")
            #expect(studio.transport == .idle, "the take records over a clip that the sheet did not name")
            #expect(model.consentExpired != nil, "the click has no sign")
        } else {
            #expect(studio.transport == .recording(take: 1), "\(change): \(answer)")
            await model.stop()
        }
        await model.close()
    }
}
