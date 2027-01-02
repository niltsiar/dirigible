import ArgumentParser
import Foundation
import Testing

@testable import DirigibleCLI
@testable import DirigibleMCP

/// The CLI parity rule (AGENTS.md, decisions 0011 and 0041): each public mutating method in
/// DirigibleCore has a `dirigible` command, or an exemption with its reason, and each command has
/// an MCP tool, or a tool exemption with its reason.
struct ParityTests {
    static let commands: [String: [String]] = [
        "addCapture": ["capture add"],
        "removeCapture": ["capture remove"],
        "addFile": ["file add"],
        "removeFile": ["file remove"],
        "addTrack": ["track add"],
        "addCallTracks": ["track add-call"],
        "removeTrack": ["track remove"],
        "renameTrack": ["track rename"],
        "setGain": ["track gain", "clip gain"],
        "setRoute": ["track route"],
        "setLayout": ["track layout"],
        "setMuted": ["track mute"],
        "setSoloed": ["track solo"],
        "setRole": ["track role"],
        "setMarker": ["marker set"],
        "removeMarker": ["marker remove"],
        "setEpisode": ["episode set"],
        "set": ["episode set"],
        "place": ["clip place"],
        "clear": ["clip clear"],
        "split": ["clip split"],
        "move": ["clip move"],
        "trim": ["clip trim"],
        "paste": ["clip paste", "clip paste-clips"],
        "replace": ["clip replace"],
        "fill": ["clip fill"],
        "duplicate": ["clip duplicate", "clip duplicate-clips"],
        "splitClips": ["clip split-at"],
        "splitStereo": ["clip split-stereo"],
        "nudge": ["clip nudge"],
        "removeClips": ["clip remove"],
        "setFades": ["clip fade"],
        "setGains": ["clip gain"],
        "setEnvelope": ["clip envelope"],
        "changeGain": ["clip gain-range"],
        "setCrossfades": ["clip crossfade"],
        "rippleDelete": ["clip ripple-delete"],
        "rippleInsert": ["clip ripple-insert"],
        "rippleTrim": ["clip ripple-trim"],
        "removeUnusedFiles": ["file prune"],
        "importTranscript": ["transcript import"],
        "addTranscript": ["transcribe"],
        "cutWords": ["transcript cut"],
        "correctWords": ["transcript correct"],
        "correctAll": ["transcript correct"],
        "editSilences": ["silence-edit"],
        "importChapters": ["chapters import"],
        "heal": ["clip heal"],
        "restoreOriginals": ["clip restore"],
        "repoint": ["clip denoise", "clip repair"],
        "duck": ["duck"],
        "closeGaps": ["clip close-gaps"],
        "roll": ["clip roll"],
        "slip": ["clip slip"],
        "setFollowTrack": ["track follow"],
        "setExportPreset": ["preset set"],
        "removeExportPreset": ["preset remove"],
        "addBin": ["bin add"],
        "renameBin": ["bin rename"],
        "moveBin": ["bin move"],
        "removeBin": ["bin remove"],
        "addItem": ["bin item-add"],
        "renameItem": ["bin item-rename"],
        "removeItem": ["bin item-remove"],
        "setMatch": ["track match-voice"],
        "setMatchAmount": ["track match-voice"],
        "setMatchBypassed": ["track match-voice"],
        "removeMatch": ["track match-voice"],
        "setEQ": ["track eq"],
        "setDeEss": ["track deess"],
        "setNoiseGate": ["track gate"],
        "setCompressor": ["track compressor"],
        "setPan": ["track pan"],
        "shuffle": ["clip shuffle"],
        "sync": ["clip sync"],
        "correctDrift": ["clip sync"],
        "useReading": ["reading use"],
        "removeReading": ["reading remove"],
    ]

    static let exemptions: [String: String] = [
        "setRecording": "Only the capture run writes <recording> (decision 0004).",
        "edit": "History lives in one process. Each command is one read-edit-save step.",
        "undo": "History lives in one process. Each command is one read-edit-save step.",
        "redo": "History lives in one process. Each command is one read-edit-save step.",
        "amend": "History lives in one process, so a CLI process has no earlier edit to join.",
        "finish": "History lives in one process. `capture place` and `take finalize` save the finished session.",
        "holdUndo": "History lives in one process. Only a job of the app stops Undo at its start (decision 0065 D5).",
    ]

    /// The commands with no MCP tool (decision 0041).
    static let toolExemptions: [String: String] = [
        "capture add": "It writes raw clock data that only a capture run measures.",
        "file add": "It adds a file record and does not read the audio. An agent that needs it runs the CLI.",
        "capture place": "Long audio work that needs progress and cancel (Release 3).",
        "take finalize": "Long audio work that needs progress and cancel (Release 3).",
        "peaks": "Long audio work that needs progress and cancel (Release 3).",
        "mcp": "It is the MCP server.",
        "skill show": "It reads no package: the skill text of the agent manual (decision 0051).",
        "skill path": "It reads no package: the path of the bundled skill file (decision 0051).",
        "diagnostics collect":
            "It reads no package and changes none: a report zip that the user sends (decision 0059).",
        "model check":
            "It reads no package and changes none: the helper of a model file check in the app (decision 0065, D8).",
        "favorites path": "It reads no package and changes none: the path of the Favorites store (decision 0081).",
    ]

    /// The commands whose tool name does not follow the name rule.
    static let toolNames = Dictionary(uniqueKeysWithValues: Tool.commandNames.map { ($0.value, $0.key) })

    @Test(.tags(.goodTest)) func everyMutatingSessionMethodHasACommandOrAnExemption() throws {
        let names = try publicMutatingMethods()
        #expect(names.count >= 18, "The scan found only \(names.sorted())")
        for name in names.sorted() where Self.commands[name] == nil && Self.exemptions[name] == nil {
            Issue.record("\(name) has no dirigible command and no exemption in ParityTests")
        }
        let stale = Set(Self.commands.keys).union(Self.exemptions.keys).subtracting(names)
        #expect(stale.isEmpty, "ParityTests lists methods that do not exist: \(stale.sorted())")
    }

    /// Each leaf command of the CLI command tree has its tool, or a tool exemption with its
    /// reason. The tool name is the command words with `_` for each space and hyphen, or the name
    /// in `toolNames`. Each tool maps back to a command.
    @Test(.tags(.goodTest)) func everyCommandHasATool() async throws {
        let answers = try await mcp([modernRequest(1, "tools/list")])
        let names = Set(
            (result(answer(answers, id: 1))["tools"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String })
        let commands = leafCommands(of: Dirigible.self)
        #expect(commands.count >= 40 && commands.contains("clip ripple-trim"), "the tree scan found \(commands)")
        var mapped: Set<String> = []
        for command in commands.sorted() where Self.toolExemptions[command] == nil {
            let tool = Self.toolNames[command] ?? command.replacing(" ", with: "_").replacing("-", with: "_")
            mapped.insert(tool)
            let found = names.contains(tool)
            #expect(found, "dirigible \(command) has no MCP tool \(tool) and no tool exemption")
        }
        #expect(names.subtracting(mapped).isEmpty, "tools with no command: \(names.subtracting(mapped).sorted())")
        #expect(Set(Self.toolExemptions.keys).isSubset(of: commands), "a tool exemption names no command")
        #expect(Self.toolExemptions.values.allSatisfy { !$0.isEmpty })
    }

    /// The commands that the agent manual does not name (user rule of 2026-10-13: the manual and
    /// the skill stay current, as the guide does).
    static let manualExemptions: [String: String] = [
        "capture add": "It writes raw clock data that only a capture run measures.",
        "file add": "It adds a file record with no audio check; the manual names import, which adds a file and a clip.",
        "capture place": "It recovers a segment of a take; the app and take finalize place each segment.",
        "take finalize": "It recovers a take after a crash; the app does it at launch.",
        "peaks": "It prints the peak cache of the app; an agent reads the levels with loudness.",
        "mcp": "It is the MCP server that sends the manual.",
        "skill show": "It prints the skill itself.",
        "skill path": "The guide names it for the person who links the skill.",
    ]

    /// Each tool and each command is named in the manual, a recipe, or the tool table of the skill,
    /// or has a manual exemption with its reason (code gate 1 item 1).
    @Test(.tags(.goodTest)) func theManualNamesEachToolAndCommand() {
        let commands = leafCommands(of: Dirigible.self)
        let rows = AgentManual.skill.split(separator: "\n").compactMap {
            $0.wholeMatch(of: /\| ([a-z_]+) \| dirigible ([a-z -]+) \|/)
        }
        let table = Dictionary(rows.map { (String($0.1), String($0.2)) }) { first, _ in first }
        #expect(Set(table.keys) == Set(Tool.all.map(\.name)), "the skill table and the tools differ")
        for (tool, command) in table.sorted(by: { $0.key < $1.key }) where !commands.contains(command) {
            Issue.record("the skill table gives \(tool) the command \(command), which does not exist")
        }
        let text = ([AgentManual.manual(pathLine: "x"), AgentManual.skill] + AgentManual.recipes.map(\.steps))
            .joined(separator: "\n")
        let lines = ManualScan.commandLines(in: text).map { $0 + " " }
        for command in commands.sorted() where Self.manualExemptions[command] == nil {
            let named = table.values.contains(command) || lines.contains { $0.hasPrefix("dirigible \(command) ") }
            #expect(named, "the manual does not name dirigible \(command), and it has no manual exemption")
        }
        let stale = Self.manualExemptions.keys.filter { !commands.contains($0) || table.values.contains($0) }
        #expect(stale.isEmpty, "stale manual exemptions: \(stale.sorted())")
        #expect(Self.manualExemptions.values.allSatisfy { !$0.isEmpty })
    }

    static func guideText() throws -> String {
        try String(
            contentsOf: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../docs/guide.md"),
            encoding: .utf8)
    }

    /// The leaf commands that the code spans of a guide text do not name, sorted. A span names a
    /// leaf as `dirigible <leaf>` or `swift run dirigible <leaf>`. A leaf with a space also has a
    /// span that starts with `<leaf>` (the guide writes `bin add` after `dirigible bin list`). A
    /// one-word leaf has no bare span: a code span of one common word is no command name.
    static func leavesNotNamed(in guide: String, among leaves: Set<String>) -> [String] {
        let spans = guide.matches(of: /`([^`\n]+)`/).map { String($0.1.trimmingPrefix("swift run ")) }
        func names(_ span: String, _ leaf: String) -> Bool {
            let command = span.trimmingPrefix("dirigible ")
            let prefixed = command.count < span.count
            return (prefixed || leaf.contains(" ")) && (command == leaf || command.hasPrefix(leaf + " "))
        }
        return leaves.filter { leaf in !spans.contains { names($0, leaf) } }.sorted()
    }

    /// The guide names each leaf command of the CLI tree, so a command that a change adds or
    /// renames cannot leave the guide stale.
    @Test(.tags(.goodTest)) func theGuideNamesEachLeafCommand() throws {
        let commands = leafCommands(of: Dirigible.self)
        #expect(commands.count >= 40 && commands.contains("clip ripple-trim"), "the tree scan found \(commands)")
        for command in Self.leavesNotNamed(in: try Self.guideText(), among: commands) {
            Issue.record("docs/guide.md does not name dirigible \(command)")
        }
    }

    /// The command words of each command that has no subcommand.
    private func leafCommands(of command: any ParsableCommand.Type, _ words: [String] = []) -> Set<String> {
        let subcommands = command.configuration.subcommands
        guard !subcommands.isEmpty else { return [words.joined(separator: " ")] }
        return Set(subcommands.flatMap { leafCommands(of: $0, words + [$0._commandName]) })
    }

    private func publicMutatingMethods() throws -> Set<String> {
        let core = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../Sources/DirigibleCore").standardized
        let files = try FileManager.default.contentsOfDirectory(at: core, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        var names: Set<String> = []
        for file in files {
            names.formUnion(publicMutatingNames(in: try String(contentsOf: file, encoding: .utf8)))
        }
        return names
    }

    /// The names after `public mutating func` in the lines that are not `//` comments.
    private func publicMutatingNames(in text: String) -> Set<String> {
        let code = text.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingPrefix(while: \.isWhitespace).hasPrefix("//") }.joined(separator: "\n")
        return Set(code.matches(of: /public\s+mutating\s+func\s+(\w+)/).map { String($0.1) })
    }
}
