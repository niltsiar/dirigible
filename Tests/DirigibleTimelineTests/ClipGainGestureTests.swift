import DirigibleCore
import Testing

@testable import DirigibleTimeline

/// Criteria D1 to D9 of run 11b-1: the gain drag, the fade-handle drag, and the double-click
/// resets on the small fixture (480 frames per point, 60 pt lanes, so 1 dB per pt; A is x 100 to
/// 200 pt on lane 0; at 0 dB its gain band is y 0 to 6, and its handles are x 100 to 108 and 192
/// to 200, y 0 to 8).
struct ClipGainGestureTests: SoleEffectSuite {
    var session: Session
    var gesture = TimelineGesture()
    let setOfA = Selection.clips(ClipSet("A"))

    init() throws { session = try Fixture.session() }

    func context(marks: Marks = Marks(), canEdit: Bool = true) -> GestureContext {
        GestureContext(
            session: session, selection: .range(marks), playhead: 1000, geometry: Fixture.geometry, canEdit: canEdit,
            canRipple: true, snaps: false, showsGrid: false)
    }

    mutating func down(_ x: Double, _ y: Double, clicks: Int = 1, marks: Marks = Marks()) {
        let effects = gesture.handle(
            .down(.lanes(x: x, y: y), shift: false, command: false, clicks: clicks), context(marks: marks))
        precondition(effects.isEmpty)
    }

    mutating func drag(_ x: Double, _ y: Double, canEdit: Bool = true) -> [GestureEffect] {
        gesture.handle(.drag(.lanes(x: x, y: y)), context(canEdit: canEdit))
    }

    mutating func up(_ x: Double, _ y: Double, canEdit: Bool = true) -> [GestureEffect] {
        gesture.handle(.up(.lanes(x: x, y: y)), context(canEdit: canEdit))
    }

    var a: Clip { session.clip("A")!.clip }
    func drawnA() -> Clip { gesture.drawn(session).clip("A")!.clip }

    func commitSelection(_ effects: [GestureEffect]) -> Selection? {
        guard effects.count == 1, case .commit(let commit) = effects[0] else { return nil }
        return commit.selection
    }

    @Test mutating func gainDragRoundsToATenthOfADecibel() {
        down(150, 2)
        _ = drag(150, 7.56)
        #expect(drawnA().gain == Gain(dB: -5.6))
        _ = drag(150, 7.54)
        #expect(drawnA().gain == Gain(dB: -5.5))
        _ = up(150, 7.54)

        down(150, 2)
        #expect(up(150, 4.9) == [.clip("A")], "under 3 pt a press is a click")
    }

    @Test mutating func fadeOutHandleDragsFromTheEnd() throws {
        down(196, 4)
        _ = drag(176, 4)
        #expect(drawnA().fades == Fades(fadeIn: 0, fadeOut: 9_600))
        let effects = up(176, 4)
        #expect(try #require(committed(effects)).clip("A")?.clip.fades == Fades(fadeIn: 0, fadeOut: 9_600))
        #expect(commitSelection(effects) == setOfA)
    }
}
