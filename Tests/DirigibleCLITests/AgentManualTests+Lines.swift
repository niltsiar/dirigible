import Testing

@testable import DirigibleMCP

/// The skill gives a line for each of these tools (decisions 0051, 0074, 0083, 0084, 0085, 0087, and
/// 0088).
extension AgentManualTests {
    /// The line names each argument of its tool, so a new argument fails here until the line names it.
    /// The manual has no room for the line, and keeps its 6000 characters, and the core its 2048, with
    /// the long path.
    @Test(
        arguments: [
            ("clip_debleed", AgentManual.debleedLine, "dirigible clip debleed"),
            ("track_match_voice", AgentManual.matchLine, nil),
            ("track_eq", AgentManual.eqLine, nil),
            ("track_deess", AgentManual.deessLine, "dirigible track deess"),
            ("track_gate", AgentManual.noiseGateLine, nil),
            ("track_compressor", AgentManual.compressorLine, nil),
            ("track_pan", AgentManual.panLine, nil),
        ] as [(String, String, String?)])
    func theSkillLineNamesEachArgument(name: String, line: String, command: String?) throws {
        let tool = try #require(Tool.all.first { $0.name == name })
        let missing = tool.params.map(\.key).filter { !line.contains("`\($0)`") }
        #expect(missing.isEmpty, "the \(name) line does not name \(missing)")
        if let command { #expect(line.contains(command)) }
        #expect(AgentManual.skill.contains(line))
        let pathLine = AgentManual.pathLine(quoted: Self.longPath)
        let (core, whole) = (AgentManual.core(pathLine: pathLine), AgentManual.manual(pathLine: pathLine))
        #expect(Self.fitsTheClientLimits(core: core, whole: whole), "core \(core.count), whole \(whole.count)")
        #expect(!whole.contains(line), "the manual has no room for the line")
    }
}
