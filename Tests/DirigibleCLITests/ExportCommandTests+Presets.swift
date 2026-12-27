import DirigibleCore
import Foundation
import Testing

/// `dirigible export --preset` (decision 0080, criterion E11). The package of `ExportCommandTests`:
/// the session rate is 48 000 Hz and the mix is stereo. `--out` is `<folder>/<prefix>`.
extension ExportCommandTests {
    func prefixOut(_ prefix: String = "Ep") -> String { out(prefix).path }

    /// Writes the session preset `name` as `mine`, then renames it in `session.xml`: a hand edit that
    /// gives a stored name the key of a built-in, which the library refuses to add.
    func storeShadow(named name: String) throws {
        try package.edit { session in
            let options = try PresetOptions(format: .flac(.bits16), layout: .mono, rate: .session, loudness: nil)
            try session.setExportPreset(ExportPreset(name: try PresetName("mine"), options: options))
        }
        let text = try String(contentsOf: package.sessionXML, encoding: .utf8)
        try text.replacing(#"name="mine""#, with: #"name="\#(name)""#).write(
            to: package.sessionXML, atomically: true, encoding: .utf8)
    }

    @Test func masterAndPodcastWriteTwoFilesAndTwoLines() async throws {
        let result = try await package.run(
            "export", "PKG", "--preset", "master", "--preset", "podcast", "--out", prefixOut())

        let lines = result.stdout.split(separator: "\n").map(String.init)
        #expect(result.status == 0 && result.stderr == "" && lines.count == 2, "\(result)")
        #expect(lines.first == out("Ep.wav").path, "the master preset has no loudness target: \(lines)")
        let podcast = try #require(lines.last)
        #expect(podcast.hasPrefix(out("Ep.mp3").path + "\tloudness -19."), "the podcast target is -19 LUFS: \(podcast)")
        #expect(try names() == ["Ep.mp3", "Ep.wav", "Show.dirigible"])
        let master = try facts(out("Ep.wav"))
        #expect(master.channels == 2 && master.rate == 48_000 && master.frames == 21_000, "\(master)")
        let mp3 = try facts(out("Ep.mp3"))
        #expect(mp3.channels == 1 && mp3.rate == 44_100, "\(mp3)")
    }

    /// A stored name that has the key of a built-in wins: `--preset Master` writes its options.
    @Test func aShadowedNameExportsTheSessionPreset() async throws {
        try storeShadow(named: "master")

        let result = try await package.run("export", "PKG", "--preset", "Master", "--out", prefixOut())

        #expect(result == CLIResult(status: 0, stdout: out("Ep.flac").path + "\n", stderr: ""), "\(result)")
        #expect(try names() == ["Ep.flac", "Show.dirigible"], "not the WAV of the built-in")
        let flac = try facts(out("Ep.flac"))
        #expect(flac.channels == 1, "the stored preset is mono: \(flac)")
    }

    /// Two files of one extension get the preset name in the file name.
    @Test func twoPresetsOfOneFormatNameTheirFiles() async throws {
        try storeShadow(named: "Solo")

        let result = try await package.run(
            "export", "PKG", "--preset", "Solo", "--preset", "master", "--preset", "podcast", "--out", prefixOut())

        #expect(result.status == 0 && result.stdout.split(separator: "\n").count == 3, "\(result)")
        #expect(try names() == ["Ep.flac", "Ep.mp3", "Ep.wav", "Show.dirigible"], "one file for each extension")
    }

    @Test func anExistingFileExitsTwoUntilReplace() async throws {
        let old = out("Ep.mp3")
        try Data("keep".utf8).write(to: old)

        let refused = try await package.run(
            "export", "PKG", "--preset", "master", "--preset", "podcast", "--out", prefixOut())

        let text = "Error: 1 file exists: \(old.path). Use --replace to replace it.\n"
        #expect(refused == CLIResult(status: 2, stdout: "", stderr: text), "\(refused)")
        #expect(try names() == ["Ep.mp3", "Show.dirigible"], "no file of the set is written")

        let replaced = try await package.run(
            "export", "PKG", "--preset", "master", "--preset", "podcast", "--out", prefixOut(), "--replace")
        #expect(replaced.status == 0, "\(replaced)")
        #expect(try facts(old).channels == 1, "the old file is the new MP3")
        #expect(try names() == ["Ep.mp3", "Ep.wav", "Show.dirigible"])
    }
}
