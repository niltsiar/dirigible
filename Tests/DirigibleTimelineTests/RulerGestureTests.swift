import DirigibleCore
import Testing

@testable import DirigibleTimeline

/// Mouse-edits criteria 11 and 12: the gesture on the ruler of the small fixture (480 frames per
/// point). Marker m1 is at 96,000 (x 200 pt), its flag takes x 197 to 206 pt. The in point is at
/// 48,000 (x 100 pt) and the out point at 192,000 (x 400 pt); the triangles are y 16 to 24 pt.
struct RulerGestureTests {
    let session: Session
    let marks = Marks(inPoint: 48_000, outPoint: 192_000, tracks: ["t1"])
    var gesture = TimelineGesture()
    var selection = Selection.range(Marks(inPoint: 48_000, outPoint: 192_000, tracks: ["t1"]))
    var playhead = Frames(1000)
    var snaps = false

    init() throws {
        var session = try Fixture.session()
        try session.setMarker(Marker(id: "m1", name: "Intro", position: 96_000, kind: .marker))
        self.session = session
    }

    func context(_ session: Session? = nil, canEdit: Bool = true) -> GestureContext {
        GestureContext(
            session: session ?? self.session, selection: selection, playhead: playhead, geometry: Fixture.geometry,
            canEdit: canEdit, canRipple: true, snaps: snaps, showsGrid: false)
    }

    mutating func down(_ x: Double, _ y: Double) -> [GestureEffect] {
        gesture.handle(.down(.ruler(x: x, y: y), shift: false, command: false), context())
    }

    mutating func drag(_ x: Double, _ y: Double, canEdit: Bool = true) -> [GestureEffect] {
        gesture.handle(.drag(.ruler(x: x, y: y)), context(canEdit: canEdit))
    }

    mutating func up(_ x: Double, _ y: Double) -> [GestureEffect] {
        gesture.handle(.up(.ruler(x: x, y: y)), context())
    }

    var drawn: Session { gesture.drawn(session) }

    /// The position of m1 in the session after the one commit of `effects`, and the commit.
    func committed(_ effects: [GestureEffect]) -> (position: Frames?, commit: GestureCommit)? {
        guard effects.count == 1, case .commit(let commit) = effects[0] else { return nil }
        var result = session
        return commit.apply(to: &result) ? (result.markers["m1"]?.position, commit) : nil
    }

    /// Criterion 12: a triangle drag changes the Marks only; a click on a triangle seeks to it;
    /// Esc gives back the Marks of the down.
    @Test mutating func aTriangleDragMovesOnlyTheMarks() {
        let moved = [GestureEffect.marks(Marks(inPoint: 72_000, outPoint: 192_000, tracks: ["t1"]))]
        _ = down(101, 20)
        #expect(drag(151, 20) == moved)
        #expect(drawn == session)
        #expect(up(151, 20) == moved)

        _ = down(101, 20)
        #expect(up(101, 20) == [.seek(48_000)], "a click")

        _ = down(101, 20)
        _ = gesture.handle(.sessionChanged, context())
        #expect(drag(151, 20) == moved, "a session change does not end a triangle press")
        _ = up(151, 20)

        _ = down(101, 20)
        _ = drag(151, 20)
        #expect(gesture.handle(.escape, context()) == [.marks(marks)])
        #expect(up(151, 20) == [])
    }

    /// C51 (decision 0073): a ruler drag with no selected track holds tracks by default, and so does
    /// a drag from a selection that holds them; a drag from a header track does not.
    @Test mutating func aRulerDragWithNoSelectedTrackHoldsTheDefault() {
        func ranged(_ effects: [GestureEffect]) -> Marks? {
            effects.compactMap { if case .selection(.range(let marks)) = $0 { marks } else { nil } }.last
        }
        let all: Set<TrackID> = ["t1", "t2", "t3"]
        for (start, byDefault) in [
            (Selection.none, true), (.range(Marks(tracks: all, tracksByDefault: true)), true),
            (.range(Marks(tracks: ["t1"])), false),
        ] {
            selection = start
            gesture = TimelineGesture()
            _ = gesture.handle(.down(.ruler(x: 250, y: 10), shift: false, command: false), context())
            _ = gesture.handle(.drag(.ruler(x: 350, y: 10)), context())
            let marks = ranged(gesture.handle(.up(.ruler(x: 350, y: 10)), context()))
            #expect(marks?.inPoint == 120_000 && marks?.outPoint == 168_000, "\(start)")
            #expect(marks?.tracksByDefault == byDefault, "\(start)")
            #expect(marks?.tracks == (byDefault ? all : ["t1"]), "\(start)")
        }
        selection = .clips(ClipSet("A"))
        gesture = TimelineGesture()
        _ = gesture.handle(.down(.ruler(x: 250, y: 10), shift: true, command: false), context())
        #expect(
            drag(253, 10) == [.marks(Marks(inPoint: 48_000, outPoint: 121_440, tracks: all, records: .named(["t1"])))],
            "Shift extends the span of a clip set, and only the track of the clip is named")
        (snaps, playhead, selection) = (true, Frames(120_000), Selection.none)
        gesture = TimelineGesture()
        _ = down(250, 10)
        let held = Marks(inPoint: 120_000, outPoint: 121_440, tracks: all, tracksByDefault: true)
        #expect(drag(253, 10) == [.marks(held)], "with Snap on, the playhead is no target")
    }
}
