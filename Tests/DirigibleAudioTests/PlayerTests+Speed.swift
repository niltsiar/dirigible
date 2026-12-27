import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// Vari-speed criteria V1, V2, V3, V7, and V13 (run 2026-10-13-preroll-varispeed): the Player plays
/// a 1x play at a speed with the pitch kept, on the real graph in offline manual rendering.
struct PlayerSpeedTests {
    let forward = Shuttle(direction: .forward, rate: .one)
    let rate = 48_000

    /// A mono session with one clip of a 440 Hz sine of 4 s (amplitude 0.5) at timeline 0.
    func sinePackage() throws -> MixPackage {
        let package = try MixPackage()
        let tone = sine(seconds: 4, rate: Double(rate), frequency: 440)
        try package.addFile("f1", channels: [tone])
        try package.addTrack("t1", clip: "c1", file: "f1", start: 0, offset: 0, length: Frames(tone.count))
        return package
    }

    func player(_ package: MixPackage, unit: @escaping SpeedUnitLookup = findSpeedUnit, latency: Int = 0) -> Player {
        let url = package.url
        return Player(
            package: { url }, output: .offline, session: package.session, speedUnit: unit, offlineLatency: latency)
    }

    /// The frequency in `range` from the rising zero crossings, with a linear interpolation.
    func frequency(_ x: [Float], _ range: Range<Int>) -> Double {
        var (first, last, count) = (-1.0, -1.0, 0)
        for i in range.dropFirst() where x[i - 1] < 0 && x[i] >= 0 {
            let crossing = Double(i - 1) + Double(-x[i - 1] / (x[i] - x[i - 1]))
            if first < 0 { first = crossing }
            last = crossing
            count += 1
        }
        return count > 1 ? Double(count - 1) * Double(rate) / (last - first) : 0
    }

    /// V1: 440 Hz within 1% (a tape speed of 1.5 gives 660 Hz), and the length 4 s / speed within 0.1 s.
    @Test(arguments: [Speed.x075, .x125, .x150, .x175, .x200])
    func keepsThePitch(speed: Speed) async throws {
        let package = try sinePackage()
        let player = player(package)
        await player.apply(.play(from: 0, shuttle: forward, speed: speed), number: 1)
        let heard = 4 / speed.factor
        let out = await player.renderOffline(frames: Int((heard + 0.5) * Double(rate)))[0]
        let middle = Int(heard / 2 * Double(rate))
        let hertz = frequency(out, middle - rate / 2..<middle + rate / 2)
        #expect(abs(hertz - 440) <= 4.4, "\(speed): \(hertz) Hz, not 440 Hz")
        let end = Double(out.lastIndex { abs($0) > 0.05 } ?? 0) / Double(rate)
        #expect(abs(end - heard) <= 0.1, "\(speed): the tone ends at \(end) s, not \(heard) s")
    }

    /// V13: with no unit, a play at 1.5 plays the mix at 1x.
    @Test func unitLoadFailurePlaysAtOne() async throws {
        let package = try sinePackage()
        let player = player(package, unit: { nil })
        await player.apply(.play(from: 2_400, shuttle: forward, speed: .x150), number: 1)
        let out = await player.renderOffline(frames: 9_600)
        let mix = try package.mix(2_400..<12_000)
        #expect(maxError(out[0], mix[0]) <= 1e-6, "the output is the mix at 1x")
        #expect(await player.reading().frame == 12_000)
        #expect(await !player.speedUnitInGraph)
    }

    /// The power of `frequency` in `x` (one Goertzel bin), for the energy of one tone.
    func power(_ x: [Float], _ frequency: Double) -> Double {
        let w = 2 * Double.pi * frequency / Double(rate)
        var (re, im) = (0.0, 0.0)
        for (i, value) in x.enumerated() {
            re += Double(value) * cos(w * Double(i))
            im -= Double(value) * sin(w * Double(i))
        }
        return (re * re + im * im) / Double(x.count * x.count)
    }

    /// Criterion P29 (run 2026-10-28-pre-roll): the position is the node frames less the output
    /// term, once. 892 device frames at 48 kHz are 820 frames of a 44.1 kHz session; a dropped term
    /// gives the node frames, and a doubled one 1640 frames less.
    @Test func positionLessTheOutputTerm() async throws {
        let package = try MixPackage(sampleRate: 44_100)
        let tone = sine(seconds: 1, rate: 44_100, frequency: 440)
        try package.addFile("f1", channels: [tone])
        try package.addTrack("t1", clip: "c1", file: "f1", start: 0, offset: 0, length: Frames(tone.count))
        let url = package.url
        let player = Player(
            package: { url }, output: .offline, session: package.session, speedUnit: { nil },
            readTerm: { _ in .success(.builtIn) })
        await player.apply(.play(from: 0, shuttle: forward), number: 1)
        _ = await player.renderOffline(frames: 8_820)
        let node = await player.nodeFrames()
        let reading = await player.reading()
        #expect(node > 1_640, "the output played \(node) frames")
        #expect(reading.frame.count == node - 820)
        #expect(reading.term == .success(.builtIn))
    }

    /// Code gate 2 item 2: when the unit refuses the rate during a play, the change returns false
    /// and does not rewire the playing node, so the play goes on through the unit.
    @Test func aRefusedRateDuringPlayKeepsTheGraph() async throws {
        let package = try sinePackage()
        let player = player(package)
        await player.apply(.play(from: 0, shuttle: forward, speed: .x150), number: 1)
        _ = await player.renderOffline(frames: rate / 2)
        await player.refuseRates()
        #expect(await !player.setSpeed(.x200), "a refused rate is not a change")
        #expect(await player.speedUnitInGraph, "the change rewired the playing node")
    }
}
