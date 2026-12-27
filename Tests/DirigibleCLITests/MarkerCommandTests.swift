import DirigibleCore
import Foundation
import Testing

struct MarkerCommandTests {
    let package: TemporaryPackage

    init() throws {
        package = try TemporaryPackage(Session(sampleRate: 48_000))
    }

    @Test func eachVerbAppliesItsEdit() async throws {
        #expect(
            try await package.run(
                "marker", "set", "PKG", "--id", "m1", "--name", "Intro", "--at", "48000", "--kind", "chapter")
                == CLIResult(status: 0, stdout: "m1\n", stderr: ""))
        #expect(try package.read().markers == ["m1": Marker(id: "m1", name: "Intro", position: 48_000, kind: .chapter)])

        #expect(
            try await package.run("marker", "set", "PKG", "--id", "m1", "--name", "Start", "--at", "0")
                == CLIResult(status: 0, stdout: "m1\n", stderr: ""))
        // G8 of run 2026-10-11-chapters-in-file: an omitted --kind keeps the kind of an existing marker.
        #expect(try package.read().markers == ["m1": Marker(id: "m1", name: "Start", position: 0, kind: .chapter)])

        let added = try await package.run("marker", "set", "PKG", "--name", "Note", "--at", "10")
        let id = MarkerID(String(added.stdout.dropLast()))
        #expect(added.status == 0 && UUID(uuidString: id.rawValue) != nil)
        #expect(try package.read().markers[id] == Marker(id: id, name: "Note", position: 10, kind: .marker))

        #expect(try await package.run("marker", "remove", "PKG", "m1") == CLIResult(status: 0, stdout: "", stderr: ""))
        #expect(try package.read().markers.keys.sorted() == [id])
    }

    /// Run 2026-10-11-chapters-in-file, C8: `--url` and `--image` set the fields. With `--id` of an
    /// existing marker, each option that is not given keeps its value, and an empty value clears it.
    @Test func aURLAndAnImageAreSetKeptAndCleared() async throws {
        let source = package.folder.appending(path: "art.jpg")
        try EpisodeCommandTests.writeImage(source, width: 300, height: 300)
        #expect(
            try await package.run(
                "marker", "set", "PKG", "--id", "m1", "--name", "Intro", "--at", "48000", "--kind", "chapter",
                "--url", "https://example.com/a", "--image", source.path)
                == CLIResult(status: 0, stdout: "m1\n", stderr: ""))
        let set = try #require(try package.read().markers["m1"])
        let image = try #require(set.image)
        #expect(set.url?.text == "https://example.com/a")
        #expect(try Data(contentsOf: package.url.appending(path: image.path)) == Data(contentsOf: source))

        #expect(try await package.run("marker", "set", "PKG", "--id", "m1", "--name", "Renamed").status == 0)
        var expected = set
        expected.name = "Renamed"
        #expect(try package.read().markers["m1"] == expected, "only the name changes")

        // Code gate item D5: the rule of the Marker pane, so the spaces around the URL go.
        #expect(
            try await package.run("marker", "set", "PKG", "--id", "m1", "--url", " https://example.com/b ").status == 0)
        #expect(try package.read().markers["m1"]?.url?.text == "https://example.com/b")
        #expect(try await package.run("marker", "set", "PKG", "--id", "m1", "--url", "").status == 0)
        expected.url = nil
        #expect(try package.read().markers["m1"] == expected, "the URL is cleared, the image stays")
        #expect(try await package.run("marker", "set", "PKG", "--id", "m1", "--image", "").status == 0)
        expected.image = nil
        #expect(try package.read().markers["m1"] == expected, "the image is cleared")
    }
}
