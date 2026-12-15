import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// C7 e of run track-compressor (decision 0084 D5): a compressor edit of `t1` reaches the record
/// monitor, and a bypassed compressor plays the dry input. `ToneFeed` on the mono track gives a
/// mean power of 0.28125, over the 20 dB cap of amount 100, so the 5 kHz sine plays at the makeup
/// gain minus the cap: -14.0 dB. C13: the stopped studio reads the monitor reduction, the cap.
extension StudioListenMixTests {
    @Test func aCompressorEditReachesTheMonitor() async throws {
        let monitor = try await openMonitor(.stopped)
        let feed = ToneFeed(rate: 48_000)
        for (bypassed, decibels) in [(false, -14.0), (true, 0)] {
            let compressor = try MixReaderCompressorTests.compressor(100, bypassed: bypassed)
            try editMatch(monitor.studio) { session throws(SessionError) in
                guard let index = session.tracks.firstIndex(where: { $0.id == "t1" }) else { return }
                session.tracks[index].compressor = compressor
            }
            let message = "C7 e: a compressor bypassed \(bypassed) plays 5 kHz at \(decibels) dB"
            await untilTone(monitor, feed, decibels, within: 0.01, message)
            let value = monitor.studio.compression["t1"]
            if bypassed {
                #expect(value == nil, "C13: a bypassed compressor gives \(String(describing: value)) dB in the monitor")
            } else {
                #expect(
                    value.map { abs($0 - 20) <= 0.05 } == true, "C13: the monitor reads \(String(describing: value))")
            }
        }
        await monitor.studio.settle()
    }
}
