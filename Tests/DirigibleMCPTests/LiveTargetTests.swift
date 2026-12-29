import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleMCP

/// The window of an agent call when the package of the window moved on the disk (decision 0046): the
/// path of the call can hold another package.
@MainActor
struct LiveTargetTests {
    let package: LivePackage
    let ok = AgentBridge.Outcome.reply(.result(text: "OK", isError: false))

    init() throws { package = try LivePackage() }

    /// Renames the package with `rename(2)`, the call of a Finder rename, and gives the new URL.
    func rename() throws -> URL {
        let to = package.folder.appending(path: "Moved.dirigible")
        try #require(Darwin.rename(package.path, to.path) == 0)
        return to
    }

    /// Writes a package with track `t1` "Other" at the path of the open one, and gives its bytes.
    func writeOther(withLock: Bool) throws -> Data {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Other", layout: .mono)
        try FileManager.default.createDirectory(at: package.url, withIntermediateDirectories: true)
        try session.write(to: package.url)
        let lock = package.url.appending(path: ".lock")
        try? FileManager.default.removeItem(at: lock)
        if withLock { try Data().write(to: lock) }
        return try Data(contentsOf: package.url.appending(path: "session.xml"))
    }

    func renameTrack(_ path: String, _ socket: URL) async -> AgentBridge.Outcome {
        await send(socket, "track_rename", ["package": path, "track": "t1", "name": "Guest"])
    }

    @Test(arguments: [false, true]) func aNewPackageAtTheOldPathIsNotTheWindow(withLock: Bool) async throws {
        let studio = try await package.open()
        let before = studio.session
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        _ = try rename()
        _ = try writeOther(withLock: withLock)

        #expect(await renameTrack(package.path, folder.socket) == .reply(.notOpen))

        #expect(studio.session == before, "the edit of another package ran in the window")
        await studio.settle()
    }

    @Test func theNewPathOfARenamedPackageIsTheWindow() async throws {
        let studio = try await package.open()
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        let moved = try rename()

        #expect(await renameTrack(moved.path, folder.socket) == ok)

        #expect(studio.session.track("t1")?.name == "Guest")
        await studio.settle()
        #expect(try Session(contentsOf: moved).track("t1")?.name == "Guest")
    }

    /// The package of the window is gone, and its path has another one. An edit changes neither of
    /// them, and a read still gives the session of the window.
    @Test func aLockThatThrowsRefusesTheEdit() async throws {
        let studio = try await package.open()
        let before = studio.session
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        try FileManager.default.removeItem(at: package.url)
        let other = try writeOther(withLock: true)

        let refused = await renameTrack(package.path, folder.socket)
        let info = await send(folder.socket, "session_info", ["package": package.path])

        let text = SessionFileError.packageMoved.message(package: package.path)
        #expect(refused == .reply(.result(text: text, isError: true)), "\(refused)")
        #expect(studio.session == before)
        #expect(try Data(contentsOf: package.url.appending(path: "session.xml")) == other)
        guard case .reply(.result(let session, isError: false)) = info else {
            Issue.record("\(info)")
            return
        }
        #expect(session.contains("\"Host\"") && !session.contains("\"Other\""), "\(session)")
        await studio.settle()
    }

    /// A window with no lock cannot follow its package, so its path decides. The lock file that comes
    /// later gives the call an identity that the window does not have, as a volume with a new device
    /// number does.
    @Test func anUnlockedPackageKeepsItsWindow() async throws {
        let lock = package.url.appending(path: ".lock")
        try? FileManager.default.removeItem(at: lock)
        chmod(package.path, 0o555)
        defer { chmod(package.path, 0o755) }
        let studio = try await package.open()
        try #require(studio.identity == nil)
        chmod(package.path, 0o755)
        try Data().write(to: lock)
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }

        #expect(await renameTrack(package.path, folder.socket) == ok)

        #expect(studio.session.track("t1")?.name == "Guest")
        await studio.settle()
    }
}
