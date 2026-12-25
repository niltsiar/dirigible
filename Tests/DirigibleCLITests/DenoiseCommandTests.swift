import AVFoundation
import DirigibleCore
import Foundation
import Testing

/// `dirigible clip denoise` (decision 0054, criteria C11 and C13). Track `t1` "Host" (no role) holds
/// `c1` and `c2` of the 4 s mono file `f1`; track `t2` "Bed" (music) holds `m1` of the 1 s file `m1`.
struct DenoiseCommandTests {
    static func package(seconds: Double = 4, bedRole: Track.Role = .music) throws -> TemporaryPackage {
        let frames = Frames(Int(seconds * 48_000))
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "f1", path: "f1.wav", layout: .mono, length: frames))
        try session.addFile(AudioFile(id: "m1", path: "m1.wav", layout: .mono, length: 48_000))
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.addTrack("t2", name: "Bed", layout: .mono)
        try session.setRole(bedRole, tracks: ["t2"])
        try session.place(Clip(id: "c1", file: "f1", start: 0, offset: 0, length: 48_000), on: "t1")
        try session.place(Clip(id: "c2", file: "f1", start: 96_000, offset: 96_000, length: 48_000), on: "t1")
        try session.place(Clip(id: "m1", file: "m1", start: 0, offset: 0, length: 48_000), on: "t2")
        let package = try TemporaryPackage(session)
        let clips = package.url.appending(path: "Clips")
        try LoudnessCommandTests.writeWAV(clips.appending(path: "f1.wav"), seconds: seconds, channels: 1)
        try LoudnessCommandTests.writeWAV(clips.appending(path: "m1.wav"), seconds: 1, channels: 1)
        return package
    }

    /// The names in `Clips/`.
    static func clips(_ package: TemporaryPackage) -> [String] {
        let names = try? FileManager.default.contentsOfDirectory(atPath: package.url.appending(path: "Clips").path)
        return (names ?? []).sorted()
    }

    /// C11: one line `<clip>\t<new file>` for each clip, the session is saved with the clips on the
    /// new file, the new WAV has the frames of the file record, and the other clips stay.
    @Test func denoisesAndPrints() async throws {
        let package = try Self.package()

        let result = try await package.run("clip", "denoise", "PKG", "c1", "c2", "--reduction", "30")

        let session = try package.read()
        let moved = try ["c1", "c2"].map { try #require(session.clip(ClipID($0))?.clip.file) }
        #expect(moved.allSatisfy { $0 != "f1" }, "the clips stay on f1: \(moved)")
        let lines = zip(["c1", "c2"], moved).map { "\($0)\t\($1)" }
        #expect(
            result == CLIResult(status: 0, stdout: lines.joined(separator: "\n") + "\n", stderr: ""),
            "denoise: \(result)")
        #expect(session.clip("m1")?.clip.file == "m1", "a clip that was not named moved")
        let file = try #require(session.files[moved[0]])
        #expect(Self.clips(package).contains(file.path), "\(Self.clips(package)) has no \(file.path)")
        let wav = try AVAudioFile(forReading: package.url.appending(path: "Clips/\(file.path)"))
        #expect(wav.length == file.length.count && file.layout == .mono, "\(wav.length) frames, \(file)")
    }

    /// The ID and the path of the file that `clip` plays.
    static func played(_ clip: String, in package: TemporaryPackage) throws -> (id: FileID, path: String) {
        let session = try package.read()
        let id = try #require(session.clip(ClipID(clip))?.clip.file)
        return (id, try #require(session.files[id]).path)
    }

    /// C20: `--hum 50 --no-noise` renders the hum removal alone: the line has the clip and its
    /// ` HR` file, exit 0.
    @Test func humOnly() async throws {
        let package = try Self.package()

        let result = try await package.run("clip", "denoise", "PKG", "c1", "--hum", "50", "--no-noise")

        let file = try Self.played("c1", in: package)
        #expect(file.path == "f1 HR.wav", "the new file: \(file)")
        #expect(result == CLIResult(status: 0, stdout: "c1\t\(file.id)\n", stderr: ""), "hum only: \(result)")
        #expect(Self.clips(package).contains("f1 HR.wav"), "\(Self.clips(package))")
    }

    /// C20: `--no-noise --hum 50` on a clip with a stored noise level removes that noise: the new
    /// file ends in ` HR`, and its origin holds the hum alone.
    @Test func noNoiseRemovesTheStoredNoise() async throws {
        let package = try Self.package()
        let first = try await package.run("clip", "denoise", "PKG", "c1")
        try #require(first.status == 0, "\(first)")

        let result = try await package.run("clip", "denoise", "PKG", "c1", "--hum", "50", "--no-noise")

        let file = try Self.played("c1", in: package)
        #expect(result == CLIResult(status: 0, stdout: "c1\t\(file.id)\n", stderr: ""), "\(result)")
        #expect(file.path == "f1 HR.wav", "the new file: \(file)")
        let effects = try package.read().origins(of: "c1").flatMap(\.treatment.effects)
        #expect(effects == [.hum(.hz50)], "\(effects)")
    }

    /// C20: `--hum 60` with the noise on makes an ` NR` file.
    @Test func humAndNoise() async throws {
        let package = try Self.package()

        let result = try await package.run("clip", "denoise", "PKG", "c1", "--hum", "60", "--reduction", "6")

        let file = try Self.played("c1", in: package)
        #expect(result == CLIResult(status: 0, stdout: "c1\t\(file.id)\n", stderr: ""), "hum and noise: \(result)")
        #expect(file.path == "f1 NR.wav", "the new file: \(file)")
    }

    /// C20: hum alone takes a clip on a music or effects track, which the noise reduction refuses.
    @Test(arguments: [Track.Role.music, .effects]) func humAloneTakesMusic(role: Track.Role) async throws {
        let package = try Self.package(bedRole: role)

        let result = try await package.run("clip", "denoise", "PKG", "m1", "--hum", "60", "--no-noise")

        let file = try Self.played("m1", in: package)
        #expect(result == CLIResult(status: 0, stdout: "m1\t\(file.id)\n", stderr: ""), "music clip: \(result)")
        #expect(file.path == "m1 HR.wav", "the new file: \(file)")
    }

    /// C20: a call with nothing to do, a reduction with the noise off, and a hum that is not 50 or
    /// 60 exit 64 with the reason and change nothing.
    @Test(arguments: [
        (["--no-noise"], "Give a hum of 50 or 60 when the noise reduction is off."),
        (["--hum", "50", "--no-noise", "--reduction", "6"], "A reduction needs the noise reduction on."),
        (["--hum", "55"], "A hum is an integer, 50 or 60."),
        (["--hum", "abc", "--no-noise"], "A hum is an integer, 50 or 60."),
    ])
    func refusedOptionsExit64(options: [String], reason: String) async throws {
        let package = try Self.package()
        let before = (try package.xml(), Self.clips(package))

        let result = try await package.run(["clip", "denoise", "PKG", "c1"] + options)

        #expect(result.status == 64 && result.stdout == "", "\(options): \(result)")
        #expect(result.stderr.contains(reason), "\(options): \(result.stderr)")
        #expect(try package.xml() == before.0 && Self.clips(package) == before.1, "a refused call changed the package")
    }

    /// C5: the amount of the level again prints "Nothing to change.", exits 0, and writes no file
    /// and no `session.xml`.
    @Test func equalAmountPrintsNothingToChange() async throws {
        let package = try Self.package()
        let first = try await package.run("clip", "denoise", "PKG", "c1", "--reduction", "12")
        try #require(first.status == 0, "\(first)")
        let before = (try package.xml(), Self.clips(package))

        let result = try await package.run("clip", "denoise", "PKG", "c1", "--reduction", "12")

        #expect(result == CLIResult(status: 0, stdout: "Nothing to change.\n", stderr: ""), "\(result)")
        #expect(try package.xml() == before.0 && Self.clips(package) == before.1)
    }

    /// C11: a reduction outside 1...30 and a value that is not a whole number exit 64 and change
    /// nothing.
    @Test(arguments: ["0", "31", "nan"])
    func badReductionExits64(value: String) async throws {
        let package = try Self.package()
        let before = (try package.xml(), Self.clips(package))

        let result = try await package.run("clip", "denoise", "PKG", "c1", "--reduction", value)

        #expect(result.status == 64 && result.stdout == "", "reduction \(value): \(result)")
        #expect(result.stderr.contains("an integer from 1 to 30"), "reduction \(value): \(result.stderr)")
        #expect(try package.xml() == before.0 && Self.clips(package) == before.1, "a refused call changed the package")
    }

    /// C11 and C10: an unknown clip exits 1 with the text of the session and changes nothing. A work
    /// error takes the same path.
    @Test func unknownClipExits1() async throws {
        let package = try Self.package()
        let before = (try package.xml(), Self.clips(package))

        let result = try await package.run("clip", "denoise", "PKG", "c1", "zz")

        #expect(result.status == 1 && result.stdout == "", "unknown clip: \(result)")
        #expect(result.stderr.hasPrefix("Error: ") && result.stderr.contains("zz"), "\(result.stderr)")
        #expect(try package.xml() == before.0 && Self.clips(package) == before.1, "a refused call changed the package")
    }

    /// C13: a clip on a music or effects track exits 1 with the text of the role refusal and writes nothing,
    /// also when a clip of a voice track comes with it. The help says so.
    @Test(arguments: [Track.Role.music, .effects]) func nonVoiceClipExits1(role: Track.Role) async throws {
        let package = try Self.package(bedRole: role)
        let before = (try package.xml(), Self.clips(package))

        let result = try await package.run("clip", "denoise", "PKG", "c1", "m1")

        let text =
            "the noise reduction refuses clip \"m1\": its track has the role \(role.rawValue), "
            + "and the noise reduction keeps only voices."
        #expect(result == CLIResult(status: 1, stdout: "", stderr: "Error: \(text)\n"), "music clip: \(result)")
        #expect(try package.xml() == before.0 && Self.clips(package) == before.1, "a refused call changed the package")
        let help = try await dirigible("clip", "denoise", "--help")
        let words = help.stdout.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        #expect(words.contains("music or effects track"), "the help does not name the role rule: \(help.stdout)")
    }

    /// C13: a clip that needs no render still gets the role refusal: `m1` is reduced on a voice
    /// track, and then its track gets the music role.
    @Test func unchangedMusicClipExits1() async throws {
        let package = try Self.package(bedRole: .dialogue)
        let first = try await package.run("clip", "denoise", "PKG", "m1")
        try #require(first.status == 0, "\(first)")
        let role = try await package.run("track", "role", "PKG", "t2", "music")
        try #require(role.status == 0, "\(role)")
        let before = (try package.xml(), Self.clips(package))

        let result = try await package.run("clip", "denoise", "PKG", "m1")

        let text =
            "the noise reduction refuses clip \"m1\": its track has the role music, "
            + "and the noise reduction keeps only voices."
        #expect(result == CLIResult(status: 1, stdout: "", stderr: "Error: \(text)\n"), "\(result)")
        #expect(try package.xml() == before.0 && Self.clips(package) == before.1, "a refused call changed the package")
    }

    /// C11: Control-C during the render leaves no new file, no temporary file, and the same
    /// `session.xml`, and exits 130 with nothing on stdout. The child holds after the render of the
    /// new file and says so on stderr (`DIRIGIBLE_CLIP_RENDER_HOLD`), so the signal comes before the
    /// save at any load.
    @Test func interruptWritesNothing() async throws {
        let package = try Self.package()
        let before = (try package.xml(), Self.clips(package))
        let stopped = try await interruptAtHold(
            "clip", "denoise", package.path, "c1", environment: ["DIRIGIBLE_CLIP_RENDER_HOLD": "1"],
            folder: package.folder, name: "render"
        ) {
            #expect(Self.clips(package) != before.1, "the held render wrote no file")
        }
        guard stopped else { return }

        #expect(Self.clips(package) == before.1, "\(Self.clips(package))")
        #expect(try package.xml() == before.0, "an interrupted render changed session.xml")
    }
}

/// Starts `dirigible` with `arguments` and returns its process ID. The child inherits no
/// descriptor of the test process, and SIGINT has its default action and is not blocked, also when
/// the test runner ignores or blocks it. Its output goes to /dev/null, or to the two files of `output`.
/// `environment` adds variables to those of the test process.
func spawnDirigible(
    _ arguments: String..., environment: [String: String] = [:], output: (stdout: URL, stderr: URL)? = nil
) throws -> pid_t {
    try spawnDirigible(arguments, environment: environment, output: output)
}

func spawnDirigible(
    _ arguments: [String], environment: [String: String] = [:], output: (stdout: URL, stderr: URL)? = nil
) throws -> pid_t {
    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    defer { posix_spawnattr_destroy(&attributes) }
    posix_spawnattr_setflags(
        &attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
    var signals = sigset_t()
    sigemptyset(&signals)
    posix_spawnattr_setsigmask(&attributes, &signals)
    sigaddset(&signals, SIGINT)
    posix_spawnattr_setsigdefault(&attributes, &signals)
    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    let files = output.map { [$0.stdout.path, $0.stderr.path] } ?? ["/dev/null", "/dev/null"]
    for (descriptor, file) in zip([STDOUT_FILENO, STDERR_FILENO], files) {
        posix_spawn_file_actions_addopen(&actions, descriptor, file, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
    }
    var argv: [UnsafeMutablePointer<CChar>?] = ([dirigibleBinary.path] + arguments).map { strdup($0) } + [nil]
    defer { for argument in argv { free(argument) } }
    let variables = ProcessInfo.processInfo.environment.merging(environment) { $1 }
    var envp: [UnsafeMutablePointer<CChar>?] = variables.map { strdup("\($0.key)=\($0.value)") } + [nil]
    defer { for variable in envp { free(variable) } }
    var pid = pid_t()
    try #require(posix_spawn(&pid, dirigibleBinary.path, &actions, &attributes, &argv, &envp) == 0)
    return pid
}

/// Spawns `dirigible` with its output in `folder`, waits until its stderr is `hold`, runs
/// `whileHeld`, and sends SIGINT. The child must exit 128 + SIGINT with nothing on stdout. It
/// returns false when a wait failed, after the failure.
nonisolated(nonsending) func interruptAtHold(
    _ arguments: String..., environment: [String: String], hold: String = "hold\n", folder: URL, name: String,
    sourceLocation: SourceLocation = #_sourceLocation, whileHeld: () throws -> Void = {}
) async throws -> Bool {
    let (stdout, stderr) = (folder.appending(path: "stdout"), folder.appending(path: "stderr"))
    let pid = try spawnDirigible(arguments, environment: environment, output: (stdout, stderr))
    var status: Int32 = 0
    defer {
        if waitpid(pid, &status, WNOHANG) == 0 {
            kill(pid, SIGKILL)
            waitpid(pid, &status, 0)
        }
    }
    guard await untilHolds("the \(name) holds", { (try? String(contentsOf: stderr, encoding: .utf8)) == hold })
    else { return false }
    try whileHeld()

    kill(pid, SIGINT)
    guard await waitForExit(pid, &status, "the \(name) stops") else { return false }

    #expect(
        status >> 8 == 128 + SIGINT && status & 0x7f == 0, "wait status \(status)", sourceLocation: sourceLocation)
    #expect(
        try String(contentsOf: stdout, encoding: .utf8) == "", "an interrupted \(name) printed",
        sourceLocation: sourceLocation)
    return true
}
