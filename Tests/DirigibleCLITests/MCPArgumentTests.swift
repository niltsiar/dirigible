import DirigibleCore
import Foundation
import Testing

/// C8: each bad argument gives a tool error that names it, and the server answers the `ping` after
/// it, so no input stops the server.
extension MCPToolTests {
    /// A valid value for each property type of `tools/list`.
    private func sample(_ schema: [String: Any]) -> Any {
        if let words = schema["enum"] as? [String] { return words[0] }
        switch schema["type"] as? String {
        case "integer": return 1
        case "number": return 1
        case "boolean": return false
        case "array": return (schema["items"] as? [String: Any])?["type"] as? String == "integer" ? [1] : ["a"]
        default: return "a"
        }
    }

    /// Track fader C2b: the `db` schema of the gain tools carries the bound of `Gain.range`.
    @Test func theGainSchemaHasTheRange() async throws {
        let listed = try await mcp([modernRequest(1, "tools/list")])
        let tools = result(answer(listed, id: 1))["tools"] as? [[String: Any]] ?? []
        for name in ["track_gain", "clip_gain"] {
            let tool = tools.first { $0["name"] as? String == name }
            let properties = (tool?["inputSchema"] as? [String: Any])?["properties"] as? [String: [String: Any]]
            let db = properties?["db"] ?? [:]
            #expect(
                db["minimum"] as? Double == -96 && db["maximum"] as? Double == 96, "C2b: \(name) db has the range")
        }
    }

    /// The `pre_roll` schema of `record` carries the range of `EditRules.preRollSeconds`.
    @Test func thePreRollSchemaHasTheRange() async throws {
        let listed = try await mcp([modernRequest(1, "tools/list")])
        let tools = result(answer(listed, id: 1))["tools"] as? [[String: Any]] ?? []
        let tool = tools.first { $0["name"] as? String == "record" }
        let properties = (tool?["inputSchema"] as? [String: Any])?["properties"] as? [String: [String: Any]]
        let preRoll = properties?["pre_roll"] ?? [:]
        #expect(preRoll["minimum"] as? Int == 0 && preRoll["maximum"] as? Int == 10, "\(preRoll)")
    }

    /// C2 (decision 0048): `record` checks its arguments with the rules of `dirigible record`. A
    /// valid call reaches the file refusal.
    @Test func recordArguments() async throws {
        let pkg = package.path
        let refused = "To record, open \(pkg) in Dirigible"
        let seconds = "The seconds must be more than 0 and 86400 (24 h) or less."
        let cases: [([String: Any], String)] = [
            (["seconds": 86_400, "arm": ["a"]], refused),
            (["seconds": 86_400.001, "arm": ["a"]], seconds),
            (["seconds": 0, "arm": ["a"]], seconds),
            (["seconds": 1, "arm": [String]()], "\"arm\" must be an array of strings with one item or more"),
            (["seconds": 1, "arm": ["a"], "playhead": -1], "\"playhead\" must be an integer, 0 or more"),
            (["seconds": 1, "arm": ["a"], "playhead": 0], refused),
            (["seconds": 1, "arm": ["a"], "pre_roll": 11], "The pre-roll must be 0 to 10 s."),
            (["seconds": 1, "arm": ["a"], "pre_roll": -1], "The pre-roll must be 0 to 10 s."),
            (["seconds": 1, "arm": ["a"], "pre_roll": 3], refused),
        ]
        let answers = try await mcp(
            cases.enumerated().map { toolCall($0 + 1, "record", $1.0.merging(["package": pkg]) { $1 }) })
        for (index, (arguments, text)) in cases.enumerated() {
            let (got, isError) = toolResult(answer(answers, id: index + 1))
            #expect(isError && got.contains(text), "\(arguments): \(got)")
        }
    }

    @Test func badArgumentsAreToolErrors() async throws {
        let listed = try await mcp([modernRequest(1, "tools/list")])
        let tools = result(answer(listed, id: 1))["tools"] as? [[String: Any]] ?? []
        // (tool, arguments, a text that the error must have)
        var cases: [(String, [String: Any], String)] = []
        for tool in tools {
            let name = tool["name"] as? String ?? ""
            let schema = tool["inputSchema"] as? [String: Any] ?? [:]
            let properties = schema["properties"] as? [String: [String: Any]] ?? [:]
            let required = (schema["required"] as? [String] ?? []).filter { $0 != "package" }
            var valid: [String: Any] = ["package": package.path]
            for key in required { valid[key] = sample(properties[key] ?? [:]) }
            for key in required {
                cases.append((name, valid.filter { $0.key != key }, "\"\(key)\" is missing"))
                cases.append((name, valid.merging([key: NSNull()]) { $1 }, "\"\(key)\" is missing"))
            }
            for (key, property) in properties where property["type"] as? String == "integer" {
                for bad: Any in [true, 1.5, "1", 9_007_199_254_740_993, Int64.min] {
                    cases.append((name, valid.merging([key: bad]) { $1 }, "\"\(key)\" must be an integer"))
                }
            }
            cases.append((name, valid.merging(["colour": "red"]) { $1 }, "no argument \"colour\""))
        }
        let pkg = package.path
        cases += [
            (
                "track_rename", ["package": "Show.dirigible", "track": "a", "name": "X"],
                "\"package\" must be an absolute path."
            ),
            (
                "track_rename", ["package": "~/Show.dirigible", "track": "a", "name": "X"],
                "\"package\" must be an absolute path."
            ),
            (
                "session_create", ["package": "New.dirigible", "sample_rate": 48_000],
                "\"package\" must be an absolute path."
            ),
            ("session_info", ["package": pkg, "from": 96_000, "to": 48_000], "from must not be more than to."),
            ("session_info", ["package": pkg, "from": 96_000], "Give from and to, or neither."),
            ("session_info", ["package": pkg, "tracks": ["a", "zz"]], "no track \"zz\"."),
            ("session_info", ["package": pkg, "tracks": [String]()], "\"tracks\" must be an array of strings"),
            (
                "track_gain", ["package": pkg, "track": "a", "db": "nan"],
                "\"db\" must be a number of dB from -96 to 96."
            ),
            (
                "track_gain", ["package": pkg, "track": "a", "db": 96.1],
                "\"db\" must be a number of dB from -96 to 96."
            ),
            (
                "clip_gain", ["package": pkg, "clips": ["c1"], "db": -1e300],
                "\"db\" must be a number of dB from -96 to 96."
            ),
            ("track_add", ["package": pkg, "name": "Q", "layout": "quad"], "\"layout\" must be mono or stereo."),
            ("track_add_call", ["package": pkg, "device": "D", "channels": [1, 2]], "Host takes one channel."),
            ("track_add_call", ["package": pkg, "device": "D"], "Give device with channels."),
            ("track_add_call", ["package": pkg, "channels": [1]], "Give device with channels."),
            (
                "track_route", ["package": pkg, "track": "a", "device": "D", "channels": [1, 2, 3]],
                "\"channels\" must be"
            ),
            (
                "track_route", ["package": pkg, "track": "a", "device": "D", "channels": [1], "none": true],
                "Give device with channels, app, or none."
            ),
            ("track_route", ["package": pkg, "track": "a"], "Give device with channels, app, or none."),
            (
                "track_layout", ["package": pkg, "track": "a", "layout": "stereo", "app": "x", "none": true],
                "Give device with channels, app, or none."
            ),
            ("track_mute", ["package": pkg, "tracks": [String]()], "\"tracks\" must be an array of strings"),
            ("track_solo", ["package": pkg, "tracks": ["a"], "off": 1], "\"off\" must be true or false."),
            (
                "marker_set", ["package": pkg, "name": "M", "at": 0, "kind": "note"],
                "\"kind\" must be marker or chapter."
            ),
            ("clip_gain", ["package": pkg, "clips": ["A1", "A1"], "db": 0], "Clip \"A1\" is given twice."),
            ("clip_fade", ["package": pkg, "clip": "A1"], "Give in, out, or both."),
            ("clip_crossfade", ["package": pkg, "clip": "A1", "length": 3], "A crossfade length is an even number"),
            (
                "clip_crossfade", ["package": pkg, "clip": "A1", "length": -2],
                "\"length\" must be an integer, 0 or more."
            ),
            (
                "clip_clear", ["package": pkg, "track": ["a"], "from": 96_000, "to": 48_000],
                "from must not be more than to."
            ),
            ("clip_clear", ["package": pkg, "track": [String](), "from": 0, "to": 1], "\"track\" must be an array"),
            (
                "clip_trim", ["package": pkg, "clip": "A1", "from": 96_000, "to": 48_000],
                "from must not be more than to."
            ),
            (
                "clip_paste", ["package": pkg, "track": ["a"], "from": 96_000, "to": 48_000, "at": 0],
                "from must not be more than to."
            ),
            (
                "clip_paste", ["package": pkg, "track": ["a"], "from": 0, "to": 1, "at": 0, "onto": ["a", "b"]],
                "Give one onto for each track, or none."
            ),
            ("clip_split_at", ["package": pkg, "track": ["a"], "at": [Int]()], "\"at\" must be an array of integers"),
            ("clip_paste_clips", ["package": pkg, "clips": [String](), "at": 0], "\"clips\" must be an array"),
            ("clip_ripple_delete", ["package": pkg, "from": [48_000], "to": [48_000]], "from must be less than to."),
            (
                "clip_ripple_insert", ["package": pkg, "at": 0, "length": -1],
                "\"length\" must be an integer, 0 or more."
            ),
            (
                "clip_ripple_trim", ["package": pkg, "clip": "A1", "edge": "middle", "by": 1],
                "\"edge\" must be start or end."
            ),
        ]
        let before = try package.xml()
        var lines: [String] = []
        for (index, (name, arguments, _)) in cases.enumerated() {
            lines += [toolCall(index, name, arguments), request(100_000 + index, "ping")]
        }
        let answers = try await mcp(lines)
        for (index, (name, arguments, text)) in cases.enumerated() {
            let refused = toolResult(answer(answers, id: index))
            #expect(refused.isError && refused.text.contains(text), "\(name) \(arguments): \(refused.text)")
            #expect(answers.contains { $0["id"] as? Int == 100_000 + index }, "the ping after \(name) \(arguments)")
        }
        #expect(try package.xml() == before)

        // Pass values of the bounds: 2^40 is an integer, and from equal to to is a range.
        let passed = try await mcp([
            toolCall(1, "session_info", ["package": pkg, "from": 0, "to": 1 << 40]),
            toolCall(2, "session_info", ["package": pkg, "from": 48_000, "to": 48_000]),
            toolCall(3, "clip_crossfade", ["package": pkg, "clip": "A1", "length": 4]),
        ])
        #expect(!toolResult(answer(passed, id: 1)).isError && !toolResult(answer(passed, id: 2)).isError)
        // The even rule passes 4; the session then refuses the crossfade, because no clip touches A1.
        #expect(toolResult(answer(passed, id: 3)) == ("no clip touches the crossfade edge of clip \"A1\".", true))
    }

    /// C16: `clip_split_at` with 10,000 copies of one track and of one frame (the stress array of
    /// the fuzz test) splits once, and answers in half of the 20 s limit of a fuzz child.
    @Test func splitAtWithRepeatedTracksAndFramesAnswersInTime() async throws {
        let count = 10_000
        let arguments: [String: Any] = [
            "package": package.path, "track": [String](repeating: "a", count: count),
            "at": [Int](repeating: 1, count: count),
        ]
        let outcome = try await mcpChild([toolCall(1, "clip_split_at", arguments)], limit: .seconds(10))
        #expect(!outcome.timedOut, "the child ran past 10 s")
        let split = outcome.answer(id: 1).map(toolResult)
        #expect(split?.text == "A1@1" && split?.isError == false, "\(String(describing: split))")
        let lane = try Session(contentsOf: package.url).tracks.first { $0.id == "a" }?.clips
        #expect(lane?.map(\.id.rawValue) == ["A1", "A1@1", "A2", "A3"])
    }

    /// RR7 and RR8: each bad range list of `clip_ripple_delete` gives its tool error, and the
    /// package does not change.
    @Test func rippleRangeRefusals() async throws {
        let pkg = package.path
        let array = "\"from\" must be an array of integers with one item or more"
        let cases: [([String: Any], String)] = [
            (["from": [0, 20], "to": [10]], "Give one to for each from."),
            (["from": [Int](), "to": [10]], array),
            (["from": 0, "to": [10]], array),
            (["from": [0, 50], "to": [10, 50]], "from must be less than to (range 2)."),
        ]
        let before = try package.xml()
        var lines: [String] = []
        for (index, (arguments, _)) in cases.enumerated() {
            var call = arguments
            call["package"] = pkg
            lines.append(toolCall(index, "clip_ripple_delete", call))
        }
        let answers = try await mcp(lines)
        for (index, (arguments, text)) in cases.enumerated() {
            let refused = toolResult(answer(answers, id: index))
            #expect(refused.isError && refused.text.contains(text), "\(arguments): \(refused.text)")
        }
        #expect(try package.xml() == before)
    }
}
