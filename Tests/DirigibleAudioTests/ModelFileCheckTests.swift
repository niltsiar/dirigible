import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// C7, C8, C9, and C25 (f): the app side of a model file check (decision 0065, D8), with stub
/// helpers. The model file is the text "abc", whose SHA-256 the stubs print.
struct ModelFileCheckTests {
    static let abc = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    static let facts = WhisperModelFacts(audioLayers: 4, textLayers: 4, melCount: 80, isMultilingual: true)
    static let passLine = "sha256=\(abc) audio_layers=4 text_layers=4 n_mels=80 multilingual=yes"

    let folder: TemporaryFolder
    let model: URL

    init() throws {
        folder = try TemporaryFolder()
        model = folder.url.appending(path: "model.bin")
        try Data("abc".utf8).write(to: model)
    }

    @Test func aHelperThatPrintsAnotherHashIsRefused() async throws {
        let other = String(repeating: "0", count: 64)
        let helper = try stub("echo 'sha256=\(other) audio_layers=4 text_layers=4 n_mels=80 multilingual=yes'")

        #expect(await check(helper) == .failure(.changedDuringCheck))
    }

    /// The SHA-256 of `passed` gives the checked model with no helper run.
    @Test func aKnownHashRunsNoHelper() async throws {
        let ran = folder.url.appending(path: "ran")
        let helper = try stub("touch '\(ran.path)'; echo '\(Self.passLine)'")
        let record = PassedModelFile(sha256: Self.abc, facts: Self.facts)

        let result = await check(helper, passed: record)

        #expect(result.map(\.source) == .success(.file(record)))
        #expect(!FileManager.default.fileExists(atPath: ran.path))
    }

    private func check(
        _ helper: URL, file: URL? = nil, passed: PassedModelFile? = nil,
        stop: @escaping @Sendable () -> Bool = { false }
    ) async -> Result<CheckedModel, ModelFileCheckError> {
        await Self.run(file ?? model, helper: helper, passed: passed, stop: stop)
    }

    /// `ModelFileCheck.run` on a GCD thread, as the job runs it.
    static func run(
        _ url: URL, helper: URL, passed: PassedModelFile? = nil, stop: @escaping @Sendable () -> Bool = { false }
    ) async -> Result<CheckedModel, ModelFileCheckError> {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(
                    returning: Result { () throws(ModelFileCheckError) in
                        try ModelFileCheck.run(url, helper: helper, passed: passed, stop: stop)
                    })
            }
        }
    }

    private func stub(_ body: String, mode: Int = 0o755) throws -> URL {
        try Self.stub(body, in: folder.url, mode: mode)
    }

    /// A shell script in `folder` with `body` and the file mode `mode`.
    static func stub(_ body: String, in folder: URL, mode: Int = 0o755) throws -> URL {
        let url = folder.appending(path: "helper-\(UUID().uuidString)")
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
        return url
    }
}
