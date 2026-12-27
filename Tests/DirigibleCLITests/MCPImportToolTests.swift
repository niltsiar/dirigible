import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio
@testable import DirigibleMCP

/// The `import` tool of `dirigible mcp` on the files (decision 0049). The package of
/// `ImportCommandTests`, track `T` (mono); the tool and the command each get their own copy.
struct MCPImportToolTests {
    /// A package and a source file `Intro.wav` of 1 s beside it.
    func fixture() throws -> (TemporaryPackage, URL) {
        let package = try ImportCommandTests.package()
        let source = package.folder.appending(path: "Intro.wav")
        try ImportCommandTests.write(source, .wav(.bits24), ImportCommandTests.quiet)
        return (package, source)
    }

    /// The names in `Clips/`.
    func clips(_ package: TemporaryPackage) -> [String] {
        DenoiseCommandTests.clips(package)
    }

    /// The six shape arguments give the clip of the six options of the command.
    @Test func theImportToolShapesTheClip() async throws {
        let ((cli, cliSource), (tool, toolSource)) = (try fixture(), try fixture())
        let options = [
            "--track", "T", "--id", "Sting", "--offset", "4800", "--length", "24000", "--db", "-3", "--fade-in",
            "480", "--fade-out", "960",
        ]
        let run = try await cli.run(["import", "PKG", cliSource.path] + options)
        let arguments: [String: Any] = [
            "package": tool.path, "file": toolSource.path, "track": "T", "id": "Sting", "offset": 4_800,
            "length": 24_000, "db": -3, "fade_in": 480, "fade_out": 960,
        ]
        let answers = try await mcp([toolCall(1, "import", arguments)])

        #expect(run == CLIResult(status: 0, stdout: "Sting\n", stderr: ""), "\(run)")
        #expect(toolResult(answer(answers, id: 1)) == ("Sting", false))
        #expect(try tool.xml() == cli.xml(), "the tool and the command wrote the same session")
        let clip = try #require(try tool.read().clip("Sting")?.clip)
        #expect([clip.offset, clip.length] == [4_800, 24_000] && clip.gain.dB == -3, "\(clip)")
        #expect(clip.fades == Fades(fadeIn: 480, fadeOut: 960) && clip.file == "Intro", "\(clip)")
    }

    /// A cancel after `importAudio` returns, on the files, removes the WAV of the
    /// stem; a file at `Clips/X.wav` keeps its bytes. The poll finds the cancel at the third read
    /// after the rename: two in `importAudio` with `db` (no level), then the one in `ImportWork`.
    @Test func aCancelledImportWithAnIDRemovesTheStemWAV() throws {
        let (package, source) = try fixture()
        let folder = package.url.appending(path: "Clips")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bytes = Data("not the import".utf8)
        try bytes.write(to: folder.appending(path: "X.wav"))
        let before = try package.xml()
        let wav = folder.appending(path: "Intro.wav").path
        let reads = OSAllocatedUnfairLock(initialState: 0)
        let control = CallControl(
            token: nil, interval: .zero, send: { _ in },
            poll: { _ in
                reads.withLock { count in
                    if FileManager.default.fileExists(atPath: wav) { count += 1 }
                    return count >= 3
                }
            }, step: {})
        let work = ImportWork(
            file: source.path, target: ImportTarget(track: "T", start: 0, clip: "X", gain: .zero), level: true)

        #expect(throws: ToolError.self) { try work.run(package.url, path: package.path, control: control) }

        #expect(reads.withLock { $0 } == 3, "the cancel came after the return of importAudio")
        #expect(clips(package) == ["X.wav"], "the cancel left \(clips(package))")
        #expect(FileManager.default.contents(atPath: folder.appending(path: "X.wav").path) == bytes)
        #expect(try package.xml() == before, "a cancelled import changed session.xml")
    }
}
