import CoreAudio
import Darwin
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The `malloc_logger` hook of libmalloc: libmalloc calls it after each allocation and free.
typealias MallocLogger = @convention(c) (UInt32, UInt, UInt, UInt, UInt, UInt32) -> Void

/// The allocations on the thread of `thread` while the hook is set.
struct MallocState {
    var thread: pthread_t?
    var count: Int
}

/// The hook runs on each thread that allocates. It reads its state through a `static let` pointer:
/// the exclusivity check of a `static var` access allocates on a thread that has made no checked
/// access, so the hook calls itself until the stack overflows (SIGBUS).
enum MallocCount {
    nonisolated(unsafe) static let state: UnsafeMutablePointer<MallocState> = {
        let state = UnsafeMutablePointer<MallocState>.allocate(capacity: 1)
        state.initialize(to: MallocState(thread: nil, count: 0))
        return state
    }()
    /// The type bit of an allocation (`MALLOC_LOG_TYPE_ALLOCATE`).
    static let allocate: UInt32 = 2

    static let logger: MallocLogger = { type, _, _, _, _, _ in
        let state = MallocCount.state
        guard type & MallocCount.allocate != 0, let thread = state.pointee.thread,
            pthread_equal(pthread_self(), thread) != 0
        else { return }
        state.pointee.count += 1
    }

    /// The hook variable of libmalloc.
    static var hook: UnsafeMutablePointer<MallocLogger?>? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "malloc_logger")?.assumingMemoryBound(to: MallocLogger?.self)
    }
}

/// An allocation that the optimizer cannot remove.
@inline(never) func allocateOnce() {
    let bytes = UnsafeMutableRawPointer.allocate(byteCount: 64, alignment: 16)
    bytes.storeBytes(of: 1, as: Int.self)
    bytes.deallocate()
}

/// Allocates on a new thread and waits for it, as a thread of the test runner can while the hook
/// is set.
func allocateOnFreshThread() {
    var thread: pthread_t?
    let status = pthread_create(
        &thread, nil,
        { _ in
            allocateOnce()
            return nil
        }, nil)
    precondition(status == 0, "pthread_create failed: \(status)")
    pthread_join(thread!, nil)
}

/// C9 and C20 a of run record-monitor-fader: the listen push of one 512-frame block with 8 stereo
/// tracks on one device takes 1 ms or less at p99 over 10,000 blocks, and allocates nothing, in an
/// optimized build (`make bench FILTER=ListenPushBenchmark`), also when each track plays its match.
/// Each 16th block writes the mix again. A debug build only prints the times and the allocation
/// count.
struct ListenPushBenchmark {
    typealias Mix = (
        tracks: [ListenTrack], cascades: [TrackID: MatchCascade], eqs: [TrackID: EQSections],
        compressors: [TrackID: CompressorDetector.Parameters], deesses: [TrackID: DeEssDetector.Parameters]
    )

    static let budget: Duration = .milliseconds(1)
    #if DEBUG
        static let blocks = 100
    #else
        static let blocks = 10_000
    #endif
    static let sines = DeviceSignal.sines(seconds: 512.0 / 48_000, layout: [16])

    static func tracks(_ gain: Float, pan: (left: Double, right: Double)? = nil) -> [ListenTrack] {
        (0..<8).map {
            ListenTrack(id: TrackID("t\($0 + 1)"), channels: .stereo(2 * $0 + 1, 2 * $0 + 2), gain: gain, pan: pan)
        }
    }

    static func matched(
        _ gain: Float, _ cascade: MatchCascade, _ eq: EQSections? = nil,
        _ compressor: CompressorDetector.Parameters? = nil, _ deess: DeEssDetector.Parameters? = nil,
        pan: (left: Double, right: Double)? = nil
    ) -> Mix {
        let ids = tracks(gain).map(\.id)
        let eqs = eq.map { eq in Dictionary(uniqueKeysWithValues: ids.map { ($0, eq) }) } ?? [:]
        let compressors = compressor.map { value in Dictionary(uniqueKeysWithValues: ids.map { ($0, value) }) } ?? [:]
        let deesses = deess.map { value in Dictionary(uniqueKeysWithValues: ids.map { ($0, value) }) } ?? [:]
        let cascades = Dictionary(uniqueKeysWithValues: ids.map { ($0, cascade) })
        return (tracks(gain, pan: pan), cascades, eqs, compressors, deesses)
    }

    /// p7-older at amount 100 (25 sections), and two EQs of 4 slots, the most that a preset runs.
    static func fourSlots() throws -> (match: MatchCascade, voice: EQSections, warmer: EQSections) {
        let match = MatchCascade(gains: try MatchCorpus.gains(MatchCorpus.p7Older, amount: 100), sampleRate: 48_000)
        let voice = EQSections(try EQSectionsTests.voice.eq(), sampleRate: 48_000)
        let other = Spec(highPass: 100, low: (250, -30, nil), mid: (2_500, 30, 100), high: (8_000, 20, nil))
        return (match, voice, EQSections(try other.eq(), sampleRate: 48_000))
    }

    /// Each 16th block changes the gains, so a ramp runs.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func eightStereoTracksFitTheBudget() throws {
        try Self.measure("C9", "8 stereo tracks", Self.sines) {
            (Self.tracks($0 % 32 == 0 ? 0.25 : 0.5), [:], [:], [:], [:])
        }
    }

    /// C20 a: each track plays p7-older at amount 100 (25 sections), for each input case: a steady
    /// signal with a gain change at each 16th block, exact zeros after a signal, a gain of 0, and
    /// new coefficients at each 16th block.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func eightMatchedStereoTracksFitTheBudget() throws {
        let design = { (amount: Int) in
            MatchCascade(gains: try MatchCorpus.gains(MatchCorpus.p7Older, amount: amount), sampleRate: 48_000)
        }
        let (full, other) = (try design(100), try design(75))
        let zeros = DeviceSignal(channels: Array(repeating: [Float](repeating: 0, count: 512), count: 16), layout: [16])
        let name = "8 matched stereo tracks"
        try Self.measure("C20 a", "\(name), steady signal", Self.sines) {
            Self.matched($0 % 32 == 0 ? 0.25 : 0.5, full)
        }
        try Self.measure("C20 a", "\(name), zeros after a signal", zeros, prime: Self.sines) { _ in
            Self.matched(0.5, full)
        }
        try Self.measure("C20 a", "\(name), gain 0", Self.sines) { _ in Self.matched(0, full) }
        try Self.measure("C20 a", "\(name), new coefficients", Self.sines) {
            Self.matched(0.5, $0 % 32 == 0 ? full : other)
        }
    }

    /// C11 a of run track-eq (decision 0083 D5): each track plays p7-older at amount 100 (25
    /// sections) and an EQ of 4 slots, the most that a preset runs: a steady signal with a gain
    /// change and new EQ values at each 16th block, and exact zeros after a signal.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func eightMatchedStereoTracksWithFourEQSlotsFitTheBudget() throws {
        let (match, voice, warmer) = try Self.fourSlots()
        let slots = [voice, warmer].map { $0.slots.compactMap { $0 }.count }
        #expect(slots == [4, 4], "each EQ of the case runs 4 slots: \(slots)")
        let zeros = DeviceSignal(channels: Array(repeating: [Float](repeating: 0, count: 512), count: 16), layout: [16])
        let name = "8 matched stereo tracks with 4 EQ slots"
        try Self.measure("C11 a", "\(name), steady signal", Self.sines) {
            Self.matched($0 % 32 == 0 ? 0.25 : 0.5, match, $0 % 32 == 0 ? voice : warmer)
        }
        try Self.measure("C11 a", "\(name), zeros after a signal", zeros, prime: Self.sines) { _ in
            Self.matched(0.5, match, voice)
        }
    }

    /// C7 a of run track-compressor (decision 0084 D5): each track of the C11 a case also plays a
    /// compressor at amount 100. The sines of amplitude 0.5 are over its knee at each grid frame, so
    /// each grid frame takes a log and an exp.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func eightCompressedStereoTracksFitTheBudget() throws {
        let (match, voice, warmer) = try Self.fourSlots()
        let compressor = try ListenPushTests.compressor(100)
        let zeros = DeviceSignal(channels: Array(repeating: [Float](repeating: 0, count: 512), count: 16), layout: [16])
        let name = "8 matched stereo tracks with 4 EQ slots and a compressor"
        try Self.measure("C7 a", "\(name), steady signal", Self.sines) {
            Self.matched($0 % 32 == 0 ? 0.25 : 0.5, match, $0 % 32 == 0 ? voice : warmer, compressor)
        }
        try Self.measure("C7 a", "\(name), zeros after a signal", zeros, prime: Self.sines) { _ in
            Self.matched(0.5, match, voice, compressor)
        }
    }

    /// C6 d of run track-pan (decision 0085 D6): each track of the C7 a case also plays a pan of
    /// -30, a balance whose sides play at two gains, and both sides ramp at each gain change.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func eightPannedCompressedStereoTracksFitTheBudget() throws {
        let (match, voice, warmer) = try Self.fourSlots()
        let compressor = try ListenPushTests.compressor(100)
        let pan = try TrackPan(-30).factors(for: .stereo)
        let zeros = DeviceSignal(channels: Array(repeating: [Float](repeating: 0, count: 512), count: 16), layout: [16])
        let name = "8 matched stereo tracks with 4 EQ slots, a compressor, and a pan of -30"
        try Self.measure("C6 d", "\(name), steady signal", Self.sines) {
            Self.matched($0 % 32 == 0 ? 0.25 : 0.5, match, $0 % 32 == 0 ? voice : warmer, compressor, pan: pan)
        }
        try Self.measure("C6 d", "\(name), zeros after a signal", zeros, prime: Self.sines) { _ in
            Self.matched(0.5, match, voice, compressor, pan: pan)
        }
    }

    /// C8 a of run live-deess (decision 0086 D6): each track of the C7 a case also plays a de-ess at
    /// 2,000 Hz and 40 dB, and the push writes both meter words of each entry. The sines from 3 kHz
    /// up are over the corner at each grid frame, so each grid frame takes a log and an exp. The
    /// second case pushes digital silence after the loud sines: the flush takes the split state to
    /// 0, so no push does subnormal math.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func eightDeEssedStereoTracksFitTheBudget() throws {
        let (match, voice, warmer) = try Self.fourSlots()
        let compressor = try ListenPushTests.compressor(100)
        let deess = try ListenPushTests.deess(2_000, 40)
        let zeros = DeviceSignal(channels: Array(repeating: [Float](repeating: 0, count: 512), count: 16), layout: [16])
        let name = "8 matched stereo tracks with 4 EQ slots, a de-ess, and a compressor"
        try Self.measure("C8 a", "\(name), steady signal", Self.sines) {
            Self.matched($0 % 32 == 0 ? 0.25 : 0.5, match, $0 % 32 == 0 ? voice : warmer, compressor, deess)
        }
        try Self.measure("C8 a", "\(name), zeros after a loud signal", zeros, prime: Self.sines) { _ in
            Self.matched(0.5, match, voice, compressor, deess)
        }
    }

    /// C8 a of run track-gate (decision 0088): the C8 a case of run live-deess with no noise gate and
    /// with a noise gate at -20 dBFS and 20 dB on each track, timed in turn in one run for each input,
    /// with the writes of the three meter words of each entry. The `zone` input runs the log path of
    /// the noise gate. The test fails each case over the budget, also in a loaded run; the lead
    /// counts a run whose case with no noise gate is over the budget as void (C8 a rule of the run).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func eightGatedStereoTracksFitTheBudget() throws {
        let (match, voice, warmer) = try Self.fourSlots()
        let deess = try ListenPushTests.deess(2_000, 40)
        let cases = [
            ("", try ListenPushTests.compressor(100)),
            (", and a noise gate", try ListenPushTests.noiseGate(-20, 20, amount: 100)),
        ]
        let zeros = DeviceSignal(channels: Array(repeating: [Float](repeating: 0, count: 512), count: 16), layout: [16])
        let name = "8 matched stereo tracks with 4 EQ slots, a de-ess, and a compressor"
        for (gate, dynamics) in cases {
            try Self.measure("C8 a", "\(name)\(gate), steady signal", Self.sines) {
                Self.matched($0 % 32 == 0 ? 0.25 : 0.5, match, $0 % 32 == 0 ? voice : warmer, dynamics, deess)
            }
        }
        for (gate, dynamics) in cases {
            try Self.measure("C8 a", "\(name)\(gate), zeros after a loud signal", zeros, prime: Self.sines) { _ in
                Self.matched(0.5, match, voice, dynamics, deess)
            }
        }
        for (gate, dynamics) in cases {
            try Self.measure("C8 a", "\(name)\(gate), signal in the gate zone", Self.zone) {
                Self.matched($0 % 32 == 0 ? 0.25 : 0.5, match, voice, dynamics, deess)
            }
        }
    }

    /// The input of the zone case of C8 a of run track-gate: the sines of `sines` at the amplitude of
    /// each track that puts its level at the detector, after the match and the Voice EQ, about 3 dB
    /// under -20 dBFS. The chain gives each track its own level, so each track has its own amplitude.
    static let zone: DeviceSignal = {
        let amplitudes: [Float] = [0.061, 0.069, 0.161, 0.092, 0.074, 0.071, 0.073, 0.083]
        let channels = sines.channels.enumerated().map { channel, samples in
            samples.map { $0 / 0.5 * amplitudes[channel / 2] }
        }
        return DeviceSignal(channels: channels, layout: [16])
    }()

    /// The zone input puts each track in the zone of the noise gate at -20 dBFS and 20 dB, so each
    /// grid frame of the gate takes the `vvlog10f` path, and over the knee of the compressor: the
    /// gate cut of each track is from 3 to 15 dB (0 dB over the threshold, 20 dB under the floor),
    /// and the compressor reduces each track. Near input: the sines of the other cases give 0 dB.
    @Test func theZoneInputRunsTheGateLogPath() throws {
        let (match, voice, _) = try Self.fourSlots()
        let gate = try ListenPushTests.noiseGate(-20, 20, amount: 100)
        let mix = Self.matched(0.5, match, voice, gate, try ListenPushTests.deess(2_000, 40))
        let zone = Self.cuts(Self.zone, mix)
        #expect(zone.gate.allSatisfy { (3...15).contains($0) }, "C8 a: the gate cut of each track: \(zone.gate)")
        #expect(zone.compressor.allSatisfy { $0 > 0 }, "C8 a: the compressor reduction: \(zone.compressor)")
        let loud = Self.cuts(Self.sines, mix)
        #expect(loud.gate.allSatisfy { $0 == 0 }, "near input: the gate cut of the sines: \(loud.gate)")
    }

    /// The gate cut and the compressor reduction of each track of `mix` after 64 pushes of `signal`.
    static func cuts(_ signal: DeviceSignal, _ mix: Mix) -> (gate: [Float], compressor: [Float]) {
        let ring = ListenRing(rate: 48_000, inputBlock: 512, pull: 512)
        defer { ring.deallocate() }
        ring.storeSpeakers(false, ticket: 1)
        ring.setMix(
            mix.tracks, cascades: mix.cascades, eqs: mix.eqs, compressors: mix.compressors, deesses: mix.deesses)
        let left = UnsafeMutablePointer<Float>.allocate(capacity: 512)
        let right = UnsafeMutablePointer<Float>.allocate(capacity: 512)
        defer {
            left.deallocate()
            right.deallocate()
        }
        withPaddedList(signal, 0..<512) { list in
            for _ in 0..<64 {
                ring.push(list)
                ring.pull(frames: 512, left: left, right: right)
            }
        }
        let (gates, reductions) = (ring.gateReductions, ring.reductions)
        return (mix.tracks.map { gates[$0.id] ?? -1 }, mix.tracks.map { reductions[$0.id] ?? -1 })
    }

    /// Times `blocks` pushes of the first 512 frames of `signal`, after 64 untimed pushes of the
    /// first 512 frames of `prime`. Before the push of each 16th block, the ring gets `mix(block)`
    /// with the hook off.
    static func measure(
        _ criterion: String, _ name: String, _ signal: DeviceSignal, prime: DeviceSignal? = nil,
        mix: (Int) -> Mix
    ) throws {
        let ring = ListenRing(rate: 48_000, inputBlock: 512, pull: 512)
        defer { ring.deallocate() }
        ring.storeSpeakers(false, ticket: 1)
        let first = mix(0)
        ring.setMix(
            first.tracks, cascades: first.cascades, eqs: first.eqs, compressors: first.compressors,
            deesses: first.deesses)
        let times = UnsafeMutableBufferPointer<Duration>.allocate(capacity: Self.blocks)
        defer { times.deallocate() }
        let hook = try #require(MallocCount.hook, "libmalloc has no malloc_logger")
        let before = hook.pointee
        let left = UnsafeMutablePointer<Float>.allocate(capacity: 512)
        let right = UnsafeMutablePointer<Float>.allocate(capacity: 512)
        defer {
            left.deallocate()
            right.deallocate()
        }
        let clock = ContinuousClock()
        if let prime {
            withPaddedList(prime, 0..<512) { list in
                for _ in 0..<64 {
                    ring.push(list)
                    ring.pull(frames: 512, left: left, right: right)
                }
            }
        }
        let (control, mallocs) = withPaddedList(signal, 0..<512) { list in
            // Each value of the hook is set before the hook, so the hook starts no lazy global.
            let state = MallocCount.state
            state.pointee = MallocState(thread: pthread_self(), count: 0)
            _ = MallocCount.allocate
            hook.pointee = MallocCount.logger
            allocateOnce()
            let control = state.pointee.count
            allocateOnFreshThread()
            state.pointee.count = 0
            for block in 0..<Self.blocks {
                if block % 16 == 0 {
                    hook.pointee = before
                    let next = mix(block)
                    ring.setMix(
                        next.tracks, cascades: next.cascades, eqs: next.eqs, compressors: next.compressors,
                        deesses: next.deesses)
                    hook.pointee = MallocCount.logger
                }
                let start = clock.now
                ring.push(list)
                times[block] = clock.now - start
                ring.pull(frames: 512, left: left, right: right)
            }
            hook.pointee = before
            return (control, state.pointee.count)
        }
        let sorted = times.sorted()
        let (p50, p99) = (sorted[Self.blocks / 2], sorted[Self.blocks * 99 / 100])
        let mean = sorted.reduce(.zero, +) / Self.blocks
        let seconds = { (time: Duration) in
            Double(time.components.seconds) + Double(time.components.attoseconds) * 1e-18
        }
        print(
            "bench report: push of 512 frames with \(name): mean \(seconds(mean)) seconds, "
                + "p99 \(seconds(p99)) seconds, max \(seconds(sorted[Self.blocks - 1])) seconds")
        print("ListenPushBenchmark: \(name): p50 \(seconds(p50) * 1e6) us, mallocs \(mallocs), CPU \(Self.cpu)")
        #expect(control > 0, "the malloc count sees an allocation")
        #if DEBUG
            if mallocs > 0 { print("bench report: \(criterion): \(name): \(mallocs) allocations in a debug build") }
        #else
            #expect(mallocs == 0, "\(criterion): \(name): \(mallocs) allocations around \(Self.blocks) pushes")
        #endif
        #expect(ring.droppedPushes == 0, "\(name): each push reached the ring")
        expectWithinBudget(p99, Self.budget, "\(criterion): \(name): the push p99 is \(p99)")
    }

    static var cpu: String {
        var size = 0
        _ = sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var name = [CChar](repeating: 0, count: max(size, 1))
        _ = sysctlbyname("machdep.cpu.brand_string", &name, &size, nil, 0)
        return String(cString: &name)
    }
}
