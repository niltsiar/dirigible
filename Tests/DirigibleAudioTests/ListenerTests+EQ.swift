import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The magnitude in dB of the cookbook `sections` at `frequency`.
private func cookbookDecibels(_ sections: [[Double]], at frequency: Double, rate: Double) -> Double {
    let w = 2 * Double.pi * frequency / rate
    let (c1, s1, c2, s2) = (cos(w), sin(w), cos(2 * w), sin(2 * w))
    return sections.reduce(0) { sum, k in
        let (topReal, topImaginary) = (k[0] + k[1] * c1 + k[2] * c2, k[1] * s1 + k[2] * s2)
        let (bottomReal, bottomImaginary) = (1 + k[3] * c1 + k[4] * c2, k[3] * s1 + k[4] * s2)
        let top = topReal * topReal + topImaginary * topImaginary
        return sum + 10 * log10(top / (bottomReal * bottomReal + bottomImaginary * bottomImaginary))
    }
}

/// C11 f of run track-eq (decision 0083 D5): through `setMix`, the design queue of the Listener,
/// and the push, the record monitor plays the EQ of each track. The 5 kHz level of `ToneFeed` is
/// the magnitude of the match cascade and of the cookbook EQ sections at 5 kHz, at gain 0.5.
extension ListenerTests {
    static func level(_ match: ThirdOctave.Gains?, _ spec: Spec, rate: Double) -> Double {
        let eq = cookbookDecibels(spec.sections(rate: Int(rate)), at: 5_000, rate: rate)
        let cascade = match.map { cascadeDecibels(MatchCascade(gains: $0, sampleRate: rate), at: 5_000, rate: rate) }
        return eq + (cascade ?? 0) + 20 * log10(0.5)
    }

    /// After its design installs, an EQ-only track plays the Voice EQ of its input: the cookbook
    /// sections from a zero state, within 1e-5 at each frame of the last 16 blocks, at one ring
    /// delay.
    @Test func anEQOnlyTrackPlaysItsEQ() async throws {
        let listener = matchListener(DesignHold())
        listener.start()
        let input = try #require(await input(after: [.playing]))
        let voice = EQSectionsTests.voice
        listener.setMix([ListenTrack(id: "t1", channels: .mono(1), gain: 1, eq: try voice.eq())])
        _ = await listener.counts()
        let noise = eighthNoise(32 * 512, seed: 7)
        let signal = DeviceSignal(channels: [noise], layout: [1])
        var played = Played()
        for start in stride(from: 0, to: noise.count, by: 512) {
            sendListen(signal, start..<start + 512, to: input)
            played.pull(input.ring, frames: 512)
        }
        let oracle = sectionsRun(voice.sections(rate: 48_000), noise)
        let delay = (0...2048).first { delay in
            (16 * 512..<noise.count).allSatisfy { frame in
                let difference: Double = Double(played.left[frame]) - oracle[frame - delay]
                return abs(difference) <= 1e-5
            }
        }
        #expect(delay != nil, "C11 f: no ring delay plays the Voice EQ of the input within 1e-5")
        await listener.off()
    }

    /// An EQ edit of a matched track with the same match gains installs a new design: the 5 kHz
    /// peak goes from +6.0 dB to -6.0 dB.
    @Test func anEQEditOfAMatchedTrackInstallsANewDesign() async throws {
        let listener = matchListener(DesignHold())
        listener.start()
        let input = try #require(await input(after: [.playing]))
        let feed = ToneFeed(rate: 48_000)
        let match = try Self.match(75)
        let (boost, cut) = (Spec(mid: (5_000, 60, 300)), Spec(mid: (5_000, -60, 300)))
        listener.setMix([ListenTrack(id: "t1", channels: .mono(1), gain: 0.5, match: match, eq: try boost.eq())])
        _ = await listener.counts()
        let boosted = feed.play(input).decibels
        listener.setMix([ListenTrack(id: "t1", channels: .mono(1), gain: 0.5, match: match, eq: try cut.eq())])
        _ = await listener.counts()
        let edited = feed.play(input).decibels
        let (wanted, old) = (Self.level(match, cut, rate: 48_000), Self.level(match, boost, rate: 48_000))
        #expect(abs(boosted - old) <= 0.01, "control: the first EQ plays 5 kHz at \(boosted) dB, not \(old)")
        #expect(abs(edited - wanted) <= 0.01, "C11 f: the EQ edit plays 5 kHz at \(edited) dB, not \(wanted)")
        await listener.off()
    }

    /// A rate change designs the EQ of an EQ-only track again at the new rate: a peak of +12 dB at
    /// 5 kHz with Q 3 plays its gain at 5 kHz at 48 and at 44.1 kHz. The 48 kHz design at 44.1 kHz
    /// would put the peak at 4,594 Hz.
    @Test func aRateChangeRedesignsAnEQOnlyTrack() async throws {
        let listener = matchListener(DesignHold())
        listener.start()
        let input = try #require(await input(after: [.playing]))
        let peak = Spec(mid: (5_000, 120, 300))
        listener.setMix([ListenTrack(id: "t1", channels: .mono(1), gain: 0.5, eq: try peak.eq())])
        _ = await listener.counts()
        let before = ToneFeed(rate: 48_000).play(input).decibels
        listener.post(.rate(44_100), from: input)
        await until("a rate change restarts the output") { output.starts.count == 2 }
        _ = await listener.counts()
        let after = ToneFeed(rate: 44_100).play(input).decibels
        let (at48, at44) = (Self.level(nil, peak, rate: 48_000), Self.level(nil, peak, rate: 44_100))
        #expect(abs(before - at48) <= 0.01, "control: at 48 kHz the EQ plays 5 kHz at \(before) dB, not \(at48)")
        #expect(abs(after - at44) <= 0.01, "C11 f: at 44.1 kHz the EQ plays 5 kHz at \(after) dB, not \(at44)")
        await listener.off()
    }
}
