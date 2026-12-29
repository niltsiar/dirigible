import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleMCP

/// `dirigible episode tag` (decision 0045, criteria C10, C12, C13, and C15 of run complete-tags). The
/// session has the title "Episode", the show "The Show", and the number 12.
struct EpisodeTagCommandTests {
    let package: TemporaryPackage
    var mp3: URL { package.folder.appending(path: "show.mp3") }

    init() throws {
        var session = Session(sampleRate: 48_000)
        session.setEpisode(try Self.episode())
        package = try TemporaryPackage(session)
        try silentMP3.write(to: mp3)
    }

    static func episode() throws -> Episode {
        var episode = Episode()
        episode.title = try EpisodeLine("Episode")
        episode.show = try EpisodeLine("The Show")
        episode.number = try EpisodeNumber(12)
        return episode
    }

    static let id3v1 = Data("TAGOld".utf8) + Data(count: 122)
    static let ape = Data("APETAGEX".utf8) + Data([0xD0, 7, 0, 0, 32]) + Data(count: 19)

    /// An MP3 whose only frame is `id` with `body`: the title frame when the call names none.
    static func titled(_ body: [UInt8], version: ID3Version = .v3, id: String = "TIT2") throws -> Data {
        Data(try id3Tag([ID3Frame(id: id, body: body)], version: version)) + silentMP3
    }

    /// The texts of the MP3 at `url`, by frame ID.
    static func texts(_ url: URL) throws -> [String: String] {
        let bytes = [UInt8](try Data(contentsOf: url))
        let tag = try ID3FileTag(fileSize: bytes.count) { Array(bytes[$0..<($0 + $1)]) }
        let texts = tag.frames.filter { $0.id.hasPrefix("T") }.map { frame in
            (frame.id, frame.body.first.flatMap { id3Text(frame.body.dropFirst(), encoding: $0)?.text } ?? "")
        }
        return Dictionary(texts) { first, _ in first }
    }

    func tag(_ url: URL, _ options: String...) async throws -> CLIResult {
        try await package.run(["episode", "tag", "PKG", url.path] + options)
    }

    @Test func oneFileGetsItsOwnTitleAndTrackNumber() async throws {
        let date = {
            try FileManager.default.attributesOfItem(atPath: package.sessionXML.path)[.modificationDate] as? Date
        }
        let (xml, before) = (try package.xml(), try date())

        let result = try await tag(mp3, "--title", "Part 2", "--track-number", "2")

        #expect(result == CLIResult(status: 0, stdout: "", stderr: ""))
        let texts = try Self.texts(mp3)
        #expect([texts["TIT2"], texts["TRCK"], texts["TALB"]] == ["Part 2", "2", "The Show"], "\(texts)")
        #expect(try Data(contentsOf: mp3).suffix(silentMP3.count) == silentMP3, "the audio changed")
        #expect(try package.xml() == xml, "the command changed the session")
        #expect(try date() == before, "the command wrote the session again")
    }

    /// A refusal: the bytes of the file, the options, and the exit code with the start of its error line.
    struct Refusal: CustomTestStringConvertible {
        let name: String
        var bytes = silentMP3
        var options: [String] = []
        let status: Int32
        /// `PATH` is the path of the MP3.
        let error: String
        var testDescription: String { name }
    }

    @Test(arguments: [
        Refusal(name: "empty title", options: ["--title", " "], status: 64, error: "--title must not be empty."),
        Refusal(
            name: "number", options: ["--track-number", "0"], status: 64,
            error: "An episode or season number is from 1 to 99999, not 0."),
        Refusal(name: "text file", bytes: Data("Not audio".utf8), status: 1, error: "PATH is not an MP3 file."),
        Refusal(
            name: "version 2.2", bytes: Data("ID3".utf8) + Data([2, 0, 0, 0, 0, 0, 0]) + silentMP3, status: 1,
            error: "PATH has an ID3v2.2 tag. Dirigible reads versions 2.3 and 2.4."),
        Refusal(
            name: "damaged tag", bytes: Data("ID3".utf8) + Data([3, 0, 0, 0x7F, 0, 0, 0]) + silentMP3, status: 1,
            error: "The ID3 tag of PATH is damaged. The file did not change."),
    ])
    func theCommandRefusesTheCall(refusal: Refusal) async throws {
        try refusal.bytes.write(to: mp3)

        let result = try await package.run(["episode", "tag", "PKG", mp3.path] + refusal.options)

        #expect(result.status == refusal.status, "\(result)")
        #expect(result.stderr.hasPrefix("Error: \(refusal.error.replacing("PATH", with: mp3.path))\n"), "\(result)")
        #expect(try Data(contentsOf: mp3) == refusal.bytes, "the file changed")
    }

    /// The refusals that need another path or another session.
    @Test func theRefusalsOfTheCommand() async throws {
        let inside = package.url.appending(path: "inside.mp3")
        let link = package.folder.appending(path: "link.mp3")
        let missing = package.folder.appending(path: "missing.mp3")
        try silentMP3.write(to: inside)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: inside)

        let inPackage = try await tag(link)
        let notThere = try await tag(missing)
        try package.edit { session in
            var episode = session.episode
            episode.artwork = try ArtworkName("0B3C5B2E-6F1A-4D2B-9E57-1C8F2A9D4E60.jpg")
            session.setEpisode(episode)
        }
        let noArtwork = try await tag(mp3)
        try package.edit { $0.setEpisode(Episode()) }
        let noFields = try await tag(mp3)
        let titled = package.folder.appending(path: "titled.mp3")
        try silentMP3.write(to: titled)
        let onlyTitle = try await tag(titled, "--title", "Part 1")
        try FileManager.default.removeItem(at: package.sessionXML)
        let noPackage = try await tag(mp3)

        #expect(inPackage.status == 64 && inPackage.stderr.hasPrefix("Error: \(ExportText.insidePackageMessage)\n"))
        #expect(try Data(contentsOf: inside) == silentMP3, "a file of the package changed")
        #expect(notThere.status == 2)
        #expect(errorText(notThere) == "cannot write \(missing.path): No such file or directory.")
        #expect(noArtwork.status == 2 && errorText(noArtwork).hasPrefix("the artwork file "), "\(noArtwork)")
        #expect(noFields.status == 1)
        #expect(
            errorText(noFields)
                == "The episode has no fields to write. Set them with `dirigible episode set`, or give --title.")
        #expect(onlyTitle == CLIResult(status: 0, stdout: "", stderr: ""))
        #expect(try Self.texts(titled)["TIT2"] == "Part 1")
        #expect(noPackage.status == 2, "\(noPackage)")
        #expect(try Data(contentsOf: mp3) == silentMP3, "the file changed")
    }

    @Test func anOldEndTagGivesAWarning() async throws {
        try (silentMP3 + Self.ape + Self.id3v1).write(to: mp3)

        let result = try await tag(mp3)

        let lines = ["an ID3v1 tag", "an APE tag"].map {
            "Warning: \(mp3.path) also has \($0) at its end, with its old values. Dirigible did not change it.\n"
        }
        #expect(result == CLIResult(status: 0, stdout: "", stderr: lines.joined()))
    }

    /// The near cases give no line: the same title with the terminator that ffmpeg writes, a call with a
    /// title, and an episode with no title.
    @Test func aReplacedTitleGivesOneLine() async throws {
        try Self.titled([3] + Array("Part 1\nIntro".utf8), version: .v4).write(to: mp3)
        let replaced = try await tag(mp3)
        try Self.titled([9, 1, 2]).write(to: mp3)
        let unreadable = try await tag(mp3)
        try Self.titled([3] + Array("Episode".utf8) + [0], version: .v4).write(to: mp3)
        let same = try await tag(mp3)
        try Self.titled([0] + Array("Part 1".utf8)).write(to: mp3)
        let given = try await tag(mp3, "--title", "Part 2")
        try package.edit { session in
            var episode = session.episode
            episode.title = nil
            session.setEpisode(episode)
        }
        let untitled = try await tag(mp3)

        #expect(
            replaced.stderr == "Warning: the title of \(mp3.path) was \"Part 1 Intro\" and is now \"Episode\". "
                + "To set another title, run the command again with --title.\n")
        #expect(
            unreadable.stderr == "Warning: \(mp3.path) had a title that Dirigible could not read. "
                + "It is now \"Episode\".\n")
        let quiet = CLIResult(status: 0, stdout: "", stderr: "")
        #expect([same, given, untitled] == [quiet, quiet, quiet])
        #expect(try Self.texts(mp3)["TIT2"] == "Part 2", "an episode with no title keeps the title of the file")
    }

    /// The later runs on a part of a split episode. The near cases give no line: a file with the number of
    /// the episode, and a call with a number.
    @Test func aReplacedTrackNumberGivesOneLine() async throws {
        let first = try await tag(mp3, "--title", "Part 2", "--track-number", "2")
        let part = try await tag(mp3, "--title", "Part Two")
        let same = try await tag(mp3, "--title", "Part Two")
        try Self.titled([0] + Array("1/3".utf8), id: "TRCK").write(to: mp3)
        let count = try await tag(mp3)
        try Self.titled([9, 1, 2], id: "TRCK").write(to: mp3)
        let unreadable = try await tag(mp3)
        try Self.titled([0] + Array("1/3".utf8), id: "TRCK").write(to: mp3)
        let given = try await tag(mp3, "--track-number", "1")

        func line(_ old: String) -> String {
            "Warning: the track number of \(mp3.path) was \"\(old)\" and is now \"12\". "
                + "To set another track number, run the command again with --track-number.\n"
        }
        #expect(part.stderr == line("2"))
        #expect(count.stderr == line("1/3"))
        #expect(
            unreadable.stderr == "Warning: \(mp3.path) had a track number that Dirigible could not read. "
                + "It is now \"12\".\n")
        let quiet = CLIResult(status: 0, stdout: "", stderr: "")
        #expect([first, same, given] == [quiet, quiet, quiet])
        #expect(try Self.texts(mp3)["TRCK"] == "1")
    }

    @Test func aLinkStaysALink() async throws {
        let link = package.folder.appending(path: "link.mp3")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: mp3)

        let result = try await tag(link)

        #expect(result == CLIResult(status: 0, stdout: "", stderr: ""))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == mp3.path)
        #expect(try Self.texts(mp3)["TIT2"] == "Episode")
    }
}
