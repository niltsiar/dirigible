import Atomics
import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio

/// The install function of the malloc and free hooks of a sanitizer runtime.
typealias SanitizerHooksInstall =
    @convention(c) (
        (@convention(c) (UnsafeRawPointer?, Int) -> Void)?, (@convention(c) (UnsafeRawPointer?) -> Void)?
    ) -> Int32

/// The frees of up to four watched addresses on any thread while the hook is set. The hooks read
/// their state through `static let` values, as `MallocCount` does. The state is atomic: the
/// sanitizer free hook stays on for the process life, so it also runs during `watch`.
enum FreeWatch {
    static let limit = 4
    /// The type bit of a free (`MALLOC_LOG_TYPE_DEALLOCATE`). On a free, the second argument of
    /// the hook is the address.
    static let free: UInt32 = 4
    nonisolated(unsafe) static let addresses: UnsafeMutablePointer<UnsafeAtomic<UInt>> = {
        let addresses = UnsafeMutablePointer<UnsafeAtomic<UInt>>.allocate(capacity: limit)
        for index in 0..<limit { (addresses + index).initialize(to: .create(0)) }
        return addresses
    }()
    /// Bit `index` is set after a free of the address at `index`.
    static let freed = UnsafeAtomic<Int>.create(0)

    static let logger: MallocLogger = { type, _, address, _, _, _ in
        guard type & FreeWatch.free != 0 else { return }
        FreeWatch.mark(address)
    }

    /// True when a sanitizer runtime took the hook. Thread Sanitizer and Address Sanitizer free
    /// through their own allocator, so libmalloc never calls `malloc_logger`.
    static let sanitizerHook: Bool = {
        let name = "__sanitizer_install_malloc_and_free_hooks"
        guard let install = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return false }
        return unsafeBitCast(install, to: SanitizerHooksInstall.self)(
            { _, _ in }, { FreeWatch.mark(UInt(bitPattern: $0)) }) != 0
    }()

    /// No generic code: in a debug build a `for in` loop gets its iterator metadata, which can
    /// allocate, and the hook then calls itself until the stack overflows (SIGBUS).
    static func mark(_ address: UInt) {
        guard address != 0 else { return }
        var index = 0
        while index < limit {
            if addresses[index].load(ordering: .relaxed) == address {
                _ = freed.loadThenBitwiseOr(with: 1 << index, ordering: .relaxed)
            }
            index += 1
        }
    }

    /// Watches `pointers` from now on. Call it before the hook is set.
    static func watch(_ pointers: [UnsafeRawPointer]) {
        precondition(pointers.count <= limit)
        // The state exists before the sanitizer hook, which can run in the first free.
        _ = (free, addresses, freed)
        _ = sanitizerHook
        for index in 0..<limit {
            addresses[index].store(index < pointers.count ? UInt(bitPattern: pointers[index]) : 0, ordering: .relaxed)
        }
        freed.store(0, ordering: .relaxed)
    }

    /// The watched addresses that a free reached.
    static var freedCount: Int { freed.load(ordering: .relaxed).nonzeroBitCount }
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
        let hook = try #require(MallocCount.hook, "libmalloc has no malloc_logger")
        let before = hook.pointee
        let control = UnsafeMutableRawPointer.allocate(byteCount: 64, alignment: 16)
        FreeWatch.watch([UnsafeRawPointer(control)])
        hook.pointee = FreeWatch.logger
        control.deallocate()
        hook.pointee = before
        try #require(FreeWatch.freedCount == 1, "a free hook of this build sees a free")
        let storage = input.ring.cascadeStorage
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

/// The C7 b fixture of run record-monitor-fader on a listen input at `rate`, in phase from block to
/// block: device channel 1 is 0.5 plus a 5 kHz sine of 0.25, and channel 2 is 0.25.
@MainActor final class ToneFeed {
    let rate: Double
    private var next = 0

    init(rate: Double) { self.rate = rate }

    /// Pushes and pulls `blocks` blocks of 512 frames on `input`. Then, over the last 50 periods of
    /// 5 kHz of the left channel (`rate` / 100 frames): the sine level in dB against 0.25, and the
    /// mean, which whole periods leave to the constant.
    func play(_ input: ListenInput, blocks: Int = 32) -> (decibels: Double, mean: Double) {
        var played = Played()
        for _ in 0..<blocks {
            let tone = (next..<next + 512).map { Float(0.5 + 0.25 * sin(2 * Double.pi * 5000 * Double($0) / rate)) }
            let signal = DeviceSignal(channels: [tone, [Float](repeating: 0.25, count: 512)], layout: [2])
            sendListen(signal, 0..<512, to: input)
            played.pull(input.ring, frames: 512)
            next += 512
        }
        let count = Int(rate) / 100
        let w = 2 * Double.pi * 5000 / rate
        var (real, imaginary, sum) = (0.0, 0.0, 0.0)
        for (k, value) in played.left.suffix(count).enumerated() {
            real += Double(value) * cos(w * Double(k))
            imaginary += Double(value) * sin(w * Double(k))
            sum += Double(value)
        }
        let amplitude = 2 * (real * real + imaginary * imaginary).squareRoot() / Double(count)
        return (20 * log10(amplitude / 0.25), sum / Double(count))
    }
}

/// A cascade design that waits in the gate of `hold`, and the count of the designs.
final class DesignHold: @unchecked Sendable {
    private let lock = NSLock()
    private var gate: Gate?
    private var count = 0

    var calls: Int { lock.withLock { count } }

    /// The next design waits until `gate` opens.
    func hold(_ gate: Gate) { lock.withLock { self.gate = gate } }

    var design: @Sendable (ThirdOctave.Gains, Double) -> MatchCascade {
        { [self] gains, rate in
            lock.withLock { () -> Gate? in
                count += 1
                return gate
            }?.waitOnce()
            return MatchCascade(gains: gains, sampleRate: rate)
        }
    }
}

/// C20 a and C21 d of run record-monitor-fader: the Listener designs each match cascade on its
/// queue, and a design never puts an older mix over a newer one. p7-older at 75 plays the 5 kHz
/// band at -5.40 dB, and at 25 at -1.56 dB.
extension ListenerTests {
    func matchListener(_ hold: DesignHold) -> Listener {
        let reports = reports
        return Listener(
            uid: "mic", tracks: [], hal: hal.hal, output: output.output, buffers: .inert(),
            report: { reports.add($0) }, design: hold.design)
    }

    static func match(_ amount: Int) throws -> ThirdOctave.Gains {
        try MatchCorpus.gains(MatchCorpus.p7Older, amount: amount)
    }

    static func voice(_ gain: Float, _ match: ThirdOctave.Gains?) -> ListenTrack {
        ListenTrack(id: "t1", channels: .mono(1), gain: gain, match: match)
    }

    @Test func aGainChangeDoesNotWaitForADesign() async throws {
        let hold = DesignHold()
        let listener = matchListener(hold)
        listener.start()
        let input = try #require(await input(after: [.playing]))
        let feed = ToneFeed(rate: 48_000)
        listener.setMix([Self.voice(1, try Self.match(75))])
        _ = await listener.counts()
        let first = feed.play(input)
        #expect(abs(first.decibels - -5.40) <= 0.5, "control: the first match plays 5 kHz at \(first.decibels) dB")
        let gate = Gate()
        defer { gate.open() }
        hold.hold(gate)

        listener.setMix([Self.voice(0.5, try Self.match(25))])
        let held = feed.play(input)
        gate.open()
        _ = await listener.counts()
        let designed = feed.play(input)

        // The gain of 0.5 plays the sine 6.02 dB under its band gain.
        let half = 20 * log10(0.5)
        #expect(abs(held.mean - 0.25) <= 1e-3, "C20 a: the new gain plays while the design waits: \(held.mean)")
        #expect(
            abs(held.decibels - half - -5.40) <= 0.5,
            "C20 a: the old cascade plays while the design waits: \(held.decibels - half) dB")
        #expect(abs(designed.mean - 0.25) <= 1e-3, "C20 a: the new gain stays after the design: \(designed.mean)")
        #expect(
            abs(designed.decibels - half - -1.56) <= 0.5, "C20 a: the new cascade plays: \(designed.decibels - half) dB"
        )
        await listener.off()
    }

    /// The first design waits until a second `setMix` gave the track `newest`: a new gain, or 0 (a
    /// mute). After the design, the push plays the newest gain with the designed cascade.
    @Test(arguments: [Float(0.5), 0])
    func aDesignJobKeepsTheNewestGainAndMute(_ newest: Float) async throws {
        let hold = DesignHold()
        let listener = matchListener(hold)
        listener.start()
        let input = try #require(await input(after: [.playing]))
        let feed = ToneFeed(rate: 48_000)
        let gate = Gate()
        defer { gate.open() }
        hold.hold(gate)
        let match = try Self.match(75)

        listener.setMix([Self.voice(1, match)])
        await gate.entered()
        listener.setMix([Self.voice(newest, match)])
        gate.open()
        _ = await listener.counts()
        let played = feed.play(input)
        listener.setMix([Self.voice(1, match)])
        let unmuted = feed.play(input)

        #expect(abs(played.mean - 0.5 * Double(newest)) <= 1e-3, "C21 d: gain \(newest) plays \(played.mean)")
        let level = played.decibels - 20 * log10(Double(newest))
        #expect(
            newest == 0 || abs(level - -5.40) <= 0.5,
            "C21 d: the designed cascade plays with gain \(newest): \(level) dB")
        #expect(abs(unmuted.decibels - -5.40) <= 0.5, "C21 d: the design stays installed: \(unmuted.decibels) dB")
        await listener.off()
    }

    @Test func aTrackRemovedDuringADesignStaysOut() async throws {
        let hold = DesignHold()
        let listener = matchListener(hold)
        listener.start()
        let input = try #require(await input(after: [.playing]))
        let feed = ToneFeed(rate: 48_000)
        let gate = Gate()
        defer { gate.open() }
        hold.hold(gate)
        let guest = ListenTrack(id: "t2", channels: .mono(2), gain: 1)

        listener.setMix([Self.voice(1, try Self.match(75)), guest])
        await gate.entered()
        listener.setMix([guest])
        gate.open()
        _ = await listener.counts()
        let played = feed.play(input)

        #expect(abs(played.mean - 0.25) <= 1e-3, "C21 d: only t2 plays: the mean is \(played.mean), not 0.25")
        #expect(played.decibels < -60, "C21 d: the removed t1 plays 5 kHz at \(played.decibels) dB")
        await listener.off()
    }

    /// The first design of the start waits while the Listener has no rate, and a `setMix` sends a
    /// new match in that window. After the start, the new match plays.
    @Test func aMatchSentDuringTheFirstDesignPlays() async throws {
        let hold = DesignHold()
        let listener = matchListener(hold)
        let gate = Gate()
        defer { gate.open() }
        hold.hold(gate)
        listener.setMix([Self.voice(1, try Self.match(75))])
        listener.start()
        await gate.entered()
        listener.setMix([Self.voice(1, try Self.match(25))])
        gate.open()
        let input = try #require(await input(after: [.playing]))
        _ = await listener.counts()
        let played = ToneFeed(rate: 48_000).play(input)

        #expect(
            abs(played.decibels - -1.56) <= 0.5,
            "C21: the match sent during the first design plays 5 kHz at \(played.decibels) dB, not -1.56")
        await listener.off()
    }

    /// A match is removed, and a new match comes while its design waits: the track plays dry, not
    /// the removed curve, until the design is installed.
    @Test func aNewMatchAfterARemovalPlaysDryUntilItsDesign() async throws {
        let hold = DesignHold()
        let listener = matchListener(hold)
        listener.start()
        let input = try #require(await input(after: [.playing]))
        let feed = ToneFeed(rate: 48_000)
        listener.setMix([Self.voice(1, try Self.match(75))])
        _ = await listener.counts()
        let matched = feed.play(input)
        listener.setMix([Self.voice(1, nil)])
        let removed = feed.play(input)
        let gate = Gate()
        defer { gate.open() }
        hold.hold(gate)
        listener.setMix([Self.voice(1, try Self.match(25))])
        let held = feed.play(input)
        gate.open()
        _ = await listener.counts()
        let designed = feed.play(input)

        #expect(abs(matched.decibels - -5.40) <= 0.5, "control: the first match plays 5 kHz at \(matched.decibels) dB")
        #expect(abs(removed.decibels) <= 0.1, "control: the removed match plays 5 kHz at \(removed.decibels) dB")
        #expect(
            abs(held.decibels) <= 0.1,
            "C21: the new match plays 5 kHz at \(held.decibels) dB while its design waits, not 0 dB (dry)")
        #expect(abs(designed.decibels - -1.56) <= 0.5, "C21: the new match plays 5 kHz at \(designed.decibels) dB")
        await listener.off()
    }

    /// Two tracks of one ID with two matches: only the first plays, so the design of the second
    /// never installs, and no design job queues itself again for it.
    @Test func aDuplicateTrackIDQueuesNoEndlessDesign() async throws {
        let hold = DesignHold()
        let listener = matchListener(hold)
        listener.start()
        _ = try #require(await input(after: [.playing]))
        listener.setMix([Self.voice(1, try Self.match(75)), Self.voice(1, try Self.match(25))])
        _ = await listener.counts()
        let designs = hold.calls
        _ = await listener.counts()

        #expect(designs > 0, "control: the setMix queued a design")
        #expect(hold.calls == designs, "C21: the design jobs go on: \(hold.calls) designs after \(designs)")
        await listener.off()
    }
}
