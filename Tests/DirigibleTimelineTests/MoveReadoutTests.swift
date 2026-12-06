import DirigibleCore
import Testing

@testable import DirigibleTimeline

/// The readout of a clip move, a group move, and a flag drag (ui polish release 8, criterion C10): the
/// time where the drag lands, after the snap. The fixture of `GridSnapGestureTests`: 480 frames per
/// point, A at x 100 to 200 pt, B at x 300 to 400 pt, marker m1 at x 200 pt. A drag of B from x 350 to
/// x 445 ends 5 pt from the grid line at x 500 (frame 240,000), so B starts at 192,000.
struct MoveReadoutTests {
    var session: Session
    var selection = Selection.none
    var playhead = Frames(1_000_000)
    var snaps = true
    var mode = DragMode.overwrite
    var gesture = TimelineGesture()

    init() throws {
        session = try Fixture.session()
        try session.setMarker(Marker(id: "m1", name: "Intro", position: 96_000, kind: .marker))
    }

    static func frame(_ x: Double) -> Frames { Frames(Int(x * 480)) }

    var context: GestureContext {
        var context = GestureContext(
            session: session, selection: selection, playhead: playhead, geometry: Fixture.geometry, canEdit: true,
            canRipple: true, snaps: snaps, showsGrid: true)
        context.dragMode = mode
        return context
    }

    mutating func send(_ event: GestureEvent) { _ = gesture.handle(event, context) }

    mutating func down(_ x: Double) { send(.down(.lanes(x: x, y: 10), shift: false, command: false)) }
    mutating func drag(_ x: Double) { send(.drag(.lanes(x: x, y: 10))) }
    mutating func up(_ x: Double) { send(.up(.lanes(x: x, y: 10))) }

    @Test mutating func aMoveShowsTheStartOfTheClip() {
        down(350)
        drag(445)
        #expect(gesture.readout == .position(192_000), "snapped to the grid line, not the raw start")
    }

    @Test mutating func aMoveShowsTheRawStartWithSnapOff() {
        snaps = false
        down(350)
        drag(445)
        #expect(gesture.readout == .position(Self.frame(395)))
    }

    @Test mutating func aGroupMoveShowsTheStartOfTheAnchorClip() throws {
        selection = .clips(try #require(ClipSet(["A", "B"])))
        down(350)
        drag(445)
        #expect(gesture.readout == .position(192_000), "B is under the pointer; A starts at 96,000")
    }

    @Test mutating func aFlagDragShowsTheFlagPosition() {
        send(.down(.ruler(x: 201, y: 10), shift: false, command: false))
        send(.drag(.ruler(x: 296, y: 10)))
        #expect(gesture.readout == .position(144_000), "the flag snaps to the start of B")
    }

    @Test mutating func theReadoutEndsWithTheDrag() {
        #expect(gesture.readout == nil, "no gesture")
        down(350)
        #expect(gesture.readout == nil, "no drag yet")
        drag(445)
        #expect(gesture.readout != nil)
        up(445)
        #expect(gesture.readout == nil, "the up")

        down(350)
        drag(445)
        send(.escape)
        #expect(gesture.readout == nil, "Esc")

        down(350)
        drag(445)
        send(.sessionChanged)
        #expect(gesture.readout == nil, "a session change")

        send(.down(.ruler(x: 201, y: 10), shift: false, command: false))
        send(.drag(.ruler(x: 296, y: 10)))
        #expect(gesture.readout != nil)
        send(.escape)
        #expect(gesture.readout == nil, "Esc of a flag drag")
    }

    /// B stops at the end of A (96,000) in No Overlap, and the stop text stays; a free event shows the time.
    @Test mutating func aNoOverlapStopKeepsTheStopReadout() {
        mode = .noOverlap
        down(350)
        drag(150)
        #expect(gesture.readout == .stopped)
        drag(380)
        #expect(gesture.readout == .position(Self.frame(330)))
    }
}
