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
}
