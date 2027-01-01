import AppKit
import DirigibleCore
import DirigibleMCP
import Foundation
import Testing
import os

@testable import DirigibleApp
@testable import DirigibleAudio

/// An agent record request for a range of the timeline (criterion C16 of run 2026-12-31-record-over-range). The range
/// is from 2 s to 3 s, so its take records 3 s.
extension ConsentTests {
    private func askRange(
        _ model: SessionWindow, until end: Frames = 144_000, preRoll: Int? = nil, connection: AgentConnection? = nil
    ) -> Task<RecordAnswer, Never> {
        let request = RecordRequest(armed: ["t1"], timed: .fixed(until: end), playhead: 96_000, preRoll: preRoll)
        return Task { await model.askRecord(request, agent: agent, connection: connection) }
    }

    /// Puts a clip on `t1` from `start` to `end`.
    private func place(_ studio: Studio, from start: Frames, to end: Frames) throws {
        try studio.edit(ripple: false) { s throws(SessionError) in
            try s.addFile(AudioFile(id: "f", path: "f.wav", layout: .mono, length: end - start))
            try s.place(Clip(id: "c", file: "f", start: start, offset: 0, length: end - start), on: "t1")
        }
    }

    /// The microphone records 2 s after the range too.
    @Test func theSheetNamesEachSecondOfTheTake() async throws {
        let (model, studio) = try await window()
        try place(studio, from: 0, to: 480_000)
        let answer = askRange(model)
        _ = try await sheet(model)
        let consent = try #require(model.consent)
        let shown = ConsentSheet(model: model, consent: consent, sampleRate: 48_000)
        let table = try stringsTable("en")

        let message = shown.message(locale: Locale(identifier: "en_US")) { table[$0.rawValue] ?? $0.rawValue }

        #expect(
            message == "The take records on Host from 0:02 to 0:03, plus 2 seconds that it doesn't use. "
                + "Answer within 20 seconds.")
        #expect(consent.keepsOldAudio)
        await model.answerConsent(record: false)
        #expect(await answer.value == .declined)
        await model.close()
    }

    /// Only audio between the two ends of the range is replaced: a track with none gets no line, and its take can get
    /// a window grant.
    @Test(
        arguments: [(0, 96_000, false), (0, 96_001, true), (143_999, 480_000, true), (144_000, 480_000, false)])
    func onlyAudioInTheRangeGivesALine(start: Int, end: Int, isOver: Bool) async throws {
        let (model, studio) = try await window()
        try place(studio, from: Frames(start), to: Frames(end))
        let answer = askRange(model, connection: Self.seven)
        _ = try await sheet(model)
        let consent = try #require(model.consent)

        #expect(consent.over.map(\.name) == (isOver ? ["Host"] : []))
        #expect(consent.keepsOldAudio == isOver && consent.offersGrant == !isOver)
        await model.answerConsent(record: false)
        #expect(await answer.value == .declined)
        await model.close()
    }

    /// The take has the range, and it stops at its length with the 2 s after the range, plus 250 ms for the frames in
    /// flight.
    @Test func theTakeOfTheSheetHasTheRange() async throws {
        let (model, studio) = try await window()
        let gate = AsyncGate()
        defer { gate.open() }
        let stop = OSAllocatedUnfairLock<UInt64?>(initialState: nil)
        studio.environment.takeStop = { host, _ in
            stop.withLock { $0 = host }
            await gate.wait()
        }
        let answer = askRange(model)
        try click(record: true, in: try await sheet(model))

        guard case .started(1, ["Host"], 3, _, _) = await answer.value else {
            Issue.record("no take of 3 s")
            return await model.close()
        }
        #expect(studio.session.recording?.range == Recording.Range(end: 144_000, length: .fixed))
        await gate.entered()
        let start = try #require(studio.session.recording?.takeStartHostTimeNanos)
        #expect(stop.withLock { $0 } == start + 3_250_000_000)
        await model.stop()
        await model.close()
    }

    /// Audio that comes into the range behind the sheet starts no take: the sheet did not name it. Control: audio from
    /// the end of the range on.
    @Test(arguments: [96_000, 144_000] as [Frames]) func newAudioInTheRangeStartsNoTake(at start: Frames) async throws {
        let (model, studio) = try await window()
        let prompts = holdPrompts(model, studio)
        defer { prompts.gate.open() }
        let answer = askRange(model)
        try click(record: true, in: try await sheet(model))
        await until("the prompt does not show") { prompts.asks == 1 }

        try place(studio, from: start, to: start + 48_000)
        prompts.gate.open()

        let value = await answer.value
        if start == 96_000 {
            #expect(value == .grantChanged, "\(value)")
            #expect(studio.transport == .idle)
        } else {
            #expect(value.isStarted, "\(value)")
            await model.stop()
        }
        await model.close()
    }

    /// The take stops before the later audio, so it replaces nothing and uses 3 s of the grant.
    @Test func aGrantCoversARangeBeforeOtherAudio() async throws {
        let (model, studio) = try await window()
        try await giveGrant(model, studio)
        try place(studio, from: 144_000, to: 480_000)

        let answer = await askRange(model, connection: Self.seven).value

        #expect(isGrantTake(answer), "\(answer)")
        #expect(studio.session.recording?.range == Recording.Range(end: 144_000, length: .fixed))
        #expect(model.agentRecord.grant?.secondsLeft == 7197.0)
        await model.stop()
        await model.close()
    }

    /// The command checks the length with the sample rate of the session, so the window does too. The refusal comes
    /// before the pre-roll plays, and no sheet shows.
    @Test func aRangeOfMoreThan24HoursShowsNoSheet() async throws {
        let (model, studio) = try await window()

        let answer = await askRange(model, until: 4_147_200_001, preRoll: 2).value

        #expect(try replyText(answer, isError: true).contains("a take is 24 h or less"), "\(answer)")
        #expect(model.consent == nil && model.agentRecord.asks.isEmpty && studio.transport == .idle)
        await model.close()
    }
}
