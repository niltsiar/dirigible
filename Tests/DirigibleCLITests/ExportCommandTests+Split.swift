import AVFoundation
import DirigibleCore
import Foundation
import Testing

extension TemporaryPackage {
    /// The chapters Intro at frame 0, Interview at 8000, and Outro at 15 000.
    func addChapters() throws {
        try edit { session in
            try session.setMarker(Marker(id: "a", name: "Intro", position: 0, kind: .chapter))
            try session.setMarker(Marker(id: "b", name: "Interview", position: 8000, kind: .chapter))
            try session.setMarker(Marker(id: "c", name: "Outro", position: 15_000, kind: .chapter))
        }
    }
}

/// `dirigible export --split` (decision 0067, criteria C9, C12, and C13). The package of
/// `ExportCommandTests` with `addChapters`, so the prefix `Ep` gives `Ep-01-Intro`,
/// `Ep-02-Interview`, and `Ep-03-Outro`.
extension ExportCommandTests {
    static let partNames = ["Ep-01-Intro", "Ep-02-Interview", "Ep-03-Outro"]

    /// The names in the folder of the package, sorted.
    func names() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: package.folder.path).sorted()
    }

    func paths(_ names: [String], _ pathExtension: String) -> [String] {
        names.map { out("\($0).\(pathExtension)").path }
    }

    @Test func splitChaptersWritesOneFileForEachChapter() async throws {
        try package.addChapters()

        let result = try await package.run("export", "PKG", "--out", out("Ep.mp3").path, "--split", "chapters")

        let lines = paths(Self.partNames, "mp3").map { $0 + "\n" }.joined()
        #expect(result == CLIResult(status: 0, stdout: lines, stderr: ""), "\(result)")
        #expect(try names() == Self.partNames.map { $0 + ".mp3" } + ["Show.dirigible"], "no prefix file, no temp file")
        for name in Self.partNames {
            let file = try AVAudioFile(forReading: out(name + ".mp3"))
            #expect(file.length > 0, "\(name)")
        }
    }

    @Test func anExistingPartFileExitsTwoAndWritesNothing() async throws {
        try package.addChapters()
        let old = out("Ep-02-Interview.mp3")
        try Data("keep".utf8).write(to: old)

        let result = try await package.run("export", "PKG", "--out", out("Ep.mp3").path, "--split", "chapters")

        let text = "Error: 1 file exists: \(old.path). Use --replace to replace it.\n"
        #expect(result == CLIResult(status: 2, stdout: "", stderr: text), "\(result)")
        #expect(try names() == ["Ep-02-Interview.mp3", "Show.dirigible"])
        #expect(try Data(contentsOf: old) == Data("keep".utf8))
    }

    @Test func replaceTakesEachExistingFile() async throws {
        try package.addChapters()
        let old = [out("Ep-02-Interview.mp3"), out("Ep-03-Outro.mp3")]
        for file in old { try Data("old".utf8).write(to: file) }
        try Data("prefix".utf8).write(to: out("Ep.mp3"))

        let refused = try await package.run("export", "PKG", "--out", out("Ep.mp3").path, "--split", "chapters")
        #expect(refused.status == 2 && refused.stderr.contains(old[0].path) && refused.stderr.contains(old[1].path))
        #expect(try names() == ["Ep-02-Interview.mp3", "Ep-03-Outro.mp3", "Ep.mp3", "Show.dirigible"])

        let result = try await package.run(
            "export", "PKG", "--out", out("Ep.mp3").path, "--split", "chapters", "--replace")

        #expect(result.status == 0 && result.stdout.split(separator: "\n").count == 3, "\(result)")
        for file in old { #expect(try AVAudioFile(forReading: file).length > 0, "\(file.lastPathComponent)") }
        #expect(try Data(contentsOf: out("Ep.mp3")) == Data("prefix".utf8), "the prefix file is never written")
        #expect(try package.temporaryFiles() == [])
    }

    /// C12: file `gone` is missing in part 3 only. The set stops before part 1 is on disk.
    @Test func aMissingFileInPartThreeRefusesBeforePartOne() async throws {
        try package.addChapters()
        try package.edit { session in
            try session.place(Clip(id: "c2", file: "gone", start: 15_000, offset: 0, length: 5000), on: "t2")
        }

        let result = try await package.run("export", "PKG", "--out", out("Ep.mp3").path, "--split", "chapters")

        #expect(result.status == 2 && result.stdout == "", "\(result)")
        #expect(result.stderr.hasPrefix("Error: file gone "), "\(result.stderr)")
        #expect(try names() == ["Show.dirigible"], "a part was written before the refusal")

        let allowed = try await package.run(
            "export", "PKG", "--out", out("Ep.mp3").path, "--split", "chapters", "--allow-missing")
        #expect(allowed.status == 0 && allowed.stderr.hasPrefix("Warning: file gone "), "\(allowed)")
    }

    /// C13: each line has the loudness line of its file. Chapters at 5 s and 12 s of 20 s at -30 dBFS.
    @Test func withLoudnessEachLineHasTheLoudnessOfItsFile() async throws {
        let package = try ExportLoudnessCommandTests.package(dBFS: -30)
        try package.edit { session in
            try session.setMarker(Marker(id: "a", name: "One", position: 0, kind: .chapter))
            try session.setMarker(Marker(id: "b", name: "Two", position: 240_000, kind: .chapter))
            try session.setMarker(Marker(id: "c", name: "Three", position: 576_000, kind: .chapter))
        }
        let prefix = package.folder.appending(path: "Ep.wav")

        let result = try await package.run(
            "export", "PKG", "--out", prefix.path, "--split", "chapters", "--loudness", "podcast")

        #expect(result.status == 0 && result.stderr == "", "\(result)")
        let lines = result.stdout.split(separator: "\n").map(String.init)
        try #require(lines.count == 3, "\(result)")
        for (line, name) in zip(lines, ["Ep-01-One", "Ep-02-Two", "Ep-03-Three"]) {
            let file = package.folder.appending(path: name + ".wav")
            let parts = line.split(separator: "\t").map(String.init)
            try #require(parts.count == 2 && parts[0] == file.path, "\(line)")
            #expect(parts[1].hasPrefix("loudness -16.0 LUFS"), "\(line)")
            let back = try ExportLoudnessCommandTests.loudness(file)?.value ?? .nan
            #expect(abs(back - -16) <= 0.1, "\(name): \(back) LUFS")
        }
    }

    /// C13, H1: Control-C during part 3 of 5. Parts 1 and 2 stay and print; the stop line names
    /// the three parts not written; exit 130. Parts 1 and 2 are 1 s; part 3 is 240 s of MP3.
    @Test func controlCDuringPartThreePrintsTheWrittenFilesAndTheStopLine() async throws {
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "f1", path: "f1.wav", layout: .mono, length: 11_760_000))
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.place(Clip(id: "c1", file: "f1", start: 0, offset: 0, length: 11_760_000), on: "t1")
        for (index, second) in [0, 1, 2, 242, 243].enumerated() {
            try session.setMarker(
                Marker(
                    id: MarkerID("m\(index)"), name: "Part\(index + 1)", position: Frames(second * 48_000),
                    kind: .chapter))
        }
        session.setEpisode(try Self.titledEpisode())
        let package = try TemporaryPackage(session)
        try LoudnessCommandTests.writeWAV(
            package.url.appending(path: "Clips/f1.wav"), seconds: 245, channels: 1, dBFS: -30)
        let logs = TestTemp.root.appending(path: "dirigible-split-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: logs) }
        let (stdout, stderr) = (logs.appending(path: "stdout"), logs.appending(path: "stderr"))
        let prefix = package.folder.appending(path: "Ep.mp3")
        let pid = try spawnDirigible(
            "export", package.path, "--out", prefix.path, "--split", "chapters", output: (stdout, stderr))
        var status: Int32 = 0
        defer {
            if waitpid(pid, &status, WNOHANG) == 0 {
                kill(pid, SIGKILL)
                waitpid(pid, &status, 0)
            }
        }
        let folder = package.folder
        let sent = try await send(SIGINT, to: pid, watching: folder, message: "part 3 starts") {
            let items = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            return items.contains { $0.hasPrefix(".Ep-03") } && items.contains { $0.hasPrefix("Ep-02-") }
        }
        guard sent, await waitForExit(pid, &status, "the export stops") else { return }

        #expect(status >> 8 == 128 + SIGINT && status & 0x7f == 0, "wait status \(status)")
        func path(_ name: String) -> String { package.folder.appending(path: name).path }
        let written = ["Ep-01-Part1.mp3", "Ep-02-Part2.mp3"].map { path($0) + "\n" }.joined()
        #expect(try String(contentsOf: stdout, encoding: .utf8) == written)
        let remaining = ["Ep-03-Part3.mp3", "Ep-04-Part4.mp3", "Ep-05-Part5.mp3"].map { path($0) }.joined(
            separator: ", ")
        let line = "Stopped: 3 files were not written: \(remaining). An existing file at each path did not change.\n"
        #expect(try String(contentsOf: stderr, encoding: .utf8) == line)
        let left = try FileManager.default.contentsOfDirectory(atPath: package.folder.path).sorted()
        #expect(left == ["Ep-01-Part1.mp3", "Ep-02-Part2.mp3", "Show.dirigible"], "\(left)")
    }

    /// With no `--split`, a package with chapters writes the one file.
    @Test func noSplitKeepsTheOutputOfToday() async throws {
        try package.addChapters()

        let result = try await package.run("export", "PKG", "--out", out("Ep.mp3").path)

        #expect(result == CLIResult(status: 0, stdout: "", stderr: ""), "\(result)")
        #expect(try names() == ["Ep.mp3", "Show.dirigible"])
    }
}
