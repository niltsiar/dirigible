import AVFoundation
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleMCP

/// `dirigible clip repair` (decision 0064, criterion C12). Most tests use the package of
/// `DenoiseCommandTests`.
struct RepairCommandTests {
    /// The effects of the origin levels of `c1`, bottom to top.
    static func effects(of package: TemporaryPackage) throws -> [Effect] {
        try package.read().origins(of: "c1").flatMap(\.treatment.effects)
    }

    /// C12: each option writes its element with its value, a bare option writes its standard value,
    /// and the line is the clip and its new file. The values are literal: 80 Hz and 99 percent are
    /// the standard values.
    @Test(arguments: [
        (["--rumble", "120"], [Effect.rumble(Rumble(hertz: 120)!)]),
        (["--rumble"], [.rumble(Rumble(hertz: 80)!)]),
        (["--clipping", "95"], [.declip(Declip(percent: 95)!)]),
        (["--clipping"], [.declip(Declip(percent: 99)!)]),
        (["--rumble", "--clipping"], [.declip(Declip(percent: 99)!), .rumble(Rumble(hertz: 80)!)]),
    ])
    func eachOptionWritesItsElement(options: [String], effects: [Effect]) async throws {
        let package = try DenoiseCommandTests.package()

        let result = try await package.run(["clip", "repair", "PKG", "c1"] + options)

        let file = try DenoiseCommandTests.played("c1", in: package)
        let repair = effects.contains { $0.kind == .declip } ? "c1: 0 clipped runs repaired, level drop 0.0 dB\n" : ""
        #expect(
            result == CLIResult(status: 0, stdout: "c1\t\(file.id)\n" + repair, stderr: ""), "\(options): \(result)")
        #expect(try Self.effects(of: package) == effects, "\(options)")
        #expect(DenoiseCommandTests.clips(package).contains(file.path), "\(DenoiseCommandTests.clips(package))")
    }

    /// `DenoiseCommandTests.package()` with the file `f1` rewritten as 4 s of a 440 Hz sine of 1.4
    /// clipped at 0.99, so the de-clip finds runs in `c1`.
    static func clippedPackage() throws -> TemporaryPackage {
        let package = try DenoiseCommandTests.package()
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let file = try AVAudioFile(forWriting: package.url.appending(path: "Clips/f1.wav"), settings: format.settings)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 192_000))
        buffer.frameLength = 192_000
        for frame in 0..<192_000 {
            buffer.floatChannelData![0][frame] = Float(
                max(-0.99, min(0.99, 1.4 * sin(2 * .pi * 440 * Double(frame) / 48_000))))
        }
        try file.write(from: buffer)
        return package
    }

    /// Decision 0011 (CLI parity): a clip with a de-clip gets a line with its clipped runs and its
    /// level drop in dB, the values of the render that the app banner names. The runs and the drop
    /// are those of `renderRequest` on the same package. Fail: no line (the output of gate 1, which
    /// told the user to use clip gain with no number).
    @Test func clippingPrintsTheRunsAndTheLevelDrop() async throws {
        let (command, direct) = (try Self.clippedPackage(), try Self.clippedPackage())

        let result = try await command.run("clip", "repair", "PKG", "c1", "--clipping")

        let outcome = try renderRequest(
            ["c1"], request: ClipRenderRequest(Treatment(.declip(.standard))), of: try direct.read(), in: direct.url,
            freeBytes: { .max }, isDownloaded: { _ in true })
        let repair = try #require(outcome.repairs["c1"])
        let file = try DenoiseCommandTests.played("c1", in: command)
        let text = "c1: \(repair.runs) clipped runs repaired, level drop \(String(format: "%.1f", repair.levelDrop)) dB"
        #expect(repair.runs > 1 && repair.levelDrop > 0.1, "\(repair)")
        #expect(result == CLIResult(status: 0, stdout: "c1\t\(file.id)\n\(text)\n", stderr: ""), "\(result)")
    }

    /// C12: no effect exits 64 and changes nothing. The de-ess options of the render are gone, so
    /// next to a valid repair they are unknown options (decision 0086, C10 b).
    @Test(arguments: [
        ([String](), "Give at least one repair: rumble or clipping."),
        (["--clipping", "99", "--sibilance", "10"], "Unknown option '--sibilance'"),
        (["--clipping", "99", "--sibilance-hz", "5000"], "Unknown option '--sibilance-hz'"),
    ])
    func noEffectExits64(options: [String], reason: String) async throws {
        let package = try DenoiseCommandTests.package()
        let before = (try package.xml(), DenoiseCommandTests.clips(package))

        let result = try await package.run(["clip", "repair", "PKG", "c1"] + options)

        #expect(result.status == 64 && result.stdout == "", "\(options): \(result)")
        #expect(result.stderr.contains(reason), "\(options): \(result.stderr)")
        let after = (try package.xml(), DenoiseCommandTests.clips(package))
        #expect(after == before, "a refused call changed the package")
    }

    /// C12: a value past its end, or one that is not a whole number, exits 64, names the range in
    /// the text, and changes nothing (fail: exit 0).
    @Test(arguments: [
        (["--rumble", "301"], "A rumble is an integer from 20 to 300."),
        (["--rumble", "19"], "A rumble is an integer from 20 to 300."),
        (["--rumble", "abc"], "A rumble is an integer from 20 to 300."),
        (["--clipping", "89"], "A clipping is an integer from 90 to 100."),
        (["--clipping", "101"], "A clipping is an integer from 90 to 100."),
    ])
    func valuePastItsEndExits64(options: [String], reason: String) async throws {
        let package = try DenoiseCommandTests.package()
        let before = (try package.xml(), DenoiseCommandTests.clips(package))

        let result = try await package.run(["clip", "repair", "PKG", "c1"] + options)

        #expect(result.status == 64 && result.stdout == "", "\(options): \(result)")
        #expect(result.stderr.contains(reason), "\(options): \(result.stderr)")
        let after = (try package.xml(), DenoiseCommandTests.clips(package))
        #expect(after == before, "a refused call changed the package")
    }

    /// C10 b of run live-deess (decision 0086): the help points to `dirigible track deess`, the live
    /// de-ess that replaces the de-ess render, and names no sibilance option.
    @Test func theHelpNamesTrackDeEss() async throws {
        let package = try DenoiseCommandTests.package()

        let help = try await package.run("clip", "repair", "--help")

        let words = help.stdout.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        #expect(help.status == 0 && words.contains("dirigible track deess"), "C10: \(help)")
        #expect(!help.stdout.contains("sibilance"), "C10: \(help.stdout)")
    }

    /// C10 of run live-deess: `dirigible create` takes any rate over 0, so a rumble corner can pass
    /// 0.45 times the session rate: 300 Hz at 666 Hz (limit 299 Hz). It exits 1 with the limit and
    /// changes no byte of `session.xml` and no file in `Clips/`, and the help and the `clip_repair`
    /// text name that exit. Near input: 299 Hz renders. The clip is 1 s of a 48 kHz tone that
    /// `dirigible import` brings to the session rate.
    @Test func aRumbleOverTheSessionLimitExits1() async throws {
        func package() async throws -> TemporaryPackage {
            let package = try TemporaryPackage(Session(sampleRate: 666))
            let tone = package.folder.appending(path: "tone.wav")
            try LoudnessCommandTests.writeWAV(tone, seconds: 1, channels: 1)
            let made = try await package.run("import", "PKG", tone.path, "--at", "0", "--id", "c1", "--no-level")
            try #require(made.status == 0, "\(made)")
            return package
        }
        let (refused, accepted) = (try await package(), try await package())
        let before = (try refused.xml(), DenoiseCommandTests.clips(refused))

        let over = try await refused.run("clip", "repair", "PKG", "c1", "--rumble", "300")
        let near = try await accepted.run("clip", "repair", "PKG", "c1", "--rumble", "299")
        let help = try await refused.run("clip", "repair", "--help")

        #expect(over.status == 1 && over.stdout == "", "300 Hz: \(over)")
        #expect(over.stderr.contains("300 Hz") && over.stderr.contains("299 Hz"), "\(over.stderr)")
        #expect((try refused.xml(), DenoiseCommandTests.clips(refused)) == before, "a refusal changed the package")
        #expect(near.status == 0, "299 Hz: \(near)")
        let words = help.stdout.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        #expect(words.contains("Exit 1 when a clip is unknown or the rumble is at or over 0.45 times"), "\(words)")
        let tool = try #require(Tool.all.first { $0.name == "clip_repair" })
        #expect(tool.description.contains("A rumble at or over 0.45 times the session rate is refused"))
    }
}
