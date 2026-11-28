import Foundation
import Testing
import os

@testable import DirigibleAudio

/// C18 of run record-monitor-fader: the lifetime of the mix slots of a listen ring.
extension ListenerTests {
    /// A loop of mix changes on another thread races 9 clean keeps of an appearance (8 device
    /// losses and the off). `scripts/sanitize.sh thread` runs it: a mix change that reaches the
    /// slots of a kept ring after or during their free is a sanitizer report.
    @Test func aMixChangeRacingACleanKeepWritesNoFreedSlot() async throws {
        let listener = listener()
        let stop = OSAllocatedUnfairLock(initialState: false)
        let writes = Task.detached {
            await withCheckedContinuation { (done: CheckedContinuation<Int, Never>) in
                DispatchQueue.global().async {
                    var count = 0
                    while !stop.withLock({ $0 }) {
                        listener.setMix([ListenTrack(id: "t1", channels: .mono(1), gain: count % 2 == 0 ? 1 : 0.5)])
                        count += 1
                    }
                    done.resume(returning: count)
                }
            }
        }
        listener.start()
        var expected: [ListenReport] = [.playing]
        for _ in 1...8 {
            let input = try #require(await input(after: expected))
            listener.post(.alive(false), from: input)
            expected += [.quiet, .playing]
        }
        _ = try #require(await input(after: expected))
        await listener.off()
        stop.withLock { $0 = true }
        #expect(await writes.value > 0, "C18: the mix changes ran during the keeps")
        #expect(
            await listener.counts() == Listener.Counts(kept: 9, freed: 9, retries: 8),
            "C18: each keep was clean and freed its ring")
    }

    @Test func aKeptAppearanceHoldsNoMixSlots() async throws {
        let listener = listener()
        listener.start()
        let input = try #require(await input(after: [.playing]))
        #expect(input.ring.holdsMixSlots, "C18: a playing appearance holds its mix slots")
        await listener.off()
        #expect(await listener.counts() == Listener.Counts(kept: 1, freed: 1), "C18: the off keeps a clean appearance")
        #expect(!input.ring.holdsMixSlots, "C18: a kept appearance holds no mix slots")
    }
}
