import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleMCP

/// `dirigible clip debleed` and the `clip_debleed` tool (decisions 0011, 0041, 0049, and 0087 D8;
/// criteria C14, C20, and C23 of the bleed-removal run). The packages are 24 s of the
/// `DebleedConversation` voices with the take anchors of take 1, on the files.
struct DebleedCommandTests {
    static let deviceCaption =
        "The reference is a device track. If it also records your voice, the bleed reduction cuts your voice. "
        + "Choose the call track when you can."

    /// The names in the package folder that a debleed render makes for its scratch files.
    static func scratch(_ package: TemporaryPackage) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: package.url.path)) ?? []
        return names.filter { $0.hasPrefix(".debleed-") }
    }

    /// The stored Strength of the debleed level that `clip` plays.
    static func strength(of clip: ClipID, in package: TemporaryPackage) throws -> Int? {
        let session = try package.read()
        let file = try #require(session.clip(clip)?.clip.file)
        return session.files[file]?.origin?.treatment.debleed?.decibels
    }

    /// The loudness drop in dB of `output` against `input` over the seconds `span`.
    static func drop(_ output: [Float], _ input: [Float], over span: Range<Int>) -> Double {
        let frames = span.lowerBound * DebleedConversation.rate..<span.upperBound * DebleedConversation.rate
        func energy(_ samples: [Float]) -> Double { samples[frames].reduce(0) { $0 + Double($1 * $1) } }
        return 10 * log10(energy(input) / max(energy(output), 1e-30))
    }

    /// C14: the command and the tool render the same bytes, give the same lines, and store the same
    /// treatment, with the Strength 10 of the sheet by default. The render cuts the guest in a
    /// guest-only span. An app reference prints no caption.
    @Test func cliMatchesToolBytes() async throws {
        let conversation = DebleedConversation.standard
        let (cli, tool) = (try Self.package(conversation), try Self.package(conversation))

        let run = try await cli.run("clip", "debleed", "PKG", "take1-1-1")
        let answers = try await mcp([toolCall(1, "clip_debleed", ["package": tool.path, "clips": ["take1-1-1"]])])

        try #require(run.status == 0, "\(run)")
        let file = try DenoiseCommandTests.played("take1-1-1", in: cli)
        #expect(run == CLIResult(status: 0, stdout: "take1-1-1\t\(file.id)\nReduced bleed in 1 clip.\n", stderr: ""))
        #expect(toolResult(answer(answers, id: 1)) == (String(run.stdout.dropLast()), false), "\(answers)")
        #expect(try cli.holdsTheSameSession(as: tool), "the tool and the command differ")
        let (cliWAV, toolWAV) = (
            try Data(contentsOf: cli.url.appending(path: "Clips/\(file.path)")),
            try Data(contentsOf: tool.url.appending(path: "Clips/\(file.path)"))
        )
        #expect(cliWAV == toolWAV, "the files differ")
        #expect(try Self.strength(of: "take1-1-1", in: cli) == 10)
        let output = try Self.samples(of: "take1-1-1", in: cli)
        let cut = Self.drop(output, conversation.mic, over: 2..<10)
        #expect(cut >= 6, "the guest-only span lost \(cut) dB")
        #expect(Self.scratch(cli).isEmpty && Self.scratch(tool).isEmpty, "a scratch folder stays")
    }

    /// C14: Control-C during the render, in the alignment and in the directions, leaves no new file, no
    /// scratch folder, and the same `session.xml`, and exits 130 with nothing on stdout. The child holds
    /// at the start of the step with its scratch folder made and says so on stderr
    /// (`DIRIGIBLE_DEBLEED_HOLD`), so the signal comes in that step at any load.
    @Test(arguments: [DebleedStep.lag, .directions]) func cancelLeavesNoFile(step: DebleedStep) async throws {
        let package = try Self.package()
        let before = (try package.xml(), DenoiseCommandTests.clips(package))
        let stopped = try await interruptAtHold(
            "clip", "debleed", package.path, "take1-1-1", environment: ["DIRIGIBLE_DEBLEED_HOLD": "\(step)"],
            hold: "hold \(step)\n", folder: package.folder, name: "render in \(step)"
        ) {
            #expect(!Self.scratch(package).isEmpty, "the held render has no scratch folder")
        }
        guard stopped else { return }

        #expect(DenoiseCommandTests.clips(package) == before.1, "\(DenoiseCommandTests.clips(package))")
        #expect(Self.scratch(package).isEmpty, "\(Self.scratch(package))")
        #expect(try package.xml() == before.0, "an interrupted render changed session.xml")
    }

    /// C14 and C23: a named device track is a reference. The command prints the caption on stderr, the
    /// tool puts it in its result, and an app reference prints none (`cliMatchesToolBytes`). The
    /// host is 30 dB under the guest in the device track, so the lag is the 30 ms path of the bleed.
    @Test func deviceReferenceWarns() async throws {
        let conversation = DebleedConversation.standard
        let reference = conversation.reference(hostDecibels: -30, delayMilliseconds: 6)
        let (cli, tool) = (
            try Self.package(conversation, reference: reference, track: "cohost", device: true),
            try Self.package(conversation, reference: reference, track: "cohost", device: true)
        )

        let run = try await cli.run("clip", "debleed", "PKG", "take1-1-1", "--reference", "cohost")
        let answers = try await mcp([
            toolCall(1, "clip_debleed", ["package": tool.path, "clips": ["take1-1-1"], "reference": "cohost"])
        ])

        let file = try DenoiseCommandTests.played("take1-1-1", in: cli)
        #expect(
            run
                == CLIResult(
                    status: 0, stdout: "take1-1-1\t\(file.id)\nReduced bleed in 1 clip.\n",
                    stderr: Self.deviceCaption + "\n"), "\(run)")
        let text = toolResult(answer(answers, id: 1))
        #expect(text == (run.stdout + Self.deviceCaption, false), "\(answers)")
    }
}
