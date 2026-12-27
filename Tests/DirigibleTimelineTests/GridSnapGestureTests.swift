import DirigibleCore
import Testing

@testable import DirigibleTimeline

/// The grid as a snap target of a drag (snap to grid run, criteria C4 and C15): the small fixture
/// (480 frames per point, 100 pt per second), so the 1 s lines are at x 100, 200, 300, and so on. On
/// t1, A is x 100 to 200 pt and B x 300 to 400 pt. The playhead is far away, and each case keeps its
/// pointer end 5 pt from a line and away from each clip edge, so a snap is the grid. The reach is 6 pt.
struct GridSnapGestureTests {
    var session: Session
    var selection = Selection.none
    var playhead = Frames(1_000_000)
    var snaps = true
    var showsGrid = true
    var geometry = Fixture.geometry
    var gesture = TimelineGesture()

    init() throws { session = try Fixture.session() }

    static func frame(_ x: Double) -> Frames { Frames(Int(x * 480)) }

    var context: GestureContext {
        GestureContext(
            session: session, selection: selection, playhead: playhead, geometry: geometry, canEdit: true,
            canRipple: true, snaps: snaps, showsGrid: showsGrid)
    }

    mutating func down(_ x: Double, _ y: Double, option: Bool = false) {
        _ = gesture.handle(.down(.lanes(x: x, y: y), shift: false, command: false, option: option), context)
    }

    mutating func drag(_ x: Double, _ y: Double) -> [GestureEffect] {
        gesture.handle(.drag(.lanes(x: x, y: y)), context)
    }

    func range(_ id: ClipID) -> Range<Frames>? { gesture.drawn(session).clip(id)?.clip.range }

    /// The range of the one selection effect, as the in and out points.
    func points(_ effects: [GestureEffect]) -> [Frames?] {
        guard effects.count == 1, case .selection(.range(let marks)) = effects[0] else { return [] }
        return [marks.inPoint, marks.outPoint]
    }

    /// C15: the step and the reach are the ones of each event. B is pressed at x 350 (frame 168,000)
    /// at 480 frames per point.
    @Test mutating func aZoomDuringADragSnapsToTheNewStep() {
        down(350, 10)
        _ = drag(445, 10)
        #expect(range("B") == 192_000..<240_000, "1 s lines")
        // At 240 frames per point the step is 500 ms (lines at the multiples of 24,000), and x 805 is
        // frame 193,200: B is raw at 169,200 ..< 217,200, 5 pt from the lines at 168,000 and 216,000.
        geometry = LaneGeometry(scale: TimelineScale(framesPerPoint: 240), laneHeight: 60, range: .standard)!
        _ = drag(805, 10)
        #expect(range("B") == 168_000..<216_000, "500 ms lines")
    }
}
