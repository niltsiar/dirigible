import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// C11 f of run track-eq (decision 0083 D5): an EQ edit of `t1` reaches the record monitor, and a
/// bypassed EQ plays the dry input. A cookbook peak plays its gain at its center: +3.0 dB at 5 kHz.
extension StudioListenMixTests {
    func setEQ(_ spec: Spec, _ studio: Studio) throws {
        let eq = try spec.eq()
        try editMatch(studio) { session throws(SessionError) in
            guard let index = session.tracks.firstIndex(where: { $0.id == "t1" }) else { return }
            session.tracks[index].eq = eq
        }
    }

    @Test func anEQEditReachesTheMonitor() async throws {
        let monitor = try await openMonitor(.stopped)
        let feed = ToneFeed(rate: 48_000)
        try setEQ(Spec(mid: (5_000, 30, 300)), monitor.studio)
        await untilTone(monitor, feed, 3.0, within: 0.01, "C11 f: an EQ edit plays the 5 kHz peak of +3.0 dB")
        try setEQ(Spec(mid: (5_000, 30, 300), bypassed: true), monitor.studio)
        await untilTone(monitor, feed, 0, within: 0.01, "C11 f: a bypassed EQ plays the dry input")
        await monitor.studio.settle()
    }
}
