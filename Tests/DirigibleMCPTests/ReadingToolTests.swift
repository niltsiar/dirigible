import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore
@testable import DirigibleMCP

/// The reading tools on a package that the app has open (decision 0090, C23): each edit is one undo step of the window,
/// and `reading_list` reads the session of the window.
@MainActor
struct ReadingToolTests {
    /// Reading 2 of the passage "talk" plays at 48 000 to 96 000 on t1, and reading 1 has half its length. With a clip
    /// of t2 in that range, only `keep_time` changes the reading.
    private static func plant(in session: inout Session) throws(SessionError) {
        try session.addFile(AudioFile(id: "f", path: "f.wav", layout: .mono, length: 480_000))
        let short = Clip(id: "short", file: "f", start: 0, offset: 0, length: 24_000)
        let long = Clip(id: "long", file: "f", start: 0, offset: 48_000, length: 48_000)
        var placed = long
        placed.start = 48_000
        placed.link = PassageLink(passage: "talk", position: 0)
        try session.place(placed, on: "t1")
        try session.place(Clip(id: "V", file: "f", start: 48_000, offset: 0, length: 48_000), on: "t2")
        session.passages = [
            try Passage(
                id: "talk", layout: .mono, playing: 2,
                readings: [
                    Reading(number: 1, length: 24_000, clips: [short]),
                    Reading(number: 2, length: 48_000, clips: [long]),
                ], files: session.files)
        ]
    }

    @Test func eachReadingCallIsOneUndoStepAndTheListReadsTheWindow() async throws {
        let package = try LivePackage()
        let studio = try await package.open()
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        try studio.edit(ripple: false) { session throws(SessionError) in try Self.plant(in: &session) }
        func call(_ tool: String, _ arguments: [String: any Sendable]) async -> AgentBridge.Outcome {
            await send(folder.socket, tool, arguments.merging(["package": package.path]) { $1 })
        }

        let list = await call("reading_list", [:])
        let lines = "passage talk track t1 from 48000 to 96000\nreading 1 length 24000\nreading 2 length 48000 plays"
        #expect(replyText(list) == lines)

        let before = studio.session
        let refused = await call("reading_use", ["passage": "talk", "number": 1])
        guard case .reply(.result(let text, true)) = refused else {
            Issue.record("not refused: \(refused)")
            return
        }
        #expect(text.contains("track \"t2\"") && text.contains("keep_time"), "\(text)")
        #expect(studio.session == before)

        let steps: [(String, [String: any Sendable], String)] = [
            (
                "reading_use", ["passage": "talk", "number": 1, "keep_time": true],
                "Reading 1 of passage \"talk\" plays now.\nNo other audio moved."
            ), ("reading_remove", ["passage": "talk", "number": 2], "OK"),
        ]
        for (tool, arguments, reply) in steps {
            let (session, revision) = (studio.session, studio.sessionRevision)
            let outcome = await call(tool, arguments)
            #expect(replyText(outcome) == reply)
            #expect(studio.sessionRevision == revision + 1, "one \(tool) call is one edit")
            try studio.undo()
            #expect(studio.session == session, "one undo gives back the session before \(tool)")
            try studio.redo()
        }
        #expect(studio.session.passages.isEmpty && studio.session.clip("short")?.clip.start == 48_000)
        await studio.settle()
    }
}
