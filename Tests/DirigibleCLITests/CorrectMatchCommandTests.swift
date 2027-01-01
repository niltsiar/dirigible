import DirigibleCore
import Foundation
import Testing

/// `dirigible transcript correct --match` (run correct-all-places, criterion C7).
struct CorrectMatchCommandTests {
    let package: TemporaryPackage

    init() throws { package = try TemporaryPackage(Self.session()) }

    /// `TranscriptCommandTests.session` with a word each half second from 48000 on the host track. A cut at 168000 goes
    /// between the second "pod" and its "cast".
    static func session() throws -> Session {
        var session = try TranscriptCommandTests.session()
        let texts = ["C,", "pod", "cast.", "C#", "Pod", "cast"]
        let words = texts.enumerated().map { index, text in
            #"{"word":"\#(text)","start":\#(1 + Double(index) / 2),"end":\#(1.5 + Double(index) / 2)}"#
        }
        _ = try session.importTranscript(
            TranscriptFile(data: Data(#"{"words":[\#(words.joined(separator: ","))]}"#.utf8)), name: "words.json",
            track: "host", at: 0)
        _ = try session.split("H", at: 168_000, rightID: "R")
        return session
    }

    func correct(_ match: String, to text: String) async throws -> CLIResult {
        try await package.run("transcript", "correct", "PKG", "--match", match, "--text", text)
    }

    static let staying =
        "Not corrected: 1.5.144000@H 1.6.168000@R (Pod cast): these words cross a cut or a subtitle. Correct the words "
        + "on each side apart.\n"

    @Test func matchCorrectsEachPlace() async throws {
        let corrected = try await correct("pod cast", to: "podcast")
        #expect(corrected == CLIResult(status: 0, stdout: "Corrected 1 place.\n", stderr: Self.staying))
        #expect(try package.read().words().map(\.text) == ["C,", "podcast.", "C#", "Pod", "cast"])

        let both = try await correct("c", to: "Go")
        #expect(both == CLIResult(status: 0, stdout: "Corrected 1 place.\n", stderr: ""))
        #expect(try package.read().words().map(\.text) == ["Go,", "podcast.", "C#", "Pod", "cast"])

        let removed = try await correct("cast", to: "")
        #expect(removed == CLIResult(status: 0, stdout: "Corrected 1 place.\n", stderr: ""))
        #expect(try package.read().words().map(\.text) == ["Go,", "podcast.", "C#", "Pod"])
    }

    /// The list before the call has the "C" that changes and the "C#" that stays.
    @Test func wordsListsEachWordThatChanges() async throws {
        let listed = try await package.run("transcript", "words", "PKG", "--match", "C")
        #expect(listed.stdout == "1.1.48000@H\t48000\t72000\thost\tC,\n1.4.120000@H\t120000\t144000\thost\tC#\n")
        _ = try await correct("C", to: "Go")
        #expect(try package.read().words().map(\.text) == ["Go,", "pod", "cast.", "C#", "Pod", "cast"])
    }

    @Test func aPhraseWithNoPlaceChangesNoFile() async throws {
        func file() throws -> (id: Int?, data: Data) {
            let url = package.url.appending(path: "session.xml")
            return (
                try FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? Int,
                try package.xml()
            )
        }
        let before = try file()
        #expect(
            try await correct("nobody", to: "a") == CLIResult(status: 0, stdout: "Corrected 0 places.\n", stderr: ""))
        #expect(try file() == before, "the same file with the same bytes")
        _ = try await correct("pod", to: "pot")
        #expect(try file() != before)
    }

    @Test func matchOrOccurrencesIsAUsageError() async throws {
        let before = try package.xml()
        let both = try await package.run(
            "transcript", "correct", "PKG", "1.1.48000@H", "--match", "C", "--text", "a")
        #expect(both.status == 64 && both.stderr.contains("Give the occurrences or --match, not both."), "\(both)")
        let neither = try await package.run("transcript", "correct", "PKG", "--text", "a")
        #expect(neither.status == 64 && neither.stderr.contains("Give the occurrences or --match."), "\(neither)")
        let control = try await correct("C", to: "a\u{7}")
        #expect(control.status == 1 && control.stderr.contains("has a control character"), "\(control)")
        #expect(try package.xml() == before)
    }
}
