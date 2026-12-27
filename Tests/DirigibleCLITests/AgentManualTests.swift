import Foundation
import Testing

@testable import DirigibleMCP

/// The text of the agent manual (decision 0051): its length, its CLI path, its record warning,
/// and its recipes.
struct AgentManualTests {
    /// A quoted path of 202 characters, longer than a real install path.
    static let longPath = "'/" + String(repeating: "a", count: 199) + "'"

    /// The documented cut of Claude Code is 2048 characters (C4). The whole text is a context-cost cap.
    static func fitsTheClientLimits(core: String, whole: String) -> Bool { core.count <= 2048 && whole.count <= 6000 }

    @Test(.tags(.goodTest)) func theCoreFitsTheClientLimit() {
        let pathLine = AgentManual.pathLine(quoted: Self.longPath)
        let core = AgentManual.core(pathLine: pathLine)
        let whole = AgentManual.manual(pathLine: pathLine)
        #expect(Self.fitsTheClientLimits(core: core, whole: whole), "core \(core.count), whole \(whole.count)")
        #expect(whole.hasPrefix(core) && core.contains("For work with no tool"), "the no-tool rule is in the core")
    }

    static var core: String { AgentManual.core(pathLine: AgentManual.pathLine(quoted: longPath)) }

    /// The recipe of `name`, or an empty one.
    static func steps(_ name: String) -> String { AgentManual.recipes.first { $0.name == name }?.steps ?? "" }

    static func warns(_ line: String) -> Bool {
        line.contains("with no consent sheet") && line.contains("only when the user asked for a recording")
            && line.contains("`record` tool")
    }
}
