import DirigibleCore
import Foundation
import Testing

/// C5 and C6: `dirigible model check <path>`, the helper of a model file check (decision 0065, D8).
struct ModelCommandTests {
    @Test func theSileroFileExits1() async throws {
        let silero = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../Support/Resources/ggml-silero-v6.2.0.bin")

        let result = try await dirigible("model", "check", silero.path)

        #expect(
            result
                == CLIResult(
                    status: 1, stdout: "",
                    stderr: "Error: The model file has a value that Dirigible cannot run: n_vocab 10.\n"))
    }

    /// The tiny-q5_1 fixture passes the parse and the trial.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func theTinyFixturePasses() async throws {
        let tiny = try #require(Self.tinyFixture, "no ggml-tiny-q5_1.bin: run scripts/fetch-whisper-test-model.sh")

        let result = try await dirigible("model", "check", tiny.path)

        #expect(
            result
                == CLIResult(
                    status: 0,
                    stdout: "sha256=818710568da3ca15689e31a743197b520007872ff9576237bda97bd1b469c3d7 audio_layers=4 "
                        + "text_layers=4 n_mels=80 multilingual=yes\n",
                    stderr: ""))
    }

    /// The handlers turn the abort of the debug abort point into exit 134 (128 + SIGABRT).
    @Test func anAbortInTheCommandIsExitStatus134() async throws {
        let folder = TestTemp.root.appending(path: "dirigible-run-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let process = childProcess(
            dirigibleBinary, ["model", "check", folder.appending(path: "any.bin").path], in: folder)
        process.environment?["DIRIGIBLE_MODEL_CHECK_ABORT"] = "1"
        process.standardError = FileHandle.nullDevice

        let output = folder.appending(path: "stdout")
        FileManager.default.createFile(atPath: output.path, contents: nil)
        let end = try await launch(process, output: output, errors: nil)

        #expect(!end.signaled && end.status == 134, "signaled \(end.signaled), status \(end.status)")
    }

    private static var tinyFixture: URL? {
        let file = TranscribeCommandTests.fetched.appending(path: "ggml-tiny-q5_1.bin")
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }
}
