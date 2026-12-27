import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// C8 e and f of run track-gate (decision 0088): through `setMix`, the design queue of the
/// Listener, and the push, the record monitor plays the noise gate of each track and gives its cut.
extension ListenerTests {
    /// A mono track with the standard noise gate (-55 dBFS, 20 dB) hears -70 dBFS noise: at 48 kHz
    /// after 20 pushes, and at 192 kHz after 64 pushes, `gateReductions()` gives a cut of 19.0 dB or
    /// more. At 192 kHz the push writes no byte past the noise gate hold ring, which holds the 50 ms
    /// hold of 192 kHz and one block (`scripts/sanitize.sh address`). A design over 192 kHz gives no
    /// noise gate, so the track gives no value. Near input: the noise gate off gives no value.
    @Test func aGatedTrackGivesItsCutUpToTheRateLimit() async throws {
        let listener = matchListener(DesignHold())
        listener.start()
        let input = try #require(await input(after: [.playing]))
        let noise = DeviceSignal(channels: [MixReaderNoiseGateTests.noise(-70, frames: 64 * 512)], layout: [1])
        func cut(after blocks: Int) -> Float? {
            var played = Played()
            played.pump(noise, frames: blocks * 512, to: input)
            return listener.gateReductions()["t1"]
        }
        listener.setMix([ListenTrack(id: "t1", channels: .mono(1), gain: 1)])
        _ = await listener.counts()
        let off = cut(after: 20)
        #expect(off == nil, "near input: the noise gate off gives \(String(describing: off)) dB")
        // The compressor and the de-ess put their rings under the rate limit too.
        let gated = ListenTrack(
            id: "t1", channels: .mono(1), gain: 1, compressor: try TrackCompressor.Amount(100),
            deess: DeEss(hertz: 2_000, decibels: 40), noiseGate: .standard)
        listener.setMix([gated])
        _ = await listener.counts()
        let at48 = cut(after: 20)
        let cuts = [at48] + (await atAndOverTheRateLimit(listener, input) { _ in cut(after: 64) })
        for (rate, value) in zip(["48 kHz", "192 kHz"], cuts) {
            #expect(value.map { $0 >= 19 } == true, "C8 f: at \(rate) the cut is \(String(describing: value)) dB")
        }
        #expect(cuts[2] == nil, "C8 e: over 192 kHz the cut is \(String(describing: cuts[2])) dB, not none")
        await listener.off()
    }
}
