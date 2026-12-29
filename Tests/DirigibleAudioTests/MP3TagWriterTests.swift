import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The write of the episode tags to a finished MP3 (run complete-tags, criteria C7, C9 to C12). The
/// audio of each file is 1 s of LAME output, made in the test.
struct MP3TagWriterTests {
    let folder: TemporaryFolder
    let url: URL
    let audio: [UInt8]

    init() throws {
        folder = try TemporaryFolder()
        url = folder.url.appending(path: "show.mp3")
        audio = [UInt8](try Data(contentsOf: ID3TagTests().writeSine("audio.mp3", tag: [])))
    }

    /// Calls the writer. The default package throws, so an episode with no artwork must not ask for it.
    @discardableResult
    func tag(
        _ url: URL? = nil, with episode: Episode? = nil,
        package: () throws(SessionFileError) -> URL = { () throws(SessionFileError) -> URL in
            throw .readFailed(errno: ENOENT)
        }, isCancelled: () -> Bool = { false }, beforeMove: () -> Void = {}
    ) throws -> TagWriteReport {
        try writeTags(
            episode ?? ID3FileTagTests.episode(title: "New"), toMP3: url ?? self.url, package: package,
            isCancelled: isCancelled, beforeMove: beforeMove)
    }

    func inode(_ url: URL) throws -> ino_t { try #require(ConfirmedFile(at: url)).inode }

    func temporaryFiles() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.url.path).filter { $0.hasSuffix(".tmp") }
    }

    func expect(_ url: URL, holds bytes: [UInt8], inode: ino_t, _ comment: Comment) throws {
        let same = [UInt8](try Data(contentsOf: url)) == bytes
        #expect(same, "the bytes changed: \(comment)")
        #expect(try self.inode(url) == inode, comment)
        #expect(try temporaryFiles() == [], comment)
    }

    /// The first byte after the tag, from the size in its header. The new tag has no footer.
    static func tagEnd(_ bytes: [UInt8]) throws -> Int {
        try #require(bytes.count >= 10 && bytes[..<3] == [0x49, 0x44, 0x33], "the file starts with no tag")
        return 10 + bytes[6..<10].reduce(0) { $0 << 7 | Int($1) }
    }

    static let id3v1 = Array("TAGOld".utf8) + [UInt8](repeating: 0, count: 122)
    static let ape = Array("APETAGEX".utf8) + [0xD0, 7, 0, 0, 32] + [UInt8](repeating: 0, count: 19)

    enum Fixture: CaseIterable {
        case noTag, padding, footer, endTag, twoEndTags, zeros

        /// The bytes of the old tag, and those between it and the audio.
        var head: (tag: [UInt8], gap: [UInt8]) {
            let title = ID3FileTagTests.latin("TIT2", "Old")
            switch self {
            case .noTag, .endTag, .twoEndTags: return ([], [])
            case .padding:
                let padding = [UInt8](repeating: 0, count: 65_536)
                return (ID3FileTagTests.tag(ID3FileTagTests.bytes(title) + padding), [])
            case .footer:
                return (ID3FileTagTests.tag(ID3FileTagTests.bytes(title, version: 4), version: 4, flags: 0x10), [])
            case .zeros: return (ID3FileTagTests.tag(of: [title]), [UInt8](repeating: 0, count: 70_000))
            }
        }

        var tail: [UInt8] {
            switch self {
            case .noTag, .padding, .footer, .zeros: []
            case .endTag: MP3TagWriterTests.id3v1
            case .twoEndTags: MP3TagWriterTests.ape + MP3TagWriterTests.id3v1
            }
        }
    }

    @Test(arguments: Fixture.allCases)
    func theBytesAfterTheTagStay(fixture: Fixture) throws {
        let after = fixture.head.gap + audio + fixture.tail
        try Data(fixture.head.tag + after).write(to: url)

        try tag()

        let new = [UInt8](try Data(contentsOf: url))
        let end = try Self.tagEnd(new)
        let same = Array(new[end...]) == after
        #expect(same, "the bytes after the tag changed")
        #expect(try ID3FileTagTests.frames(Array(new[..<end])).frames.first?.id == "TIT2")
        #expect(try temporaryFiles() == [])
    }

    @Test func aTaggedFileDecodesToTheSameSamples() async throws {
        try Data(Fixture.padding.head.tag + audio).write(to: url)
        let before = try readAudio(url).samples

        try tag()

        let same = try readAudio(url).samples == before
        #expect(same && before.count == 96_000, "the samples changed")
        #expect(try await ID3TagTests.frames(url)["id3/TIT2"] == "New")
    }

    @Test func aFileThatIsNotAnMP3IsRefused() throws {
        let filler = [UInt8](repeating: 0x55, count: 4_000)
        let files: [(String, [UInt8])] = [
            ("a WAV", Array("RIFF".utf8) + [0, 1, 0, 0] + Array("WAVEfmt ".utf8) + filler),
            ("an M4A", [0, 0, 0, 0x1C] + Array("ftypM4A ".utf8) + filler),
            ("a text", Array("Notes of the episode".utf8)), ("an empty file", []),
            ("one MPEG header with other bytes after it", Array(audio[..<4]) + filler),
        ]
        for (name, bytes) in files {
            try Data(bytes).write(to: url)
            let inode = try inode(url)
            #expect(throws: TagWriteError.notMP3, "\(name)") { try tag() }
            try expect(url, holds: bytes, inode: inode, "\(name)")
        }
        let directory = folder.url.appending(path: "folder.mp3")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        #expect(throws: TagWriteError.notMP3, "a folder") { try tag(directory) }
        #expect(try temporaryFiles() == [])
    }

    /// C9. The artwork comes from the package.
    @Test func anMP3WithNoTagGetsTheTagOfAnExport() throws {
        let episode = try ID3FileTagTests.fullEpisode()
        let image = folder.url.appending(path: try #require(episode.artwork).path)
        try FileManager.default.createDirectory(
            at: image.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ID3FileTagTests.artwork.write(to: image)
        try Data(audio).write(to: url)
        let root = folder.url

        try tag(with: episode, package: { root })

        let same = [UInt8](try Data(contentsOf: url)) == (try id3Tag(episode, artwork: ID3FileTagTests.artwork)) + audio
        #expect(same, "the file is not the tag of an export and the audio")
    }

    enum Protection: CaseIterable {
        case readOnly, locked, denyDelete

        var refusals: Set<TagWriteError> {
            switch self {
            case .readOnly: [.file(errno: EACCES)]
            case .locked: [.file(errno: EPERM)]
            case .denyDelete: [.file(errno: EACCES), .file(errno: EPERM)]
            }
        }

        func set(_ on: Bool, _ url: URL) throws {
            switch self {
            case .readOnly: try #require(chmod(url.path, on ? 0o444 : 0o644) == 0)
            case .locked: try #require(chflags(url.path, on ? UInt32(UF_IMMUTABLE) : 0) == 0)
            case .denyDelete:
                let process = Process()
                process.executableURL = URL(filePath: "/bin/chmod")
                process.arguments = (on ? ["+a", "everyone deny delete"] : ["-N"]) + [url.path]
                try process.run()
                process.waitUntilExit()
                try #require(process.terminationStatus == 0)
            }
        }
    }

    @Test(arguments: Protection.allCases)
    func aReadOnlyAndALockedFileStay(protection: Protection) throws {
        try Data(audio).write(to: url)
        let inode = try inode(url)
        try protection.set(true, url)
        defer { try? protection.set(false, url) }

        let error = #expect(throws: TagWriteError.self) { try tag() }

        #expect(protection.refusals.contains(try #require(error)), "\(String(describing: error))")
        try expect(url, holds: audio, inode: inode, "\(protection)")
        try protection.set(false, url)
        try tag()
        #expect(try self.inode(url) != inode, "the file with no protection gets its tags")
    }

    @Test func aChangeDuringTheCopyIsRefused() throws {
        let other = folder.url.appending(path: "other.mp3")
        let url = url
        try Data(audio).write(to: url)
        var first = try inode(url)
        #expect(throws: TagWriteError.changed, "a byte more") {
            try tag(beforeMove: {
                let file = open(url.path, O_WRONLY | O_APPEND)
                #expect(Darwin.write(file, [1] as [UInt8], 1) == 1)
                close(file)
            })
        }
        try expect(url, holds: audio + [1], inode: first, "a byte more")

        try Data("another file".utf8).write(to: other)
        first = try inode(other)
        #expect(throws: TagWriteError.changed, "a new file at the path") {
            try tag(beforeMove: { #expect(rename(other.path, url.path) == 0) })
        }
        try expect(url, holds: Array("another file".utf8), inode: first, "a new file at the path")

        try Data(audio).write(to: url)
        first = try inode(url)
        #expect(throws: TagWriteError.changed, "a renamed file") {
            try tag(beforeMove: { #expect(rename(url.path, other.path) == 0) })
        }
        #expect(!FileManager.default.fileExists(atPath: url.path), "the old path stays empty")
        try expect(other, holds: audio, inode: first, "a renamed file")

        try tag(other, beforeMove: { #expect((try? Data(contentsOf: other))?.count == audio.count) })
        #expect(try inode(other) != first, "a file that is only read gets its tags")
    }

    /// The writer reads the cancel before the temporary file, before each of the two blocks, and before
    /// the rename.
    @Test(arguments: [1, 3, 4])
    func aCancelKeepsTheOldFile(call: Int) throws {
        let bytes = audio + [UInt8](repeating: 0x55, count: 1 << 20)
        try Data(bytes).write(to: url)
        let inode = try inode(url)
        var (calls, moves) = (0, 0)

        #expect(throws: TagWriteError.cancelled) {
            try tag(
                isCancelled: {
                    calls += 1
                    return calls == call
                }, beforeMove: { moves += 1 })
        }

        #expect(calls == call && moves == (call == 4 ? 1 : 0), "\(calls) reads, \(moves) moves")
        try expect(url, holds: bytes, inode: inode, "a cancel at read \(call)")
    }

    @Test func theModeTheAttributesAndTheCreationDateStay() throws {
        try Data(audio).write(to: url)
        let inode = try inode(url)
        // The file changed a day after its creation, so its two dates differ.
        let (made, changed) = (Date(timeIntervalSince1970: 1_700_000_000), Date(timeIntervalSince1970: 1_700_086_400))
        let name = "com.example.dirigible-test"
        try #require(setxattr(url.path, name, "blue", 4, 0, 0) == 0)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o640, .creationDate: made, .modificationDate: changed], ofItemAtPath: url.path)

        try tag()

        #expect(try self.inode(url) != inode, "the file is a new one")
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect(attributes[.posixPermissions] as? Int == 0o640)
        #expect(attributes[.creationDate] as? Date == made)
        #expect(try #require(attributes[.modificationDate] as? Date) > changed.addingTimeInterval(3_600))
        var value = [UInt8](repeating: 0, count: 8)
        let count = getxattr(url.path, name, &value, value.count, 0, 0)
        #expect(count == 4 && value.starts(with: "blue".utf8), "the attribute has \(count) bytes")
    }

    @Test func aLinkIsRefused() throws {
        try Data(audio).write(to: url)
        let inode = try inode(url)
        let link = folder.url.appending(path: "link.mp3")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)

        #expect(throws: TagWriteError.file(errno: ELOOP)) { try tag(link) }

        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == url.path)
        try expect(url, holds: audio, inode: inode, "the file of the link")
    }

    @Test func aDeadTemporaryFileGoes() throws {
        try Data(audio).write(to: url)
        let dead = folder.url.appending(path: ".show.mp3.\(UUID().uuidString).tmp")
        try Data().write(to: dead)
        let live = ".show.mp3.\(UUID().uuidString).tmp"
        let held = open(
            folder.url.appending(path: live).path, O_RDWR | O_CREAT | O_EXCL | O_EXLOCK | O_CLOEXEC, 0o644)
        try #require(held >= 0)
        defer { close(held) }

        try tag()

        #expect(try temporaryFiles() == [live])
    }

    @Test func theReportNamesTheEndTagsAndTheReplacedTitle() throws {
        let old = ID3FileTagTests.tag(of: [ID3FileTagTests.latin("TIT2", "Old")])
        let same = ID3FileTagTests.tag(of: [ID3FileTagTests.latin("TIT2", "New")])
        let files: [(bytes: [UInt8], report: TagWriteReport)] = [
            (old + audio, TagWriteReport(endTags: [], replacedTitles: ["Old"], replacedNumbers: [])),
            (same + audio + Self.id3v1, TagWriteReport(endTags: [.id3v1], replacedTitles: [], replacedNumbers: [])),
            (audio + Self.ape, TagWriteReport(endTags: [.ape], replacedTitles: [], replacedNumbers: [])),
            (
                audio + Self.ape + Self.id3v1,
                TagWriteReport(endTags: [.ape, .id3v1], replacedTitles: [], replacedNumbers: [])
            ),
        ]
        for file in files {
            try Data(file.bytes).write(to: url)
            #expect(try tag() == file.report)
        }
    }
}
