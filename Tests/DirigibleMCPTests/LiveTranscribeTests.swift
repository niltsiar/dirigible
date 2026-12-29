import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio
@testable import DirigibleMCP

#if DEBUG
    /// The tool `transcribe` on a package that the app has open (decision 0065): it runs
    /// `Studio.transcribe` as a live job, with a scripted engine part.
    @MainActor
    struct LiveTranscribeTests {
        let package: LivePackage

        init() throws {
            package = try LivePackage()
            try package.addTone()
        }

        /// A studio whose engine part gives `words` as piece 0 and records the language it got.
        func open(_ words: [TimedWord], language: OSAllocatedUnfairLock<WhisperLanguage?>) async throws -> Studio {
            let studio = try await package.open()
            let folder = package.folder.appending(path: "Models")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            FileManager.default.createFile(
                atPath: folder.appending(path: WhisperModel.base.fileName).path, contents: Data([1]))
            studio.environment.modelStore = WhisperModelStore(folder: folder) { _ in
                AsyncThrowingStream { $0.finish() }
            }
            studio.environment.checkModel = { model, folder in
                CheckedModel.unchecked(model, at: folder.appending(path: model.fileName))
            }
            studio.environment.transcribeReason = UUID().uuidString
            studio.environment.transcribe = { _, asked, count, _, _, _, _ throws(TranscribeError) in
                language.withLock { $0 = asked }
                return Transcription(pieces: [words] + Array(repeating: [], count: max(0, count - 1)), language: "es")
            }
            return studio
        }

        /// C15 in the app: the job checks the file once, the engine gets that file, and the text ends
        /// with the SHA-256 of the file.
        @Test func theToolTranscribesWithAModelFile() async throws {
            let language = OSAllocatedUnfairLock<WhisperLanguage?>(initialState: nil)
            let words = [TimedWord(text: "hola", start: 50, end: 100)]
            let studio = try await open(words, language: language)
            let file = package.folder.appending(path: "user.bin")
            try Data("abc".utf8).write(to: file)
            let hash = try sha256(of: file)
            let record = PassedModelFile(
                sha256: hash,
                facts: WhisperModelFacts(audioLayers: 4, textLayers: 4, melCount: 80, isMultilingual: true))
            let (checks, models) = (
                OSAllocatedUnfairLock(initialState: [URL]()), OSAllocatedUnfairLock(initialState: [CheckedModel]())
            )
            studio.environment.checkModelFile = { url, _, _ throws(ModelFileCheckError) in
                checks.withLock { $0.append(url) }
                return CheckedModel(record, opened: try OpenModelFile(url), at: url)
            }
            studio.environment.transcribe = { model, _, count, _, _, _, _ throws(TranscribeError) in
                models.withLock { $0.append(model) }
                return Transcription(pieces: [words] + Array(repeating: [], count: max(0, count - 1)), language: "es")
            }
            let (server, folder) = try liveServer(studio)
            defer { server.stop() }

            let outcome = await send(
                folder.socket, "transcribe",
                ["package": package.path, "track": "t1", "language": "es", "model_file": file.path])

            let text = "1\nImported 1 word.\nModel file SHA-256: \(hash)"
            #expect(outcome == .reply(.result(text: text, isError: false)), "\(outcome)")
            #expect(checks.withLock { $0 } == [file])
            #expect(models.withLock { $0.map(\.source) } == [.file(record)])
            #expect(studio.session.words().map(\.text) == ["hola"])
            await studio.settle()
        }

        /// A transcription waits for its own save, so its reply names the fault of that save.
        @Test func aTranscriptionThatIsNotSavedSaysSo() async throws {
            let words = [TimedWord(text: "hola", start: 50, end: 100)]
            let studio = try await open(words, language: OSAllocatedUnfairLock(initialState: nil))
            studio.environment.saveSession = { _, _ throws(SessionFileError) in
                throw .writeFailed(step: "test", errno: EIO)
            }
            let (server, folder) = try liveServer(studio)
            defer { server.stop() }

            let outcome = await send(
                folder.socket, "transcribe", ["package": package.path, "track": "t1", "language": "es"])

            let text = "1\nImported 1 word.\n\(LiveSaveTests.note(package))"
            #expect(outcome == .reply(.result(text: text, isError: false)), "\(outcome)")
            await studio.settle()
        }

        /// C10: a call with no `model`.
        @Test func theDefaultModelFollowsTheLanguage() async throws {
            let studio = try await open([], language: OSAllocatedUnfairLock(initialState: nil))
            let small = studio.environment.modelStore.folder.appending(path: WhisperModel.smallQ51.fileName)
            FileManager.default.createFile(atPath: small.path, contents: Data([1]))
            let models = OSAllocatedUnfairLock(initialState: [CheckedModel.Source]())
            studio.environment.transcribe = { model, _, count, _, _, _, _ throws(TranscribeError) in
                models.withLock { $0.append(model.source) }
                return Transcription(pieces: Array(repeating: [], count: count), language: "es")
            }
            let (server, folder) = try liveServer(studio)
            defer { server.stop() }

            for language in ["es", "en", nil] {
                var arguments: [String: any Sendable] = ["package": package.path, "track": "t1"]
                if let language { arguments["language"] = language }
                let outcome = await send(folder.socket, "transcribe", arguments)
                #expect(outcome == .reply(.result(text: "Imported 0 words.", isError: false)), "\(outcome)")
            }
            #expect(models.withLock { $0 } == [.catalog(.smallQ51), .catalog(.base), .catalog(.base)])
            await studio.settle()
        }
    }
#endif
