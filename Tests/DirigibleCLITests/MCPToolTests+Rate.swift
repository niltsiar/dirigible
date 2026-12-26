import DirigibleCore
import Foundation
import Testing

extension MCPToolTests {
    @Test func sessionCreateRefusesARateOver768000() async throws {
        let (over, highest) = (try TemporaryPackage(), try TemporaryPackage())
        let answers = try await mcp([
            toolCall(1, "session_create", ["package": over.path, "sample_rate": 768_001]),
            toolCall(2, "session_create", ["package": highest.path, "sample_rate": 768_000]),
        ])

        let refused = toolResult(answer(answers, id: 1))
        #expect(refused == ("The sample rate must be more than 0 and 768000 or less.", true), "\(refused)")
        #expect(!FileManager.default.fileExists(atPath: over.path))
        #expect(toolResult(answer(answers, id: 2)) == ("OK", false))
        #expect(try highest.read().sampleRate == 768_000)
    }
}
