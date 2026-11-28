import DirigibleCore
import Foundation
import Testing

/// `dirigible chapters export` (run 2026-10-09-chapters-export, criteria C9 to C12). Track `t1`
/// has a clip at 0..<960 000, so the session ends at 20 s; chapters at 10 s and 12 s.
struct ChaptersCommandTests {
    let package: TemporaryPackage

    init() throws {
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "f1", path: "f1.wav", layout: .mono, length: 960_000))
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.place(Clip(id: "c1", file: "f1", start: 0, offset: 0, length: 960_000), on: "t1")
        try session.setMarker(Marker(id: "a", name: "Interview", position: 480_000, kind: .chapter))
        try session.setMarker(Marker(id: "b", name: "Outro", position: 576_000, kind: .chapter))
        package = try TemporaryPackage(session)
    }

    func out(_ name: String) -> URL { package.folder.appending(path: name) }

    /// The `startTime` values of a chapters file.
    func startTimes(_ url: URL) throws -> [Double] {
        let file = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let chapters = try #require(file["chapters"] as? [[String: Any]])
        return chapters.compactMap { $0["startTime"] as? Double }
    }

    /// C9.
    @Test func writesTheChaptersOfTheRange() async throws {
        let range = out("range.json")
        #expect(
            try await package.run("chapters", "export", "PKG", "--out", range.path, "--from", "480000")
                == CLIResult(status: 0, stdout: "", stderr: ""))
        #expect(try startTimes(range) == [0, 2])
        let whole = out("whole.json")
        #expect(
            try await package.run("chapters", "export", "PKG", "--out", whole.path)
                == CLIResult(status: 0, stdout: "", stderr: ""))
        #expect(try startTimes(whole) == [10, 12])
    }

    /// C10. Control: a write with no exists check replaces the old file.
    @Test func refusesAnExistingFile() async throws {
        let file = out("old.json")
        let old = Data("old bytes".utf8)
        try old.write(to: file)
        #expect(
            try await package.run("chapters", "export", "PKG", "--out", file.path)
                == CLIResult(status: 2, stdout: "", stderr: "Error: \(file.path) exists.\n"))
        #expect(try Data(contentsOf: file) == old, "the old bytes stay")
        #expect(
            try await package.run("chapters", "export", "PKG", "--out", file.path, "--replace")
                == CLIResult(status: 0, stdout: "", stderr: ""))
        #expect(try startTimes(file) == [10, 12])
    }

    /// C10. A dangling link at --out is an item: the command does not replace it.
    @Test func refusesADanglingLink() async throws {
        let link = out("link.json")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: out("none.json").path)
        #expect(try await package.run("chapters", "export", "PKG", "--out", link.path).status == 2)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == out("none.json").path)
    }

    /// C11.
    @Test func noChapterExitsOne() async throws {
        let file = out("none.json")
        #expect(
            try await package.run("chapters", "export", "PKG", "--out", file.path, "--to", "480000")
                == CLIResult(status: 1, stdout: "", stderr: "Error: no chapter in frames 0..<480000.\n"))
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    /// Code gate item 1. A chapter at or after the session end is past the audio: the file leaves
    /// it out, and stderr names it. A --to past the end is the end, so it changes nothing.
    @Test func chaptersPastTheEndGetAWarning() async throws {
        try package.edit { session in
            try session.setMarker(Marker(id: "c", name: "Credits", position: 960_000, kind: .chapter))
            try session.setMarker(Marker(id: "d", name: "Bonus", position: 1_000_000, kind: .chapter))
        }
        let file = out("past.json")
        #expect(
            try await package.run("chapters", "export", "PKG", "--out", file.path)
                == CLIResult(
                    status: 0, stdout: "",
                    stderr: """
                        Warning: chapter "Credits" at 960000 is at or after the session end 960000; the file leaves it out.
                        Warning: chapter "Bonus" at 1000000 is at or after the session end 960000; the file leaves it out.

                        """))
        #expect(try startTimes(file) == [10, 12])
        for to in ["1100000", "1099511627777"] {
            let wide = out("wide-\(to).json")
            let result = try await package.run("chapters", "export", "PKG", "--out", wide.path, "--to", to)
            #expect(
                result.status == 0 && result.stdout == "" && result.stderr.contains("\"Credits\" at 960000"),
                "\(result)")
            #expect(result.stderr.contains("\"Bonus\" at 1000000") && result.stderr.split(separator: "\n").count == 2)
            #expect(try startTimes(wide) == [10, 12], "--to \(to)")
        }
    }

    /// C5f, C3 of run 2026-10-11-chapters-in-file. "Outro 2" starts at the millisecond of "Outro",
    /// so the file leaves it out, and stderr names it. Code gate item E2: a JSON has no end of the
    /// audio, so the line gives only the time rule.
    @Test func aDroppedChapterPrintsAWarning() async throws {
        try package.edit { session in
            try session.setMarker(Marker(id: "c", name: "Outro 2", position: 576_010, kind: .chapter))
        }
        let file = out("dropped.json")
        #expect(
            try await package.run("chapters", "export", "PKG", "--out", file.path)
                == CLIResult(
                    status: 0, stdout: "",
                    stderr: """
                        Warning: chapter "Outro 2" at 576010 starts at the time of another chapter; the file leaves it out.

                        """))
        #expect(try startTimes(file) == [10, 12])
    }

    /// Code gate item 1. A session with chapters and no clip has no range: exit 1, not 64.
    @Test func aSessionWithNoAudioExitsOne() async throws {
        var session = Session(sampleRate: 48_000)
        try session.setMarker(Marker(id: "a", name: "Intro", position: 48_000, kind: .chapter))
        let empty = try TemporaryPackage(session)
        let file = empty.folder.appending(path: "none.json")
        #expect(
            try await empty.run("chapters", "export", "PKG", "--out", file.path)
                == CLIResult(
                    status: 1, stdout: "",
                    stderr: """
                        Warning: chapter "Intro" at 48000 is at or after the session end 0; the file leaves it out.
                        Error: the session has no audio, so it has no range.

                        """))
        #expect(!FileManager.default.fileExists(atPath: file.path))
        let to = try await empty.run("chapters", "export", "PKG", "--out", file.path, "--to", "96000")
        #expect(
            to.status == 1 && to.stderr.hasSuffix("Error: the session has no audio, so it has no range.\n"), "\(to)")
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    /// C12. Each refusal names its rule and makes no file. `export` accepts the same ranges.
    @Test(arguments: [
        (["--out", "x.csv"], "--out must end in .json or .txt."),
        (["--out", "x.json", "--from", "-1"], "The range must be 0 or more"),
        (["--out", "x.json", "--from", "480000", "--to", "480000"], "The range must be 0 or more"),
        (["--out", "x.json", "--from", "960000"], "--from must be before the session end, frame 960000."),
    ])
    func badArgumentsExit64(arguments: [String], reason: String) async throws {
        let result = try await package.run(
            ["chapters", "export", "PKG"] + arguments.map { $0.hasPrefix("x.") ? out($0).path : $0 })
        #expect(result.status == 64)
        #expect(result.stderr.contains(reason))
        #expect(!FileManager.default.fileExists(atPath: out(arguments[1]).path))
    }

    /// Run 2026-10-11-chapters-in-file, C3, C3b. A chapter image goes beside the JSON as
    /// `<stem>-<n>.<ext>`. An existing file of that name stops the command before any write, and
    /// `--replace` overwrites it.
    @Test func anExistingImageFileNeedsReplace() async throws {
        let image = try ArtworkName("0B3C5B2E-6F1A-4D2B-9E57-1C8F2A9D4E60.jpg")
        try FileManager.default.createDirectory(
            at: package.url.appending(path: image.path).deletingLastPathComponent(), withIntermediateDirectories: true)
        let bytes = Data("jpeg bytes".utf8)
        try bytes.write(to: package.url.appending(path: image.path))
        try package.edit { session in
            try session.setMarker(
                Marker(
                    id: "b", name: "Outro", position: 576_000, kind: .chapter,
                    url: try WebURL("https://example.com/outro"), image: image))
        }
        let (file, picture) = (out("show.json"), out("show-2.jpg"))
        let old = Data("old image".utf8)
        try old.write(to: picture)
        #expect(
            try await package.run("chapters", "export", "PKG", "--out", file.path)
                == CLIResult(status: 2, stdout: "", stderr: "Error: \(picture.path) exists.\n"))
        #expect(try Data(contentsOf: picture) == old, "the old image stays")
        #expect(!FileManager.default.fileExists(atPath: file.path), "no JSON")
        #expect(
            try await package.run("chapters", "export", "PKG", "--out", file.path, "--replace")
                == CLIResult(status: 0, stdout: "", stderr: ""))
        #expect(try Data(contentsOf: picture) == bytes)
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let chapters = try #require(json["chapters"] as? [[String: Any]])
        #expect(chapters[1]["img"] as? String == "show-2.jpg")
        #expect(chapters[1]["url"] as? String == "https://example.com/outro")
    }

    /// Code gate item D2. A chapter image file that is not in the package names the chapter and the
    /// command that sets its image, not the episode artwork. No file is written.
    @Test func aMissingChapterImageNamesTheChapter() async throws {
        let image = try ArtworkName("0B3C5B2E-6F1A-4D2B-9E57-1C8F2A9D4E60.jpg")
        try package.edit { session in
            try session.setMarker(Marker(id: "b", name: "Outro", position: 576_000, kind: .chapter, image: image))
        }
        let file = out("show.json")
        #expect(
            try await package.run("chapters", "export", "PKG", "--out", file.path)
                == CLIResult(
                    status: 2, stdout: "",
                    stderr: "Error: the image file of chapter \"Outro\" at 576000 is not in the package, or it is "
                        + "not downloaded. Set the image again with `dirigible marker set --id b --image <image> "
                        + "<package>`, or remove it with `--image \"\"`.\n"))
        #expect(!FileManager.default.fileExists(atPath: file.path), "a JSON")
    }

    /// `.txt` writes one `HH:MM:SS title` line for each
    /// chapter, and no image file. A list with no chapter at its start gets one warning line.
    @Test func writesATextList() async throws {
        let image = try ArtworkName("0B3C5B2E-6F1A-4D2B-9E57-1C8F2A9D4E60.jpg")
        try FileManager.default.createDirectory(
            at: package.url.appending(path: image.path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("jpeg bytes".utf8).write(to: package.url.appending(path: image.path))
        try package.edit { session in
            try session.setMarker(Marker(id: "b", name: "Outro", position: 576_000, kind: .chapter, image: image))
        }
        let range = out("range.txt")
        #expect(
            try await package.run("chapters", "export", "PKG", "--out", range.path, "--from", "480000")
                == CLIResult(status: 0, stdout: "", stderr: ""))
        #expect(try String(contentsOf: range, encoding: .utf8) == "00:00:00 Interview\n00:00:02 Outro\n")
        let whole = out("whole.txt")
        #expect(
            try await package.run("chapters", "export", "PKG", "--out", whole.path)
                == CLIResult(
                    status: 0, stdout: "",
                    stderr: "Warning: no chapter starts at 00:00:00; Apple Podcasts, Spotify, and YouTube want the "
                        + "first chapter there.\n"))
        #expect(try String(contentsOf: whole, encoding: .utf8) == "00:00:10 Interview\n00:00:12 Outro\n")
        let names = try FileManager.default.contentsOfDirectory(atPath: package.folder.path).sorted()
        #expect(names == ["Show.dirigible", "range.txt", "whole.txt"], "no image file")
    }

    /// The exits of `.json` hold for `.txt`.
    @Test func aTextListKeepsTheExits() async throws {
        let none = out("none.txt")
        #expect(
            try await package.run("chapters", "export", "PKG", "--out", none.path, "--to", "480000")
                == CLIResult(status: 1, stdout: "", stderr: "Error: no chapter in frames 0..<480000.\n"))
        #expect(!FileManager.default.fileExists(atPath: none.path))
        let file = out("old.txt")
        let old = Data("old bytes".utf8)
        try old.write(to: file)
        #expect(
            try await package.run("chapters", "export", "PKG", "--out", file.path, "--from", "480000")
                == CLIResult(status: 2, stdout: "", stderr: "Error: \(file.path) exists.\n"))
        #expect(try Data(contentsOf: file) == old, "the old bytes stay")
        #expect(
            try await package.run("chapters", "export", "PKG", "--out", file.path, "--from", "480000", "--replace")
                == CLIResult(status: 0, stdout: "", stderr: ""))
        #expect(try String(contentsOf: file, encoding: .utf8) == "00:00:00 Interview\n00:00:02 Outro\n")
        let inside = package.url.appending(path: "list.txt")
        let result = try await package.run("chapters", "export", "PKG", "--out", inside.path)
        #expect(result.status == 64 && result.stderr.contains("The output file must be outside the session package."))
        #expect(!FileManager.default.fileExists(atPath: inside.path))
    }
}
