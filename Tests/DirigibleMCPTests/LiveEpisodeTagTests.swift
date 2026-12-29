import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio
@testable import DirigibleMCP

/// `episode_tag` on a package that the app has open (criteria C12, C14, and C16 of run complete-tags).
/// The session has the title "Saved".
@MainActor
struct LiveEpisodeTagTests {
    let package: LivePackage
    var mp3: URL { package.folder.appending(path: "show.mp3") }
    var arguments: [String: String] { ["package": package.path, "path": mp3.path] }
    let ok = AgentBridge.Outcome.reply(.result(text: "OK", isError: false))

    init() throws {
        package = try LivePackage()
        var session = try Session(contentsOf: package.url)
        session.setEpisode(try Self.episode("Saved"))
        try session.write(to: package.url)
        try silentMP3.write(to: mp3)
    }

    static func episode(_ title: String) throws -> Episode {
        var episode = Episode()
        episode.title = try EpisodeLine(title)
        return episode
    }

    /// The bytes of the MP3 after a write of the tags of `episode`.
    func tagged(_ episode: Episode) throws -> Data {
        let url = package.folder.appending(path: "expected.mp3")
        try silentMP3.write(to: url)
        let folder = package.url
        _ = try writeTags(
            episode, toMP3: url, package: { () throws(SessionFileError) -> URL in folder }, isCancelled: { false })
        return try Data(contentsOf: url)
    }

    /// The write turn is held, so the files do not have the new title and number. The number replaces the one
    /// of the MP3, and the reply says it.
    @Test func anOpenWindowGivesItsUnsavedEpisode() async throws {
        let studio = try await package.open()
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        let (gate, held) = await holdWriteTurn(studio)
        defer { gate.open() }
        var unsaved = try Self.episode("Unsaved")
        unsaved.number = try EpisodeNumber(12)
        let number = ID3Frame(id: "TRCK", body: [0] + Array("1/3".utf8))
        try (Data(id3Tag([number], version: .v3)) + silentMP3).write(to: mp3)
        try studio.edit(ripple: false) { session throws(SessionError) in session.setEpisode(unsaved) }
        let revision = studio.sessionRevision

        let outcome = await send(folder.socket, "episode_tag", arguments)

        let line =
            "Warning: the track number of \(mp3.path) was \"1/3\" and is now \"12\". To set another track number, "
            + "call the tool again with track_number."
        #expect(outcome == .reply(.result(text: line, isError: false)), "\(outcome)")
        #expect(try Data(contentsOf: mp3) == tagged(unsaved))
        #expect(studio.sessionRevision == revision, "a tag write is no edit")
        #expect(try Session(contentsOf: package.url).episode.title?.text == "Saved", "the autosave waits")
        gate.open()
        await held.value
        await studio.settle()
    }

    enum Stop: CaseIterable {
        case take, close, server

        var text: String {
            switch self {
            case .take: "Dirigible stopped the tag write for a take. The file did not change."
            case .close: "The session window closed, so the tag write stopped. The file did not change."
            case .server: "Dirigible stopped its agent server, so the tag write stopped. The file did not change."
            }
        }
    }

    @Test(arguments: Stop.allCases) func aStoppedTagWriteNamesItsCause(stop: Stop) async throws {
        let hold = Gate()
        defer { hold.open() }
        let studio = try await package.open()
        studio.environment.exportChunk = { hold.waitOnce() }
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        let (socket, arguments) = (folder.socket, arguments)
        let call = Task { await send(socket, "episode_tag", arguments) }
        await until("the write does not hold") { hold.isHeld }

        let end = Task {
            switch stop {
            case .take: await studio.endExport(.take)
            case .close: await studio.settle()
            case .server: server.stop()
            }
        }
        await until("the stop did not reach the write") {
            stop == .server ? server.state == .off && !server.draining : studio.exportStop != nil
        }
        hold.open()
        await end.value
        let outcome = await call.value

        #expect(outcome == .reply(.result(text: stop.text, isError: true)), "\(outcome)")
        #expect(try Data(contentsOf: mp3) == silentMP3, "a stopped write changed the file")
        if stop != .close { await studio.settle() }
    }

    /// The link and the MP3 are in two folders. The disk check of a take in another window asks for the
    /// volume of the folder of the MP3. A second call during the write is busy.
    @Test func theJobHasTheFileOfTheLink() async throws {
        let links = package.folder.appending(path: "Links")
        try FileManager.default.createDirectory(at: links, withIntermediateDirectories: true)
        let link = links.appending(path: "link.mp3")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: mp3)
        let real = try #require(try package.folder.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath)
        let hold = Gate()
        defer { hold.open() }
        let studio = try await package.open()
        studio.environment.exportChunk = { hold.waitOnce() }
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        let (socket, arguments) = (folder.socket, ["package": package.path, "path": link.path])
        let call = Task { await send(socket, "episode_tag", arguments) }
        await until("the write does not hold") { hold.isHeld }

        let otherPackage = try LivePackage(name: "Other")
        let other = try await otherPackage.open()
        other.otherStudios = { [studio] }
        let asked = OSAllocatedUnfairLock(initialState: [String]())
        other.environment.onVolume = { url, _ in
            asked.withLock { $0.append(url.path) }
            return false
        }
        _ = await other.endOtherExports(onVolumeOf: other.lock)
        let second = await send(socket, "episode_tag", arguments)
        hold.open()
        let outcome = await call.value

        #expect(asked.withLock { $0 } == [real])
        #expect(second == .reply(.result(text: AgentBusy.task.message(package: package.path), isError: true)))
        #expect(outcome == ok, "\(outcome)")
        #expect(try Data(contentsOf: mp3) == tagged(Self.episode("Saved")))
        await other.settle()
        await studio.settle()
    }

    /// The server reads the dialog before the resolve and after it. The near case has no dialog.
    @Test(arguments: [true, false]) func aSheetThatOpensDuringTheResolveIsBusy(opens: Bool) async throws {
        let studio = try await package.open()
        let reads = OSAllocatedUnfairLock(initialState: 0)
        let (server, folder) = try liveServer(studio) {
            reads.withLock {
                $0 += 1
                return opens && $0 >= 2 ? .dialog : nil
            }
        }
        defer { server.stop() }
        let file = ConfirmedFile(at: mp3)

        let outcome = await send(folder.socket, "episode_tag", arguments)

        #expect(reads.withLock { $0 } == 2)
        #expect(studio.exportJob == nil, "the job slot is not free")
        if opens {
            #expect(outcome == .reply(.result(text: AgentBusy.dialog.message(package: package.path), isError: true)))
            #expect(try Data(contentsOf: mp3) == silentMP3)
            #expect(ConfirmedFile(at: mp3) == file, "the file is another one")
        } else {
            #expect(outcome == ok, "\(outcome)")
            #expect(try Data(contentsOf: mp3) == tagged(Self.episode("Saved")))
        }
        await studio.settle()
    }
}
