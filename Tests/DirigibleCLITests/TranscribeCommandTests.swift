import AVFoundation
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleMCP

/// `dirigible transcribe` (decision 0065, C16, C19). The model folder is `DIRIGIBLE_MODELS_FOLDER`.
struct TranscribeCommandTests {
    /// A package with track t1 and one clip of a 10 s sine on it.
    static func package() throws -> TemporaryPackage {
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "tone", path: "tone.wav", layout: .mono, length: 480_000))
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.place(Clip(id: "tone", file: "tone", start: 0, offset: 0, length: 480_000), on: "t1")
        let package = try TemporaryPackage(session)
        try LoudnessCommandTests.writeWAV(
            package.url.appending(path: "Clips/tone.wav"), seconds: 10, channels: 1)
        return package
    }

    /// Runs `dirigible transcribe PKG <arguments>` with `models` as the model folder. The arguments
    /// are shell words with no quote.
    static func transcribe(
        _ package: TemporaryPackage, models: URL, _ arguments: String...
    ) async throws -> CLIResult {
        try await dirigible(
            shell: "DIRIGIBLE_MODELS_FOLDER=\"$1\" exec \"$0\" transcribe \"$2\" " + arguments.joined(separator: " "),
            dirigibleBinary.path, models.path, package.path)
    }

    static func transcripts(_ package: TemporaryPackage) -> Bool {
        FileManager.default.fileExists(atPath: package.url.appending(path: "Transcripts").path)
    }

    @Test func aBadLanguageExits64() async throws {
        let package = try Self.package()
        let result = try await Self.transcribe(
            package, models: package.folder, "--track", "t1", "--language", "klingon")
        #expect(result.status == 64, "\(result)")
        #expect(result.stderr.hasPrefix("Error: unknown language klingon"), "\(result)")
    }

    @Test func anUnknownModelNameExits64() async throws {
        let package = try Self.package()
        let result = try await Self.transcribe(package, models: package.folder, "--track", "t1", "--model", "huge")
        #expect(result.status == 64, "\(result)")
        #expect(result.stderr.hasPrefix("Error: unknown model huge\n"), "\(result)")
    }

    @Test func anUnknownTrackExitsOne() async throws {
        let package = try Self.package()
        FileManager.default.createFile(
            atPath: package.folder.appending(path: "ggml-base.bin").path, contents: Data([1]))
        let before = try package.xml()
        let result = try await Self.transcribe(package, models: package.folder, "--track", "t9")
        #expect(result.status == 1 && result.stdout.isEmpty, "\(result)")
        #expect(result.stderr.hasPrefix("Error: ") && result.stderr.contains("t9"), "\(result)")
        #expect(try package.xml() == before)
    }

    /// C10: the refusal of an empty model folder names the file of the default model and the option.
    @Test(arguments: [
        ("--language es", "ggml-small-q5_1.bin"), ("--language en", "ggml-base.bin"), ("", "ggml-base.bin"),
        ("--language es --model base", "ggml-base.bin"),
    ])
    func theDefaultModelFollowsTheLanguage(options: String, file: String) async throws {
        let package = try Self.package()
        let result = try await Self.transcribe(package, models: package.folder, "--track t1", options)
        let path = package.folder.appending(path: file).path
        let expected =
            "Error: no whisper model at \(path). Put the file there, or give --model with another model.\n"
        #expect(result == CLIResult(status: 1, stdout: "", stderr: expected), "\(result)")
    }

    /// C12: the options that do not go together.
    @Test(arguments: [
        ("--track t1 --replace", "Give --track or --replace, not both."),
        ("--name Take", "Give --name only with --track."),
    ])
    func aWrongFormExits64(options: String, text: String) async throws {
        let package = try Self.package()
        let result = try await Self.transcribe(package, models: package.folder, options)
        #expect(result.status == 64 && result.stdout.isEmpty, "\(result)")
        #expect(result.stderr.hasPrefix("Error: \(text)\n"), "\(result)")
    }

    /// C12: with no track to do, no model is necessary, and the package keeps its bytes.
    @Test func noTrackToDoExitsZeroAndKeepsTheBytes() async throws {
        let package = try Self.package()
        try package.edit { try $0.setMuted(true, tracks: ["t1"]) }
        let before = try package.xml()
        let result = try await Self.transcribe(package, models: package.folder)
        let expected = "t1: Skipped: the track is muted or not soloed.\n"
        #expect(result == CLIResult(status: 0, stdout: "", stderr: expected), "\(result)")
        #expect(try package.xml() == before)
    }

    /// The track has words, so the work asks for the model only with `--replace`.
    @Test func replaceReachesTheWork() async throws {
        let package = try Self.package()
        let cue = try TranscriptFile(data: Data(#"{"words":[{"word":"cue","start":0.5,"end":0.6}]}"#.utf8))
        try package.edit { _ = try $0.importTranscript(cue, name: "import", track: "t1", at: 0) }

        let kept = try await Self.transcribe(package, models: package.folder)
        let replaced = try await Self.transcribe(package, models: package.folder, "--replace")

        #expect(kept.status == 0 && kept.stderr.hasPrefix("t1: Skipped: the track has words."), "\(kept)")
        #expect(replaced.status == 1 && replaced.stderr.hasPrefix("Error: no whisper model at "), "\(replaced)")
    }

    /// The folder of `scripts/fetch-whisper-test-model.sh`: the models and the VAD model.
    static var fetched: URL {
        let cache = ProcessInfo.processInfo.environment["XDG_CACHE_HOME"].map { URL(filePath: $0) }
        return (cache ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".cache"))
            .appending(path: "dirigible/whisper")
    }

    /// A package with track t1 and one clip of `samples` at 48 kHz mono.
    static func package(samples: [Float]) throws -> TemporaryPackage {
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "a", path: "a.wav", layout: .mono, length: Frames(samples.count)))
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.place(Clip(id: "a", file: "a", start: 0, offset: 0, length: Frames(samples.count)), on: "t1")
        let package = try TemporaryPackage(session)
        let clips = package.url.appending(path: "Clips")
        try FileManager.default.createDirectory(at: clips, withIntermediateDirectories: true)
        try writeFloatWAV(clips.appending(path: "a.wav"), [samples])
        return package
    }

    /// 48 kHz mono speech of `say` with the system voice.
    static func speech(_ text: String) throws -> [Float] {
        let folder = TestTemp.root.appending(path: "say-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "say.wav")
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/say")
        process.arguments = ["--file-format=WAVE", "--data-format=LEF32@48000", "-o", url.path, text]
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0, "say exit \(process.terminationStatus)")
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = try #require(
            AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }

    /// Pink noise (the filter of Paul Kellet on seeded white noise) at `dBFS` RMS.
    static func pinkNoise(count: Int, dBFS: Double) -> [Float] {
        var seed: UInt64 = 0x2545_F491_4F6C_DD1D
        var (b0, b1, b2) = (0.0, 0.0, 0.0)
        var noise = (0..<count).map { _ -> Double in
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let white = Double(seed >> 11) / Double(1 << 53) * 2 - 1
            b0 = 0.99765 * b0 + white * 0.0990460
            b1 = 0.96300 * b1 + white * 0.2965164
            b2 = 0.57000 * b2 + white * 1.0526913
            return b0 + b1 + b2 + white * 0.1848
        }
        let rms = (noise.reduce(0) { $0 + $1 * $1 } / Double(count)).squareRoot()
        let scale = pow(10, dBFS / 20) / rms
        noise = noise.map { $0 * scale }
        return noise.map(Float.init)
    }

    /// The test model `tiny-q5_1` keeps the run of the debug engine short.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aSpeechTrackGivesItsWords() async throws {
        let package = try Self.package(samples: try Self.speech("The morning train left the station at seven."))
        let result = try await Self.transcribe(
            package, models: Self.fetched,
            "--track", "t1", "--language", "en", "--model", "tiny-q5_1")
        #expect(result.status == 0 && result.stderr.isEmpty, "\(result)")
        #expect(result.stdout.wholeMatch(of: #/1\nImported [1-9][0-9]* words?\.\n/#) != nil, "\(result)")
        let words = try package.read().words().map(\.text).joined(separator: " ").lowercased()
        #expect(words.contains("train") && words.contains("station"), "words: \(words)")
        let names = try FileManager.default.contentsOfDirectory(atPath: package.url.appending(path: "Transcripts").path)
        #expect(names.count == 1, "Transcripts: \(names)")
    }

    /// C16: 60 s of digital silence, then 30 s of pink noise at -40 dBFS, gives 0 words with VAD on,
    /// and the package does not change: the bytes and the modification date of session.xml.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aSilentTrackGivesZeroWords() async throws {
        let samples = [Float](repeating: 0, count: 60 * 48_000) + Self.pinkNoise(count: 30 * 48_000, dBFS: -40)
        let package = try Self.package(samples: samples)
        let before = try package.xml()
        let date = {
            try FileManager.default.attributesOfItem(atPath: package.sessionXML.path)[.modificationDate] as? Date
        }
        let dateBefore = try date()
        let result = try await Self.transcribe(package, models: Self.fetched, "--track", "t1")
        #expect(result == CLIResult(status: 0, stdout: "Imported 0 words.\n", stderr: ""), "\(result)")
        #expect(try package.xml() == before, "session.xml bytes changed")
        #expect(try date() == dateBefore, "session.xml was written again")
        #expect(!Self.transcripts(package), "0 words wrote a Transcripts folder")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func aModelWithOneChangedByteExitsOne() async throws {
        let package = try Self.package()
        let model = package.folder.appending(path: "ggml-tiny-q5_1.bin")
        var data = try Data(contentsOf: Self.fetched.appending(path: "ggml-tiny-q5_1.bin"))
        data[data.count / 2] ^= 0xFF
        try data.write(to: model)
        let result = try await Self.transcribe(
            package, models: package.folder, "--track", "t1", "--model", "tiny-q5_1")
        let expected = "Error: the whisper model at \(model.path) does not match its checksum\n"
        #expect(result == CLIResult(status: 1, stdout: "", stderr: expected), "\(result)")
        #expect(!Self.transcripts(package), "a failed transcribe wrote a Transcripts folder")
    }

    /// The VAD model of the bundle: the parse refuses it (n_vocab 10), and whisper.cpp would load it.
    static let silero = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../Support/Resources/ggml-silero-v6.2.0.bin").standardizedFileURL

    /// C14: the parser refuses both options, so the last one does not win.
    @Test func modelAndModelFileTogetherExit64() async throws {
        let package = try Self.package()
        let result = try await Self.transcribe(
            package, models: package.folder, "--track", "t1", "--model", "base", "--model-file", Self.silero.path)
        #expect(result.status == 64 && result.stdout.isEmpty, "\(result)")
        #expect(result.stderr.hasPrefix("Error: Give --model or --model-file, not both.\n"), "\(result)")
        #expect(!Self.transcripts(package))
    }

    /// C14 slow: the tiny fixture as a model file passes the check, gives its words, and gives its
    /// SHA-256 on stderr.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func theTinyFixtureAsAModelFileGivesItsWords() async throws {
        let package = try Self.package(samples: try Self.speech("The morning train left the station at seven."))
        let tiny = Self.fetched.appending(path: "ggml-tiny-q5_1.bin")
        let result = try await Self.transcribe(
            package, models: Self.fetched,
            "--track", "t1", "--language", "en", "--model-file", tiny.path)
        let sha = "818710568da3ca15689e31a743197b520007872ff9576237bda97bd1b469c3d7"
        #expect(result.status == 0 && result.stderr == "Model file SHA-256: \(sha)\n", "\(result)")
        #expect(result.stdout.wholeMatch(of: #/1\nImported [1-9][0-9]* words?\.\n/#) != nil, "\(result)")
        let words = try package.read().words().map(\.text).joined(separator: " ").lowercased()
        #expect(words.contains("train") && words.contains("station"), "words: \(words)")
    }
}
