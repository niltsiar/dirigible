import DirigibleCore
import Testing

@testable import DirigibleTimeline

/// Criteria Z1 to Z6 and Z8 of run 11b-1: the gain line, the fade handles, and the zones of a clip
/// box on the small fixture (480 frames per point, 60 pt lanes, so 1 dB per pt; A is x 100 to
/// 200 pt on lane 0).
struct ClipZoneTests {
    let geometry = Fixture.geometry

    /// The session with clip A changed by `change`.
    func session(_ change: (inout Clip) -> Void) throws -> Session {
        var session = try Fixture.session()
        var a = Fixture.a
        change(&a)
        try session.setGain(a.gain, clip: "A")
        try session.setFades(["A": a.fades])
        return session
    }

    func a(_ session: Session) -> Clip { session.clip("A")!.clip }

    /// G11 (run 11c-2): the gain band of A at -20 dB (y 20) stops at the crossfade half (x 180).
    /// Fail value: the band up to the join.
    @Test func theGainBandStopsAtTheCrossfade() throws {
        var session = try Fixture.session()
        try session.move("B", to: "t1", start: 96_000)
        try session.setGain(Gain(dB: -20)!, clip: "A")
        try session.setCrossfades(["A": 19_200])
        let a = session.clip("A")!.clip

        #expect(geometry.hit(170, 20, in: session) == .gain(a, lane: 0))
        #expect(geometry.hit(185, 20, in: session) == .move(a, lane: 0))
    }

    /// Code gate K1: fades that fill the clip leave no gain band (the hit is a handle or a move). At 50 frames per point and this start,
    /// the fade-in end x is 1 ulp over the fade-out start x, and a range from the two trapped.
    @Test func fadesThatFillTheClipLeaveNoBand() throws {
        let geometry = try #require(
            LaneGeometry(scale: TimelineScale(framesPerPoint: 50), laneHeight: 60, range: .standard))
        var session = try Fixture.session(withB: false)
        try session.addFile(AudioFile(id: "fl", path: "fl.wav", layout: .mono, length: 60_000_000))
        let clip = Clip(id: "L", file: "fl", start: 52_395_616, offset: 0, length: 48_000)
        try session.place(clip, on: "t2")
        try session.setFades(["L": Fades(fadeIn: 24_000, fadeOut: 24_000)!])
        let box = geometry.box(of: clip, lane: 1)

        for x in stride(from: box.minX + 10, to: box.maxX - 10, by: 0.25) {
            #expect(geometry.hit(x, 63, in: session) != .gain(session.clip("L")!.clip, lane: 1), "x \(x)")
        }
    }
}
