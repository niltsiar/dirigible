import AVFoundation
import DirigibleCore
import Foundation
import Testing

/// The range of `render` and `export` and of their tools (decision 0019): a `to` past the session
/// end is the session end, and a `from` at or after it is a usage error. The package of
/// `RenderCommandTests`: the session ends at 21 000.
struct ExportRangeTests {
    let package: TemporaryPackage

    init() throws { package = try RenderCommandTests().package }

    func out(_ name: String) -> URL { package.folder.appending(path: name) }

    /// The frame count of the header and the samples of a WAV or CAF file, which has data for each frame.
    func read(_ url: URL, sourceLocation: SourceLocation = #_sourceLocation) throws -> (frames: Int, samples: [Float]) {
        let buffer = try readBuffer(url, sourceLocation: sourceLocation)
        let frames = Int(try AVAudioFile(forReading: url).length)
        try #require(Int(buffer.frameLength) == frames, "the data is shorter", sourceLocation: sourceLocation)
        let channels = Int(buffer.format.channelCount)
        let samples = (0..<channels).flatMap {
            Array(UnsafeBufferPointer(start: buffer.floatChannelData![$0], count: frames))
        }
        return (frames, samples)
    }

    /// Nothing but the package is in the folder: no output file and no temporary file.
    func folderHoldsOnlyThePackage() throws -> Bool {
        try FileManager.default.contentsOfDirectory(atPath: package.folder.path) == ["Show.dirigible"]
    }

    @Test func renderCutsToAtTheSessionEnd() async throws {
        let past = try await package.run("render", "PKG", "--out", out("past.caf").path, "--to", "69000")
        let end = try await package.run("render", "PKG", "--out", out("end.caf").path, "--to", "21000")

        #expect(past == CLIResult(status: 0, stdout: "", stderr: ""))
        #expect(end == past)
        let (cut, whole) = (try read(out("past.caf")), try read(out("end.caf")))
        #expect(cut.frames == 21_000 && whole.frames == 21_000, "\(cut.frames) and \(whole.frames) frames")
        #expect(cut.samples == whole.samples, "the samples of the cut render")
    }

    @Test(arguments: ["69000", "1099511627777"])
    func exportCutsTo(to: String) async throws {
        let past = try await package.run("export", "PKG", "--out", out("past.wav").path, "--to", to)
        let end = try await package.run("export", "PKG", "--out", out("end.wav").path)

        #expect(past == CLIResult(status: 0, stdout: "", stderr: ""))
        #expect(end == past)
        let (cut, whole) = (try read(out("past.wav")), try read(out("end.wav")))
        #expect(cut.frames == 21_000, "\(cut.frames) frames")
        #expect(cut.samples == whole.samples, "the samples of the cut export")
    }

    /// Control: the last frame before the end stays in the file.
    @Test func aFromBeforeTheEndKeepsTheLastFrame() async throws {
        let result = try await package.run(
            "render", "PKG", "--out", out("last.caf").path, "--from", "20999", "--to", "69000")

        #expect(result == CLIResult(status: 0, stdout: "", stderr: ""))
        #expect(try read(out("last.caf")).frames == 1)
    }

    @Test(arguments: ["render", "export"], ["21000", "21001", "1099511627776"])
    func aFromAtOrAfterTheEndExitsSixtyFour(command: String, from: String) async throws {
        let file = out(command == "render" ? "x.caf" : "x.wav")

        let result = try await package.run(command, "PKG", "--out", file.path, "--from", from, "--to", "69000")

        #expect(result.status == 64 && result.stdout == "", "\(result)")
        #expect(result.stderr.hasPrefix("Error: --from must be before the session end, frame 21000.\n"), "\(result)")
        #expect(try folderHoldsOnlyThePackage())
    }

    /// A session with no audio has no frame before its end.
    @Test func aSessionWithNoAudioRefusesAnyRange() async throws {
        let empty = try TemporaryPackage(Session(sampleRate: 48_000))
        let file = empty.folder.appending(path: "x.caf")

        let result = try await empty.run("render", "PKG", "--out", file.path, "--to", "48000")

        #expect(result.status == 64 && result.stdout == "", "\(result)")
        #expect(result.stderr.hasPrefix("Error: --from must be before the session end, frame 0.\n"), "\(result)")
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    /// The tools give the text of the command and the same cut file.
    @Test(arguments: ["render", "export"], [69_000, (1 << 40) + 1])
    func theToolsCutTo(tool: String, to: Int) async throws {
        let name = tool == "render" ? "tool.caf" : "tool.wav"
        let run = try await package.run(tool, "PKG", "--out", out("cli-" + name).path, "--to", "\(to)")

        let answers = try await mcp([
            toolCall(1, tool, ["package": package.path, "out": out(name).path, "to": to])
        ])

        let expected = MCPExportToolTests.toolText(of: run)
        #expect(toolResult(answer(answers, id: 1)) == expected)
        #expect(expected == ("OK", false))
        let (tooled, commanded) = (try read(out(name)), try read(out("cli-" + name)))
        #expect(tooled.frames == 21_000 && tooled.samples == commanded.samples, "\(tooled.frames) frames")
    }

    @Test(arguments: ["render", "export"])
    func theToolsRefuseAFromAtTheEnd(tool: String) async throws {
        let name = tool == "render" ? "tool.caf" : "tool.wav"

        let answers = try await mcp([
            toolCall(1, tool, ["package": package.path, "out": out(name).path, "from": 21_000, "to": 69_000])
        ])

        #expect(
            toolResult(answer(answers, id: 1)) == ("from must be before the session end, frame 21000.", true))
        #expect(try folderHoldsOnlyThePackage())
    }
}
