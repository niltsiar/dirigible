import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleMCP

/// The `export` and `render` tools of `dirigible mcp` on the files (decision 0049). The package of
/// `ExportCommandTests`: track `t1` with `f1.wav` at frames 1000..<21 000, and track `t2`, empty.
struct MCPExportToolTests {
    let package: TemporaryPackage

    init() throws {
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "f1", path: "f1.wav", layout: .mono, length: 20_000))
        try session.addFile(AudioFile(id: "gone", path: "gone.wav", layout: .mono, length: 20_000))
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.addTrack("t2", name: "Guest", layout: .mono)
        try session.place(Clip(id: "c1", file: "f1", start: 1000, offset: 0, length: 20_000), on: "t1")
        package = try TemporaryPackage(session)
        try RenderCommandTests.writeWAV(package.url.appending(path: "Clips/f1.wav"), frames: 20_000)
    }

    func out(_ name: String) -> String { package.folder.appending(path: name).path }

    /// The names in the folder of the package, other than the package.
    func outputs() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: package.folder.path).filter { !$0.hasSuffix(".dirigible") }
    }

    /// The tool text of a CLI run: the first error line with no "Error: ", with the tool name of
    /// each option (`allow_missing` for `--allow-missing`), or the stdout lines and then the
    /// stderr lines, or "OK" when the run printed nothing.
    static func toolText(of run: CLIResult) -> (text: String, isError: Bool) {
        guard run.status == 0 else {
            let first = run.stderr.split(separator: "\n").first.map(String.init) ?? ""
            let text = String(first.dropFirst("Error: ".count))
            return (text.replacing(/--([a-z][a-z-]*)/) { $0.1.replacing("-", with: "_") }, true)
        }
        let lines = (run.stdout + run.stderr).split(separator: "\n").map(String.init)
        return (lines.isEmpty ? "OK" : lines.joined(separator: "\n"), false)
    }

    /// C19: an output in the package is refused, also with `replace`, and the take stays.
    @Test func anExportIntoThePackageIsRefused() async throws {
        let take = package.url.appending(path: "Clips/f1.wav")
        let before = try Data(contentsOf: take)
        let answers = try await mcp([
            toolCall(1, "export", ["package": package.path, "out": take.path, "replace": true]),
            toolCall(2, "render", ["package": package.path, "out": package.url.appending(path: "Clips/x.caf").path]),
        ])
        for id in [1, 2] {
            #expect(
                toolResult(answer(answers, id: id)) == ("The output file must be outside the session package.", true))
        }
        #expect(try Data(contentsOf: take) == before, "the take")
    }

    /// E11: `preset` writes one file for each preset, as `export --preset`: a path for each file, and the
    /// loudness line after a tab. The refusals have the texts of the command with the tool names.
    @Test func exportWithPresetsWritesTheSet() async throws {
        try package.edit { $0.setEpisode(try ExportCommandTests.titledEpisode()) }
        let set = out("Ep")
        try FileManager.default.createDirectory(atPath: out("Box"), withIntermediateDirectories: false)
        let answers = try await mcp([
            toolCall(1, "export", ["package": package.path, "out": set, "preset": ["master", "podcast"]]),
            toolCall(2, "export", ["package": package.path, "out": set, "preset": ["ghost"]]),
            toolCall(3, "export", ["package": package.path, "out": set, "preset": ["master"], "bits": 16]),
            toolCall(4, "export", ["package": package.path, "out": set + ".wav", "preset": ["master"]]),
            toolCall(5, "export", ["package": package.path, "out": set, "preset": []]),
            toolCall(6, "export", ["package": package.path, "out": out("Box") + "/", "preset": ["master"]]),
            toolCall(7, "export", ["package": package.path, "out": out("Box"), "preset": ["master"]]),
        ])

        let first = toolResult(answer(answers, id: 1))
        let lines = first.text.split(separator: "\n").map(String.init)
        #expect(!first.isError && lines.count == 2, "\(first)")
        #expect(lines.first == set + ".wav" && lines.last?.hasPrefix(set + ".mp3\tloudness -19.") == true, "\(lines)")
        #expect(try outputs().sorted() == ["Box", "Ep.mp3", "Ep.wav"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: out("Box")).isEmpty)
        let folder = "out is <folder>/<prefix> for the presets, so it must not end in / or name a folder."
        for id in [6, 7] { #expect(toolResult(answer(answers, id: id)) == (folder, true), "call \(id)") }
        #expect(toolResult(answer(answers, id: 2)) == ("The session has no preset ghost.", true))
        let sets = "preset sets the options of each file, so it cannot go with bits."
        #expect(toolResult(answer(answers, id: 3)) == (sets, true))
        let name =
            "out is the folder and the file name prefix of the presets, so it must not end in .wav, .m4a, .mp3, or .flac."
        #expect(toolResult(answer(answers, id: 4)) == (name, true))
        #expect(toolResult(answer(answers, id: 5)).isError, "an empty list of presets is a refused argument")
    }
}

/// The `split` argument of `export` (decision 0067, criterion C14): the chapters Intro at 0,
/// Interview at 8000, and Outro at 15 000 give `Ep-01-Intro`, `Ep-02-Interview`, and `Ep-03-Outro`.
extension MCPExportToolTests {
    func exported(_ names: [String]) -> [String] { names.map { out($0 + ".mp3") } }

    @Test func exportWithSplitWritesTheSet() async throws {
        try package.addChapters()

        let answers = try await mcp([
            toolCall(1, "export", ["package": package.path, "out": out("Ep.mp3"), "split": "chapters"])
        ])

        let names = ["Ep-01-Intro", "Ep-02-Interview", "Ep-03-Outro"]
        #expect(toolResult(answer(answers, id: 1)) == (exported(names).joined(separator: "\n"), false))
        #expect(try outputs().sorted() == names.map { $0 + ".mp3" })
    }
}
