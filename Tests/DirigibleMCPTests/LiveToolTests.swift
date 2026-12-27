import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleMCP

/// The tools on a package that the app has open (decision 0046, criteria C2 to C7 of run
/// 2026-10-12-mcp-in-app). Each call goes over a real socket.
@MainActor
struct LiveToolTests {
    let ok = AgentBridge.Outcome.reply(.result(text: "OK", isError: false))

    /// RR9: a live ripple delete of two ranges is one undo step. Control: two calls of one range
    /// each are two steps.
    @Test func severalRangesAreOneUndoStep() async throws {
        let package = try LivePackage()
        var file = try Session(contentsOf: package.url)
        for at in [20_000, 60_000, 100_000] {
            try file.setMarker(Marker(id: MarkerID("m\(at)"), name: "M", position: Frames(at), kind: .marker))
        }
        try file.write(to: package.url)
        let studio = try await package.open()
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        let (before, revision) = (studio.session, studio.sessionRevision)
        func cut(_ from: [Int], _ to: [Int]) async -> AgentBridge.Outcome {
            await send(folder.socket, "clip_ripple_delete", ["package": package.path, "from": from, "to": to])
        }

        #expect(await cut([10_000, 50_000], [30_000, 70_000]) == ok)
        #expect(studio.session.markers.values.map(\.position).sorted() == [10_000, 30_000, 60_000])
        #expect(studio.sessionRevision == revision + 1, "one call is one edit")
        try studio.undo()
        let undone = studio.session == before
        #expect(undone, "one undo gives back the session before the call")

        let twice = studio.sessionRevision
        #expect(await cut([50_000], [70_000]) == ok)
        #expect(await cut([10_000], [30_000]) == ok)
        #expect(studio.sessionRevision == twice + 2, "two calls are two edits")
        await studio.settle()
    }

    /// C5: the reads of a live call read the studio: a change that the autosave has not written
    /// yet shows at once.
    @Test func infoReadsTheStudio() async throws {
        let package = try LivePackage()
        let studio = try await package.open()
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        let (gate, held) = await holdWriteTurn(studio)
        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.renameTrack("t1", to: "Unsaved")
            var episode = session.episode
            try? episode.set(.title, text: "Pilot")
            session.setEpisode(episode)
        }

        let info = await send(folder.socket, "session_info", ["package": package.path])
        let compact = await send(folder.socket, "session_info", ["package": package.path, "compact": true])
        let episode = await send(folder.socket, "episode_get", ["package": package.path])
        let backups = await send(folder.socket, "backup_list", ["package": package.path])

        #expect(replyText(info).contains("\"Unsaved\""), "session_info: \(info)")
        #expect(replyText(compact).contains("\"Unsaved\"") && !replyText(compact).contains("\"files\""), "\(compact)")
        #expect(replyText(episode) == #"{"title":"Pilot"}"#)
        #expect(replyText(backups) == "No backups.")
        #expect(try Session(contentsOf: package.url).track("t1")?.name == "Host", "the autosave waits")
        gate.open()
        await held.value
        await studio.settle()
    }

    /// C12: a live `loudness` measures the session of the window. After an agent split, the new
    /// clip has a value while the autosave waits, so the files do not have it yet.
    @Test func liveLoudnessReadsTheWindowSession() async throws {
        let package = try LivePackage()
        try package.addTone()
        let studio = try await package.open()
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        let (gate, held) = await holdWriteTurn(studio)

        let split = await send(folder.socket, "clip_split", ["package": package.path, "clip": "c1", "at": 48_000])
        let right = replyText(split)
        let measured = await send(folder.socket, "loudness", ["package": package.path, "clips": [right]])

        #expect(
            replyText(measured).hasPrefix("\(right)\t") && replyText(measured).hasSuffix(" LUFS"),
            "the live loudness has no value of the new clip: \(measured)")
        let saved = try Session(contentsOf: package.url).tracks.flatMap(\.clips).map(\.id.rawValue)
        #expect(!saved.contains(right), "the autosave waits, so the files do not have the new clip")
        gate.open()
        await held.value
        await studio.settle()
    }

    /// C6: a path through a symlink, or with a trailing slash, runs live. A package that no
    /// window has gets "not open", and a studio of another package never runs the call.
    @Test func symlinkPathRunsLive() async throws {
        let package = try LivePackage()
        let other = try LivePackage(name: "Other")
        let studio = try await package.open()
        let otherStudio = try await other.open()
        let folder = try SocketFolder()
        let server = AgentServer(socket: folder.socket) {
            [AgentTarget(studio: otherStudio), AgentTarget(studio: studio)]
        }
        server.start()
        defer { server.stop() }
        let link = package.folder.appending(path: "Link.dirigible")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: package.url)
        let closed = try LivePackage(name: "Closed")

        let viaLink = await send(folder.socket, "track_rename", ["package": link.path, "track": "t1", "name": "A"])
        let withSlash = await send(
            folder.socket, "track_rename", ["package": package.path + "/", "track": "t2", "name": "B"])
        let notOpen = await send(folder.socket, "track_rename", ["package": closed.path, "track": "t1", "name": "C"])

        #expect(viaLink == ok, "C6: the symlink path did not run live")
        #expect(withSlash == ok, "C6: the path with a trailing slash did not run live")
        #expect(notOpen == .reply(.notOpen), "C6: a closed package did not get not open")
        #expect(studio.session.track("t1")?.name == "A")
        #expect(studio.session.track("t2")?.name == "B")
        #expect(otherStudio.session.track("t1")?.name == "Host", "the other studio did not change")
        #expect(try Session(contentsOf: closed.url).track("t1")?.name == "Host")
        await studio.settle()
        await otherStudio.settle()
    }

    /// C7: a call that copies a file into an open package is refused with the app text. So is
    /// `file_prune` (decision 0047): the app has the clipboard and the undo steps that keep files.
    @Test func fileToolsAreRefusedLive() async throws {
        let package = try LivePackage()
        let source = try LivePackage(name: "Source")
        let studio = try await package.open()
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        let before = studio.session
        let image = package.folder.appending(path: "art.png").path
        let refused = AgentBridge.Outcome.reply(
            .result(
                text: "\(package.path) is open in Dirigible. Do this in the app, or close the window.", isError: true))

        let calls: [(String, [String: any Sendable])] = [
            ("marker_set", ["package": package.path, "name": "A", "at": 0, "image": image]),
            ("episode_set", ["package": package.path, "artwork": image]),
            ("backup_revert", ["package": package.path, "name": "session-20261009T081530.250Z.xml"]),
            ("file_prune", ["package": package.path]),
            ("file_prune", ["package": package.path, "dry_run": true]),
            ("favorites_add", ["package": package.path, "name": "Sting", "clips": ["A"]]),
            (
                "clip_paste",
                [
                    "package": package.path, "from": 0, "to": 100, "track": ["t1"], "at": 0, "onto": ["t1"],
                    "source": source.path,
                ]
            ),
        ]
        for (tool, arguments) in calls {
            #expect(await send(folder.socket, tool, arguments) == refused, "\(tool)")
        }
        for tool in ["clip_replace", "clip_fill"] {
            let arguments: [String: any Sendable] = [
                "package": package.path, "from": 0, "to": 100, "track": ["t1"], "at": 0, "until": 100, "onto": ["t1"],
                "source": source.path,
            ]
            #expect(await send(folder.socket, tool, arguments) == refused, "L2 C12 \(tool)")
        }
        #expect(studio.session == before)
        await studio.settle()
    }
}

/// The text of a reply, or an empty text and an issue.
func replyText(_ outcome: AgentBridge.Outcome) -> String {
    guard case .reply(.result(let text, false)) = outcome else {
        Issue.record("not a result: \(outcome)")
        return ""
    }
    return text
}
