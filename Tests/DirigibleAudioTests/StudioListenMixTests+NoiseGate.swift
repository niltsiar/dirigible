import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// C8 f of run track-gate (decision 0088): a noise gate edit of `t1` reaches the record monitor,
/// and the stopped studio reads the monitor cut. `ToneFeed` on the mono track plays over -20 dBFS,
/// so the standard noise gate cuts 0 dB and the 5 kHz sine plays at 0 dB. A bypassed noise gate
/// gives no value.
extension StudioListenMixTests {
    @Test func aNoiseGateEditReachesTheMonitor() async throws {
        let monitor = try await openMonitor(.stopped)
        let feed = ToneFeed(rate: 48_000)
        for bypassed in [false, true] {
            let gate = try MixReaderNoiseGateTests.gate(bypassed: bypassed)
            try editMatch(monitor.studio) { session throws(SessionError) in
                guard let index = session.tracks.firstIndex(where: { $0.id == "t1" }) else { return }
                session.tracks[index].noiseGate = gate
            }
            await until("C8 f: a noise gate bypassed \(bypassed) reaches the monitor") {
                _ = feed.play(monitor.input)
                return (monitor.studio.gateReductions["t1"] == nil) == bypassed
            }
            let value = monitor.studio.gateReductions["t1"]
            #expect(value == (bypassed ? nil : 0), "C8 f: the monitor reads \(String(describing: value)) dB")
            let level = feed.play(monitor.input).decibels
            #expect(abs(level) <= 0.01, "C8 f: a noise gate bypassed \(bypassed) plays 5 kHz at \(level) dB, not 0")
        }
        await monitor.studio.settle()
    }
}
