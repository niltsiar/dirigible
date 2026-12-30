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
                folder.socket, "transcribe",
                ["package": package.path, "track": "t1", "language": "es", "model": "base"])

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

        /// A studio with a 3 s clip on `t1` and on `t2`. The engine part waits for `gate`, reads the audio,
        /// reports half of the track, and gives "hola".
        func openTwoTracks(gate: Gate? = nil) async throws -> Studio {
            var session = try Session(contentsOf: package.url)
            try session.addFile(AudioFile(id: "music", path: "music.wav", layout: .mono, length: 144_000))
            try session.place(Clip(id: "c2", file: "music", start: 0, offset: 0, length: 144_000), on: "t2")
            try session.write(to: package.url)
            try writeFloatWAV(package.url.appending(path: "Clips/music.wav"), [quietTone(144_000)])
            let studio = try await open([], language: OSAllocatedUnfairLock(initialState: nil))
            studio.environment.transcribe = { _, _, _, _, read, _, progress throws(TranscribeError) in
                gate?.waitOnce()
                _ = try read(0)
                progress(0.5)
                return Transcription(pieces: [[TimedWord(text: "hola", start: 50, end: 100)]], language: "es")
            }
            return studio
        }

        /// C13: a take start during track 2.
        @Test func aTakeInTheSecondTrackNamesTheFinishedTrack() async throws {
            let gate = Gate(at: 2)
            defer { gate.open() }
            let studio = try await openTwoTracks(gate: gate)
            let (server, folder) = try liveServer(studio)
            defer { server.stop() }
            let (socket, path) = (folder.socket, package.path)
            let call = Task { await send(socket, "transcribe", ["package": path]) }
            await gate.entered()

            let end = try #require(studio.exportEnd(), "a take start does not end the job")
            await end()
            gate.open()

            let text = """
                t1: 1
                t1: Imported 1 word.
                Dirigible stopped the transcription for a take. Finished tracks keep their words.
                """
            let outcome = await call.value
            #expect(outcome == .reply(.result(text: text, isError: true)), "\(outcome)")
            #expect(studio.session.words().map(\.track) == ["t1"])
            await studio.settle()
        }

        /// C13: the audio file of track 1 cannot be read, and the user cancels in track 2.
        @Test func aCancelNamesTheFailedTrack() async throws {
            let gate = Gate(at: 2)
            defer { gate.open() }
            let studio = try await openTwoTracks(gate: gate)
            try FileManager.default.removeItem(at: package.url.appending(path: "Clips/tone.wav"))
            let (server, folder) = try liveServer(studio)
            defer { server.stop() }
            let (socket, path) = (folder.socket, package.path)
            let call = Task { await send(socket, "transcribe", ["package": path]) }
            await gate.entered()

            studio.cancelTranscription()
            gate.open()

            guard case .reply(.result(let text, isError: true)) = await call.value else {
                Issue.record("the call gave no error")
                return
            }
            let lines = text.split(separator: "\n").map(String.init)
            #expect(lines.count == 2, "\(text)")
            #expect(lines.first?.hasPrefix("t1: Error: tone.wav: cannot read the audio files: ") == true, "\(text)")
            #expect(
                lines.last == "The user cancelled the transcription, or closed the session window, in Dirigible. No "
                    + "words were added.")
            await studio.settle()
        }

        /// C13: the progress of a call with no `track` never falls. With `lost`, the model file fails its check
        /// at track 2, so a second download starts at 0 and then fails.
        @Test(arguments: [false, true]) func noTrackGivesTheLinesOfEachTrack(lost: Bool) async throws {
            let studio = try await openTwoTracks()
            let checks = OSAllocatedUnfairLock(initialState: 0)
            studio.environment.checkModel = { model, folder in
                let count = checks.withLock { count in
                    count += 1
                    return count
                }
                guard !lost || count == 1 else { return nil }
                return CheckedModel.unchecked(model, at: folder.appending(path: model.fileName))
            }
            let (server, folder) = try liveServer(studio)
            defer { server.stop() }
            let (sent, socket, path) = (Sent(), folder.socket, package.path)

            let answer = await onThread {
                var server = MCPServer(route: AgentBridge(socket: socket, timeout: waitBound).route, send: sent.send)
                return server.answer(progressCall("transcribe", ["package": path]))
            }

            let second =
                lost
                ? "the downloaded model does not have the size and the SHA-256 of the catalog, so it was deleted."
                : "t2: 2\nt2: Imported 1 word."
            #expect(toolText(answer) == ("t1: 1\nt1: Imported 1 word.\n" + second, lost))
            let values = sent.progress(token: 1)
            #expect(values.contains(60), "no value at the start of track 2: \(values)")
            #expect(zip(values, values.dropFirst()).allSatisfy { $0 < $1 }, "\(values)")
            await studio.settle()
        }

        enum JobEnd: CaseIterable { case last, take, cancel, fault, badFile, server }

        /// Each end of a call with no `track` after track 1 got its words, while no save works: the reply ends
        /// with the fault of the save.
        @Test(arguments: JobEnd.allCases) func eachEndSaysThatTheWordsAreNotSaved(end: JobEnd) async throws {
            let gate = Gate(at: 2)
            defer { gate.open() }
            let studio = try await openTwoTracks(gate: gate)
            studio.environment.saveSession = { _, _ throws(SessionFileError) in
                throw .writeFailed(step: "test", errno: EIO)
            }
            let engine = studio.environment.transcribe
            studio.environment.transcribe = {
                model, language, count, log, read, stop, progress throws(TranscribeError) in
                let result = try engine(model, language, count, log, read, stop, progress)
                if end == .fault, gate.isHeld { throw .engine(code: 7) }
                return result
            }
            if end == .badFile {
                try FileManager.default.removeItem(at: package.url.appending(path: "Clips/music.wav"))
            }
            let (server, folder) = try liveServer(studio)
            defer { server.stop() }
            let (socket, path) = (folder.socket, package.path)
            let call = Task { await send(socket, "transcribe", ["package": path]) }
            await gate.entered()

            switch end {
            case .last, .fault, .badFile: break
            case .take:
                let stop = try #require(studio.exportEnd(), "a take start does not end the job")
                await stop()
            case .cancel: studio.cancelTranscription()
            case .server:
                server.stop()
                await until("the stop did not cancel the job") {
                    studio.transcribing?.run.cancelled.withLock { $0 } == true
                }
            }
            gate.open()

            guard case .reply(.result(let text, isError: let isError)) = await call.value else {
                Issue.record("the call gave no result")
                return
            }
            #expect(isError == (end != .last), "\(text)")
            #expect(text.hasSuffix("\n\(LiveSaveTests.note(package))"), "\(text)")
            #expect(studio.session.words(on: ["t1"]).map(\.text) == ["hola"])
            await studio.settle()
        }

        static let bothTracks = "t1: 1\nt1: Imported 1 word.\nt2: 2\nt2: Imported 1 word."

        /// Decision 0049: a dialog that opens during track 1 refuses a new call, and the job goes on to track 2.
        @Test func aDialogRefusesANewCallAndTheJobGoesOn() async throws {
            let gate = Gate()
            defer { gate.open() }
            let studio = try await openTwoTracks(gate: gate)
            let dialog = OSAllocatedUnfairLock<AgentBusy?>(initialState: nil)
            let folder = try SocketFolder()
            let server = AgentServer(socket: folder.socket) {
                [AgentTarget(studio: studio, dialog: dialog.withLock { $0 })]
            }
            server.start()
            defer { server.stop() }
            let (socket, path) = (folder.socket, package.path)
            let call = Task { await send(socket, "transcribe", ["package": path]) }
            await gate.entered()

            dialog.withLock { $0 = .dialog }
            let second = await send(socket, "transcribe", ["package": path])
            gate.open()

            let refusal = AgentBusy.dialog.message(package: path)
            #expect(second == .reply(.result(text: refusal, isError: true)), "\(second)")
            let outcome = await call.value
            #expect(outcome == .reply(.result(text: Self.bothTracks, isError: false)), "\(outcome)")
            await studio.settle()
        }

        /// `episode_tag` during track 2 writes the MP3 before the job ends, and the job goes on.
        @Test func aTagWriteRunsDuringTheJob() async throws {
            let gate = Gate(at: 2)
            defer { gate.open() }
            let studio = try await openTwoTracks(gate: gate)
            let mp3 = package.folder.appending(path: "show.mp3")
            try silentMP3.write(to: mp3)
            let (server, folder) = try liveServer(studio)
            defer { server.stop() }
            let (socket, path) = (folder.socket, package.path)
            let call = Task { await send(socket, "transcribe", ["package": path]) }
            await gate.entered()

            let tagged = await send(socket, "episode_tag", ["package": path, "path": mp3.path, "title": "Part 1"])
            #expect(tagged == .reply(.result(text: "OK", isError: false)), "\(tagged)")
            #expect(try Data(contentsOf: mp3) != silentMP3 && studio.transcribing != nil)
            gate.open()

            let outcome = await call.value
            #expect(outcome == .reply(.result(text: Self.bothTracks, isError: false)), "\(outcome)")
            await studio.settle()
        }

        /// The argument `replace` reaches the job: track 1 has a word, and track 2 has none.
        @Test func replaceTakesATrackThatHasWords() async throws {
            let studio = try await openTwoTracks()
            let cue = try TranscriptFile(data: Data(#"{"words":[{"word":"cue","start":0.5,"end":0.6}]}"#.utf8))
            try studio.edit(ripple: false) { session throws(SessionError) in
                _ = try session.importTranscript(cue, name: "import", track: "t1", at: 0)
            }
            let (server, folder) = try liveServer(studio)
            defer { server.stop() }

            let outcome = await send(folder.socket, "transcribe", ["package": package.path, "replace": true])

            guard case .reply(.result(_, isError: false)) = outcome else {
                Issue.record("\(outcome)")
                return
            }
            for track: TrackID in ["t1", "t2"] {
                #expect(studio.session.words(on: [track]).map(\.text) == ["hola"], "\(track)")
            }
            await studio.settle()
        }

        /// C13: a stop of the agent server during a track. The text is fixed for the call.
        @Test(
            arguments: [(nil, "Finished tracks keep their words."), ("t2", "No words were added.")]
                as [(String?, String)])
        func aServerStopSaysThatFinishedTracksKeepTheirWords(track: String?, end: String) async throws {
            let gate = Gate(at: track == nil ? 2 : 1)
            defer { gate.open() }
            let studio = try await openTwoTracks(gate: gate)
            let (server, folder) = try liveServer(studio)
            defer { server.stop() }
            var arguments: [String: any Sendable] = ["package": package.path]
            if let track { arguments["track"] = track }
            let (socket, given) = (folder.socket, arguments)
            let call = Task { await send(socket, "transcribe", given) }
            await gate.entered()

            server.stop()
            await until("the stop did not cancel the job") {
                studio.transcribing?.run.cancelled.withLock { $0 } == true
            }
            gate.open()

            let text = "Dirigible stopped its agent server, so the transcription stopped. \(end)"
            let outcome = await call.value
            #expect(outcome == .reply(.result(text: text, isError: true)), "\(outcome)")
            #expect(studio.session.words().map(\.track) == (track == nil ? ["t1"] : []))
            await studio.settle()
        }
    }
#endif
