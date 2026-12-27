import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

/// The clips that the Reduce Bleed sheet takes from a selection (decision 0087 D8, criterion C20),
/// on the session of `bleedSession`: `mic` holds c1 (frames 0 to 1000) and c2 (2000 to 3000), `room`
/// holds c3, and `call` holds c4.
struct ReduceBleedSelectionTests {
    let session: Session

    init() throws { session = try bleedSession() }

    func sheet(_ selection: Selection, in session: Session? = nil) -> ReduceBleedDraft? {
        let session = session ?? self.session
        return ReduceBleedDraft(selection: selection, in: session, map: TakeMap(session, recordings: [:]))
    }

    /// C20: two clips of one track and a range that touches part of a clip enable the sheet, and the
    /// range takes the whole clip. Fail: a range that takes no clip or only the frames it covers.
    @Test func clipsOfOneTrackEnableTheSheet() throws {
        let cases: [(String, Selection, [ClipID])] = [
            ("one clip", set("c1"), ["c1"]), ("two clips of one track", set("c2", "c1"), ["c1", "c2"]),
            ("a range inside a clip", .range(Marks(inPoint: 200, outPoint: 400, tracks: ["mic"])), ["c1"]),
            (
                "a range over the end of a clip", .range(Marks(inPoint: 500, outPoint: 2_500, tracks: ["mic"])),
                ["c1", "c2"]
            ),
            ("a track", .range(Marks(tracks: ["mic"])), ["c1", "c2"]),
        ]
        for (name, selection, clips) in cases {
            let draft = try #require(sheet(selection), "\(name)")
            #expect(draft.clips == clips && draft.staticFault == nil && draft.canApply, "\(name): \(draft.clips)")
        }
    }
}
