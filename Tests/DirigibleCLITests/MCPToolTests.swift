import DirigibleCore
import Foundation
import Testing

@testable import DirigibleMCP

/// The tools of `dirigible mcp` that are not a plain edit row: `session_info`, `session_create`,
/// the lock, the pending take, and the argument checks (decision 0041).
struct MCPToolTests {
    let package: TemporaryPackage

    /// Track "a": clips A1 0..<1000, A2 2000..<3000, A3 5000..<6000 (file f, capture k1). Track
    /// "b": clip B1 0..<1000 (file g). File h has capture k2 and no clip. Markers at 3000 and 7000.
    init() throws {
        var session = Session(sampleRate: 48_000)
        for id in ["k1", "k2"] {
            try session.addCapture(
                Capture(
                    id: CaptureID(id), deviceUID: "usb", deviceName: "USB", hostTimeNanos: 1, sampleTime: 0,
                    nominalSampleRate: 48_000, measuredSampleRate: 48_000, latency: 0, resampledFromRate: nil,
                    driftCorrected: true))
        }
        try session.addFile(AudioFile(id: "f", path: "f.wav", layout: .mono, length: 480_000, capture: "k1"))
        try session.addFile(AudioFile(id: "g", path: "g.wav", layout: .mono, length: 480_000))
        try session.addFile(AudioFile(id: "h", path: "h.wav", layout: .mono, length: 480_000, capture: "k2"))
        try session.addTrack("a", name: "A", layout: .mono)
        try session.addTrack("b", name: "B", layout: .mono)
        for (id, start) in [("A1", 0), ("A2", 2000), ("A3", 5000)] {
            try session.place(Clip(id: ClipID(id), file: "f", start: Frames(start), offset: 0, length: 1000), on: "a")
        }
        try session.place(Clip(id: "B1", file: "g", start: 0, offset: 0, length: 1000), on: "b")
        try session.setMarker(Marker(id: "m1", name: "One", position: 3000, kind: .marker))
        try session.setMarker(Marker(id: "m2", name: "Two", position: 7000, kind: .chapter))
        package = try TemporaryPackage(session)
    }

    private func info(_ arguments: [String: Any] = [:]) async throws -> (text: String, isError: Bool) {
        let answers = try await mcp([toolCall(1, "session_info", arguments.merging(["package": package.path]) { $1 })])
        return toolResult(answer(answers, id: 1))
    }

    private func json(_ text: String) -> NSDictionary? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? NSDictionary
    }

    @Test func sessionInfoMatchesInfoJSON() async throws {
        let (text, isError) = try await info()
        let cli = try await dirigible("info", package.path, "--json")
        #expect(!isError && !text.contains("\n"), "one compact line: \(text)")
        #expect(json(text) != nil && json(text) == json(cli.stdout), "\(text)")

        let missing = package.folder.appending(path: "Gone.dirigible").path
        let answers = try await mcp([toolCall(1, "session_info", ["package": missing])])
        let refused = toolResult(answer(answers, id: 1))
        let cliRefused = try await dirigible("info", missing)
        #expect(refused.isError && refused.text == errorText(cliRefused), "\(refused)")
    }

    /// A clip touches the range at its edges, and a marker at `to` is in it.
    @Test func sessionInfoFilters() async throws {
        let byTrack = json(try await info(["tracks": ["b"]]).text)
        #expect((byTrack?["tracks"] as? [[String: Any]])?.map { $0["id"] as? String } == ["b"])
        #expect((byTrack?["files"] as? [[String: Any]])?.map { $0["id"] as? String } == ["g"])
        #expect((byTrack?["captures"] as? [Any])?.isEmpty == true, "file g has no capture")
        #expect((byTrack?["markers"] as? [Any])?.count == 2, "all markers")

        let byRange = json(try await info(["from": 1000, "to": 3000]).text)
        let tracks = byRange?["tracks"] as? [[String: Any]] ?? []
        let clips = tracks.map { ($0["clips"] as? [[String: Any]] ?? []).map { $0["id"] as? String ?? "" } }
        #expect(clips == [["A1", "A2"], ["B1"]], "A1 and B1 end at 1000, A2 starts in the range, A3 is out")
        #expect((byRange?["markers"] as? [[String: Any]])?.map { $0["id"] as? String } == ["m1"], "m1 is at to")
        #expect((byRange?["files"] as? [[String: Any]])?.map { $0["id"] as? String } == ["f", "g"])
        #expect((byRange?["captures"] as? [[String: Any]])?.map { $0["id"] as? String } == ["k1"])

        let unknown = try await info(["tracks": ["nope"]])
        #expect(unknown.isError && unknown.text == "no track \"nope\".", "\(unknown)")
    }

    @Test func sessionCreateMatchesCreate() async throws {
        let (tool, cli) = (try TemporaryPackage(), try TemporaryPackage())
        let other = tool.folder.appending(path: "Show.txt").path
        let answers = try await mcp([
            toolCall(1, "session_create", ["package": tool.path, "sample_rate": 1]),
            toolCall(2, "session_create", ["package": tool.path, "sample_rate": 48_000]),
            toolCall(3, "session_create", ["package": other, "sample_rate": 48_000]),
            toolCall(
                4, "session_create", ["package": cli.folder.appending(path: "Zero.dirigible").path, "sample_rate": 0]),
        ])
        #expect(try await dirigible("create", cli.path, "--sample-rate", "1").status == 0)
        #expect(toolResult(answer(answers, id: 1)) == ("OK", false))
        #expect(try tool.xml() == cli.xml())

        let exists = try await dirigible("create", cli.path, "--sample-rate", "48000")
        #expect(
            toolResult(answer(answers, id: 2)) == (errorText(exists).replacing(cli.path, with: tool.path), true),
            "a package that exists")
        #expect(toolResult(answer(answers, id: 3)) == ("The package path must end in .dirigible.", true))
        #expect(!FileManager.default.fileExists(atPath: other))
        let zero = toolResult(answer(answers, id: 4))
        #expect(
            zero == ("The sample rate must be more than 0 and 768000 or less.", true),
            "the text of dirigible create: \(zero)")
        #expect(!FileManager.default.fileExists(atPath: cli.folder.appending(path: "Zero.dirigible").path))
    }

    @Test func sessionCreateWithATemplate() async throws {
        let show = try TemplateShow()
        let target = show.target.path
        let answers = try await mcp([
            toolCall(1, "session_create", ["package": target, "template": show.template.path]),
            toolCall(2, "session_create", ["package": target, "template": show.template.path]),
            toolCall(
                3, "session_create", ["package": target, "template": show.template.path, "sample_rate": 48_000]),
            toolCall(4, "session_create", ["package": target]),
            toolCall(5, "session_create", ["package": target, "template": "Show.dirigible"]),
        ])

        #expect(toolResult(answer(answers, id: 1)) == ("OK", false))
        #expect(
            try Session(contentsOf: show.target) == (try Session(contentsOf: show.template.url).newEpisode().session))
        #expect(
            try Data(contentsOf: show.target.appending(path: "Clips/used.wav"))
                == Data(contentsOf: show.template.url.appending(path: "Clips/used.wav")))
        #expect(toolResult(answer(answers, id: 2)) == ("\(target) exists.", true), "a package that exists")
        let both = toolResult(answer(answers, id: 3))
        #expect(both.isError && both.text == "Give sample_rate or template, not both.", "\(both)")
        let neither = toolResult(answer(answers, id: 4))
        #expect(neither.isError && neither.text == "Give sample_rate or template.", "\(neither)")
        #expect(show.folderNames == ["New.dirigible", "Show.dirigible"])
        #expect(toolResult(answer(answers, id: 5)) == ("The argument \"template\" must be an absolute path.", true))
    }

    @Test func sessionCreateWithATemplateDropsTheTranscript() async throws {
        let show = try TemplateShow()
        #expect(TemplateShow.transcriptFiles(show.template.url).count == 1, "control: the template has a transcript")

        let answers = try await mcp([
            toolCall(1, "session_create", ["package": show.target.path, "template": show.template.path])
        ])

        #expect(toolResult(answer(answers, id: 1)) == ("OK", false))
        #expect(TemplateShow.transcriptFiles(show.target).isEmpty)
        let new = try Session(contentsOf: show.target)
        #expect(new.words().isEmpty)
        #expect(new.captures.keys.map(\.rawValue) == ["k1"], "the unused file and the orphan capture are gone")
    }

    @Test func aLockedPackageIsRefused() async throws {
        let before = try package.xml()
        let rename = toolCall(1, "track_rename", ["package": package.path, "track": "a", "name": "X"])
        let locked: [Answer]
        do {
            let lock = try PackageLock(package.url)
            defer { withExtendedLifetime(lock) {} }
            locked = try await mcp([rename])
        }
        #expect(toolResult(answer(locked, id: 1)) == ("\(package.path) is open in Dirigible.", true))
        #expect(try package.xml() == before)

        #expect(toolResult(answer(try await mcp([rename]), id: 1)) == ("OK", false), "control: no lock")
        #expect(try package.read().track("a")?.name == "X")
    }

    @Test func aPendingTakeIsRefused() async throws {
        try package.edit { session in
            try session.setRecording(
                Recording(take: 1, playheadFrame: 0, takeStartHostTimeNanos: 1, armedTracks: ["a"]))
        }
        let before = try package.xml()
        let answers = try await mcp([toolCall(1, "track_rename", ["package": package.path, "track": "a", "name": "X"])])
        #expect(
            toolResult(answer(answers, id: 1))
                == ("\(package.path) has a take that is not finalized; open it in Dirigible first.", true))
        #expect(try package.xml() == before)
    }

    /// C12: each ripple tool refuses a split take with the exit-3 text of the CLI. Control: an
    /// edit that is not a ripple changes the package.
    @Test func aSplitTakeRefusesARipple() async throws {
        let fixture = try await PlaceCommandTests()
        let before = try fixture.package.xml()
        let pkg = fixture.package.path
        let answers = try await mcp([
            toolCall(1, "clip_ripple_delete", ["package": pkg, "from": [0], "to": [48_000]]),
            toolCall(4, "clip_ripple_delete", ["package": pkg, "from": [0, 9_600], "to": [4_800, 48_000]]),
            toolCall(2, "clip_ripple_insert", ["package": pkg, "at": 0, "length": 48_000]),
            toolCall(3, "clip_ripple_trim", ["package": pkg, "clip": "take1-2-1", "edge": "end", "by": -4800]),
            toolCall(
                5, "clip_replace",
                ["package": pkg, "from": 96_000, "to": 120_000, "track": ["t2"], "at": 0, "until": 48_000]),
        ])
        let cli = try await fixture.package.run("clip", "ripple-delete", "PKG", "--from", "0", "--to", "48000")
        #expect(cli.status == 3)
        for id in 1...5 { #expect(toolResult(answer(answers, id: id)) == (errorText(cli), true), "ripple \(id)") }
        #expect(try fixture.package.xml() == before)

        let control = try await mcp([toolCall(1, "marker_set", ["package": pkg, "name": "M", "at": 0, "id": "m"])])
        #expect(toolResult(answer(control, id: 1)) == ("m", false))
        #expect(try fixture.package.xml() != before)
    }

    /// C17 of run 14: `backup_list` gives the names, newest first. `backup_revert` reverts and
    /// saves, and keeps a backup of the replaced session. A bad name changes nothing. The backup
    /// is from 2001, so the kept copy of the current file is newer on any test clock.
    @Test func backupToolsListAndRevert() async throws {
        let (pkg, name) = (package.path, "session-20011009T081530.250Z.xml")
        let none = try await mcp([toolCall(1, "backup_list", ["package": pkg])])
        #expect(toolResult(answer(none, id: 1)) == ("No backups.", false))
        let folder = package.url.appending(path: "Backups")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try TemporaryPackage(Session(sampleRate: 48_000)).xml().write(to: folder.appending(path: name))
        let before = try package.xml()

        let refused = try await mcp([
            toolCall(1, "backup_list", ["package": pkg]),
            toolCall(2, "backup_revert", ["package": pkg, "name": "notes.xml"]),
        ])
        #expect(toolResult(answer(refused, id: 1)) == (name, false))
        let bad = toolResult(answer(refused, id: 2))
        #expect(bad.isError && bad.text.contains("backup file name"), "\(bad)")
        #expect(try package.xml() == before && FileManager.default.subpaths(atPath: folder.path) == [name])

        let answers = try await mcp([
            toolCall(1, "backup_revert", ["package": pkg, "name": name]),
            toolCall(2, "backup_list", ["package": pkg]),
        ])
        #expect(toolResult(answer(answers, id: 1)) == ("OK", false))
        #expect(try package.read() == Session(sampleRate: 48_000))
        let names = toolResult(answer(answers, id: 2)).text.split(separator: "\n").map(String.init)
        #expect(names.count == 2 && names.last == name, "\(names)")
        let kept = try names.first.map { try Data(contentsOf: folder.appending(path: $0)) }
        #expect(kept == before, "the new backup holds the replaced session")
    }

    /// Run 2026-10-11-chapters-in-file, C8, G14: `marker_set` with only the ID and a URL keeps the
    /// kind, the name, the position, and the image of the marker.
    @Test func markerSetWithOnlyIDAndURLKeepsTheChapter() async throws {
        let image = try ArtworkName("0B3C5B2E-6F1A-4D2B-9E57-1C8F2A9D4E60.jpg")
        try package.edit { session in
            try session.setMarker(Marker(id: "c", name: "Part", position: 960, kind: .chapter, image: image))
        }
        let answers = try await mcp([
            toolCall(1, "marker_set", ["package": package.path, "id": "c", "url": "https://example.com/p"])
        ])
        #expect(toolResult(answer(answers, id: 1)) == ("c", false))
        #expect(
            try package.read().markers["c"]
                == Marker(
                    id: "c", name: "Part", position: 960, kind: .chapter, url: try WebURL("https://example.com/p"),
                    image: image))
    }

    /// C1 (decision 0048): on package files no tool records. With no app server, `record` gives
    /// a tool error that says how to record in the app, and the package does not change.
    @Test func recordOnFilesIsRefused() async throws {
        let before = try package.xml()
        let names = try FileManager.default.contentsOfDirectory(atPath: package.path).sorted()
        let answers = try await mcp([
            toolCall(1, "record", ["package": package.path, "seconds": 1, "arm": ["a"]])
        ])
        let expected =
            "To record, open \(package.path) in Dirigible and turn on Let agents edit open sessions in Settings. "
            + "A take needs the consent of the user in the app."
        #expect(toolResult(answer(answers, id: 1)) == (expected, true))
        #expect(try package.xml() == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: package.path).sorted() == names)
    }
}
