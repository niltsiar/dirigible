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

    mutating func rulerDown(_ x: Double, _ y: Double) {
        _ = gesture.handle(.down(.ruler(x: x, y: y), shift: false, command: false), context)
    }

    mutating func rulerDrag(_ x: Double, _ y: Double) -> [GestureEffect] {
        gesture.handle(.drag(.ruler(x: x, y: y)), context)
    }

    func range(_ id: ClipID) -> Range<Frames>? { gesture.drawn(session).clip(id)?.clip.range }

    /// The range of the one selection effect, as the in and out points.
    func points(_ effects: [GestureEffect]) -> [Frames?] {
        guard effects.count == 1, case .selection(.range(let marks)) = effects[0] else { return [] }
        return [marks.inPoint, marks.outPoint]
    }

    /// The drags below end 5 pt from a grid line and then 7 pt from it. Each one runs with the grid
    /// on (a snap), the grid off, and snap off (the raw position).
    @Test mutating func aMoveSnapsToAGridLine() {
        down(350, 10)
        _ = drag(445, 10)
        #expect(range("B") == 192_000..<240_000, "the end 5 pt from x 500")
        #expect(gesture.guide != nil)
        _ = drag(443, 10)
        #expect(range("B") == Self.frame(393)..<Self.frame(493), "7 pt")
        #expect(gesture.guide == nil)
        showsGrid = false
        _ = drag(445, 10)
        #expect(range("B") == Self.frame(395)..<Self.frame(495), "grid off")
        #expect(gesture.guide == nil)
        (showsGrid, snaps) = (true, false)
        _ = drag(445, 10)
        #expect(range("B") == Self.frame(395)..<Self.frame(495), "snap off")
        #expect(gesture.guide == nil)
    }

    @Test mutating func aGroupMoveSnapsToAGridLine() {
        selection = ClipSet(["A", "B"]).map { .clips($0) } ?? .none
        down(350, 10)
        _ = drag(445, 10)
        #expect(range("B") == 192_000..<240_000 && range("A") == 96_000..<144_000)
        _ = drag(443, 10)
        #expect(range("B") == Self.frame(393)..<Self.frame(493), "7 pt")
        showsGrid = false
        _ = drag(445, 10)
        #expect(range("B") == Self.frame(395)..<Self.frame(495) && range("A") == Self.frame(195)..<Self.frame(295))
        (showsGrid, snaps) = (true, false)
        _ = drag(445, 10)
        #expect(range("B") == Self.frame(395)..<Self.frame(495), "snap off")
    }

    @Test mutating func anEndEdgeTrimSnapsToAGridLine() throws {
        session = try Fixture.session(withB: false)
        // The end of A (x 200) pressed at x 198 and dragged 95 pt ends at x 295, 5 pt from the line at x 300.
        down(198, 10)
        _ = drag(293, 10)
        #expect(range("A") == 48_000..<144_000)
        #expect(gesture.guide == 144_000)
        _ = drag(291, 10)
        #expect(range("A") == 48_000..<Self.frame(293), "7 pt")
        showsGrid = false
        _ = drag(293, 10)
        #expect(range("A") == 48_000..<Self.frame(295), "grid off")
        (showsGrid, snaps) = (true, false)
        _ = drag(293, 10)
        #expect(range("A") == 48_000..<Self.frame(295), "snap off")
    }

    @Test mutating func aLaneRangeDragSnapsItsPointerEnd() {
        down(250, 50)
        #expect(points(drag(495, 50)) == [120_000, 240_000])
        #expect(points(drag(493, 50)) == [120_000, Self.frame(493)], "7 pt")
        showsGrid = false
        #expect(points(drag(495, 50)) == [120_000, Self.frame(495)], "grid off")
        (showsGrid, snaps) = (true, false)
        #expect(points(drag(495, 50)) == [120_000, Self.frame(495)], "snap off")
    }

    @Test mutating func aRulerRangeDragSnapsItsPointerEnd() {
        rulerDown(250, 10)
        #expect(points(rulerDrag(495, 10)) == [120_000, 240_000])
        #expect(gesture.guide == 240_000)
        #expect(points(rulerDrag(493, 10)) == [120_000, Self.frame(493)], "7 pt")
        showsGrid = false
        #expect(points(rulerDrag(495, 10)) == [120_000, Self.frame(495)], "grid off")
        (showsGrid, snaps) = (true, false)
        #expect(points(rulerDrag(495, 10)) == [120_000, Self.frame(495)], "snap off")
    }

    @Test mutating func aRippleTrimDoesNotSnapToTheGrid() throws {
        session = try Fixture.session(withB: false)
        down(198, 10, option: true)
        _ = drag(293, 10)
        #expect(range("A") == 48_000..<Self.frame(295))
        #expect(gesture.guide == nil)
    }

    /// C15: the step, the reach, and the grid switch are the ones of each event. B is pressed at x 350
    /// (frame 168,000) at 480 frames per point.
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

    @Test mutating func aGridToggleDuringADragTakesEffectAtTheNextEvent() {
        down(350, 10)
        _ = drag(445, 10)
        #expect(range("B") == 192_000..<240_000)
        showsGrid = false
        _ = drag(445, 10)
        #expect(range("B") == 189_600..<237_600, "grid off at the same x")
        #expect(gesture.guide == nil)
        showsGrid = true
        _ = drag(445, 10)
        #expect(range("B") == 192_000..<240_000, "grid on again")
    }
}
