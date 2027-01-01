import Foundation
import Testing

@testable import DirigibleCore

/// `dirigible reading` and its tools (decision 0090, C19, C20, and C23): each use says which reading plays and what
/// moved, and a refusal exits 1 with one `Error:` line and no change.
struct ReadingCommandTests {
    let package: TemporaryPackage

    /// At 48 kHz, "B" follows the passage "talk" of `plant` on t1, and "W" on t2 is later than both.
    init() throws {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.addTrack("t2", name: "Guest", layout: .mono)
        try session.addFile(AudioFile(id: "show", path: "show.wav", layout: .mono, length: 960_000))
        try Self.plant(at: 96_000, in: &session)
        try session.place(Clip(id: "B", file: "show", start: 192_000, offset: 192_000, length: 96_000), on: "t1")
        try session.place(Clip(id: "W", file: "show", start: 480_000, offset: 480_000, length: 48_000), on: "t2")
        package = try TemporaryPackage(session)
    }

    /// Adds the passage "talk" to t1 at `start`. Reading 2 plays. Readings 1 and 2 have 2 s, and reading 3 has 1 s.
    static func plant(at start: Frames, in session: inout Session) throws {
        let clips = [("old", 96_000), ("new", 96_000), ("short", 48_000)].map { name, length in
            Clip(id: ClipID(name), file: FileID(name), start: 0, offset: 0, length: Frames(length))
        }
        for clip in clips {
            try session.addFile(AudioFile(id: clip.file, path: "\(clip.file).wav", layout: .mono, length: clip.length))
        }
        var placed = clips[1]
        placed.start = start
        placed.link = PassageLink(passage: "talk", position: 0)
        try session.place(placed, on: "t1")
        session.passages = [
            try Passage(
                id: "talk", layout: .mono, playing: 2,
                readings: clips.enumerated().map { Reading(number: $0 + 1, length: $1.length, clips: [$1]) },
                files: session.files)
        ]
    }

    static func cover(_ range: Range<Frames>, in session: inout Session) throws {
        let length = range.upperBound - range.lowerBound
        try session.place(Clip(id: "Z", file: "show", start: range.lowerBound, offset: 0, length: length), on: "t1")
    }

    private func success(_ lines: String...) -> CLIResult {
        CLIResult(status: 0, stdout: lines.map { $0 + "\n" }.joined(), stderr: "")
    }

    private func use(_ number: Int, _ options: String...) async throws -> CLIResult {
        try await package.run(["reading", "use", "PKG", "talk", "\(number)"] + options)
    }

    private func start(_ clip: ClipID) throws -> Frames? { try package.read().clip(clip)?.clip.start }

    /// The file and the range of each clip of the passage.
    private func playing() throws -> [String] {
        try package.read().tracks.flatMap(\.clips).filter { $0.link != nil }.map {
            "\($0.file) \($0.start) \($0.end)"
        }
    }

    @Test func readingUseChangesTheAudioAndSaysWhich() async throws {
        #expect(
            try await package.run("reading", "list", "PKG")
                == success(
                    "passage talk track t1 from 96000 to 192000", "reading 1 length 96000",
                    "reading 2 length 96000 plays", "reading 3 length 48000"))

        #expect(try await use(1) == success("Reading 1 of passage \"talk\" plays now.", "No other audio moved."))
        #expect(try playing() == ["old 96000 192000"])
        #expect(
            try await use(3)
                == success(
                    "Reading 3 of passage \"talk\" plays now.",
                    "The later audio of all tracks moved 1000 ms to the left."))
        #expect(try playing() == ["short 96000 144000"])
        #expect(try start("B") == 144_000 && start("W") == 432_000)
        #expect(
            try await use(2)
                == success(
                    "Reading 2 of passage \"talk\" plays now.",
                    "The later audio of all tracks moved 1000 ms to the right."))
        #expect(try playing() == ["new 96000 192000"])
        #expect(try start("B") == 192_000 && start("W") == 480_000)
    }

    enum MovedPart: CaseIterable { case earlier, otherTrack }

    /// The second half of the reading that plays moves. Control: the list gives the length that the file has.
    @Test(arguments: MovedPart.allCases) func theListGivesThePlaceOfNow(part: MovedPart) async throws {
        try package.edit { session in
            let right = try session.split("new", at: 144_000)
            switch part {
            case .earlier: try session.nudge([right], by: -10_000)
            case .otherTrack: try session.move(right, to: "t2", start: 144_000)
            }
        }
        let list = try await package.run("reading", "list", "PKG").stdout.split(separator: "\n")
        let place =
            part == .earlier
            ? "track t1 from 96000 to 182000" : "track t1 from 96000 to 192000 track t2 from 96000 to 192000"
        #expect(list.first == "passage talk \(place)")
        #expect(list.contains("reading 2 length \(part == .earlier ? 86_000 : 96_000) plays"), "\(list)")
    }

    enum Before: CaseIterable { case coverAtEnd, coverAtStart, rippleTrim, shortRippleTrim }

    /// Controls: the text has no line for a clip over an end, and a ripple edit counts as a cover.
    @Test(arguments: Before.allCases) func aUseSaysWhatMovedAndWhatDoesNotPlay(before: Before) async throws {
        let lines: [String]
        try package.edit { session in
            switch before {
            case .coverAtEnd: try Self.cover(168_000..<192_000, in: &session)
            case .coverAtStart: try Self.cover(96_000..<120_000, in: &session)
            case .rippleTrim:
                try session.rippleTrim("new", edge: .end, by: -24_000, on: ["t1", "t2"], naming: [])
            case .shortRippleTrim:
                try session.rippleTrim("new", edge: .end, by: -10, on: ["t1", "t2"], naming: [])
            }
        }
        switch before {
        case .coverAtEnd:
            lines = [
                "No other audio moved.", "At the end, 500 ms of the reading do not play: the next clip covers them.",
            ]
        case .coverAtStart:
            lines = [
                "No other audio moved.",
                "At the start, 500 ms of the reading do not play: the clip before it, or the start of the session, "
                    + "covers them.",
            ]
        case .rippleTrim: lines = ["The later audio of all tracks moved 500 ms to the right."]
        case .shortRippleTrim: lines = ["The later audio of all tracks moved less than 1 ms to the right."]
        }
        let text = (["Reading 1 of passage \"talk\" plays now."] + lines).joined(separator: "\n")
        #expect(try await use(1) == success(text))
    }

    enum Obstacle: CaseIterable { case voice, marker }

    /// The refusal names what is in the way and the option that gets past it.
    @Test(arguments: Obstacle.allCases) func keepTimeGetsPastAnotherVoiceAndAMarker(obstacle: Obstacle) async throws {
        try package.edit { session in
            switch obstacle {
            case .voice:
                let clip = Clip(id: "V", file: "show", start: 150_000, offset: 0, length: 4_800)
                try session.place(clip, on: "t2")
            case .marker: try session.setMarker(Marker(id: "m", name: "m", position: 150_000, kind: .marker))
            }
        }
        let before = try package.xml()
        let refused = try await use(3)
        #expect(refused.status == 1 && refused.stdout.isEmpty, "\(refused)")
        #expect(refused.stderr.contains(obstacle == .voice ? "track \"t2\" has a clip" : "at frame 150000"))
        #expect(refused.stderr.contains("--keep-time (keep_time in the tool)"), "\(refused.stderr)")
        #expect(try package.xml() == before)

        #expect(
            try await use(3, "--keep-time")
                == success("Reading 3 of passage \"talk\" plays now.", "No other audio moved."))
        #expect(try playing() == ["short 96000 144000"])
        #expect(try start("B") == 192_000 && start("W") == 480_000)
    }

    @Test func aRefusalChangesNothing() async throws {
        try package.edit { try Self.cover(96_000..<144_000, in: &$0) }
        let refusals: [([String], String)] = [
            (["use", "PKG", "ghost", "1"], "no passage \"ghost\"."),
            (["use", "PKG", "talk", "9"], "passage \"talk\" has no reading 9."),
            (
                ["use", "PKG", "talk", "3"],
                "other clips cover all audio of reading 3 of passage \"talk\". When only the clip after the passage "
                    + "covers it, --keep-time (keep_time in the tool) can play its start."
            ),
            (
                ["remove", "PKG", "talk", "2"],
                "reading 2 of passage \"talk\" plays now, so it cannot be removed. Use another reading first."
            ),
        ]
        let before = try package.xml()
        for (arguments, message) in refusals {
            let result = try await package.run(["reading"] + arguments)
            #expect(result == CLIResult(status: 1, stdout: "", stderr: "Error: \(message)\n"), "\(arguments)")
            #expect(try package.xml() == before, "\(arguments) changed session.xml")
        }
    }

    /// The end of reading 1 was under a clip at its use, and that clip is gone.
    @Test func aUseOfTheReadingThatPlaysFillsTheSilence() async throws {
        try package.edit { try Self.cover(168_000..<192_000, in: &$0) }
        #expect(try await use(1).status == 0)
        try package.edit { try $0.removeClips(["Z"]) }
        #expect(try playing() == ["old 96000 168000"])
        #expect(try await use(1) == success("Reading 1 of passage \"talk\" plays now.", "No other audio moved."))
        #expect(try playing().last?.hasSuffix(" 192000") == true)
    }

    /// C20: the file of a reading is in use until the removal of the reading. The first save also keeps a backup of the
    /// session before it, and a file that a backup uses stays.
    @Test func aRemovalFreesTheFileForThePrune() async throws {
        let clips = package.url.appending(path: clipsFolderName)
        try FileManager.default.createDirectory(at: clips, withIntermediateDirectories: true)
        for name in ["show", "old", "new", "short"] {
            try Data(count: 3).write(to: clips.appending(path: "\(name).wav"))
        }
        func unused() async throws -> [String] {
            let result = try await package.run("file", "prune", "PKG", "--dry-run")
            return result.stdout.split(separator: "\n").filter { $0.contains(".wav\t") }.map(String.init)
        }
        #expect(try await unused() == [])
        let refused = try await package.run("file", "remove", "PKG", "short")
        #expect(
            refused.stderr == "Error: file \"short\" is used by a clip, a bin item, or a reading of a passage.\n")

        #expect(try await package.run("reading", "remove", "PKG", "talk", "3") == success())
        let kept = try await package.run("file", "prune", "PKG", "--dry-run")
        #expect(kept.stdout.contains("Kept for a backup: 1 (3 bytes)"), "\(kept)")
        try FileManager.default.removeItem(at: package.url.appending(path: "Backups"))
        #expect(try await unused() == ["short.wav\t3 bytes"])
        #expect(try package.read().passages.first?.readings.map(\.number) == [1, 2])

        #expect(try await package.run("reading", "remove", "PKG", "talk", "1") == success())
        #expect(try await package.run("reading", "list", "PKG") == success("No readings."))
        #expect(try start("new") == 96_000)
    }

    /// The fixture of `PlaceCommandTests` has a take with one segment on the timeline and one not. Control: a use asks for
    /// no ripple.
    @Test func aSplitTakeRefusesOnlyAUseThatMovesAudio() async throws {
        let fixture = try await PlaceCommandTests()
        try fixture.package.edit { try Self.plant(at: 300_000, in: &$0) }
        let before = try fixture.package.xml()

        let refused = try await fixture.package.run("reading", "use", "PKG", "talk", "3")
        #expect(refused.status == 3, "\(refused)")
        #expect(refused.stderr.contains("has a take with some segments on the timeline"), "\(refused.stderr)")
        #expect(try fixture.package.xml() == before)

        for arguments in [["1"], ["3", "--keep-time"]] {
            let result = try await fixture.package.run(["reading", "use", "PKG", "talk"] + arguments)
            #expect(result.status == 0, "\(arguments): \(result)")
        }
    }

    /// At the start of the batch, the clip "W" of the other voice refuses the use, so the use moves no audio. The first
    /// step removes that clip, and then the use moves the audio of a split take.
    @Test func aSplitTakeRefusesAUseThatAStepOfABatchMakesPossible() async throws {
        let fixture = try await PlaceCommandTests()
        try fixture.package.edit { session in
            try Self.plant(at: 300_000, in: &session)
            try session.place(Clip(id: "W", file: "old", start: 300_000, offset: 0, length: 48_000), on: "t2")
        }
        let before = try fixture.package.xml()
        let calls = [
            MCPBatchToolTests.call("clip_clear", ["track": ["t2"], "from": 300_000, "to": 348_000]),
            MCPBatchToolTests.call("reading_use", ["passage": "talk", "number": 3]),
        ]
        let file = fixture.package.folder.appending(path: "calls.json")
        try JSONSerialization.data(withJSONObject: calls).write(to: file)

        let result = try await fixture.package.run("batch", "PKG", file.path)

        #expect(result.status == 3 && result.stdout.isEmpty, "\(result)")
        #expect(
            result.stderr.contains("calls[1] reading_use failed, so the batch changed nothing: "), "\(result.stderr)")
        #expect(try fixture.package.xml() == before)
    }

    @Test func theToolsGiveTheResultsOfTheCommands() async throws {
        let commands = try ReadingCommandTests()
        func text(_ result: CLIResult) -> String { String(result.stdout.dropLast()) }
        let list = try await commands.package.run("reading", "list", "PKG")
        #expect(try await callTool("reading_list", [:], on: package) == (text(list), false))
        for (keepTime, options) in [(true, ["--keep-time"]), (false, [])] as [(Bool, [String])] {
            // Reading 3 plays after the first use, so the second one gives the longer reading back.
            let number = keepTime ? 3 : 1
            let command = try await commands.package.run(["reading", "use", "PKG", "talk", "\(number)"] + options)
            let tool = try await callTool(
                "reading_use", ["passage": "talk", "number": number, "keep_time": keepTime], on: package)
            #expect(tool == (text(command), false) && command.status == 0, "\(tool) and \(command)")
        }
        #expect(try await callTool("reading_remove", ["passage": "talk", "number": 3], on: package) == ("OK", false))
        #expect(try await commands.package.run("reading", "remove", "PKG", "talk", "3").status == 0)
        #expect(try package.read() == commands.package.read())
    }
}
