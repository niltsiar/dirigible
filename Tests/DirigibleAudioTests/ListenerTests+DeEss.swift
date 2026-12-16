import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The cut in dB and the 5 kHz level in dB against 0.25 that a de-ess at `hertz` and `decibels`
/// gives the mono `ToneFeed` input at `rate`, from the closed forms of the RBJ sections at Q 0.70711
/// with W = tan(pi 5,000 / rate) / tan(pi hertz / rate) and D = (1 - W^2)^2 + W^2 / Q^2: the first
/// high-pass keeps W^4 / D of the sine power 0.03125, the full band holds 0.28125, the box holds 50
/// whole periods, and the two bands of the split are in phase, so the sine plays (1 + g W^4) / D.
func toneFeedDeEss(rate: Double, hertz: Double, decibels: Double) -> (cut: Double, level: Double) {
    let w = tan(Double.pi * 5_000 / rate) / tan(Double.pi * hertz / rate)
    let q = 0.70711
    let d = (1 - w * w) * (1 - w * w) + w * w / (q * q)
    let ratio = 10 * log10(0.03125 * pow(w, 4) / d / 0.28125)
    let cut = min(max((ratio + 10) * decibels / 10, 0), decibels)
    let g = pow(10, -cut / 20)
    return (cut, 20 * log10((1 + g * pow(w, 4)) / d))
}

/// C8 e, g, and h of run live-deess (decision 0086 D6): through `setMix`, the design queue of the
/// Listener, and the push, the record monitor plays the de-ess of each track at the device rate,
/// and the Listener gives the largest cut of each de-essed track.
extension ListenerTests {
    static func deessed(_ hertz: Int, _ decibels: Int, id: TrackID = "t1") throws -> ListenTrack {
        let deess: DeEss = try #require(DeEss(hertz: hertz, decibels: decibels))
        return ListenTrack(id: id, channels: .mono(1), gain: 1, deess: deess)
    }

    /// The output of each frame of `samples` from `start` on a mono track, from a cold de-ess at
    /// `hertz` and `decibels` at `rate`.
    static func coldDeEss(_ samples: [Float], from start: Int, hertz: Int, decibels: Int, rate: Int) throws
        -> [Float]
    {
        let parameters = try #require(DeEssDetector.Parameters(hertz: hertz, decibels: decibels, sampleRate: rate))
        let scratch = DeEssDetector.Scratch.allocate(sampleRate: rate)
        defer { scratch.deallocate() }
        var detector = DeEssDetector(parameters: parameters, scratch: scratch)
        var (left, right) = (Array(samples[start...]), Array(samples[start...]))
        var gains = [Float](repeating: 0, count: left.count)
        let count = left.count
        _ = left.withUnsafeMutableBufferPointer { left in
            right.withUnsafeMutableBufferPointer { right in
                gains.withUnsafeMutableBufferPointer { gains in
                    detector.run(left.baseAddress!, right.baseAddress!, count: count, gains: gains.baseAddress!)
                }
            }
        }
        return left
    }

    /// True when the last 2,048 frames of `played` are the frames of `input` at one delay, bit for bit.
    static func playsInput(_ played: [Float], _ input: [Float]) -> Bool {
        let window = (played.count - 2048)..<played.count
        return (-1024...4096).contains { delay in
            window.allSatisfy { input.indices.contains($0 - delay) && played[$0] == input[$0 - delay] }
        }
    }

    /// C8 e: a de-ess-only track plays its de-ess: 5 kHz at the level of the closed form. Then the
    /// corner goes from 2,000 to 6,000 Hz and back 16 times, one push after each change, with no wait
    /// for the design queue: each new design generation comes while the push plays its copy of the
    /// coefficients of the design before it (`scripts/sanitize.sh address`). After the queue
    /// settles, the track plays the 2,000 Hz level again, each frame finite.
    @Test func aCornerChangeDuringPushesPlaysTheLastDesign() async throws {
        let listener = matchListener(DesignHold())
        listener.start()
        let input = try #require(await input(after: [.playing]))
        let feed = ToneFeed(rate: 48_000)
        let wanted = toneFeedDeEss(rate: 48_000, hertz: 2_000, decibels: 40).level
        listener.setMix([try Self.deessed(2_000, 40)])
        _ = await listener.counts()
        let before = feed.play(input).decibels
        #expect(abs(before - wanted) <= 0.02, "C8 e: a de-ess-only track plays 5 kHz at \(before) dB, not \(wanted)")
        for _ in 0..<16 {
            listener.setMix([try Self.deessed(6_000, 40)])
            _ = feed.play(input, blocks: 1)
            listener.setMix([try Self.deessed(2_000, 40)])
            _ = feed.play(input, blocks: 1)
        }
        _ = await listener.counts()
        let after = feed.play(input).decibels
        #expect(abs(after - wanted) <= 0.02, "C8 e: after the corner changes, 5 kHz plays at \(after) dB")
        await listener.off()
    }

    /// C8 e: a rate change from 48 to 96 kHz designs the de-ess again, dips through dry, and
    /// restarts the detector at 96 kHz: from one push after the restart push, 8 pushes of played
    /// frames are the output of a cold de-ess at 96 kHz within 1e-6, at one ring delay and one
    /// restart push. Near input: a cold de-ess at 48 kHz matches at none. The noise is white at
    /// 0.25 peak, so the 2,000 Hz corner cuts it by about 39 dB.
    @Test func aRateChangeRestartsTheDeEss() async throws {
        let listener = matchListener(DesignHold())
        listener.start()
        let input = try #require(await input(after: [.playing]))
        listener.setMix([try Self.deessed(2_000, 40)])
        _ = await listener.counts()
        let loud = DeviceSignal(channels: [eighthNoise(16 * 512, seed: 5).map { 4 * $0 }], layout: [1])
        var played = Played()
        for start in stride(from: 0, to: loud.frames, by: 512) {
            sendListen(loud, start..<start + 512, to: input)
            played.pull(input.ring, frames: 512)
        }
        listener.post(.rate(96_000), from: input)
        await until("a rate change restarts the output") { output.starts.count == 2 }
        _ = await listener.counts()
        let noise = eighthNoise(32 * 512, seed: 6).map { 2 * $0 }
        let signal = DeviceSignal(channels: [noise], layout: [1])
        played = Played()
        for start in stride(from: 0, to: noise.count, by: 512) {
            sendListen(signal, start..<start + 512, to: input)
            played.pull(input.ring, frames: 512)
        }
        func matches(rate: Int) throws -> Bool {
            let outputs = try (0..<3).map {
                try Self.coldDeEss(noise, from: $0 * 512, hertz: 2_000, decibels: 40, rate: rate)
            }
            return (-1024...2048).contains { delay in
                outputs.indices.contains { restart in
                    ((restart + 1) * 512..<(restart + 9) * 512).allSatisfy { frame in
                        guard played.left.indices.contains(frame + delay) else { return false }
                        let wanted = Double(outputs[restart][frame - restart * 512])
                        return abs(Double(played.left[frame + delay]) - wanted) <= 1e-6
                    }
                }
            }
        }
        #expect(try matches(rate: 96_000), "C8 e: after the rate change, no restart plays a cold de-ess of 96 kHz")
        #expect(try !matches(rate: 48_000), "near input: the played frames match a de-ess of 48 kHz")
        await listener.off()
    }

    /// C8 e: a design at 192 kHz plays the de-ess and writes no byte past the detector rings, which
    /// hold the box of 192 kHz (`scripts/sanitize.sh address`). A design over 192 kHz gives no
    /// de-ess, so the track plays its dry input.
    @Test func aDeEssDesignAtTheRateLimitFitsTheRings() async throws {
        let listener = matchListener(DesignHold())
        listener.start()
        let input = try #require(await input(after: [.playing]))
        listener.setMix([try Self.deessed(2_000, 40)])
        _ = await listener.counts()
        var levels: [Double] = []
        for (rate, starts) in [(192_000.0, 2), (384_000.0, 3)] {
            listener.post(.rate(rate), from: input)
            await until("a rate change restarts the output") { output.starts.count == starts }
            _ = await listener.counts()
            levels.append(ToneFeed(rate: rate).play(input, blocks: 64).decibels)
        }
        let wanted = toneFeedDeEss(rate: 192_000, hertz: 2_000, decibels: 40).level
        #expect(abs(levels[0] - wanted) <= 0.02, "C8 e: at 192 kHz 5 kHz plays at \(levels[0]) dB, not \(wanted)")
        #expect(abs(levels[1]) <= 0.01, "C8 e: over 192 kHz 5 kHz plays at \(levels[1]) dB, not 0")
        await listener.off()
    }

    /// C8 g: at the device rate, a corner over `cornerLimit(rate:)` makes no de-ess. A monitor at
    /// 16 kHz with a 7,200 Hz corner and at 24 kHz with a 10,800 Hz corner plays the input of a
    /// sibilant tone (7,800 and 11,500 Hz) bit for bit, each frame finite. Near input: 7,199 Hz at
    /// 16 kHz and 10,799 Hz at 24 kHz play the de-ess, so no delay gives the input.
    @Test func aCornerOverTheLimitPlaysDry() async throws {
        let listener = matchListener(DesignHold())
        listener.start()
        let input = try #require(await input(after: [.playing]))
        for (rate, starts, limit, hertz) in [(16_000, 2, 7_200, 7_800.0), (24_000, 3, 10_800, 11_500.0)] {
            listener.post(.rate(Double(rate)), from: input)
            await until("a rate change restarts the output") { output.starts.count == starts }
            let tone = (0..<24 * 512).map { Float(0.25 * sin(2 * Double.pi * hertz * Double($0) / Double(rate))) }
            let signal = DeviceSignal(channels: [tone], layout: [1])
            for corner in [limit, limit - 1] {
                listener.setMix([try Self.deessed(corner, 40)])
                _ = await listener.counts()
                var played = Played()
                for start in stride(from: 0, to: tone.count, by: 512) {
                    sendListen(signal, start..<start + 512, to: input)
                    played.pull(input.ring, frames: 512)
                }
                let name = "\(corner) Hz at \(rate) Hz"
                #expect(played.left.allSatisfy { $0.isFinite }, "C8 g: \(name) plays a frame that is not finite")
                if corner == limit {
                    #expect(Self.playsInput(played.left, tone), "C8 g: \(name) does not play its input bit for bit")
                } else {
                    #expect(!Self.playsInput(played.left, tone), "near input: \(name) plays no de-ess")
                }
            }
        }
        await listener.off()
    }

    /// C8 h: after the pushes of a steady 10 kHz tone at -20 dBFS, a track with a de-ess at
    /// 6,000 Hz and 10 dB gives 9.0 dB or more (9.646 dB in the S1 detector), and a track of the
    /// same push with the de-ess off gives no value. After the de-essed track leaves the mix and
    /// comes back with no push between, its meter word is of the older generation: no value.
    @Test func theMonitorGivesTheDeEssCut() async throws {
        let listener = matchListener(DesignHold())
        listener.start()
        let input = try #require(await input(after: [.playing]))
        let tone = (0..<16 * 512).map { Float(0.1 * sin(2 * Double.pi * 10_000 * Double($0) / 48_000)) }
        let signal = DeviceSignal(channels: [tone], layout: [1])
        listener.setMix([try Self.deessed(6_000, 10), ListenTrack(id: "t2", channels: .mono(1), gain: 1)])
        _ = await listener.counts()
        var played = Played()
        for start in stride(from: 0, to: tone.count, by: 512) {
            sendListen(signal, start..<start + 512, to: input)
            played.pull(input.ring, frames: 512)
        }
        #expect(played.left.allSatisfy { $0.isFinite }, "C8 h: the monitor plays a frame that is not finite")
        let reductions = listener.deessReductions()
        let cut = try #require(reductions["t1"], "C8 h: the de-essed track has a value: \(reductions)")
        #expect(cut >= 9.0, "C8 h: the steady tone gives \(cut) dB")
        #expect(reductions["t2"] == nil, "near input: a track with the de-ess off gives a value: \(reductions)")
        listener.setMix([])
        listener.setMix([try Self.deessed(6_000, 10)])
        _ = await listener.counts()
        let older = listener.deessReductions()
        #expect(older["t1"] == nil, "C8 h: a word of an older generation gives a value: \(older)")
        await listener.off()
    }
}
