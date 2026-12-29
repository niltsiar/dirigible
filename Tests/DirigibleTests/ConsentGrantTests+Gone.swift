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
    enum Hold: CaseIterable { case prompt, save }

    /// Holds the next take start at `hold`. `reached` is true while the start waits there.
    func holdStart(_ hold: Hold, _ model: SessionWindow, _ studio: Studio) -> (gate: EventGate, reached: () -> Bool) {
        if hold == .prompt {
            let gate = holdPrompts(model, studio).gate
            return (gate, { gate.waiting })
        }
        let gate = EventGate()
        studio.environment.beforeTakeSave = { await gate.wait() }
        return (gate, { gate.waiting })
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
        let ended: RecordAnswer = hold == .prompt ? .ended : .endedTake(take: 2)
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

        let ended: RecordAnswer = hold == .prompt ? .ended : .endedTake(take: 2)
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

    enum KeptEnd { case quitQuestion, refusedQuit, alwaysAsk, switchOff }

    /// The switch is not here for a grant: it ends the call.
    nonisolated static let keptEnds: [(Starter, KeptEnd)] = [
        (.click, .quitQuestion), (.click, .refusedQuit), (.click, .alwaysAsk), (.click, .switchOff),
        (.grant, .quitQuestion), (.grant, .refusedQuit), (.grant, .alwaysAsk),
    ]

    /// The end of the grant is not the end of the call: a take whose Studio start runs records. The user keeps
    /// it with Cancel at the question of the Quit, or a refused text of another window stops the Quit. The
    /// grant stays gone, and a click with the box on gives no new one.
    @Test(arguments: ConsentTests.keptEnds)
    func anEndOfTheGrantKeepsTheTakeThatStarts(starter: Starter, end: KeptEnd) async throws {
        let (other, _) = try await window("other")
        let (model, studio) = try await window()
        if starter == .grant { try await giveGrant(model, studio) }
        let (gate, reached) = holdStart(.save, model, studio)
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
        case .alwaysAsk: model.endGrant()
        case .switchOff: app.setAgents(false)
        }
        gate.open()

        let value = await answer.value
        guard case .started(let take, _, _, _, let note) = value else {
            Issue.record("no take: \(value)")
            return
        }
        #expect(studio.transport == .recording(take: take) && model.agentRecord.take?.take == take, "the take stopped")
        #expect(model.agentRecord.grant == nil, "a grant is older than its end")
        #expect(note?.secondsLeft == (starter == .grant ? 0 : nil) && isGrantTake(value) == (starter == .grant))
        await model.stop()
        other.episodeDraft = nil
        await model.close()
        await other.close()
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
