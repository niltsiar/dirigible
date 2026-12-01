import Foundation
import Testing
import os

@testable import DirigibleAudio

/// The frees of up to four watched addresses on any thread while the hook is set. The hook reads
/// its state through `static let` pointers, as `MallocCount` does.
enum FreeWatch {
    static let limit = 4
    /// The type bit of a free (`MALLOC_LOG_TYPE_DEALLOCATE`). On a free, the second argument of
    /// the hook is the address.
    static let free: UInt32 = 4
    nonisolated(unsafe) static let addresses: UnsafeMutablePointer<UInt> = {
        let addresses = UnsafeMutablePointer<UInt>.allocate(capacity: limit)
        addresses.initialize(repeating: 0, count: limit)
        return addresses
    }()
    nonisolated(unsafe) static let freed: UnsafeMutablePointer<Bool> = {
        let freed = UnsafeMutablePointer<Bool>.allocate(capacity: limit)
        freed.initialize(repeating: false, count: limit)
        return freed
    }()

    /// No generic code: in a debug build a `for in` loop gets its iterator metadata, which can
    /// allocate, and the hook then calls itself until the stack overflows (SIGBUS).
    static let logger: MallocLogger = { type, _, address, _, _, _ in
        guard type & FreeWatch.free != 0 else { return }
        var index = 0
        while index < FreeWatch.limit {
            if FreeWatch.addresses[index] == address { FreeWatch.freed[index] = true }
            index += 1
        }
    }

    /// Watches `pointers` from now on. Call it before the hook is set.
    static func watch(_ pointers: [UnsafeRawPointer]) {
        precondition(pointers.count <= limit)
        _ = (free, limit)
        for index in 0..<limit {
            addresses[index] = index < pointers.count ? UInt(bitPattern: pointers[index]) : 0
            freed[index] = false
        }
    }

    /// The watched addresses that a free reached.
    static var freedCount: Int { (0..<limit).filter { addresses[$0] != 0 && freed[$0] }.count }
}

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
        let storage = input.ring.cascadeStorage
        let hook = try #require(MallocCount.hook, "libmalloc has no malloc_logger")
        let before = hook.pointee
        FreeWatch.watch(storage)
        hook.pointee = FreeWatch.logger
        await listener.off()
        hook.pointee = before
        #expect(await listener.counts() == Listener.Counts(kept: 1, freed: 1), "C18: the off keeps a clean appearance")
        #expect(!input.ring.holdsMixSlots, "C18: a kept appearance holds no mix slots")
        #expect(
            FreeWatch.freedCount == storage.count,
            "C18: the keep freed \(FreeWatch.freedCount) of the \(storage.count) cascade allocations")
    }
}
