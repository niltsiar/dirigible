import AVFoundation
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// An edit or a prune of an archived package through the CLI and MCP (decision 0072, run criteria
/// C9, C10, and C21 (b) and (d)): the step converts each FLAC back to a WAV first, and a command
/// that writes nothing changes no file.
///
/// Fixture: track `t1` with the clips `A` and `B` on the 24-bit pool files `a.wav` and `b.wav`, and
/// with `unused`, the pool file `u.wav` that no clip uses. The package is archived in the test
/// process, so each pool file is a FLAC and `session.xml` has `archive="flac"`.
struct ArchiveCommandTests {
    let package: TemporaryPackage
    /// A copy of `a.wav` before the archive, outside the package.
    let copyOfA: URL
    var clips: URL { package.url.appending(path: clipsFolderName) }

    init() throws { try self.init(unused: false) }

    init(unused: Bool) throws {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        package = try TemporaryPackage(session)
        try FileManager.default.createDirectory(
            at: package.url.appending(path: clipsFolderName), withIntermediateDirectories: true)
        let names = unused ? ["a.wav", "b.wav", "u.wav"] : ["a.wav", "b.wav"]
        for (index, name) in names.enumerated() {
            try session.addFile(
                try Self.writeWAV(package.url.appending(path: "\(clipsFolderName)/\(name)"), seed: index))
        }
        try session.place(Clip(id: "A", file: "a.wav", start: 0, offset: 0, length: 30_000), on: "t1")
        try session.place(Clip(id: "B", file: "b.wav", start: 30_000, offset: 0, length: 30_000), on: "t1")
        try session.write(to: package.url)
        copyOfA = package.folder.appending(path: "a-copy.wav")
        try FileManager.default.copyItem(at: package.url.appending(path: "\(clipsFolderName)/a.wav"), to: copyOfA)
        let url = package.url
        _ = try archivePackage(&session, in: url) { session throws(SessionFileError) in
            try session.write(to: url)
            return url
        }
        try #require(try self.names().allSatisfy { $0.hasSuffix(".flac") })
        // The first edit makes the lock file (decision 0012).
        FileManager.default.createFile(atPath: url.appending(path: ".lock").path, contents: nil)
    }

    /// `frames` frames of mono noise from `seed`, 24-bit through the clip writer. Returns its entry.
    static func writeWAV(_ url: URL, seed: Int, frames: Int = 30_000) throws -> AudioFile {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        buffer.frameLength = AVAudioFrameCount(frames)
        var state = UInt64(seed + 1)
        for frame in 0..<frames {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            buffer.floatChannelData![0][frame] = Float(Int32(truncatingIfNeeded: state >> 40) - 8_388_608) / 8_388_608
        }
        let writer = try ClipWriter(url: url, file: url.lastPathComponent, format: format)
        try writer.write(buffer)
        try writer.close()
        return AudioFile(
            id: FileID(url.lastPathComponent), path: url.lastPathComponent, layout: .mono, length: Frames(frames))
    }

    func names() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: clips.path).sorted() }

    /// The edit is in the session, each pool file is a WAV, and `session.xml` has no attribute and
    /// the version of its other data.
    func expectUnarchived(marker: Bool = true) throws {
        #expect(try names() == ["a.wav", "b.wav"])
        let xml = String(decoding: try package.xml(), as: UTF8.self)
        #expect(!xml.contains("archive="), Comment(rawValue: xml))
        let version = try #require(try #/version="(\d+)"/#.firstMatch(in: xml)).output.1
        #expect(Int(version)! < archiveSessionVersion)
        if marker { #expect(try package.read().markers.values.map(\.name) == ["Note"]) }
    }

    /// C9 near input: a refused edit and the read commands change no file.
    @Test func aRefusedEditAndTheReadsChangeNoFile() async throws {
        let before = try snapshot(of: package)

        #expect(try await package.run("marker", "remove", "PKG", "none").status == 1)
        #expect(try await package.run("info", "PKG").status == 0)
        #expect(try await package.run("peaks", "PKG").status == 0)

        let changed = try changes(of: package, since: before)
        #expect(changed == [])
    }
}

/// C21 (b) and (d): a prune of an archived package moves WAVs, never a FLAC.
struct ArchivePruneCommandTests {
    let fixture: ArchiveCommandTests
    var package: TemporaryPackage { fixture.package }

    init() throws { fixture = try ArchiveCommandTests(unused: true) }

    /// Removes each Trash URL of the output lines (`<path>\t<bytes>\t<trash URL>`).
    func emptyTrash(_ stdout: String) {
        for line in stdout.split(separator: "\n") {
            let fields = line.split(separator: "\t")
            if fields.count == 3 { try? FileManager.default.removeItem(atPath: String(fields[2])) }
        }
    }

    /// C21 (b). The dry run lists `u.wav` with the bytes of its FLAC and changes no file. The prune
    /// unarchives first and moves the WAV. Fail value: the prune moves the FLAC of a scan made
    /// before the step.
    @Test func aPruneOfAnArchivedPackageMovesTheWAV() async throws {
        let flac = try Data(contentsOf: fixture.clips.appending(path: "u.flac"))
        let before = try snapshot(of: fixture.package)

        let listed = try await package.run("file", "prune", "PKG", "--dry-run")

        #expect(listed.stdout.contains("u.wav\t\(flac.count) bytes\n"), "\(listed)")
        let changed = try changes(of: fixture.package, since: before)
        #expect(changed == [], "the dry run changes no file")
        #expect(!listed.stderr.contains("unarchive: "))

        let pruned = try await package.run("file", "prune", "PKG")
        defer { emptyTrash(pruned.stdout) }

        #expect(pruned.status == 0, "\(pruned)")
        #expect(pruned.stderr.contains("unarchive: "), "\(pruned)")
        let moved = pruned.stdout.split(separator: "\n").map { $0.split(separator: "\t") }.filter { $0.count == 3 }
        #expect(moved.map { String($0[0]) } == ["u.wav"], "\(pruned)")
        #expect(moved.allSatisfy { $0[2].hasSuffix(".wav") }, "no FLAC goes to the Trash")
        try fixture.expectUnarchived(marker: false)
        #expect(try package.read().files["u.wav"] == nil)
    }

    /// C21 (b), the MCP tool: the same moves.
    @Test func aPruneToolOfAnArchivedPackageMovesTheWAV() async throws {
        let call = toolCall(1, "file_prune", ["package": package.path])

        let result = toolResult(answer(try await mcp([call]), id: 1))
        defer { emptyTrash(result.text) }

        #expect(!result.isError, "\(result)")
        #expect(result.text.hasPrefix("u.wav\t"), "\(result)")
        try fixture.expectUnarchived(marker: false)
    }
}
