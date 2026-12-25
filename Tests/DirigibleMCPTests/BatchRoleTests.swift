import DirigibleCore
import Testing

@testable import DirigibleMCP

/// Each tool of `Tool.all` names its batch role (decision 0063). A new tool must join one of the
/// two lists below, and this test fails until it does.
struct BatchRoleTests {
    /// The tools whose call can be a step.
    static let steps: Set<String> = [
        "track_add", "track_add_call", "track_remove", "track_rename", "track_gain", "track_pan", "track_route",
        "track_layout",
        "track_mute", "track_solo", "track_role", "track_follow", "track_match_voice", "track_eq", "track_deess",
        "track_gate", "track_compressor",
        "marker_set", "marker_remove",
        "episode_set",
        "capture_remove",
        "file_remove", "clip_place", "clip_clear", "clip_split", "clip_split_at", "clip_paste", "clip_paste_clips",
        "clip_replace", "clip_fill", "clip_nudge", "clip_remove", "clip_move", "clip_trim", "clip_gain", "clip_fade",
        "clip_restore",
        "clip_crossfade",
        "clip_heal", "clip_close_gaps", "clip_roll", "clip_slip", "clip_shuffle", "clip_envelope", "clip_gain_range",
        "clip_ripple_delete", "clip_ripple_insert",
        "clip_ripple_trim", "silence_edit", "clip_duplicate", "clip_duplicate_clips",
    ]

    /// The tools that are never a step.
    static let alone: Set<String> = [
        "preset_set", "preset_remove", "import_session", "bin_list", "bin_add", "bin_rename", "bin_move", "bin_remove",
        "bin_item_add", "bin_item_rename", "bin_item_remove", "bin_paste", "favorites_add",
        "session_create", "session_info", "episode_get", "file_prune", "file_archive", "file_unarchive", "backup_list",
        "backup_revert",
        "clip_split_stereo", "clip_denoise", "clip_repair", "clip_debleed", "clip_level_over_time", "clip_sync",
        "transcript_import", "transcript_words", "transcript_cut",
        "transcript_export", "transcribe", "take_map", "record", "transport_play", "transport_stop", "transport_locate",
        "loudness", "export", "render", "export_stems", "level", "duck", "import", "silences", "nearest_pause", "meter",
        "chapters_export", "chapters_import", "devices", "apps", "batch",
    ]

    /// The `batch` description names its steps by tool family. Each tool of a named family is a
    /// step, or the description names it as an exception.
    @Test func theBatchDescriptionMatchesTheRoles() throws {
        let description = try #require(Tool.all.first { $0.name == "batch" }).description
        for family in ["track", "marker", "episode", "clip", "ripple"] {
            #expect(description.contains(family), "the description does not name the \(family) tools")
            let alone = Tool.all.filter {
                $0.name.split(separator: "_").contains(Substring(family)) && $0.batch == .alone
            }
            let unnamed = alone.map(\.name).filter { !description.contains($0) }
            #expect(
                unnamed.isEmpty,
                "BATCH-A6 \(family) tools that are not steps and that the text does not name: \(unnamed)")
        }
    }

    /// An agent reads as refused each tool name of a sentence that says "refused", and each tool name
    /// after "except" up to the first word that is not a name, "and", a comma, or a colon. It reads
    /// each other tool name as a step. The word "batch" in the text is the tool itself, not a step.
    @Test func aToolThatTheTextRefusesIsAloneAndEachOtherNamedToolIsAStep() throws {
        let description = try #require(Tool.all.first { $0.name == "batch" }).description
        let names = Self.steps.union(Self.alone).subtracting(["batch"])
        var refused: Set<String> = []
        var named: Set<String> = []
        for sentence in description.split(separator: ". ") {
            let tokens = sentence.matches(of: /\w+|[^\w\s]/).map { String($0.output) }
            let refuses = tokens.contains("refused")
            var index = 0
            while index < tokens.count {
                guard tokens[index] == "except" else {
                    if names.contains(tokens[index]) {
                        if refuses { refused.insert(tokens[index]) } else { named.insert(tokens[index]) }
                    }
                    index += 1
                    continue
                }
                index += 1
                while index < tokens.count, names.contains(tokens[index]) {
                    refused.insert(tokens[index])
                    index += 1
                    while index < tokens.count, [",", "and", ":"].contains(tokens[index]) { index += 1 }
                }
            }
        }
        #expect(refused.contains("transcript_cut"), "BATCH-A6 the text does not name transcript_cut as refused")
        #expect(!named.isEmpty, "the scan found no step names")
        let steps = refused.subtracting(Self.alone)
        #expect(steps.isEmpty, "BATCH-A6 steps that the text names as refused: \(steps.sorted())")
        let alone = named.subtracting(Self.steps)
        #expect(alone.isEmpty, "BATCH-A6 refused tools that the text names as steps: \(alone.sorted())")
    }

    /// A batch refuses a step whose work is not an edit, so each track effect tool gives one for its
    /// valid arguments (decisions 0083 to 0088, C8 and C10), and the step sets the value on each
    /// named track. The arguments do not need the file.
    @Test(
        arguments: [
            ("track_compressor", ["tracks": ["t1", "t2"], "amount": "70", "bypass": true]),
            ("track_deess", ["tracks": ["t1", "t2"], "hz": 4_000, "bypass": true]),
            ("track_eq", ["tracks": ["t1", "t2"], "preset": "warm"]),
            ("track_gate", ["tracks": ["t1", "t2"], "range": 8, "bypass": true]),
            ("track_pan", ["track": "t2", "position": 100]),
        ] as [(String, [String: any Sendable])])
    func aTrackEffectCallIsAStepOfABatch(tool: String, arguments: [String: any Sendable]) throws {
        let call: [String: any Sendable] = ["tool": tool, "arguments": arguments]
        let calls = try BatchWork.parse([call])
        var session = Session(sampleRate: 48_000)
        for id: TrackID in ["t1", "t2"] { try session.addTrack(id, name: id.rawValue, layout: .stereo) }

        let work = try BatchWork.check(calls, package: "/x.dirigible")
        _ = try work.run(&session, canRipple: { _ in true })

        let named: [TrackID] = tool == "track_pan" ? ["t2"] : ["t1", "t2"]
        for id in named {
            let track = try #require(session.track(id))
            switch tool {
            case "track_compressor":
                let amount = try TrackCompressor.Amount(70)
                #expect(track.compressor == TrackCompressor(amount: amount, isBypassed: true), "\(id)")
            case "track_deess":
                #expect(track.deess == TrackDeEss(DeEss(hertz: 4_000, decibels: 10), isBypassed: true), "\(id)")
            case "track_eq":
                let gains = [track.eq.low.gain.tenths, track.eq.mid.gain.tenths, track.eq.high.gain.tenths]
                #expect(track.eq.highPass?.hertz == 60 && gains == [30, -15, -20], "\(id)")
            case "track_gate":
                let gate = NoiseGate(threshold: -55, range: 8)
                #expect(track.noiseGate == TrackNoiseGate(gate, isBypassed: true), "\(id)")
            default:
                #expect(track.pan.position == 100, "\(id)")
            }
        }
    }

    @Test func eachToolHasItsBatchRole() {
        #expect(Self.steps.isDisjoint(with: Self.alone))
        let names = Tool.all.map(\.name)
        let unlisted = Set(names).subtracting(Self.steps).subtracting(Self.alone)
        #expect(unlisted.isEmpty, "BATCH-S2-6 tools in neither list: \(unlisted.sorted())")
        let gone = Self.steps.union(Self.alone).subtracting(names)
        #expect(gone.isEmpty, "names that are not tools: \(gone.sorted())")
        for tool in Tool.all {
            let expected: Tool.BatchRole = Self.steps.contains(tool.name) ? .step : .alone
            #expect(tool.batch == expected, "\(tool.name) has the role \(tool.batch), the list says \(expected)")
        }
    }
}
