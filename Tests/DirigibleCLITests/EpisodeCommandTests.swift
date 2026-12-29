import DirigibleCore
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

/// `dirigible episode set` and `show`, the MCP tool `episode_set`, and the MP3 tag of `dirigible
/// export` (decision 0045, criteria C5 and C8).
struct EpisodeCommandTests {
    let package: TemporaryPackage

    init() throws {
        package = try TemporaryPackage(Session(sampleRate: 48_000))
    }

    static let allOptions = [
        "--title", "Episodio 12: Café", "--show", "The Show", "--author", "Ana Pérez", "--composer",
        "Iñaki Trío", "--episode", "12", "--season", "3",
        "--date", "2026-10-09", "--language", "fre", "--copyright", "© 2026 Ana", "--explicit", "true", "--summary",
        "Short", "--notes", "Line 1\n\tLine 2", "--episode-url", "https://example.com/ep12", "--feed-url",
        "https://example.com/feed.xml", "--guid", "urn:uuid:1234",
    ]

    static func expected() throws -> Episode {
        var episode = Episode()
        episode.title = try EpisodeLine("Episodio 12: Café")
        episode.show = try EpisodeLine("The Show")
        episode.author = try EpisodeLine("Ana Pérez")
        episode.composer = try EpisodeLine("Iñaki Trío")
        episode.number = try EpisodeNumber(12)
        episode.season = try EpisodeNumber(3)
        episode.date = try CalendarDate("2026-10-09")
        episode.language = try LanguageCode("fra")
        episode.copyright = try EpisodeLine("© 2026 Ana")
        episode.explicit = true
        episode.summary = EpisodeNotes("Short")
        episode.notes = EpisodeNotes("Line 1\n\tLine 2")
        episode.episodeURL = try WebURL("https://example.com/ep12")
        episode.feedURL = try WebURL("https://example.com/feed.xml")
        episode.guid = try EpisodeLine("urn:uuid:1234")
        return episode
    }

    @Test func setStoresEachFieldAndShowPrintsThem() async throws {
        #expect(
            try await package.run(["episode", "set", "PKG"] + Self.allOptions)
                == CLIResult(status: 0, stdout: "", stderr: ""))
        #expect(try package.read().episode == Self.expected())

        let shown = try await package.run("episode", "show", "PKG")
        #expect(shown.status == 0 && shown.stderr == "")
        #expect(
            shown.stdout == """
                {
                  "author" : "Ana Pérez",
                  "composer" : "Iñaki Trío",
                  "copyright" : "© 2026 Ana",
                  "date" : "2026-10-09",
                  "episode" : 12,
                  "episode_url" : "https://example.com/ep12",
                  "explicit" : true,
                  "feed_url" : "https://example.com/feed.xml",
                  "guid" : "urn:uuid:1234",
                  "language" : "fra",
                  "notes" : "Line 1\\n\\tLine 2",
                  "season" : 3,
                  "show" : "The Show",
                  "summary" : "Short",
                  "title" : "Episodio 12: Café"
                }

                """, "show printed: \(shown.stdout)")
        let info = try await package.run("info", "PKG", "--json")
        #expect(
            info.stdout.contains("\"episode\" : {") && info.stdout.contains("\"version\" : 29"), "info: \(info.stdout)")
    }

    @Test func anEmptyValueClearsOnlyItsField() async throws {
        _ = try await package.run(["episode", "set", "PKG"] + Self.allOptions)
        #expect(
            try await package.run(
                "episode", "set", "PKG", "--title", "", "--composer", "", "--episode", "", "--explicit", "false"
            )
            .status == 0)
        var expected = try Self.expected()
        expected.title = nil
        expected.composer = nil
        expected.number = nil
        expected.explicit = false
        #expect(try package.read().episode == expected)
    }

    @Test func notesComeFromAFileOrStdin() async throws {
        let file = package.folder.appending(path: "notes.txt")
        try Data("From a file\r\nline 2\n".utf8).write(to: file)
        #expect(try await package.run("episode", "set", "PKG", "--notes-file", file.path).status == 0)
        #expect(try package.read().episode.notes?.text == "From a file\nline 2\n")

        try Data("From stdin".utf8).write(to: file)
        let result = try await dirigible(["episode", "set", package.path, "--notes-file", "-"], input: file)
        #expect(result.status == 0 && result.stderr == "", "stderr: \(result.stderr)")
        #expect(try package.read().episode.notes?.text == "From stdin")

        // Code gate 1 item 8: a file that is not UTF-8 is refused, not read with U+FFFD.
        try Data([0x41, 0xFF, 0x42]).write(to: file)
        let before = try package.xml()
        let refused = try await package.run("episode", "set", "PKG", "--notes-file", file.path)
        #expect(refused.status == 64 && refused.stderr.hasPrefix("Error: --notes-file is not UTF-8 text.\n"))
        #expect(try package.xml() == before)
    }

    @Test func theMCPToolSetsTheFields() async throws {
        let pkg = package.path
        let answers = try await mcp([
            toolCall(
                1, "episode_set",
                [
                    "package": pkg, "title": "Episodio 12: Café", "composer": "Iñaki Trío", "episode": "12",
                    "explicit": true,
                ]),
            toolCall(2, "episode_set", ["package": pkg, "season": "0"]),
        ])
        #expect(toolResult(answer(answers, id: 1)) == ("OK", false))
        #expect(toolResult(answer(answers, id: 2)) == ("An episode or season number is from 1 to 99999, not 0.", true))
        var expected = Episode()
        expected.title = try EpisodeLine("Episodio 12: Café")
        expected.composer = try EpisodeLine("Iñaki Trío")
        expected.number = try EpisodeNumber(12)
        expected.explicit = true
        #expect(try package.read().episode == expected)
    }

    /// Writes a one-color JPEG of `width` x `height` pixels.
    static func writeImage(_ url: URL, width: Int, height: Int) throws {
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 0.8, green: 0.4, blue: 0.2, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(destination))
    }

    @Test func artworkCopiesTheImageAndAnEmptyValueClearsIt() async throws {
        let image = package.folder.appending(path: "cover.jpg")
        try Self.writeImage(image, width: 300, height: 300)
        #expect(
            try await package.run("episode", "set", "PKG", "--artwork", image.path)
                == CLIResult(status: 0, stdout: "", stderr: ""))
        let name = try #require(try package.read().episode.artwork)
        #expect(try Data(contentsOf: package.url.appending(path: name.path)) == Data(contentsOf: image))
        let shown = try await package.run("episode", "show", "PKG").stdout
        #expect(shown.contains("\"artwork\" : \"\(name.path)\""), "show printed: \(shown)")

        #expect(try await package.run("episode", "set", "PKG", "--artwork", "").status == 0)
        #expect(try package.read().episode.artwork == nil)
        #expect(FileManager.default.fileExists(atPath: package.url.appending(path: name.path).path), "the file stays")
    }

    @Test func theMCPToolSetsTheArtwork() async throws {
        let image = package.folder.appending(path: "cover.jpg")
        let wide = package.folder.appending(path: "wide.jpg")
        try Self.writeImage(image, width: 300, height: 300)
        try Self.writeImage(wide, width: 300, height: 200)
        let answers = try await mcp([
            toolCall(1, "episode_set", ["package": package.path, "artwork": image.path, "title": "T"]),
            toolCall(2, "episode_set", ["package": package.path, "artwork": wide.path]),
            toolCall(3, "episode_set", ["package": package.path, "artwork": "cover.jpg"]),
        ])
        #expect(toolResult(answer(answers, id: 1)) == ("OK", false))
        #expect(toolResult(answer(answers, id: 2)) == ("the artwork is 300 x 200 pixels; it must be square.", true))
        #expect(toolResult(answer(answers, id: 3)) == ("The argument \"artwork\" must be an absolute path.", true))
        let episode = try package.read().episode
        #expect(episode.title?.text == "T" && episode.artwork != nil)
    }
}
