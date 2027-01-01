import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio
@testable import DirigibleMCP

/// `record` on a package that the app has open (decision 0048): the server gives the request and
/// the agent name to the window, and the window answer is the reply. Each call goes over a real
/// socket.
@MainActor
struct LiveRecordTests {
    /// The request reaches the `record` closure of the target with the agent name, and the answer
    /// is the reply.
    @Test func recordCallsTheWindow() async throws {
        let package = try LivePackage()
        let studio = try await package.open()
        var asked: [(RecordRequest, AgentName)] = []
        let (server, folder) = try liveServer(
            studio,
            record: { request, agent, _ in
                asked.append((request, agent))
                return .started(take: 3, tracks: ["Host"], seconds: 1.5)
            })
        defer { server.stop() }

        let outcome = await send(
            folder.socket, "record", ["package": package.path, "seconds": 1.5, "arm": ["t1"], "playhead": 480])

        let text =
            "Take 3 records on Host for 1.5 s. The user can stop it earlier. Read session_info: the take ended "
            + "when recording is gone. Then takeWarnings lists what went wrong, for example words that are missing."
        #expect(outcome == .reply(.result(text: text, isError: false)), "\(outcome)")
        #expect(asked.count == 1)
        #expect(asked.first?.0 == RecordRequest(armed: ["t1"], timed: .open(.seconds(1.5)), playhead: 480))
        #expect(asked.first?.1 == AgentName(title: "Test Agent", clientName: nil))
        await studio.settle()
    }

    /// Each form of a take reaches the window with its own default pre-roll. Only the reply of a take over a range names
    /// the old reading.
    @Test(
        arguments: [
            (["until": 144_000], .fixed(until: 144_000), 3),
            (["until": 144_000, "pre_roll": 0], .fixed(until: 144_000), nil),
            (["seconds": 4], .open(.seconds(4)), nil),
        ] as [([String: any Sendable], TimedTake, Int?)])
    func eachFormOfATake(arguments: [String: any Sendable], timed: TimedTake, preRoll: Int?) async throws {
        let package = try LivePackage()
        let studio = try await package.open()
        var asked: [RecordRequest] = []
        let (server, folder) = try liveServer(
            studio,
            record: { request, _, _ in
                asked.append(request)
                return .started(take: 1, tracks: ["Host"], seconds: 4)
            })
        defer { server.stop() }

        let outcome = await send(
            folder.socket, "record",
            arguments.merging(["package": package.path, "arm": ["t1"], "playhead": 96_000]) { $1 })

        #expect(asked == [RecordRequest(armed: ["t1"], timed: timed, playhead: 96_000, preRoll: preRoll)])
        guard case .reply(.result(let text, isError: false)) = outcome else {
            Issue.record("\(outcome)")
            return
        }
        #expect(text.contains(" When the range had audio, reading_list shows the old reading") == (timed.range != nil))
        await studio.settle()
    }

    /// The speech goes on after the end of the range. The reply of `record` came at the take start, so only
    /// `session_info` can say it.
    @Test func infoHasTheWarningsOfATakeOverARange() async throws {
        let package = try LivePackage()
        var session = try Session(contentsOf: package.url)
        try session.setRecording(
            Recording(
                take: 1, playheadFrame: 0, takeStartHostTimeNanos: takeStart, armedTracks: ["t1"],
                range: Recording.Range(end: 48_000, length: .fixed)))
        try session.write(to: package.url)
        try package.writeSegment(firstHost: takeStart, samples: quietTone(96_000))
        let studio = try await package.open()

        #expect(
            try await takeWarnings(studio, package) == [
                "the speech goes on after clip \"take1-1-1\", which ends at frame 48000, so its last words can be "
                    + "missing. Listen to the end of the clip. To get the words, record again with a later --until."
            ])
        await studio.settle()
    }

    /// Each warning of the window has its line.
    @Test func infoHasEachWarningOfTheLastTake() async throws {
        let package = try LivePackage()
        try package.writeSegment()
        let studio = try await package.open()
        #expect(try await takeWarnings(studio, package) == ["Capture/take1-1-1.caf is not on the timeline."])

        studio.lastTake = TakeResult(
            take: 1, end: .diskLow, gaps: ["t1": .deviceLost, "t2": .writeFailed], droppedFrames: ["t1": 512],
            silent: ["t2": "Zoom"], noSignal: ["t1"], lateStarts: ["t2"], secondCopy: .incomplete(nil, .full))

        #expect(
            try await takeWarnings(studio, package) == [
                "Capture/take1-1-1.caf is not on the timeline.",
                "the take stopped early because the disk is almost full.",
                "track \"t1\" lost its device during the take.", "track \"t2\" had a write error during the take.",
                "track \"t1\" lost 512 frames in the take.",
                "track \"t2\" got only silence from Zoom; check System Audio Recording in Privacy & Security.",
                "track \"t1\" got no signal; check the microphone.",
                "track \"t2\" started recording late, so the start of the take is missing from it.",
                "the second copy is not complete: its disk is full.",
            ])
        await studio.settle()
    }

    @Test func infoSaysThatTheTakeIsPending() async throws {
        let package = try LivePackage()
        try package.addPendingTake()
        let studio = try await package.open(pending: 1)

        let lines = try await takeWarnings(studio, package)

        #expect(lines?.first?.hasSuffix(" The take is still pending.") == true, "\(lines ?? [])")
        await studio.settle()
    }

    /// The `takeWarnings` of `session_info` on the open window of `studio`.
    private func takeWarnings(_ studio: Studio, _ package: LivePackage) async throws -> [String]? {
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        let outcome = await send(folder.socket, "session_info", ["package": package.path])
        guard case .reply(.result(let text, isError: false)) = outcome else {
            Issue.record("\(outcome)")
            return nil
        }
        let info = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        #expect(info?["sampleRate"] as? Int == 48_000)
        return info?["takeWarnings"] as? [String]
    }

    /// A stop of the server cancels the running call in its own turn, so no edit and no take of the call can
    /// land after the switch.
    @Test func aStopCancelsTheRunningCallInItsTurn() async throws {
        let package = try LivePackage()
        let studio = try await package.open()
        let (gate, cancelled) = (EventGate(), OSAllocatedUnfairLock(initialState: false))
        let (server, folder) = try liveServer(
            studio,
            record: { _, _, _ in
                await withTaskCancellationHandler {
                    await gate.wait()
                } onCancel: {
                    cancelled.withLock { $0 = true }
                }
                return .ended
            })
        defer { gate.open() }
        let arguments: [String: any Sendable] = ["package": package.path, "seconds": 1.5, "arm": ["t1"]]
        let reply = Task { await send(folder.socket, "record", arguments) }
        await until("the call did not start") { gate.waiting }

        server.stop()

        #expect(cancelled.withLock { $0 }, "the call lives after the stop")
        gate.open()
        #expect(await reply.value == .reply(RecordAnswer.ended.reply(package: package.path)))
        await studio.settle()
    }

    /// At the reply limit, the take of a click can still come, and a take with no sheet does not stay.
    @Test func theRecordLimitNamesBothTakes() {
        #expect(
            limitMessage(tool: "record", seconds: 30)
                == "Dirigible sent nothing for 30 s. A take can still start after a Record click and a system prompt. "
                + "A take with no sheet does not stay: ask again. Tell the user to check the Dirigible window, and "
                + "read the session before you try again.")
    }
}
