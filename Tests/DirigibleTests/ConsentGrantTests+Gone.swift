import AppKit
import DirigibleCore
import DirigibleMCP
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The take of a call that ended during the start (decision 0050): a take of a click stays, because the user
/// gave consent for it, and a take under a grant stops.
extension ConsentTests {
    /// `lookup` is the first Studio start, before the microphone prompt.
    enum Hold: CaseIterable { case lookup, prompt, save }

    /// Holds the next take start at `hold`. `reached` is true while the start waits there.
    func holdStart(_ hold: Hold, _ model: SessionWindow, _ studio: Studio) -> (gate: EventGate, reached: () -> Bool) {
        if hold == .prompt {
            let gate = holdPrompts(model, studio).gate
            return (gate, { gate.waiting })
        }
        if hold == .lookup {
            let gate = holdPrompts(model, studio).gate
            return (gate, holdWrites(studio, gate))
        }
        let gate = EventGate()
        studio.environment.beforeTakeSave = { await gate.wait() }
        return (gate, { gate.waiting })
    }

    /// Holds the package writes of `studio`, so the next Studio start waits before its device lookup. The
    /// result is true while it waits.
    private func holdWrites(_ studio: Studio, _ gate: EventGate) -> () -> Bool {
        Task { await studio.serialized { await gate.wait() } }
        return { gate.waiting && studio.isStarting }
    }

    @Test(arguments: Hold.allCases) func aGrantTakeStopsWhenItsCallEnded(at hold: Hold) async throws {
        let (model, studio) = try await window()
        try await giveGrant(model, studio)
        let notices = watchNotices(model, active: false)
        let (gate, reached) = holdStart(hold, model, studio)
        defer { gate.open() }
        let answer = ask(model, connection: Self.seven)
        await until("the start does not hold") { reached() }

        answer.cancel()
        gate.open()

        let value = await answer.value
        let ended: RecordAnswer = hold == .save ? .endedTake(take: 2) : .ended
        #expect(value == ended, "\(value)")
        #expect(studio.transport == .idle && studio.pendingTake == nil, "the take of an ended call records")
        #expect(notices.posts.isEmpty && model.agentRecord.take == nil && model.consent == nil)
        #expect(model.agentRecord.grant?.secondsLeft == 7200, "the grant lost time")
        await model.close()
    }

    /// Calls `record` two times on one bridge connection, because a new connection ends the grant. The second
    /// call waits for `next`. Gives the second outcome.
    private func recordTwice(_ package: String, next: DispatchSemaphore) async -> AgentBridge.Outcome {
        let (socket, seconds) = (socketFolder.socket, 0.3)
        return await withCheckedContinuation { done in
            Thread.detachNewThread {
                let bridge = AgentBridge(socket: socket, timeout: waitBound)
                func record() -> AgentBridge.Outcome {
                    bridge.call(
                        tool: "record", arguments: ["package": package, "seconds": seconds, "arm": ["t1"]],
                        client: ClientInfo(title: "Test Agent", name: "test"))
                }
                _ = record()
                next.wait()
                done.resume(returning: record())
            }
        }
    }

    /// The agent switch ends the call, so a grant take that starts stops as after a cancel.
    @Test(arguments: Hold.allCases) func theSwitchStopsAGrantTakeThatStarts(at hold: Hold) async throws {
        let (model, studio) = try await window()
        app.agents.start()
        defer { app.agents.stop() }
        let (next, path) = (DispatchSemaphore(value: 0), model.url.path)
        defer { next.signal() }
        let second = Task { await recordTwice(path, next: next) }
        let sheet = try await sheet(model)
        try #require(grantBox(in: sheet)).performClick(nil)
        try click(record: true, in: sheet)
        await until("the click gives no grant") { model.agentRecord.grant != nil && model.consent == nil }
        await model.stop()
        await until("the first take ends") { studio.transport == .idle }
        let (gate, reached) = holdStart(hold, model, studio)
        defer { gate.open() }
        next.signal()
        await until("the start does not hold") { reached() }

        app.setAgents(false)
        gate.open()

        let ended: RecordAnswer = hold == .save ? .endedTake(take: 2) : .ended
        #expect(await second.value == .reply(ended.reply(package: path)))
        #expect(studio.transport == .idle && studio.pendingTake == nil, "the take of an ended call records")
        #expect(model.agentRecord.grant == nil && model.agentRecord.take == nil && model.consent == nil)
        await model.close()
    }

    /// Always Ask Again at the prompt of a grant take: no consent is left, so no take starts, and the agent
    /// reads to ask again.
    @Test func alwaysAskAgainAtThePromptStartsNoTake() async throws {
        let (model, studio) = try await window()
        try await giveGrant(model, studio)
        let prompts = holdPrompts(model, studio)
        defer { prompts.gate.open() }
        let started = try await startAtThePrompt(.grant, model, prompts)

        model.endGrant()
        prompts.gate.open()

        let answer = await started.value
        #expect(answer == .grantChanged, "\(String(describing: answer))")
        #expect(studio.transport == .idle && model.consent == nil)
        await model.close()
    }

    enum KeptEnd { case quitQuestion, refusedQuit, closeQuestion, alwaysAsk, switchOff }

    /// The switch is not here for a grant: it ends the call.
    nonisolated static let keptEnds = [Hold.lookup, .save].flatMap { hold -> [(Starter, KeptEnd, Hold)] in
        [
            (.click, .quitQuestion, hold), (.click, .refusedQuit, hold), (.click, .alwaysAsk, hold),
            (.click, .switchOff, hold), (.click, .closeQuestion, hold), (.grant, .quitQuestion, hold),
            (.grant, .refusedQuit, hold), (.grant, .closeQuestion, hold), (.grant, .alwaysAsk, hold),
        ]
    }

    /// The end of the grant is not the end of the call: a take whose Studio start runs records. The user keeps
    /// it with Cancel at the question of the Quit or the Close, or a refused text of another window stops the
    /// Quit. The grant stays gone, and a click with the box on gives no new one. In the first Studio start, the
    /// take records after the prompt.
    @Test(arguments: ConsentTests.keptEnds)
    func anEndOfTheGrantKeepsTheTakeThatStarts(starter: Starter, end: KeptEnd, at hold: Hold) async throws {
        let (other, _) = try await window("other")
        let (model, studio) = try await window()
        if starter == .grant { try await giveGrant(model, studio) }
        let (gate, reached) = holdStart(hold, model, studio)
        defer { gate.open() }
        let answer = ask(model, connection: Self.seven)
        if starter == .click {
            let sheet = try await sheet(model)
            try #require(grantBox(in: sheet)).performClick(nil)
            try click(record: true, in: sheet)
        }
        await until("the start does not hold") { reached() }

        switch end {
        case .quitQuestion, .refusedQuit:
            app.confirmQuit = { _, _, _ in end == .refusedQuit }
            if end == .refusedQuit { refuseAText(other) }
            #expect(app.applicationShouldTerminate(NSApp) == .terminateCancel)
        case .closeQuestion:
            model.requestClose(via: .other)
            #expect(model.alert == .confirmStopAndClose)
            model.alert = nil
        case .alwaysAsk: model.endGrant()
        case .switchOff: app.setAgents(false)
        }
        gate.open()

        let value = await answer.value
        guard case .started(let take, _, _, _, _) = value else {
            Issue.record("no take: \(value)")
            return
        }
        #expect(studio.transport == .recording(take: take) && model.agentRecord.take?.take == take, "the take stopped")
        #expect(model.agentRecord.grant == nil, "a grant is older than its end")
        #expect(isGrantTake(value) == (starter == .grant))
        let text = try replyText(value, isError: false)
        #expect(text.contains("the window grant ended during the start") == (starter == .grant), "\(text)")
        #expect(!text.contains("covers this connection"), "\(text)")
        await model.stop()
        other.episodeDraft = nil
        await model.close()
        await other.close()
    }

    /// Stop and Close in the first Studio start, and Cancel at "Close anyway?". The user chose to stop, so the
    /// answer to the microphone prompt then starts no take, and the window does not wait for it.
    @Test func aCloseInTheFirstStartGivesNoTake() async throws {
        let (model, studio) = try await window()
        model.armed = ["t1"]
        let save = studio.environment.saveSession
        studio.environment.saveSession = { _, _ throws(SessionFileError) in
            throw .writeFailed(step: "test", errno: EIO)
        }
        try studio.edit(ripple: false) { s throws(SessionError) in try s.renameTrack("t2", to: "Bed") }
        await until("the save does not fail") { studio.saveError != nil }
        let (prompts, writes) = (holdPrompts(model, studio), EventGate())
        defer {
            writes.open()
            prompts.gate.open()
        }
        let reached = holdWrites(studio, writes)
        let answer = ask(model)
        try click(record: true, in: try await sheet(model))
        await until("the start does not hold") { reached() }

        model.requestClose(via: .other)
        try #require(model.alert == .confirmStopAndClose)
        let close = Task { await model.confirmStopAndClose() }
        await until("the close does not start") { if case .closing = model.phase { true } else { false } }
        writes.open()
        await close.value
        try #require(model.alert == .confirmUnsavedClose)
        model.cancelUnsavedClose()
        studio.environment.saveSession = save

        #expect(model.consent == nil && model.canRecord, "the window still waits for the prompt")
        prompts.gate.open()
        #expect(await answer.value == .closed)
        await until("the prompt does not end") { prompts.answers == 1 }
        #expect(studio.isIdle, "the take of a closed start records")
        await model.close()
    }

    /// A Stop can come before the start replies. A Close after it answers with the take, which exists.
    @Test func aCloseAfterAnEarlyStopAnswersWithTheTake() async throws {
        let (model, studio) = try await window()
        let gate = EventGate()
        defer { gate.open() }
        studio.environment.afterStart = { await gate.wait() }
        let answer = ask(model)
        try click(record: true, in: try await sheet(model))
        await until("the start does not hold") { gate.waiting }
        let stop = Task { await model.stop() }
        await until("the take does not end") { studio.transport == .finalizing(take: 1) }

        let close = Task { await model.close() }
        await until("the close does not start") { if case .closing = model.phase { true } else { false } }
        gate.open()

        #expect(await answer.value == .started(take: 1, tracks: ["Host"], seconds: 30))
        await stop.value
        await close.value
    }

    /// Control: the switch after the reply of the grant take does not stop it.
    @Test func theSwitchAfterTheReplyKeepsTheGrantTake() async throws {
        let (model, studio) = try await window()
        try await giveGrant(model, studio)
        let value = await ask(model, connection: Self.seven).value
        #expect(isGrantTake(value), "\(value)")

        app.setAgents(false)

        #expect(model.agentRecord.grant == nil && studio.transport == .recording(take: 2))
        await model.stop()
        await model.close()
    }

    /// Control: the user clicked Record, so the end of the call does not stop the take.
    @Test(arguments: Hold.allCases) func aClickTakeOutlivesItsAgent(at hold: Hold) async throws {
        let (model, studio) = try await window()
        let (gate, reached) = holdStart(hold, model, studio)
        defer { gate.open() }
        let answer = ask(model, connection: Self.seven)
        try click(record: true, in: try await sheet(model))
        await until("the start does not hold") { reached() }

        answer.cancel()
        gate.open()

        #expect(await answer.value == .started(take: 1, tracks: ["Host"], seconds: 30))
        #expect(studio.transport == .recording(take: 1))
        await model.stop()
        await model.close()
    }
}
