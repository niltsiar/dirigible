import DirigibleCore
import Foundation
import Testing

/// `dirigible track match-voice` (decision 0074, C15 and C20). Track `ref` holds clip `R` of the
/// file `r` (the reference), and tracks `t1` and `t2` hold clips `T1` and `T2` of the files `t1`
/// and `t2`. The reference is white noise and each target is the same kind of noise through a
/// low-pass, so a match has boosts and cuts.
struct MatchVoiceCommandTests {
    static let rate = 48_000

    /// Writes `Clips/<file>.wav` with `seconds` of noise from a fixed seed. With `dark`, a one-pole
    /// low-pass at about 1 kHz takes the highs out.
    static func write(_ file: String, seconds: Double, dark: Bool, in package: TemporaryPackage) throws {
        let frames = Int((seconds * Double(rate)).rounded())
        var samples: [Float] = []
        var (state, low) = (UInt64(7), 0.0)
        for _ in 0..<frames {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let noise = Double(state >> 11) / Double(1 << 53) * 2 - 1
            low += (noise - low) * 0.12
            samples.append(Float(dark ? low * 1.5 : noise * 0.3))
        }
        try writeFloatWAV(package.url.appending(path: "Clips/\(file).wav"), [samples])
    }

    /// The package: a reference of `reference` seconds, and a target of `targets[i]` seconds on
    /// track `t<i+1>`.
    static func package(reference: Double = 12, targets: [Double] = [12, 12]) throws -> TemporaryPackage {
        var session = Session(sampleRate: rate)
        let all =
            [("r", "ref", "R", reference)] + targets.enumerated().map { ("t\($0 + 1)", "t\($0 + 1)", "T\($0 + 1)", $1) }
        for (file, track, clip, seconds) in all {
            let length = Frames(Int((seconds * Double(rate)).rounded()))
            try session.addFile(AudioFile(id: FileID(file), path: "\(file).wav", layout: .mono, length: length))
            try session.addTrack(TrackID(track), name: track, layout: .mono)
            try session.place(
                Clip(id: ClipID(clip), file: FileID(file), start: 0, offset: 0, length: length), on: TrackID(track))
        }
        let package = try TemporaryPackage(session)
        try FileManager.default.createDirectory(
            at: package.url.appending(path: "Clips"), withIntermediateDirectories: true)
        for (file, _, _, seconds) in all { try write(file, seconds: seconds, dark: file != "r", in: package) }
        return package
    }

    /// The text of a boost or a cut in dB: `+4.2 dB`, `-3.1 dB`, and `0.0 dB` for none.
    static func decibels(_ value: Double) -> String { value == 0 ? "0.0 dB" : String(format: "%+.1f dB", value) }

    /// The line of a track with a match, from the stored value.
    static func line(_ track: String, in session: Session) throws -> String {
        let match = try #require(session.track(TrackID(track))?.match)
        let (boost, cut) = match.extremes(at: match.amount)
        return
            "\(track): match \(match.amount.percent) % (\(decibels(boost)), \(decibels(cut)))"
            + (match.isBypassed ? ", bypassed" : "")
    }

    /// One line for each track, with the stored amount and the largest boost and cut. The match has
    /// the name of the reference file, the default amount, and no bypass. No audio file changes.
    @Test func matchesAndPrints() async throws {
        let package = try Self.package()
        let before = DenoiseCommandTests.clips(package)

        let result = try await package.run("track", "match-voice", "PKG", "--reference", "R", "t1", "t2")

        let session = try package.read()
        let lines = try ["t1", "t2"].map { try Self.line($0, in: session) }
        #expect(
            result == CLIResult(status: 0, stdout: lines.joined(separator: "\n") + "\n", stderr: ""),
            "match-voice: \(result)")
        let match = try #require(session.track("t1")?.match)
        #expect(match.reference == "r" && match.amount == VoiceMatch.defaultAmount && !match.isBypassed)
        #expect(match.curve.decibels.contains { abs($0) > 1 }, "the curve is flat: \(match.curve.decibels)")
        #expect(session.track("ref")?.match == nil, "the reference track has no match")
        #expect(DenoiseCommandTests.clips(package) == before, "a match writes no audio file")
    }

    /// 1 and 100 pass; 0, 101, and `nan` exit 64 and change nothing.
    @Test(arguments: [("1", 0), ("100", 0), ("0", 64), ("101", 64), ("nan", 64), ("50.5", 64)])
    func amountRange(amount: String, status: Int32) async throws {
        let package = try Self.package()
        try package.edit { session in
            try session.setMatch([
                "t1": try VoiceMatch(
                    amount: VoiceMatch.defaultAmount, reference: "r", curve: [Double](repeating: 1, count: 25),
                    targetPowers: [Double](repeating: 1, count: 25))
            ])
        }
        let before = try package.xml()

        let result = try await package.run("track", "match-voice", "PKG", "--amount", amount, "t1")

        #expect(result.status == status, "\(amount): \(result)")
        let unchanged = try package.xml() == before
        #expect(status == 0 || unchanged, "\(amount) changed the package")
    }

    /// Control-C after the read leaves `session.xml` as it was and exits 130 with nothing on
    /// stdout. The child holds after the read and says so on stderr (`DIRIGIBLE_MATCH_HOLD`), so the
    /// signal comes before the save at any load.
    @Test func interruptWritesNothing() async throws {
        let package = try Self.package()
        let before = (try package.xml(), DenoiseCommandTests.clips(package))
        let stopped = try await interruptAtHold(
            "track", "match-voice", package.path, "--reference", "R", "t1",
            environment: ["DIRIGIBLE_MATCH_HOLD": "1"], folder: package.folder, name: "match")
        guard stopped else { return }

        #expect(try package.xml() == before.0, "an interrupted match changed session.xml")
        #expect(DenoiseCommandTests.clips(package) == before.1)
    }
}
