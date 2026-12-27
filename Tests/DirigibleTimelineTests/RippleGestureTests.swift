import DirigibleCore
import Testing

@testable import DirigibleTimeline

/// The ripple trim gesture (decision 0037, criteria C6, C12, C15b, and C20) on the small fixture
/// (480 frames per point): A is x 100 to 200 pt on lane 0, B is x 300 to 400 pt. Clip D (file fb)
/// is on t2 at 120 000 ..< 144 000, and marker m is at 150 000.
struct RippleGestureTests: OneCommitSuite {
    var session: Session
    var gesture = TimelineGesture()

    init() throws {
        var session = try Fixture.session()
        try session.place(Clip(id: "D", file: "fb", start: 120_000, offset: 0, length: 24_000), on: "t2")
        try session.setMarker(Marker(id: "m", name: "m", position: 150_000, kind: .marker))
        self.session = session
    }

    func context(canEdit: Bool = true, canRipple: Bool = true) -> GestureContext {
        GestureContext(
            session: session, selection: .none, playhead: 0, geometry: Fixture.geometry, canEdit: canEdit,
            canRipple: canRipple, snaps: false, showsGrid: false)
    }

    mutating func down(_ x: Double, option: Bool = true, shift: Bool = false, canRipple: Bool = true) {
        _ = gesture.handle(
            .down(.lanes(x: x, y: 10), shift: shift, command: false, option: option), context(canRipple: canRipple))
    }

    mutating func drag(_ x: Double, canEdit: Bool = true, canRipple: Bool = true) {
        _ = gesture.handle(.drag(.lanes(x: x, y: 10)), context(canEdit: canEdit, canRipple: canRipple))
    }

    mutating func up(_ x: Double, canRipple: Bool = true) -> [GestureEffect] {
        gesture.handle(.up(.lanes(x: x, y: 10)), context(canRipple: canRipple))
    }

    var drawn: Session { gesture.drawn(session) }

    /// C12. Control: a plain press that ripples moves B.
    @Test mutating func aPlainPressStopsAtTheNeighbor() {
        down(198, option: false)
        drag(398)
        let effects = up(398)
        let result = committed(effects)
        #expect(commits(effects).first?.ripple == false, "RIPPLE-G1 a plain trim commit declares a ripple")
        #expect(result?.clip("A")?.clip.range == 48_000..<144_000, "the plain trim stops at B")
        #expect(result?.clip("B")?.clip.start == 144_000, "no other clip moves")
    }

    /// C12 and C6. The preview and the commit are `rippleTrim` on all tracks; the edge stops at the
    /// file, not at the neighbor. Control: an Option press that stops at the neighbor.
    @Test mutating func anOptionPressRipplesEveryTrack() throws {
        var expected = session
        try expected.rippleTrim("A", edge: .end, by: 96_000, on: ["t1", "t2", "t3"], naming: [])
        down(198)
        drag(498)
        #expect(drawn == expected, "the preview stops at the file end of A, not at B")
        #expect(drawn.clip("D")?.clip.start == 216_000, "the later clip of t2 moves")
        #expect(gesture.cursor(at: .lanes(x: 600, y: 150), context()) == .rippleTrim(.end))
        let effects = up(498)
        #expect(commits(effects).count == 1, "one commit, one undo entry")
        #expect(commits(effects).first?.ripple == true, "RIPPLE-G2 an Option trim commit does not declare its ripple")
        #expect(committed(effects) == expected)
        #expect(commits(effects).first?.selection == .clips(ClipSet("A")))
    }

    /// C12 (plan gate 2 item 3): the delta comes from the pointer motion, so a start edge at frame
    /// 0 extends into the file. Control: a target frame clamped at 0.
    @Test func aStartEdgeAtFrameZeroRipplesLeft() throws {
        var session = try Fixture.session(withB: false)
        try session.place(Clip(id: "Z", file: "fb", start: 0, offset: 4_800, length: 24_000), on: "t2")
        var gesture = TimelineGesture()
        let context = GestureContext(
            session: session, selection: .none, playhead: 0, geometry: Fixture.geometry, canEdit: true, canRipple: true,
            snaps: false, showsGrid: false)
        _ = gesture.handle(.down(.lanes(x: 1, y: 70), shift: false, command: false, option: true), context)
        _ = gesture.handle(.drag(.lanes(x: -19, y: 70)), context)
        #expect(
            gesture.drawn(session).clip("Z")?.clip == Clip(id: "Z", file: "fb", start: 0, offset: 0, length: 28_800))
    }

    /// C12. Esc, a session change, and a take drop the ripple trim.
    @Test mutating func escapeASessionChangeOrATakeDropsIt() {
        down(198)
        drag(250)
        #expect(drawn != session, "the drag shows a preview")
        _ = gesture.handle(.escape, context())
        #expect(drawn == session && up(250) == [], "Esc")
        down(198)
        drag(250)
        _ = gesture.handle(.sessionChanged, context())
        #expect(drawn == session && up(250) == [], "a session change")
        down(198)
        drag(250)
        drag(260, canEdit: false)
        #expect(drawn == session && up(260) == [], "a take")
    }
}
