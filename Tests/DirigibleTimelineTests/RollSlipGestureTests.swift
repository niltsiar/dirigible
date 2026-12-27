import DirigibleCore
import Testing

@testable import DirigibleTimeline

/// The Shift-Command roll and slip drags (decision 0020) on the small fixture (480 frames per
/// point, 60 pt lanes, the upper two thirds above y 40): fixture R adds clip R (file fb) to t1 at
/// 96,000 ..< 144,000 with offset 48,000. A is x 100 to 200 pt, R is x 200 to 300 pt, and they join
/// at x 200. Fixture R9 gives R the offset 9,600.
struct RollSlipGestureTests: OneCommitSuite {
    var session: Session
    var gesture = TimelineGesture()
    var snaps = false
    var playhead = Frames.zero

    init(offset: Frames = 48_000) throws {
        var session = try Fixture.session(withB: false)
        try session.place(Clip(id: "R", file: "fb", start: 96_000, offset: offset, length: 48_000), on: "t1")
        self.session = session
    }

    func context(canEdit: Bool = true) -> GestureContext {
        GestureContext(
            session: session, selection: .none, playhead: playhead, geometry: Fixture.geometry, canEdit: canEdit,
            canRipple: true, snaps: snaps, showsGrid: false)
    }

    mutating func down(_ x: Double, _ y: Double = 10, shift: Bool = true, command: Bool = true, option: Bool = false) {
        _ = gesture.handle(.down(.lanes(x: x, y: y), shift: shift, command: command, option: option), context())
    }

    @discardableResult
    mutating func drag(_ x: Double, _ y: Double = 10, canEdit: Bool = true) -> [GestureEffect] {
        gesture.handle(.drag(.lanes(x: x, y: y)), context(canEdit: canEdit))
    }

    mutating func up(_ x: Double, _ y: Double = 10, canEdit: Bool = true) -> [GestureEffect] {
        gesture.handle(.up(.lanes(x: x, y: y)), context(canEdit: canEdit))
    }

    var drawn: Session { gesture.drawn(session) }

    func isRange(_ effects: [GestureEffect]) -> Bool {
        guard case .selection(.range)? = effects.first else { return false }
        return effects.count == 1
    }

    @Test mutating func aShiftCommandEdgeDragRolls() throws {
        var expected = session
        try expected.roll("A", by: 24_000)
        down(198)
        drag(248)
        #expect(drawn == expected)
        #expect(drawn.clip("A")?.clip.length == 72_000)
        #expect(drawn.clip("R")?.clip.start == 120_000 && drawn.clip("R")?.clip.offset == 72_000)
        #expect(drawn.clip("R")?.clip.length == 24_000)
        #expect(gesture.autoscrolls, "a roll drag autoscrolls as a trim does (0025)")
        #expect(gesture.cursor(at: .lanes(x: 248, y: 10), context()) == .resizeLeftRight)
        let effects = up(248)
        #expect(commits(effects).count == 1, "one commit, one undo entry")
        #expect(commits(effects).first?.ripple == false)
        #expect(commits(effects).first?.selection == .clips(ClipSet("A")))
        #expect(committed(effects) == expected)
    }

    /// A gain band or a shown point in the lower third keeps the range drag and the range cursor.
    @Test mutating func aLowGainBandInTheLowerThirdKeepsTheRangeDrag() throws {
        try session.setGain(#require(Gain(dB: -45)), clip: "R")
        guard case .gain = Fixture.geometry.hit(250, 45, in: session) else {
            Issue.record("x 250, y 45 is not the gain band of R")
            return
        }
        #expect(gesture.cursor(at: .lanes(x: 250, y: 45), context(), shift: true, command: true) == .iBeam)
        down(250, 45)
        #expect(isRange(drag(280, 45)))
        #expect(drawn == session)
    }

    @Test mutating func aShiftCommandDragOnALooseEdgeTrims() {
        snaps = true
        playhead = 120_100
        down(298)
        drag(248)
        #expect(drawn.clip("R")?.clip.range == 96_000..<120_000, "Command holds the snap off")
        #expect(drawn.clip("A")?.clip == session.clip("A")?.clip)
        #expect(gesture.cursor(at: .lanes(x: 248, y: 10), context()) == .resizeLeftRight)
        #expect(commits(up(248)).count == 1)
    }

    @Test mutating func theEdgeZoneWinsOverACornerFadeHandle() throws {
        try session.setFades(["R": #require(Fades(fadeIn: 0, fadeOut: 480))])
        guard case .fade = Fixture.geometry.hit(298, 4, in: session) else {
            Issue.record("x 298, y 4 is not the fade handle of R")
            return
        }
        down(298, 4)
        drag(248, 4)
        #expect(drawn.clip("R")?.clip.range == 96_000..<120_000, "the trim, not a fade or a slip")
        _ = up(248, 4)
        gesture = TimelineGesture()
        down(298, 4, shift: false, command: false)
        drag(248, 4)
        #expect(drawn.clip("R")?.clip.range == session.clip("R")?.clip.range)
        #expect(drawn.clip("R")?.clip.fades != session.clip("R")?.clip.fades, "no keys: the fade handle")
    }

    @Test mutating func aTakeOrAnEscapeDropsARollDrag() {
        down(198)
        drag(248, canEdit: false)
        #expect(drawn == session, "a take blocks the press")
        #expect(commits(up(248, canEdit: false)).isEmpty)
        down(198)
        drag(248)
        #expect(drawn != session)
        drag(260, canEdit: false)
        #expect(drawn == session, "a take that starts during the drag drops it")
        #expect(up(260).isEmpty)
        down(198)
        drag(248)
        _ = gesture.handle(.escape, context())
        #expect(drawn == session)
        #expect(up(248).isEmpty)
        down(250, 30)
        drag(300, 30)
        _ = gesture.handle(.escape, context())
        #expect(drawn == session && up(300, 30).isEmpty, "Esc drops a slip too")
    }
}
