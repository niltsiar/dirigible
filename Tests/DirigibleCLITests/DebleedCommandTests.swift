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
    static let oneTrack = "Select clips on one track."
    static let strengthText = "A strength is an integer from 0 to 20."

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

    /// C14: Strength 21, a negative Strength, and a text that is not a number exit 64 with the range
    /// and change nothing. Near input: Strength 20 renders and is stored.
    @Test(arguments: ["21", "-1", "abc"]) func strengthOutsideItsRangeExits64(value: String) async throws {
        let package = try Self.package()
        let before = (try package.xml(), DenoiseCommandTests.clips(package))

        let result = try await package.run("clip", "debleed", "PKG", "take1-1-1", "--strength", value)

        #expect(result.status == 64 && result.stdout == "", "\(value): \(result)")
        #expect(result.stderr.contains(Self.strengthText), "\(value): \(result.stderr)")
        #expect((try package.xml(), DenoiseCommandTests.clips(package)) == before, "a refused call changed the package")
    }

    @Test func strengthTwentyRenders() async throws {
        let package = try Self.package()

        let result = try await package.run("clip", "debleed", "PKG", "take1-1-1", "--strength", "20")

        #expect(result.status == 0, "\(result)")
        #expect(try Self.strength(of: "take1-1-1", in: package) == 20)
    }

    /// C14: Control-C during the render, in the alignment and in the directions, leaves no new file, no
    /// scratch folder, and the same `session.xml`, and exits 130 with nothing on stdout. The child holds
    /// at the start of the step with its scratch folder made and says so on stderr
    /// (`DIRIGIBLE_DEBLEED_HOLD`), so the signal comes in that step at any load.
    @Test(arguments: [DebleedStep.lag, .directions]) func cancelLeavesNoFile(step: DebleedStep) async throws {
        let package = try Self.package()
        let before = (try package.xml(), DenoiseCommandTests.clips(package))
        let (stdout, stderr) = (package.folder.appending(path: "stdout"), package.folder.appending(path: "stderr"))
        let pid = try spawnDirigible(
            "clip", "debleed", package.path, "take1-1-1", environment: ["DIRIGIBLE_DEBLEED_HOLD": "\(step)"],
            output: (stdout, stderr))
        var status: Int32 = 0
        defer {
            if waitpid(pid, &status, WNOHANG) == 0 {
                kill(pid, SIGKILL)
                waitpid(pid, &status, 0)
            }
        }
        let hold = "hold \(step)\n"
        guard
            await untilHolds(
                "the render holds in \(step)", { (try? String(contentsOf: stderr, encoding: .utf8)) == hold })
        else { return }
        #expect(!Self.scratch(package).isEmpty, "the held render has no scratch folder")

        kill(pid, SIGINT)
        guard await waitForExit(pid, &status, "the render stops") else { return }

        #expect(status >> 8 == 128 + SIGINT && status & 0x7f == 0, "wait status \(status)")
        #expect(try String(contentsOf: stdout, encoding: .utf8) == "", "an interrupted render printed")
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

    /// C23: the host in the device track reaches it after the mic, so the pair lag is under 0 ms. The
    /// command and the tool refuse with the device text and write no file.
    @Test func deviceReferenceThatHoldsTheHostRefuses() async throws {
        let conversation = DebleedConversation.standard
        let reference = conversation.reference(hostDecibels: 0, delayMilliseconds: 6)
        let (cli, tool) = (
            try Self.package(conversation, reference: reference, track: "cohost", device: true),
            try Self.package(conversation, reference: reference, track: "cohost", device: true)
        )
        let before = (try cli.xml(), DenoiseCommandTests.clips(cli))
        let text = ClipRenderError.debleed(.deviceLead(track: "cohost")).message

        let run = try await cli.run("clip", "debleed", "PKG", "take1-1-1", "--reference", "cohost")
        let answers = try await mcp([
            toolCall(1, "clip_debleed", ["package": tool.path, "clips": ["take1-1-1"], "reference": "cohost"])
        ])

        #expect(run == CLIResult(status: 1, stdout: "", stderr: "Error: \(text)\n"), "\(run)")
        #expect(toolResult(answer(answers, id: 1)) == (text, true), "\(answers)")
        #expect((try cli.xml(), DenoiseCommandTests.clips(cli)) == before, "a refusal changed the package")
        #expect(try tool.xml() == before.0 && Self.scratch(tool).isEmpty)
    }

    /// C14 and C20: clips on two tracks refuse with the one-track text and write nothing. Near input:
    /// two clips of one track render.
    @Test func clipsOnTwoTracksRefused() async throws {
        let (two, tool, one) = (
            try Self.package(second: true), try Self.package(second: true), try Self.package(split: true)
        )
        let before = (try two.xml(), DenoiseCommandTests.clips(two))

        let run = try await two.run("clip", "debleed", "PKG", "take1-1-1", "second")
        let answers = try await mcp([
            toolCall(1, "clip_debleed", ["package": tool.path, "clips": ["take1-1-1", "second"]])
        ])
        let near = try await one.run("clip", "debleed", "PKG", "take1-1-1", "right")

        #expect(run.status == 1 && run.stdout == "" && run.stderr.contains(Self.oneTrack), "\(run)")
        let refused = toolResult(answer(answers, id: 1))
        #expect(refused.isError && refused.text.contains(Self.oneTrack), "\(answers)")
        #expect((try two.xml(), DenoiseCommandTests.clips(two)) == before, "a refusal changed the package")
        #expect(near.status == 0 && near.stdout.hasSuffix("Reduced bleed in 2 clips.\n"), "\(near)")
    }

    /// C5 and C19: with no guest in the mic no pair has a lag, so the command exits 1 with the no-bleed
    /// text and writes nothing.
    @Test func micWithNoBleedRefuses() async throws {
        let package = try Self.package(
            DebleedConversation(silentGuest: true), reference: DebleedConversation.standard.guest)
        let before = (try package.xml(), DenoiseCommandTests.clips(package))
        let text = ClipRenderError.debleed(.noBleed).message

        let run = try await package.run("clip", "debleed", "PKG", "take1-1-1")

        #expect(run == CLIResult(status: 1, stdout: "", stderr: "Error: \(text)\n"), "\(run)")
        #expect((try package.xml(), DenoiseCommandTests.clips(package)) == before, "a refusal changed the package")
    }

    /// C14, code gate 1 item 7: the exit code of the help. A reference take file that is missing, that
    /// does not read, or that is shorter than its length in the session is a source fault: exit 2 with
    /// the file named, and the package does not change.
    @Test(arguments: ["missing", "unreadable", "short"]) func takeFileFaultExits2(fault: String) async throws {
        let package = try Self.package()
        let call = package.url.appending(path: "\(clipsFolderName)/take1-2-1.wav")
        switch fault {
        case "missing": try FileManager.default.removeItem(at: call)
        case "unreadable": try Data(repeating: 7, count: 4_096).write(to: call)
        default: try Self.write(Array(DebleedConversation.standard.guest.prefix(DebleedConversation.rate)), to: call)
        }
        let before = (try package.xml(), DenoiseCommandTests.clips(package))

        let run = try await package.run("clip", "debleed", "PKG", "take1-1-1")

        #expect(run.status == 2 && run.stdout == "" && run.stderr.contains("\"take1-2-1\""), "\(fault): \(run)")
        #expect((try package.xml(), DenoiseCommandTests.clips(package)) == before, "a refusal changed the package")
    }

    /// The text of each refusal of a debleed request, for the command and the tool (decision 0087 D8).
    @Test(
        arguments: [
            (
                DebleedRefusal.ownTrack(clip: "a"),
                "the bleed reduction refuses clip \"a\": its own track cannot be the reference."
            ),
            (.noAppTrack, "the bleed reduction needs a reference: no other track records an app."),
            (
                .appTracks(["x", "y"]),
                "the bleed reduction needs a reference: the tracks \"x\", \"y\" record an app. Name one of them."
            ),
            (.noTakeTime(clip: "a"), "the bleed reduction refuses clip \"a\": its file has no take time."),
            (.noReferenceTake(take: 2), "the bleed reduction refuses: the reference track has no recording of take 2."),
            (
                .ownRecording(clip: "a"),
                "the bleed reduction refuses clip \"a\": the reference track holds only the recording of its own microphone."
            ),
            (
                .deviceLead(track: "t"),
                "the bleed reduction refuses the reference \"t\": its sound comes before the mic, so it holds the host voice."
            ),
            (.noBleed, "the bleed reduction refuses: the mic holds no bleed of the reference."),
            (.noDriftFit, "the bleed reduction refuses: the clock of the reference drifts too much against the mic."),
            (.media(file: "f", fault: .missing), "the bleed reduction refuses: the file \"f\" is missing."),
            (.media(file: "f", fault: .short(100)), "the bleed reduction refuses: the file \"f\" is too short."),
            (.media(file: "f", fault: .unreadable), "the bleed reduction refuses: the file \"f\" does not read."),
            (.severalTracks, "the bleed reduction refuses these clips: they are on more than one track. \(oneTrack)"),
            (
                .skipped(clip: "a", reason: .noPair),
                "the bleed reduction keeps clip \"a\" as it is: the clip has no guest speech."
            ),
            (
                .skipped(clip: "a", reason: .overlap),
                "the bleed reduction keeps clip \"a\" as it is: the clip overlaps another clip with a different repair."
            ),
        ] as [(DebleedRefusal, String)])
    func refusalTexts(refusal: DebleedRefusal, text: String) {
        let message = ClipRenderError.debleed(refusal).message

        #expect(message == text)
        #expect(!message.contains("failed") && !message.contains("error"), "C19: \(message)")
    }

    /// C19: the last line names the clips that the render reduced and the clips that kept their file. A
    /// count of skipped clips shows only when it is more than 0.
    @Test(
        arguments: [
            ([ClipID: DebleedSkip](), 1, "Reduced bleed in 1 clip."),
            (["a": .noPair], 2, "Reduced bleed in 2 clips. 1 clip had no guest speech."),
            (["a": .noPair, "b": .noPair], 1, "Reduced bleed in 1 clip. 2 clips had no guest speech."),
            (["a": .overlap], 1, "Reduced bleed in 1 clip. 1 clip overlaps another clip with a different repair."),
            (
                ["a": .overlap, "b": .overlap, "c": .noPair], 3,
                "Reduced bleed in 3 clips. 1 clip had no guest speech. "
                    + "2 clips overlap another clip with a different repair."
            ),
        ] as [([ClipID: DebleedSkip], Int, String)])
    func resultCountsSkippedClips(skipped: [ClipID: DebleedSkip], reduced: Int, text: String) {
        #expect(DebleedResult(skipped: skipped, device: false).summary(reduced: reduced) == text)
    }

    /// A clip that a run skips for its drift has a sentence of its own, for a bleed reduction, a repair,
    /// and a refusal. Fail: "1 clip had no guest speech.", a false reason.
    @Test func aDriftSkipHasItsOwnSentence() {
        let one = DebleedResult(skipped: ["a": .noDriftFit], device: false, reduces: false)
        let mixed = DebleedResult(skipped: ["a": .noDriftFit, "b": .noDriftFit, "c": .noPair], device: false)

        #expect(one.summary(reduced: 0) == "1 clip drifts too far from the reference track to align.")
        #expect(
            mixed.summary(reduced: 1)
                == "Reduced bleed in 1 clip. 1 clip had no guest speech. "
                + "2 clips drift too far from the reference track to align.")
        #expect(
            ClipRenderError.debleed(.skipped(clip: "a", reason: .noDriftFit)).message
                == "the bleed reduction keeps clip \"a\" as it is: the clip drifts too far from the reference track "
                + "to align.")
    }

    /// C19, code gate 1 item 6: a render that kept each clip as it was gives the counts line with 0
    /// reduced clips, for the command and the tool (one `lines`). Near input: a render that moved and
    /// skipped no clip gives "Nothing to change.".
    @Test func linesOfARunThatSkipsEachClip() {
        let skipped = DebleedResult(skipped: ["a": .noPair, "b": .overlap], device: false)

        #expect(
            ClipRenderWork.lines([], debleed: skipped) == [
                "Reduced bleed in 0 clips. 1 clip had no guest speech. "
                    + "1 clip overlaps another clip with a different repair."
            ])
        #expect(ClipRenderWork.lines([], debleed: DebleedResult(skipped: [:], device: false)) == ["Nothing to change."])
    }

    /// The help and the tool name the caption of a device reference (C14), and the stop text of a long
    /// call names the bleed reduction.
    @Test func helpAndToolNameTheDeviceReference() async throws {
        let help = try await dirigible("clip", "debleed", "--help")
        let tool = try #require(Tool.all.first { $0.name == "clip_debleed" })
        let work = ClipRenderWork(
            clips: ["c1"], request: try #require(ClipRenderWork.debleedRequest(reference: nil, strength: 10)))

        let words = help.stdout.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        #expect(help.status == 0 && words.contains(Self.deviceCaption), "\(help)")
        #expect(tool.description.contains(Self.deviceCaption), "\(tool.description)")
        #expect(
            serverStopMessage(.clipRender(work))
                == "Dirigible stopped its agent server, so the bleed reduction stopped. No clip changed.")
    }

    /// Code gate 1 item 16: the help, the tool, and the skill line say that the render lowers the call
    /// and does not remove it, and what the Strength sets: the extra cut after the subtraction. They
    /// give no promise of removal. Fail: "cancels it" with a strength that reads as the whole cut.
    @Test func helpAndToolSayTheCallStays() async throws {
        let help = try await dirigible("clip", "debleed", "--help")
        let tool = try #require(Tool.all.first { $0.name == "clip_debleed" })
        let strength = try #require(tool.params.first { $0.key == "strength" }?.schema["description"] as? String)
        let words = help.stdout.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let stays = "lowers the call and does not remove it: some of the call stays."
        let extra = "largest extra cut of the call in dB after the subtraction; at 0, only the subtraction runs."

        #expect(help.status == 0 && words.contains(stays) && words.contains(extra), "\(words)")
        #expect(tool.description.contains(stays) && strength.contains(extra), "\(tool.description)\n\(strength)")
        #expect(![words, tool.description].contains { $0.contains("cancels it") })
        #expect(AgentManual.debleedLine.contains("lowers the voice of a call in a mic track and does not remove it"))
    }
}
