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

    @Test(arguments: Hold.allCases, [false, true])
    func aGrantTakeStopsWhenItsCallEnded(at hold: Hold, switchOff: Bool) async throws {
        let (model, studio) = try await window()
        try await giveGrant(model, studio)
        let notices = watchNotices(model, active: false)
        let (gate, reached) = holdStart(hold, model, studio)
        defer { gate.open() }
        let answer = ask(model, connection: Self.seven)
        await until("the start does not hold") { reached() }

        if switchOff { app.setAgents(false) } else { answer.cancel() }
        gate.open()

        let value = await answer.value
        let ended: RecordAnswer = hold == .prompt ? .ended : .endedTake(take: 2)
        #expect(value == ended, "\(value)")
        #expect(studio.transport == .idle && studio.pendingTake == nil, "the take of an ended call records")
        #expect(notices.posts.isEmpty && model.agentRecord.take == nil && model.consent == nil)
        #expect(model.agentRecord.grant?.secondsLeft == (switchOff ? nil : 7200), "the grant lost time")
        await model.close()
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
