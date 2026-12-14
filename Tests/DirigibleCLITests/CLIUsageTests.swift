import DirigibleCore
import Foundation
import Testing

@testable import DirigibleMCP

/// A parse refusal of the commands that build their work with a `parse` is a usage error: exit 64,
/// the refusal text of that `parse` on stderr, and the package as it was (decision 0011).
struct CLIUsageTests {
    struct Case: CustomTestStringConvertible, Sendable {
        let arguments: [String]
        let text: String
        var testDescription: String { arguments.joined(separator: " ") }
    }

    private static func refusal<Work>(_ parsed: Result<Work, ToolError>) -> String {
        if case .failure(let error) = parsed { return error.message }
        return "the parse accepts these arguments"
    }

    static let cases: [Case] = [
        Case(
            arguments: ["duck", "PKG", "--attack", "-1"],
            text: refusal(
                DuckWork.parse(
                    speech: [], music: [], from: nil, to: nil, depth: nil, attack: -1, release: nil, threshold: nil,
                    hold: nil))),
        Case(
            arguments: ["clip", "level-over-time", "PKG", "c1", "--from", "10"],
            text: refusal(RideWork.parse(clips: ["c1"], clear: false, from: 10, to: nil))),
        Case(
            arguments: ["track", "match-voice", "PKG", "--amount", "0", "t1"],
            text: refusal(
                MatchWork.parse(
                    tracks: ["t1"], reference: nil, from: nil, to: nil, amount: 0, bypass: nil, remove: false))),
        Case(
            arguments: ["track", "eq", "PKG", "t1"],
            text: refusal(
                EQWork.parse(
                    tracks: ["t1"], preset: nil, highPass: nil, low: nil, mid: nil, high: nil, bypass: nil))),
        Case(
            arguments: ["silences", "PKG", "--threshold", "0"],
            text: refusal(
                ReadWork.silences(from: 0, to: nil, tracks: [], threshold: 0, minLength: nil, spelling: .cli))),
        Case(
            arguments: ["nearest-pause", "PKG", "--at", "-1"],
            text: refusal(
                ReadWork.nearestPause(at: -1, window: nil, tracks: [], threshold: nil, minLength: nil, spelling: .cli))),
        Case(
            arguments: ["meter", "PKG", "--step", "0"],
            text: refusal(ReadWork.meter(from: 0, to: nil, tracks: [], step: 0, spelling: .cli))),
    ]

    @Test(arguments: cases)
    func eachParseRefusalExits64WithItsText(_ refused: Case) async throws {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "t1", layout: .mono)
        let package = try TemporaryPackage(session)
        let before = try package.xml()

        let result = try await package.run(refused.arguments)

        #expect(result.status == 64, "\(result)")
        #expect(result.stderr.contains("Error: \(refused.text)\n"), "\(result.stderr)")
        #expect(try package.xml() == before, "a refused command changed session.xml")
    }
}
