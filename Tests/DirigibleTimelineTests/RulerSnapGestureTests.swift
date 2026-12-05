import DirigibleCore
import Testing

@testable import DirigibleTimeline

/// The snap of a flag drag (snap to grid run, criteria C4 flag row and C6 to C8): the small fixture
/// (480 frames per point) with marker m1 at 96,000 (x 200 pt). Its flag takes x 197 to 206 pt. On t1,
/// A is x 100 to 200 pt and B x 300 to 400 pt. The flag is pressed at x 201, so a drag to x `201 + n`
/// moves the marker by n pt. The snap reach is 6 pt.
struct RulerSnapGestureTests {
    var session: Session
    var playhead = Frames(1_000_000)
    var snaps = true
    var showsGrid = false
    var gesture = TimelineGesture()

    init() throws {
        session = try Fixture.session()
        try session.setMarker(Marker(id: "m1", name: "Intro", position: 96_000, kind: .marker))
    }

    static func frame(_ x: Double) -> Frames { Frames(Int(x * 480)) }

    var context: GestureContext {
        GestureContext(
            session: session, selection: .none, playhead: playhead, geometry: Fixture.geometry, canEdit: true,
            canRipple: true, snaps: snaps, showsGrid: showsGrid)
    }

    mutating func down(_ x: Double) {
        _ = gesture.handle(.down(.ruler(x: x, y: 10), shift: false, command: false), context)
    }

    mutating func drag(_ x: Double) { _ = gesture.handle(.drag(.ruler(x: x, y: 10)), context) }

    mutating func up(_ x: Double) -> [GestureEffect] { gesture.handle(.up(.ruler(x: x, y: 10)), context) }

    /// The position of marker `id` in the preview of the drag.
    func position(_ id: MarkerID = "m1") -> Frames? { gesture.drawn(session).markers[id]?.position }

    /// The position of m1 after a drag of the flag of m1 by `points` pt, and the up.
    mutating func flag(by points: Double) -> Frames? {
        down(201)
        drag(201 + points)
        let effects = up(201 + points)
        guard effects.count == 1, case .commit(let commit) = effects[0] else { return nil }
        var result = session
        return commit.apply(to: &result) ? result.markers["m1"]?.position : nil
    }

    @Test mutating func aFlagDragSnapsToAClipEdge() {
        // The start of B (x 300) is 5 pt from the flag at x 295 and 7 pt from it at x 293.
        down(201)
        drag(296)
        #expect(position() == 144_000)
        #expect(gesture.guide == 144_000)
        drag(294)
        #expect(position() == Self.frame(293))
        #expect(gesture.guide == nil)
        drag(296)
        let result = up(296)
        guard case .commit(let commit)? = result.first else {
            Issue.record("no commit: \(result)")
            return
        }
        var committed = session
        #expect(commit.apply(to: &committed) && committed.markers["m1"]?.position == 144_000, "the commit is snapped")
        #expect(commit.marker == "m1")
        snaps = false
        #expect(flag(by: 95) == Self.frame(295), "snap off gives the raw position")
    }

    /// A target 5 pt from the flag at x 495, away from each clip edge.
    @Test mutating func eachTargetKindSnapsAFlag() throws {
        let target = Self.frame(498)
        #expect(flag(by: 295) == Self.frame(495), "no target")
        playhead = target
        #expect(flag(by: 295) == target, "the playhead")
        playhead = 1_000_000
        try session.setMarker(Marker(id: "m3", name: "Other", position: target, kind: .marker))
        #expect(flag(by: 295) == target, "another marker")
        try session.removeMarker("m3")
        try session.setMarker(Marker(id: "c1", name: "Chapter", position: target, kind: .chapter))
        #expect(flag(by: 295) == target, "a chapter")
        try session.removeMarker("c1")
        showsGrid = true
        #expect(flag(by: 295) == 240_000, "a grid line")
        showsGrid = false
        #expect(flag(by: 295) == Self.frame(495), "grid off")
        showsGrid = true
        snaps = false
        #expect(flag(by: 295) == Self.frame(495), "snap off")
    }

    /// C7: marker m2 at 120,000 (x 250) is 50 pt from each clip edge.
    @Test mutating func theDraggedMarkerIsNoTarget() throws {
        try session.setMarker(Marker(id: "m2", name: "Verse", position: 120_000, kind: .marker))
        down(251)
        drag(255)
        #expect(position("m2") == 121_920, "its own start is no target")
        _ = up(255)
        // A second marker at the same position stays a target.
        try session.setMarker(Marker(id: "m3", name: "Twin", position: 120_000, kind: .marker))
        down(251)
        drag(255)
        let moved = gesture.drawn(session).markers.values.filter { $0.id != "m1" }.map(\.position).sorted()
        #expect(moved == [120_000, 120_000], "the twin is a target")
    }

    @Test mutating func thePlayheadAtTheMarkerIsNoTarget() throws {
        try session.setMarker(Marker(id: "m2", name: "Verse", position: 120_000, kind: .marker))
        // As after a click on the flag: the playhead is at the marker.
        playhead = 120_000
        down(251)
        drag(255)
        #expect(position("m2") == 121_920)
        _ = up(255)
        // The playhead 5 pt from the dragged flag at x 254 stays a target.
        playhead = Self.frame(259)
        down(251)
        drag(255)
        #expect(position("m2") == Self.frame(259))
    }

    @Test mutating func theGuideFollowsTheFlag() {
        down(201)
        #expect(gesture.guide == nil)
        drag(296)
        #expect(gesture.guide == 144_000, "on the target")
        drag(290)
        #expect(gesture.guide == nil, "off the target")
        drag(296)
        _ = up(296)
        #expect(gesture.guide == nil, "the up")
        down(201)
        drag(296)
        _ = gesture.handle(.escape, context)
        #expect(gesture.guide == nil, "Esc")
        _ = up(296)
        down(201)
        drag(296)
        _ = gesture.handle(.sessionChanged, context)
        #expect(gesture.guide == nil, "a session change")
    }
}
