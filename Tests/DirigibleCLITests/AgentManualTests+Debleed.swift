import Testing

@testable import DirigibleMCP

/// The agent manual and the skill name `clip_debleed` and each of its arguments (decisions 0051 and
/// 0087 D8).
extension AgentManualTests {
    /// The skill line names each argument of the tool and the two texts that the call can give besides
    /// the clip lines. The manual keeps its 6000 characters, and the core its 2048, with the long path.
    @Test func theSkillNamesTheDebleedArguments() throws {
        let tool = try #require(Tool.all.first { $0.name == "clip_debleed" })
        let missing = tool.params.map(\.key).filter { !AgentManual.debleedLine.contains("`\($0)`") }
        #expect(missing.isEmpty, "the debleed line does not name \(missing)")
        #expect(AgentManual.debleedLine.contains("dirigible clip debleed"))
        #expect(AgentManual.skill.contains(AgentManual.debleedLine))
        let pathLine = AgentManual.pathLine(quoted: Self.longPath)
        let (core, whole) = (AgentManual.core(pathLine: pathLine), AgentManual.manual(pathLine: pathLine))
        #expect(Self.fitsTheClientLimits(core: core, whole: whole), "core \(core.count), whole \(whole.count)")
        #expect(!whole.contains(AgentManual.debleedLine), "the manual has no room for the line")
    }

    /// The skill gives the command of the tool, `dirigible clip debleed`.
    @Test func theSkillGivesTheDebleedCommand() {
        #expect(AgentManual.skill.contains("| clip_debleed | dirigible clip debleed |"))
    }
}
