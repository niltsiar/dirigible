import AppKit
import DirigibleCore
import DirigibleMCP
import Foundation
import Testing
import os

@testable import DirigibleApp
@testable import DirigibleAudio

/// The refusals, the take end, and the attention of an agent record request (decision 0048).
extension ConsentTests {
    // MARK: C7, C8, C10

    /// C7: each refused start state answers at once, with no sheet.
    @Test func refusedStates() async throws {
        let (model, studio) = try await window()
        #expect(await ask(model, ["x"]).value == .refused(.session(.unknownTrack("x"))))
        #expect(await ask(model, ["t2"]).value == .refused(.noRoute("t2")))
        #expect(await ask(model, ["t1", "t1"]).value == .refused(.channelInUse("t1", "t1")))
        model.alert = .error(.busy)
        #expect(await ask(model).value == .busy(.dialog))
        model.alert = nil
        await until("the alert goes") { model.window?.attachedSheet == nil }

        let first = ask(model)
        _ = try await sheet(model)
        #expect(await ask(model).value == .busy(.asking), "a second request")
        await model.answerConsent(record: false)
        #expect(await first.value == .declined)

        model.armed = ["t1"]
        await model.record()
        #expect(studio.transport == .recording(take: 1))
        #expect(await ask(model).value == .busy(.task), "a take runs")
        #expect(studio.transport == .recording(take: 1), "the take goes on")
        await model.stop()
        #expect(model.window?.attachedSheet == nil, "no sheet showed")
        await model.close()
    }

    /// C7: a request on one window goes on while another window shows an alert.
    @Test func otherWindowSheetDoesNotBlock() async throws {
        let (other, _) = try await window("other")
        other.alert = .error(.busy)
        let (model, _) = try await window()
        let answer = ask(model)
        _ = try await sheet(model)
        await model.answerConsent(record: false)
        #expect(await answer.value == .declined)
        await model.close()
        await other.close()
    }

    /// A start that a guard refuses after the Record click (here a level runs) gives the agent
    /// the busy cause, not "closed". The window shows the alert of a refused start with no beep,
    /// and nothing records.
    @Test func busyStartRepliesBusy() async throws {
        let (model, studio) = try await window()
        var beeps = 0
        model.beep = { beeps += 1 }
        let answer = ask(model)
        let sheet = try await sheet(model)
        studio.transport = .leveling

        try click(record: true, in: sheet)

        #expect(await answer.value == .busy(.task))
        #expect(model.alert == .error(.busy) && studio.session.recording == nil && model.consent == nil)
        #expect(beeps == 0, "one signal: the alert")
        model.alert = nil
        studio.transport = .idle
        await model.close()
    }

    enum WindowState: CaseIterable { case minimized, drag, export }

    /// The click on Record is a Record of the user: no state of the window that refuses an agent drops its
    /// take after the prompt. The take cancels an export, as Command-R does (decision 0019).
    @Test(arguments: WindowState.allCases) func aClickStartsItsTakeInEachWindowState(state: WindowState) async throws {
        let package = try await timelinePackage(in: folder.url, tracks: 1, seconds: 20, audio: true, device: "duo")
        let (model, studio, window, view) = try await openLanes(app, package)
        studio.environment = hal.environment
        model.attention = ConsentAttention(isActive: { true }, request: { 0 }, cancel: { _ in })
        model.notice = AgentTakeNotice(authorize: {}, post: { _, _, _, _ in }, remove: { _ in })
        model.agentRecord.clickDelay = .zero
        let hold = Gate()
        defer { hold.open() }
        studio.environment.exportChunk = { hold.waitOnce() }
        let prompts = holdPrompts(model, studio)
        defer { prompts.gate.open() }
        let started = try await startAtThePrompt(.click, model, prompts)
        var export: Task<Void, Never>?
        switch state {
        case .minimized:
            window.miniaturize(nil)
            await until("the window is minimized") { window.isMiniaturized }
        case .drag:
            await until("the sheet goes") { window.attachedSheet == nil }
            view.viewWillMove(toWindow: nil)
            view.lanes.mouseDown(with: try mouse(.leftMouseDown, NSPoint(x: 100, y: 20), in: view))
            try #require(view.gesture.isActive, "a lane gesture")
        case .export:
            let source = try #require(model.source(of: .session, in: studio))
            let out = folder.url.appending(path: "mix.wav")
            let target = ExportTarget(url: out, options: ExportWindowTests.options, confirmed: nil)
            export = Task { await model.run(source, target, studio) }
            await until("the export runs") { studio.exportProgress != nil }
        }

        prompts.gate.open()
        await until("the start does not go on") { studio.isStarting || model.consent == nil }
        hold.open()

        let answer = await started.value
        #expect(studio.transport == .recording(take: 1), "\(state) dropped the take: \(String(describing: answer))")
        #expect(model.consentExpired == nil && model.alert == nil)
        await export?.value
        _ = view.cancelGesture()
        await model.stop()
        await model.close()
    }

    /// The sheet of a request that ended still goes away at the next call of the agent. No dialog waits
    /// then, so an edit and an export run. A second request cannot use that sheet: it waits its turn.
    @Test(arguments: [false, true]) func aCallAfterTheConsentSheetSeesNoDialog(expired: Bool) async throws {
        let (model, _) = try await window()
        var (causes, attached): ([AgentBusy?], Bool) = ([], false)
        // The end of a request calls `cancel` in the turn that ends it, before SwiftUI removes the sheet.
        model.attention = ConsentAttention(
            isActive: { false }, request: { 5 },
            cancel: { [weak model] _ in
                causes = [model?.sheetCause, model?.dialogCause]
                attached = model?.window?.attachedSheet != nil
            })
        let gate = AsyncGate()
        defer { gate.open() }
        model.consentWait = { _ in await gate.wait() }
        let answer = ask(model)
        _ = try await sheet(model)
        #expect(app.agentTargets().first?.busy == .asking && app.agentTargets().first?.sheetCause() == .asking)

        if expired {
            gate.open()
        } else {
            await model.answerConsent(record: false)
            let next = await model.askRecord(
                RecordRequest(armed: ["t1"], timed: .open(.seconds(30)), playhead: nil), agent: agent)
            #expect(next == .busy(.asking), "\(next)")
        }

        #expect(await answer.value == (expired ? .noAnswer : .declined))
        #expect(attached, "the sheet went before the request ended")
        #expect(causes == [nil, nil], "\(causes)")
        await model.close()
    }

    /// C8: while a request waits, agent edits are busy and Command-R is off.
    @Test func editWhileAskingIsBusy() async throws {
        let (model, studio) = try await window()
        model.armed = ["t1"]
        #expect(model.canRecord)
        let answer = ask(model)
        _ = try await sheet(model)
        let target = try #require(app.agentTargets().first { $0.studio === studio })
        #expect(target.busy == .asking)
        #expect(!model.canRecord, "Command-R is off")
        await model.answerConsent(record: false)
        #expect(await answer.value == .declined)
        #expect(app.agentTargets().first { $0.studio === studio }?.busy == nil)
        await model.close()
    }

    /// C10: a start error gives the CLI text and the window alert, as Command-R does.
    @Test func startErrorReplies() async throws {
        let (model, studio) = try await window()
        studio.environment.microphoneAccess = { .denied }
        let answer = ask(model)
        try click(record: true, in: try await sheet(model))
        #expect(await answer.value == .refused(.microphoneAccess(.denied)))
        #expect(model.alert == .microphone(.denied))
        #expect(studio.transport == .idle)
        model.alert = nil
        await until("the alert goes") { model.window?.attachedSheet == nil }

        studio.environment.microphoneAccess = { nil }
        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.setRoute(.device(uid: "gone", channels: .mono(1)), track: "t1")
        }
        let missing = ask(model)
        try click(record: true, in: try await sheet(model))
        #expect(await missing.value == .refused(.deviceMissing("t1")))
        #expect(model.alert == .error(.deviceMissing("t1")))
        await model.close()
    }

    // MARK: C9

    /// C9: the take stops when its length ends, and finalizes. A gate holds the timer of the
    /// length, so no wall clock races the checks. The stop is at the take start + the length +
    /// 250 ms for the frames in flight (`duo` has no input latency).
    @Test func takeStopsAfterSeconds() async throws {
        let (model, studio) = try await window()
        let gate = AsyncGate()
        defer { gate.open() }
        let stop = OSAllocatedUnfairLock<UInt64?>(initialState: nil)
        studio.environment.takeStop = { host, _ in
            stop.withLock { $0 = host }
            await gate.wait()
        }
        let answer = ask(model, seconds: 0.5)
        try click(record: true, in: try await sheet(model))
        #expect(await answer.value == .started(take: 1, tracks: ["Host"], seconds: 0.5))
        let timer = try #require(studio.takeTimer)
        await gate.entered()
        let start = try #require(studio.session.recording?.takeStartHostTimeNanos)
        #expect(stop.withLock { $0 } == start + 750_000_000)
        #expect(studio.transport == .recording(take: 1), "the take runs until its length ends")

        gate.open()
        await timer.value

        #expect(studio.transport == .idle && studio.session.recording == nil)
        // The counting HAL writes no audio, so the take ends with no clip; the finalize ran.
        #expect(studio.lastTake?.take == 1, "take 1 finalized")
        await model.close()
    }

    /// C9: after a Stop of the user, the timer of the request does not stop the next take. The
    /// gate opens after take 2 starts.
    @Test func userStopKeepsTheNextTake() async throws {
        let (model, studio) = try await window()
        let gate = AsyncGate()
        defer { gate.open() }
        studio.environment.takeStop = { _, _ in await gate.wait() }
        let answer = ask(model, seconds: 1)
        try click(record: true, in: try await sheet(model))
        #expect(await answer.value == .started(take: 1, tracks: ["Host"], seconds: 1))
        let timer = try #require(studio.takeTimer)
        await gate.entered()
        await model.stop()
        await until("the take stops") { studio.transport == .idle }
        model.armed = ["t1"]
        await model.record()
        #expect(studio.transport == .recording(take: 2))

        gate.open()
        await timer.value

        #expect(studio.transport == .recording(take: 2), "the old timer did not stop take 2")
        await model.stop()
        await model.close()
    }

    // MARK: Decision 0050: C10, C11

    /// The free bytes that give `seconds` of a take on one mono track at 48 kHz.
    func freeBytes(forSeconds seconds: Double) -> Int64 { diskMargin + Int64(seconds * 48_000 * 7) }

    /// C10: during the free-space read, Command-R stays on and starts the take of the person;
    /// the agent gets the busy reply, and no sheet or grant take.
    @Test func personTakeDuringTheDiskRead() async throws {
        let (model, studio) = try await window()
        let gate = AsyncGate()
        defer { gate.open() }
        model.agentRecord.readRecordTime = { _, _ in
            await gate.wait()
            return .seconds(3600)
        }
        model.armed = ["t1"]
        let answer = ask(model)
        await gate.entered()
        #expect(model.consent?.phase == .checking)
        let target = try #require(app.agentTargets().first { $0.studio === studio })
        #expect(target.busy == .asking, "agent edits are busy during the check")
        #expect(model.canRecord, "Command-R and the Record menu item stay on")

        await model.record()
        gate.open()

        #expect(studio.transport == .recording(take: 1), "the take of the person starts")
        #expect(await answer.value == .busy(.task))
        #expect(model.consent == nil && model.window?.attachedSheet == nil && model.alert == nil)
        await model.stop()
        await model.close()
    }
}
