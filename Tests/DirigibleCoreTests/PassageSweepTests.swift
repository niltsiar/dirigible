import Foundation
import Testing

@testable import DirigibleCore

/// A passage that no clip of a track names goes in the same edit (decision 0090, C6). A passage that stays in
/// memory and not in the file adds an Undo step that the user did not make.
struct PassageSweepTests {
    enum Step: CaseIterable { case edit, amend }

    /// The passage stays while one clip names it, and one Undo brings back the clip and the passage.
    @Test(arguments: Step.allCases) func theRemovalOfTheLastLinkedClipRemovesThePassage(step: Step) throws {
        var history = History(try SessionFileTests.passageSession())
        try history.edit { session throws(SessionError) in try session.removeClips(["n1"]) }
        #expect(history.session.passages.map(\.id) == ["take-4-1"], "the clip n2 names it")
        let before = history.session

        switch step {
        case .edit: try history.edit { session throws(SessionError) in try session.removeClips(["n2"]) }
        case .amend:
            try history.edit { session throws(SessionError) in try session.setMuted(true, tracks: ["t"]) }
            try history.amend { session throws(SessionError) in try session.removeClips(["n2"]) }
        }

        #expect(history.session.passages.isEmpty)
        try history.undo()
        let isBack = history.session == before
        #expect(isBack, "one Undo")
    }

    /// The file has the passage of `passageSession` and one that no clip names.
    @Test func aFileWithAnEmptyPassageOpensWithNone() throws {
        let empty = SessionFileTests.Damage.passage("take-5-1")
        let file = try SessionFileTests.Damage.file(with: ["</passages>": "\(empty)</passages>"])

        var history = History(try Session(xml: file))
        let isClean = try history.session == SessionFileTests.passageSession()
        history.edit { _ in }

        #expect(isClean, "only the passage that no clip names goes")
        #expect(!history.canUndo, "an edit that changes no clip")
    }
}
