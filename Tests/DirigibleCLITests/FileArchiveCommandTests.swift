import CryptoKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleMCP

/// `dirigible file archive`, `dirigible file unarchive`, and their MCP tools (decision 0072, run
/// criteria C2, C6, C10, C11, C12, C13, and C16).
///
/// Fixture: track `t1` with the clips `A` (cut at frame 10,000, with an envelope) and `B` (with a
/// gain) on the 24-bit pool files `a.wav` and `b.wav`, the pool file `c.wav` that no clip uses, a
/// bin, a chapter marker, two backups, a transcript file, a sidecar, an anchor, a kept CAF, and an
/// artwork file. No file is a clone.
struct FileArchiveCommandTests {
    let package: TemporaryPackage
    var clips: URL { package.url.appending(path: clipsFolderName) }

    init() throws {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        package = try TemporaryPackage(session)
        try FileManager.default.createDirectory(at: clips, withIntermediateDirectories: true)
        for (index, name) in ["a.wav", "b.wav", "c.wav"].enumerated() {
            try session.addFile(try ArchiveCommandTests.writeWAV(clips.appending(path: name), seed: index))
        }
        try session.place(Clip(id: "A", file: "a.wav", start: 0, offset: 0, length: 30_000), on: "t1")
        try session.place(Clip(id: "B", file: "b.wav", start: 30_000, offset: 0, length: 30_000), on: "t1")
        _ = try session.split("A", at: 10_000)
        try session.setEnvelope([Frames(5_000): try #require(Gain(dB: -6))], clip: "A")
        try session.setGain(try #require(Gain(dB: -3)), clip: "B")
        try session.setMarker(Marker(id: "m", name: "Intro", position: 1_000, kind: .chapter))
        _ = try session.addBin("bin1", named: "Keep")
        try session.write(to: package.url)
        let xml = try package.xml()
        for (path, data) in [
            "\(backupsFolderName)/session-20260101T000000.000Z.xml": xml,
            "\(backupsFolderName)/session-20260102T000000.000Z.xml": xml,
            "Transcripts/words.json": Data("{}".utf8),
            "\(captureFolderName)/take2-1-1.sidecar": Data("a sidecar".utf8),
            "\(captureFolderName)/take2.anchor": Data("an anchor".utf8),
            "\(captureFolderName)/take2-1-1.caf": Data("a kept CAF".utf8),
            "Artwork/cover.png": Data("a cover".utf8),
        ] {
            let url = package.url.appending(path: path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        // The first command makes the lock file (decision 0012).
        FileManager.default.createFile(atPath: package.url.appending(path: ".lock").path, contents: nil)
    }

    func names() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: clips.path).sorted() }

    /// The SHA-256 of each file in the folders that the jobs never change, by relative path.
    func otherFiles() throws -> [String: String] {
        var hashes: [String: String] = [:]
        for folder in [backupsFolderName, "Transcripts", captureFolderName, "Artwork"] {
            for name in try FileManager.default.contentsOfDirectory(atPath: package.url.appending(path: folder).path) {
                let data = try Data(contentsOf: package.url.appending(path: "\(folder)/\(name)"))
                hashes["\(folder)/\(name)"] = SHA256.hash(data: data).description
            }
        }
        return hashes
    }

    /// C2. Fail value: `file archive` is no command.
    @Test func anArchiveRoundTripKeepsThePackage() async throws {
        let (xml, others) = (try package.xml(), try otherFiles())
        let info = try await package.run("info", "PKG", "--json")

        let archived = try await package.run("file", "archive", "PKG")

        #expect(archived.status == 0, "\(archived)")
        #expect(try names() == ["a.flac", "b.flac", "c.flac"])
        let unarchived = try await package.run("file", "unarchive", "PKG")

        #expect(unarchived.status == 0, "\(unarchived)")
        #expect(try names() == ["a.wav", "b.wav", "c.wav"])
        #expect(try package.xml() == xml)
        #expect(try otherFiles() == others)
        let infoAfter = try await package.run("info", "PKG", "--json")
        #expect(infoAfter.stdout == info.stdout && info.status == 0)
    }

    /// A write that the file size limit cuts short, as `aShortMP3WriteFailsTheExport`. The limit of
    /// 40 blocks of 1024 bytes is over `session.xml` and under the first block of the new clip file,
    /// so the write of the second block gives EFBIG. The job stops with it, and the clip is not damaged.
    @Test(arguments: ["archive", "unarchive"]) func aWriteFaultStopsTheJob(direction: String) async throws {
        let archived = direction == "unarchive"
        var session = Session(sampleRate: 48_000)
        let long = try TemporaryPackage(session)
        let clips = long.url.appending(path: clipsFolderName)
        try FileManager.default.createDirectory(at: clips, withIntermediateDirectories: true)
        try session.addFile(try ArchiveCommandTests.writeWAV(clips.appending(path: "a.wav"), seed: 0, frames: 70_000))
        try session.write(to: long.url)
        if archived { #expect(try await long.run("file", "archive", "PKG").status == 0) }
        let source = archived ? "a.flac" : "a.wav"
        let bytes = try Data(contentsOf: clips.appending(path: source))

        let result = try await dirigible(
            shell: #"trap "" XFSZ; ulimit -f 40; exec "$1" file "$2" "$3""#, "sh", dirigibleBinary.path, direction,
            long.path)

        #expect(result.status == 2 && result.stderr.contains(String(cString: strerror(EFBIG))), "\(result)")
        #expect(!(result.stdout + result.stderr).contains("damaged"), "\(result)")
        #expect(try FileManager.default.contentsOfDirectory(atPath: clips.path) == [source])
        #expect((try? Data(contentsOf: clips.appending(path: source))) == bytes, "the source stays")
        #expect(String(decoding: try long.xml(), as: UTF8.self).contains(#"archive="flac""#) == archived)
    }

    /// C6, the MCP tools: `file_archive`, then `file_unarchive`; `info` then has no `archive:` line.
    @Test func theArchiveToolsGiveTheSameState() async throws {
        let archived = toolResult(
            answer(try await mcp([toolCall(1, "file_archive", ["package": package.path])]), id: 1))

        #expect(!archived.isError, "\(archived)")
        #expect(try names() == ["a.flac", "b.flac", "c.flac"])
        #expect(String(decoding: try package.xml(), as: UTF8.self).contains(#"archive="flac""#))
        let unarchived = toolResult(
            answer(try await mcp([toolCall(1, "file_unarchive", ["package": package.path])]), id: 1))

        #expect(!unarchived.isError, "\(unarchived)")
        #expect(try names() == ["a.wav", "b.wav", "c.wav"])
        let info = try await package.run("info", "PKG")
        #expect(!info.stdout.contains("archive:"), "\(info)")
    }
}

/// C6 and C10 on an archived package: the near inputs, the repairs, and a damaged FLAC.
struct FileUnarchiveCommandTests {
    let fixture: ArchiveCommandTests
    var package: TemporaryPackage { fixture.package }

    init() throws { fixture = try ArchiveCommandTests() }

    /// C6 near inputs: an archive of an archived package, and an unarchive of a working package,
    /// change no file.
    @Test func aJobWithNothingToConvertChangesNoFile() async throws {
        let before = try snapshot(of: fixture.package)

        let archived = try await package.run("file", "archive", "PKG")

        #expect(archived.status == 0, "\(archived)")
        #expect(try changes(of: fixture.package, since: before) == [])
        let unarchived = try await package.run("file", "unarchive", "PKG")
        #expect(unarchived.status == 0, "\(unarchived)")
        let working = try snapshot(of: fixture.package)

        let again = try await package.run("file", "unarchive", "PKG")

        #expect(again.status == 0 && again.stderr == "", "\(again)")
        #expect(try changes(of: fixture.package, since: working) == [])
    }

    /// C6 repair: no attribute and every pool file a FLAC; then the attribute and every pool file a WAV.
    @Test func anUnarchiveRepairsAMixedState() async throws {
        try package.edit { $0.archive = nil }

        let result = try await package.run("file", "unarchive", "PKG")

        #expect(result.status == 0, "\(result)")
        try fixture.expectUnarchived(marker: false)
        try package.edit { $0.archive = .flac }

        let again = try await package.run("file", "unarchive", "PKG")

        #expect(again.status == 0, "\(again)")
        try fixture.expectUnarchived(marker: false)
    }

    /// C10 CLI part: a FLAC cut to half its bytes stays, with one line, exit 1, and a tool error;
    /// the whole FLAC converts. Fail value: exit 0 with no line.
    @Test func aDamagedFLACStaysWithOneLine() async throws {
        let flac = fixture.clips.appending(path: "b.flac")
        let data = try Data(contentsOf: flac)
        try data.prefix(data.count / 2).write(to: flac)

        let result = try await package.run("file", "unarchive", "PKG")

        #expect(result.status == 1, "\(result)")
        let lines = result.stderr.split(separator: "\n").filter { $0.contains("damaged, kept as FLAC: ") }
        #expect(lines.count == 1, "\(result)")
        #expect(
            lines.first?.contains("Clips/b.flac, ") == true
                && lines.first?.hasSuffix(" of 30000 frames decoded") == true)
        #expect(try fixture.names() == ["a.wav", "b.flac"])
        #expect(!String(decoding: try package.xml(), as: UTF8.self).contains("archive="))

        let tool = toolResult(
            answer(try await mcp([toolCall(1, "file_unarchive", ["package": package.path])]), id: 1))
        #expect(tool.isError && tool.text.contains("damaged, kept as FLAC: Clips/b.flac, "), "\(tool)")
    }

    /// C21 (d): a revert to a backup with no entry for `u.wav` unarchives first, so the prune
    /// finds its WAV as a stray file, no FLAC stays, and no backup holds the archived file.
    @Test func aRevertOfAnArchivedPackageLeavesAStrayWAV() async throws {
        let unused = try ArchiveCommandTests(unused: true)
        var older = try unused.package.read()
        try older.removeFile("u.wav")
        older.archive = nil
        let copy = unused.package.folder.appending(path: "Older.dirigible")
        try older.write(to: copy)
        let backups = unused.package.url.appending(path: backupsFolderName)
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        let name = "session-20260101T000000.000Z.xml"
        try FileManager.default.copyItem(at: copy.appending(path: "session.xml"), to: backups.appending(path: name))

        let reverted = try await unused.package.run("backup", "revert", "PKG", "--name", name)
        let listed = try await unused.package.run("file", "prune", "PKG", "--dry-run")

        #expect(reverted.status == 0, "\(reverted)")
        #expect(try unused.names() == ["a.wav", "b.wav", "u.wav"])
        #expect(listed.stdout.hasPrefix("u.wav\t"), "\(listed)")
        for file in try FileManager.default.contentsOfDirectory(atPath: backups.path) {
            let text = String(decoding: try Data(contentsOf: backups.appending(path: file)), as: UTF8.self)
            #expect(!text.contains(#"archive="flac""#), "\(file)")
        }
    }
}

/// Each regular file of `package` by its relative path, with its bytes and its modification time.
func snapshot(of package: TemporaryPackage) throws -> [String: Data] {
    var files: [String: Data] = [:]
    let enumerator = FileManager.default.enumerator(atPath: package.url.path)
    while let path = enumerator?.nextObject() as? String {
        let url = package.url.appending(path: path)
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey])
        guard values.isRegularFile == true else { continue }
        files[path] =
            try Data(contentsOf: url) + Data("\(values.contentModificationDate?.timeIntervalSince1970 ?? 0)".utf8)
    }
    return files
}

/// The relative paths that `package` adds, removes, or changes since the snapshot `before`, sorted.
func changes(of package: TemporaryPackage, since before: [String: Data]) throws -> [String] {
    let now = try snapshot(of: package)
    return Set(before.keys).union(now.keys).filter { before[$0] != now[$0] }.sorted()
}
