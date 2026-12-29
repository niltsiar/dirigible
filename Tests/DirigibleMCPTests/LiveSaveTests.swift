import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio
@testable import DirigibleMCP

/// The replies of a window whose last save failed (decision 0046): the edit is in the window only,
/// and the agent reads that.
@MainActor
struct LiveSaveTests {
    let package: LivePackage
    let fails = OSAllocatedUnfairLock(initialState: true)

    init() throws {
        package = try LivePackage()
        try package.addTone()
    }

    /// The text of the save fault that the tests make.
    static func fault(_ package: LivePackage) -> String {
        "cannot write \(package.path)/session.xml (test): Input/output error."
    }

    static func note(_ package: LivePackage) -> String {
        "The last save failed: \(fault(package)) Until a save works, the changes are only in the open "
            + "window of Dirigible. Tell the user."
    }

    /// A studio whose saves fail while `fails` is true.
    func open() async throws -> Studio {
        let studio = try await package.open()
        let save = studio.environment.saveSession
        studio.environment.saveSession = { [fails] session, lock throws(SessionFileError) in
            if fails.withLock({ $0 }) { throw .writeFailed(step: "test", errno: EIO) }
            return try await save(session, lock)
        }
        return studio
    }

    func setMarker(_ id: String, _ socket: URL) async -> AgentBridge.Outcome {
        await send(socket, "marker_set", ["package": package.path, "id": id, "name": "Intro", "at": 4_800])
    }

    /// An edit replies before its save, so the text comes with the next edit and goes after a good save.
    /// Control: a read has no such text, also when the user edits the session during it.
    @Test func anEditAfterAFailedSaveSaysSo() async throws {
        let studio = try await open()
        let hold = Gate()
        defer { hold.open() }
        studio.environment.loudnessBlock = { hold.waitOnce() }
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }

        #expect(await setMarker("m1", folder.socket) == .reply(.result(text: "m1", isError: false)))
        await studio.serialized {}
        try #require(studio.saveError != nil)
        let (socket, path) = (folder.socket, package.path)
        async let measured = send(socket, "loudness", ["package": path])
        await until("the read does not hold") { hold.isHeld }
        try studio.edit(ripple: false) { s throws(SessionError) in try s.renameTrack("t2", to: "Bed") }
        hold.open()
        guard case .reply(.result(let line, isError: false)) = await measured else {
            Issue.record("the read failed")
            return
        }
        #expect(line.hasPrefix("c1\t") && !line.contains("The last save"), "\(line)")
        #expect(
            await setMarker("m2", folder.socket)
                == .reply(.result(text: "m2\n\(Self.note(package))", isError: false)))

        fails.withLock { $0 = false }
        _ = await setMarker("m3", folder.socket)
        await studio.serialized {}
        #expect(await setMarker("m4", folder.socket) == .reply(.result(text: "m4", isError: false)))
        await studio.settle()
        #expect(Set(try Session(contentsOf: package.url).markers.keys) == ["m1", "m2", "m3", "m4"])
    }

    enum Form: CaseIterable { case full, compact, overview }

    /// Each form of `session_info` stays one JSON object, and `notSaved` is its first key.
    @Test(arguments: Form.allCases) func infoSaysThatTheSessionIsNotSaved(form: Form) async throws {
        let studio = try await open()
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        func info() async throws -> (text: String, keys: [String: Any]) {
            let outcome = await send(
                folder.socket, "session_info", ["package": package.path, "compact": form == .compact])
            guard case .reply(.result(let text, isError: false)) = outcome else {
                Issue.record("\(outcome)")
                return ("", [:])
            }
            return (text, try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]))
        }
        try studio.edit(ripple: false) { s throws(SessionError) in
            for at in 0..<(form == .overview ? 1_000 : 1) {
                try s.setMarker(
                    Marker(id: MarkerID("m\(at)"), name: "Marker \(at)", position: Frames(at), kind: .marker))
            }
        }
        await studio.serialized {}

        let failed = try await info()
        #expect(failed.text.hasPrefix(#"{"notSaved":"#), "\(failed.text.prefix(200))")
        #expect(failed.keys["notSaved"] as? String == Self.fault(package))
        #expect(failed.keys["sampleRate"] as? Int == 48_000 && (failed.keys["note"] != nil) == (form == .overview))

        fails.withLock { $0 = false }
        try studio.edit(ripple: false) { s throws(SessionError) in try s.renameTrack("t2", to: "Bed") }
        await studio.serialized {}
        #expect(try await info().keys["notSaved"] == nil)
        await studio.settle()
    }
}
