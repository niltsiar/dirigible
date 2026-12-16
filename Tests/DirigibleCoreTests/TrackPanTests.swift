import Foundation
import Testing

@testable import DirigibleCore

/// The stored value and the law of a track pan (decision 0085 D1 and D2, criterion C1): the range
/// ends, the refusal that names the position, the center default, and the factors of each layout.
struct TrackPanTests {
    /// C1: -100 and 100 are positions; -101 and 101 throw, and the refusal names the position.
    @Test func thePositionRefusesTheNextStepWithThePosition() throws {
        #expect(try TrackPan(-100).position == -100)
        #expect(try TrackPan(100).position == 100)
        for refused in [-101, 101] {
            #expect(throws: TrackPan.OutOfRange(position: refused)) { try TrackPan(refused) }
        }
    }

    /// C1: a new track has the center pan.
    @Test func aNewTrackHasTheCenterPan() throws {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("a", name: "Host", layout: .mono)
        #expect(session.track("a")?.pan == .center)
        #expect(TrackPan.center.position == 0)
    }

    /// C1: a mono track at p 0 plays both sides at unity; at p -100 the near side is sqrt(2) and
    /// the far side is exactly 0; at p -50 the values are those of decision 0085 D2 within 1e-5.
    @Test func theMonoLawGivesTheValuesOfTheRecord() throws {
        let center = try TrackPan(0).factors(for: .mono)
        #expect(center.left == 1.0 && center.right == 1.0)
        let hard = try TrackPan(-100).factors(for: .mono)
        #expect(hard.left == 2.0.squareRoot() && hard.right == 0.0)
        let half = try TrackPan(-50).factors(for: .mono)
        #expect(abs(half.left - 1.30656) <= 1e-5, "left \(half.left)")
        #expect(abs(half.right - 0.54120) <= 1e-5, "right \(half.right)")
    }

    /// C1: the factors of p and of -p are the same pair swapped, bit for bit, for each position.
    @Test func thePairOfMinusPIsThePairOfPSwapped() throws {
        for position in TrackPan.range {
            let pair = try TrackPan(position).factors(for: .mono)
            let mirror = try TrackPan(-position).factors(for: .mono)
            #expect(pair.left.bitPattern == mirror.right.bitPattern, "p \(position) left")
            #expect(pair.right.bitPattern == mirror.left.bitPattern, "p \(position) right")
        }
    }

    /// C1: the mono law keeps the power: L^2 + R^2 = 2 within 1e-12 for each position.
    @Test func theMonoLawKeepsTheConstantPower() throws {
        for position in TrackPan.range {
            let (left, right) = try TrackPan(position).factors(for: .mono)
            #expect(abs(left * left + right * right - 2) <= 1e-12, "p \(position)")
        }
    }

    /// C1: a stereo track gets a balance: the far side is 1 - |p| / 100 and the near side is 1.
    @Test func theStereoLawIsABalance() throws {
        let center = try TrackPan(0).factors(for: .stereo)
        #expect(center.left == 1.0 && center.right == 1.0)
        let half = try TrackPan(-50).factors(for: .stereo)
        #expect(half.left == 1.0 && half.right == 0.5)
        let hard = try TrackPan(100).factors(for: .stereo)
        #expect(hard.left == 0.0 && hard.right == 1.0)
    }

    /// C9: a pan is a value of the law of its layout, so a layout change gives the center pan; a
    /// call with the same layout (a route change) keeps the pan.
    @Test func aLayoutChangeGivesTheCenterPan() throws {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("a", name: "Host", layout: .mono)
        try session.setPan(TrackPan(-100), track: "a")
        try session.setLayout(.mono, route: .device(uid: "usb-1", channels: .mono(2)), track: "a")
        #expect(session.track("a")?.pan == (try TrackPan(-100)), "the same layout keeps the pan")
        try session.setLayout(.stereo, route: .device(uid: "usb-1", channels: .stereo(1, 2)), track: "a")
        #expect(session.track("a")?.pan == .center, "mono to stereo")
        try session.setPan(TrackPan(60), track: "a")
        try session.setLayout(.mono, route: nil, track: "a")
        #expect(session.track("a")?.pan == .center, "stereo to mono")
    }

    /// C3 (e): `centeringPans` gives each track the center pan and keeps each other value.
    @Test func centeringPansKeepsEachOtherValue() throws {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("a", name: "Host", layout: .mono)
        try session.addTrack("b", name: "Guest", layout: .stereo)
        try session.setGain(#require(Gain(dB: -4)), track: "a")
        try session.setMuted(true, tracks: ["b"])
        session.tracks[0].pan = try TrackPan(-50)
        session.tracks[1].pan = try TrackPan(100)
        var centered = session.centeringPans
        #expect(centered.tracks.map(\.pan) == [.center, .center])
        for index in centered.tracks.indices { centered.tracks[index].pan = session.tracks[index].pan }
        #expect(centered == session, "only the pans change")
    }
}
