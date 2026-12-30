import Foundation
import Testing

/// The Podcasting 2.0 JSON form of `transcript export` (decision 0061, criteria C1 and C13 of run transcript-json).
extension TranscriptExportCommandTests {
    /// C1. One segment for each subtitle, with its times in seconds and the track name as the speaker.
    @Test func theJSONForm() async throws {
        try await importBoth()

        let json = try await export("out.json")

        #expect(json.result == CLIResult(status: 0, stdout: "", stderr: ""), "\(json.result)")
        #expect(
            json.text == """
                {"version":"1.0.0","segments":[
                {"body":"Hello there.","endTime":3.5,"speaker":"host","startTime":1},
                {"body":"I am fine.","endTime":3,"speaker":"guest","startTime":2},
                {"body":"How are you?","endTime":5.12,"speaker":"host","startTime":3.5},
                {"body":"And you there?","endTime":7,"speaker":"guest","startTime":6},
                {"body":"Fine, thanks.","endTime":51,"speaker":"host","startTime":50.004}
                ]}

                """)
    }

    /// C13. A JSON file with no names that a new session imports exports the same bytes, for phrases and for words.
    @Test(
        arguments: [
            (TranscriptExportCommandTests.srt, "t.srt", []),
            (TranscriptExportCommandTests.words, "t.json", ["--each-word"]),
        ] as [(String, String, [String])])
    func anImportedJSONExportsTheSameFile(text: String, name: String, flags: [String]) async throws {
        /// The JSON export of a new session with `text` as its one transcript.
        func exported(_ text: String, name: String) async throws -> String {
            let tests = try Self()
            try await tests.importText(text, name: name)
            let out = tests.package.folder.appending(path: "out.json")
            let result = try await tests.package.run(["transcript", "export", "PKG", "--out", out.path] + flags)
            try #require(result == CLIResult(status: 0, stdout: "", stderr: ""), "\(result)")
            return try String(contentsOf: out, encoding: .utf8)
        }

        let first = try await exported(text, name: name)
        let second = try await exported(first, name: "u.json")

        #expect(second == first)
    }
}
