import DirigibleCore
import Testing

@testable import DirigibleTimeline

/// The reads of a selection (decision 0038), on the fixture of `GroupGesture`.
struct SelectionReadTests {
    let session: Session

    init() throws { session = try GroupGesture().session }

    func ids(_ selection: Selection) -> [ClipID] { selection.selectedClips(in: session).map(\.clip.id) }

    @Test func togglingFromARangeAndFromASet() {
        let range = Selection.range(Marks(inPoint: 48_000, outPoint: 96_000, tracks: ["t1", "t2"]))
        #expect(range.toggling("D", in: session) == GroupGesture.clips(["A", "B", "D"]))
        #expect(range.toggling("A", in: session) == GroupGesture.clips(["B"]))
        #expect(GroupGesture.clips(["A", "gone"]).toggling("A", in: session) == .none, "a stale ID drops")
    }
}
