import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// C8 h of run live-deess (decision 0086 D5 and D6): a de-ess edit of `t1` reaches the record
/// monitor, and the stopped studio reads the monitor cut. `ToneFeed` on the mono track at 2,000 Hz
/// and 40 dB plays 5 kHz at the level of `toneFeedDeEss`, and the cut of the closed form. A
/// bypassed de-ess plays the dry input and gives no value.
extension StudioListenMixTests {
    @Test func aDeEssEditReachesTheMonitor() async throws {
        let monitor = try await openMonitor(.stopped)
        let feed = ToneFeed(rate: 48_000)
        let wanted = toneFeedDeEss(rate: 48_000, hertz: 2_000, decibels: 40)
        for bypassed in [false, true] {
            let deess = try MixReaderDeEssTests.deess(2_000, 40, bypassed: bypassed)
            try editMatch(monitor.studio) { session throws(SessionError) in
                guard let index = session.tracks.firstIndex(where: { $0.id == "t1" }) else { return }
                session.tracks[index].deess = deess
            }
            let level = bypassed ? 0 : wanted.level
            let message = "C8 h: a de-ess bypassed \(bypassed) plays 5 kHz at \(level) dB"
            await untilTone(monitor, feed, level, within: 0.02, message)
            let value = monitor.studio.deessReductions["t1"]
            if bypassed {
                #expect(value == nil, "C8 h: a bypassed de-ess gives \(String(describing: value)) dB in the monitor")
            } else {
                let near = value.map { abs(Double($0) - wanted.cut) <= 0.02 } == true
                #expect(near, "C8 h: the monitor reads \(String(describing: value)) dB, not \(wanted.cut)")
            }
        }
        await monitor.studio.settle()
    }
}
