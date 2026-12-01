import CoreAudio
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// C1, C2, C5, and C14 of run record-monitor-fader: the record monitor plays at the track gain
/// and obeys the heard rule (decisions 0044 and 0039). Input: 0.5 on device channel 1 and 0.25 on
/// channel 2 of `duo`; `t1` is mono on channel 1.
@MainActor
struct StudioListenMixTests {
    enum Start: CaseIterable { case stopped, play }

    let duo = InputDevice(
        uid: "duo", name: "Duo", nominalRate: 48_000, availableRates: [48_000...48_000], channelsPerBuffer: [2],
        latency: 0)!
    let usb = InputDevice(
        uid: "usb", name: "USB", nominalRate: 48_000, availableRates: [48_000...48_000], channelsPerBuffer: [1],
        latency: 0)!
    static let minus6 = Float(pow(10, -6.0 / 20))
    static let minus12 = Float(pow(10, -12.0 / 20))

    /// A studio with `t1` (a clip, `duo` channel 1), `t2` (`duo` channel 2), and `t3` (`usb`), and
    /// the monitor of `t1` on a primed ring of `duo`. With `.play`, a play runs.
    struct Monitor {
        let package: MixPackage
        let studio: Studio
        let hal: TestHAL
        let input: ListenInput
    }

    func openMonitor(_ start: Start, speakers: Bool = false) async throws -> Monitor {
        let package = try MixPackage()
        try package.addFile("f1", channels: [ramp(frames: 100_000)])
        try package.addTrack("t1", clip: "c1", file: "f1", start: 0, offset: 0, length: 48_000)
        try package.session.addTrack("t2", name: "Guest", layout: .mono)
        try package.session.addTrack("t3", name: "Cohost", layout: .mono)
        try package.session.setRoute(Route.device(uid: "duo", channels: .mono(1)), track: "t1")
        try package.session.setRoute(Route.device(uid: "duo", channels: .mono(2)), track: "t2")
        try package.session.setRoute(Route.device(uid: "usb", channels: .mono(1)), track: "t3")
        try package.session.write(to: package.url)
        let hal = TestHAL([duo, usb])
        let studio = try await Studio.open(package.url)
        studio.environment = .test(hal)
        studio.environment.listenOutput = .offline(speakers: speakers)
        try await studio.listen(to: ["t1"])
        await until("the Listener of duo attaches") { !hal.listenTries("duo").isEmpty }
        let input = try #require(hal.listenTries("duo").first)
        let monitor = Monitor(package: package, studio: studio, hal: hal, input: input)
        if !speakers { await until("duo plays") { level(of: monitor).left != 0 } }
        if start == .play {
            await studio.perform(.seek(.start))
            await studio.perform(.playStop)
            try #require(studio.playback != .stopped, "the play started")
        }
        return monitor
    }

    /// One push and one pull of 512 frames, with `input` on channel 1: the last left and right frame.
    func level(of monitor: Monitor, input: Float = 0.5) -> (left: Float, right: Float) {
        let signal = DeviceSignal(
            channels: [[Float](repeating: input, count: 512), [Float](repeating: 0.25, count: 512)], layout: [2])
        sendListen(signal, 0..<512, to: monitor.input)
        var played = Played()
        played.pull(monitor.input.ring, frames: 512)
        return (played.left.last ?? -1, played.right.last ?? -1)
    }

    /// Waits until the monitor plays `expected` within 1e-4 in both channels. The first push
    /// after a change ends past the 5 ms ramp.
    func untilLevel(_ monitor: Monitor, _ expected: Float, input: Float = 0.5, _ message: String) async {
        await until(message) {
            let played = level(of: monitor, input: input)
            return abs(played.left - expected) < 1e-4 && abs(played.right - expected) < 1e-4
        }
    }

    func gain(_ dB: Double, _ studio: Studio) throws {
        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.setGain(Gain(dB: dB)!, track: "t1")
        }
    }

    @Test func aListenedTrackPlaysAtItsTrackGain() async throws {
        for start in Start.allCases {
            let monitor = try await openMonitor(start)
            let studio = monitor.studio
            await untilLevel(monitor, 0.5, "C1: \(start) a track at 0 dB plays its input")
            try gain(-6, studio)
            await untilLevel(monitor, 0.5 * Self.minus6, "C1: \(start) a track at -6 dB plays 0.2506")
            var curve = [Double](repeating: 0, count: 25)
            (curve[10], curve[20]) = (8.4, -6.2)
            let match = try VoiceMatch(
                amount: #require(VoiceMatch.Amount(75)), isBypassed: false, reference: "Host", curve: curve,
                targetPowers: [Double](repeating: 1, count: 25))
            try studio.edit(ripple: false) { session throws(SessionError) in try session.setMatch(["t1": match]) }
            await untilLevel(monitor, 0.5 * Self.minus6, "C1: \(start) a matched track plays its match at DC level")
            await studio.settle()
        }
    }

    /// C7 c: after the device rate changes from 48 to 44.1 kHz, the matched track plays the 5 kHz
    /// band of p7-older at 75 at its band gain: a cascade of the old rate misses it by 1.41 dB.
    @Test func aRateChangeKeepsTheMatchAtItsCenters() async throws {
        let monitor = try await openMonitor(.stopped)
        try setMatch(amount: 75, monitor.studio)
        await untilTone(monitor, ToneFeed(rate: 48_000), -5.40, "C7 c: the match plays 5 kHz at 48 kHz")

        let listener = try #require(monitor.input.listener)
        listener.post(.rate(44_100), from: monitor.input)

        await untilTone(monitor, ToneFeed(rate: 44_100), -5.40, "C7 c: the match plays 5 kHz at 44.1 kHz")
        await monitor.studio.settle()
    }

    @Test func soloAndMuteFollowTheHeardRule() async throws {
        for start in Start.allCases {
            let monitor = try await openMonitor(start)
            let studio = monitor.studio
            let fader = 0.5 * Self.minus6
            try gain(-6, studio)
            await untilLevel(monitor, fader, "C5: \(start) the fader level")
            try studio.edit(ripple: false) { session throws(SessionError) in
                try session.setSoloed(true, tracks: ["t1"])
            }
            await untilLevel(monitor, fader, "C5a: \(start) the soloed track keeps the fader level")
            try studio.edit(ripple: false) { session throws(SessionError) in
                try session.setSoloed(false, tracks: ["t1"])
                try session.setSoloed(true, tracks: ["t3"])
            }
            await untilLevel(monitor, 0, "C5b: \(start) the solo of an unlistened track silences the monitor")
            try studio.edit(ripple: false) { session throws(SessionError) in
                try session.setSoloed(false, tracks: ["t3"])
            }
            await untilLevel(monitor, fader, "C5b: \(start) solo off brings the monitor back")
            try studio.edit(ripple: false) { session throws(SessionError) in
                try session.setMuted(true, tracks: ["t1"])
                try session.setSoloed(true, tracks: ["t1"])
            }
            await untilLevel(monitor, 0, "C5c: \(start) mute wins over solo")
            try studio.edit(ripple: false) { session throws(SessionError) in
                try session.setMuted(false, tracks: ["t1"])
                try session.setSoloed(false, tracks: ["t1"])
            }
            await untilLevel(monitor, fader, "C5: \(start) no flag plays the fader level")
            try studio.edit(ripple: false) { session throws(SessionError) in
                try session.setMuted(true, tracks: ["t1"])
            }
            await untilLevel(monitor, 0, "C5: \(start) a muted track plays zeros")
            await studio.settle()
        }
    }

    @Test func theMonitorFollowsTheGainInEachStartState() async throws {
        for start in Start.allCases {
            let monitor = try await openMonitor(start)
            let studio = monitor.studio
            await untilLevel(monitor, 0.5, "C2: \(start) the session gain")
            try gain(-12, studio)
            await untilLevel(monitor, 0.5 * Self.minus12, "C2: \(start) an edit moves the monitor")
            try gain(0, studio)
            await untilLevel(monitor, 0.5, "C2: \(start) the edit back")
            try studio.previewGain(Gain(dB: -12)!, track: "t1")
            await untilLevel(monitor, 0.5 * Self.minus12, "C2: \(start) a drag step moves the monitor")
            #expect(studio.session.track("t1")?.gain == .zero, "C2: a drag step is no edit")
            studio.endPreview()
            await untilLevel(monitor, 0.5, "C2: \(start) the end of a drag with no change plays the session gain")
            await studio.settle()
        }
    }

    /// Code gate 1 item 1: a stored gain above the fader top (`dirigible track gain` takes up to
    /// +96 dB) plays at the fader top, +20 dB. An input of 0.04 plays 0.4 there, under full scale
    /// and apart from the 0.5 frames that the ring still has from `openMonitor`.
    @Test func aGainAboveTheFaderTopPlaysAtTheFaderTop() async throws {
        let monitor = try await openMonitor(.stopped)
        try gain(40, monitor.studio)
        await untilLevel(monitor, 0.4, input: 0.04, "C1: a track at +40 dB plays at +20 dB")
        let steady = (0..<4).map { _ in level(of: monitor, input: 0.04).left }
        #expect(steady.allSatisfy { abs($0 - 0.4) < 1e-4 }, "C1: +40 dB plays \(steady), not 0.4")
        await monitor.studio.settle()
    }

    @Test func theSpeakerGuardWinsOverTheGain() async throws {
        let monitor = try await openMonitor(.stopped, speakers: true)
        let studio = monitor.studio
        try gain(12, studio)
        await untilLevel(monitor, 0, "C14: a track at +12 dB plays zeros on the speakers")
        for _ in 0..<4 {
            let played = level(of: monitor)
            #expect(played.left == 0 && played.right == 0, "C14: the speaker flag writes zeros after the sum")
        }
        try await studio.listen(to: [])
        let attaches = monitor.hal.listenTries("duo").count
        try gain(6, studio)
        try gain(-6, studio)
        #expect(studio.listeners.isEmpty, "C14: a gain change after Monitor off starts no Listener")
        #expect(monitor.hal.listenTries("duo").count == attaches, "C14: no listen attach after Monitor off")
        await studio.settle()
    }
}
