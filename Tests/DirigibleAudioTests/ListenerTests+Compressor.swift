import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// C7 e of run track-compressor (decision 0084 D5): through `setMix`, the design queue of the
/// Listener, and the push, the record monitor plays the compressor of each track. On a mono track,
/// `ToneFeed` gives a mean power of 0.25 g0^2 + 0.03125 g5^2, with g0 and g5 the gains of the
/// stages before the compressor at 0 Hz and 5 kHz. Each amount here hears it over its knee, so
/// the 5 kHz level is the 5 kHz gain of those stages plus the static gain of the compressor.
extension ListenerTests {
    /// The static gain in dB of `amount` at a mean power `power` over its knee.
    static func compressedDecibels(_ amount: Int, power: Double) throws -> Double {
        let curve = try TrackCompressor.Amount(amount).curve
        let over = 10 * log10(power) - curve.threshold
        try #require(2 * over > curve.knee, "the tone is over the knee of amount \(amount)")
        return curve.makeup - min(Double(CompressorDetector.cap), (1 - 1 / curve.ratio) * over)
    }

    static func compressed(_ amount: Int, match: ThirdOctave.Gains? = nil) throws -> ListenTrack {
        ListenTrack(id: "t1", channels: .mono(1), gain: 1, match: match, compressor: try TrackCompressor.Amount(amount))
    }

    /// The gain of each frame of `samples` from `start` on a mono track, from a cold detector of
    /// `amount` at `rate`.
    static func coldGains(_ samples: [Float], from start: Int, amount: Int, rate: Int) throws -> [Float] {
        let scratch = CompressorDetector.Scratch.allocate(sampleRate: rate)
        defer { scratch.deallocate() }
        let curve = try TrackCompressor.Amount(amount).curve
        let parameters = try #require(CompressorDetector.Parameters(curve: curve, noiseGate: nil, sampleRate: rate))
        var detector = CompressorDetector(parameters: parameters, scratch: scratch)
        let tail = Array(samples[start...])
        var gains = [Float](repeating: 0, count: tail.count)
        _ = tail.withUnsafeBufferPointer { tail in
            gains.withUnsafeMutableBufferPointer { gains in
                detector.run(tail.baseAddress!, tail.baseAddress!, count: tail.count, gains: gains.baseAddress!)
            }
        }
        return gains
    }

    @Test func aCompressorOnlyTrackPlaysItsCompressor() async throws {
        let listener = matchListener(DesignHold())
        listener.start()
        let input = try #require(await input(after: [.playing]))
        listener.setMix([try Self.compressed(100)])
        _ = await listener.counts()
        let level = ToneFeed(rate: 48_000).play(input).decibels
        let wanted = try Self.compressedDecibels(100, power: 0.28125)
        #expect(abs(level - wanted) <= 0.01, "C7 e: a compressor-only track plays 5 kHz at \(level) dB, not \(wanted)")
        await listener.off()
    }

    /// An amount edit of a matched track with the same match gains installs new parameters: the
    /// 5 kHz level goes from the static gain of amount 100 to that of amount 50.
    @Test func anAmountEditOfAMatchedTrackInstallsItsParameters() async throws {
        let listener = matchListener(DesignHold())
        listener.start()
        let input = try #require(await input(after: [.playing]))
        let feed = ToneFeed(rate: 48_000)
        let match = try Self.match(75)
        let cascade = MatchCascade(gains: match, sampleRate: 48_000)
        let band = cascadeDecibels(cascade, at: 5_000, rate: 48_000)
        let power = 0.25 * pow(10, cascadeDecibels(cascade, at: 0, rate: 48_000) / 10) + 0.03125 * pow(10, band / 10)
        for amount in [100, 50] {
            listener.setMix([try Self.compressed(amount, match: match)])
            _ = await listener.counts()
            let level = feed.play(input).decibels
            let wanted = band + (try Self.compressedDecibels(amount, power: power))
            #expect(abs(level - wanted) <= 0.02, "C7 e: amount \(amount) plays 5 kHz at \(level) dB, not \(wanted)")
        }
        await listener.off()
    }

    /// A rate change from 48 to 96 kHz designs the compressor again, dips through dry, and restarts
    /// the detector at the box and hold of 96 kHz: from one push after the restart push, 8 pushes of
    /// played frames are the input times the gain of a cold detector of 96 kHz, within 1e-6, at one
    /// ring delay and one restart push. Near input: a cold detector of 48 kHz matches at none.
    @Test func aRateChangeRestartsTheDetector() async throws {
        let listener = matchListener(DesignHold())
        listener.start()
        let input = try #require(await input(after: [.playing]))
        listener.setMix([try Self.compressed(100)])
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
            let gains = try (0..<3).map { try Self.coldGains(noise, from: $0 * 512, amount: 100, rate: rate) }
            return (-1024...2048).contains { delay in
                gains.indices.contains { restart in
                    ((restart + 1) * 512..<(restart + 9) * 512).allSatisfy { frame in
                        guard played.left.indices.contains(frame + delay) else { return false }
                        let wanted = Double(gains[restart][frame - restart * 512]) * Double(noise[frame])
                        return abs(Double(played.left[frame + delay]) - wanted) <= 1e-6
                    }
                }
            }
        }
        #expect(try matches(rate: 96_000), "C7 e: after the rate change, no restart plays a cold detector of 96 kHz")
        #expect(try !matches(rate: 48_000), "near input: the played frames match a detector of 48 kHz")
        await listener.off()
    }

    /// A design at 192 kHz plays the compressor and writes no byte past the detector rings, which
    /// hold the box and the hold of 192 kHz (`scripts/sanitize.sh address`). A design over 192 kHz
    /// gives no compressor, so the track plays its dry input.
    @Test func aDesignAtTheRateLimitFitsTheDetectorRings() async throws {
        let listener = matchListener(DesignHold())
        listener.start()
        let input = try #require(await input(after: [.playing]))
        listener.setMix([try Self.compressed(100)])
        _ = await listener.counts()
        var levels: [Double] = []
        for (rate, starts) in [(192_000.0, 2), (384_000.0, 3)] {
            listener.post(.rate(rate), from: input)
            await until("a rate change restarts the output") { output.starts.count == starts }
            _ = await listener.counts()
            levels.append(ToneFeed(rate: rate).play(input, blocks: 64).decibels)
        }
        let wanted = try Self.compressedDecibels(100, power: 0.28125)
        #expect(abs(levels[0] - wanted) <= 0.01, "C7 e: at 192 kHz the track plays 5 kHz at \(levels[0]) dB")
        #expect(abs(levels[1]) <= 0.01, "C7 e: over 192 kHz the track plays 5 kHz at \(levels[1]) dB, not 0")
        await listener.off()
    }
}
