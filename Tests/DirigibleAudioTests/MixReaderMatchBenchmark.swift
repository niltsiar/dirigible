import AVFoundation
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// Voice match C13 (decision 0074 D2): the match stage of 8 matched stereo tracks fits the refill
/// budgets of the Player, optimized (`make bench FILTER=MixReaderMatchBenchmark`). The cases time
/// `MixReader` as the Player calls it: a chunk of 0.1 s reads its span (`Player.swift`, the span of
/// `render`), a crossfade sets the old session and renders the chunk again, a play start makes a
/// new reader and renders 3 chunks, and a Match sets 8 new curves before a crossfade chunk. Budgets
/// at 48 kHz: p95 10 ms at 1x, 25 ms at 4x and with a crossfade, 50 ms for 8 new kernels. At 96 kHz
/// the chunk cases get 2.5 times those, capped at the refill tick of 50 ms, and the cases of 8 new
/// kernels only print. A debug build only prints.
struct MixReaderMatchBenchmark {
    #if DEBUG
        static let chunks = 30
        static let runs = 6
    #else
        static let chunks = 300
        static let runs = 60
    #endif

    /// 8 stereo tracks at `rate`, each matched to the tilt at amount 75, on 2 noise files. Each clip
    /// is 0.1 s long and starts in the middle of a 1x chunk, so each chunk holds 2 parts of each
    /// track. The clips cover `seconds`.
    static func fixture(rate: Int, seconds: Int) throws -> MixPackage {
        let package = try MixPackage(sampleRate: rate)
        let frames = rate * seconds
        try package.addFile(
            "a", channels: [MixReaderMatchTests.noise(frames, seed: 1), MixReaderMatchTests.noise(frames, seed: 2)])
        try package.addFile(
            "b", channels: [MixReaderMatchTests.noise(frames, seed: 3), MixReaderMatchTests.noise(frames, seed: 4)])
        let chunk = rate / 10
        var matches: [TrackID: VoiceMatch] = [:]
        for track in 0..<8 {
            let id = TrackID("t\(track)")
            try package.session.addTrack(id, name: id.rawValue, layout: .stereo)
            for index in 0..<(frames / chunk - 1) {
                let start = chunk / 2 + index * chunk
                try package.session.place(
                    Clip(
                        id: ClipID("\(id.rawValue)-\(index)"), file: FileID(index % 2 == 0 ? "a" : "b"),
                        start: Frames(start), offset: Frames(start), length: Frames(chunk)), on: id)
            }
            matches[id] = try curve(percent: 75)
        }
        try package.session.setMatch(matches)
        return package
    }

    static func curve(percent: Int) throws -> VoiceMatch {
        try VoiceMatch(
            amount: #require(VoiceMatch.Amount(percent)), reference: "Host 01",
            curve: (0..<25).map { -12 + Double($0) }, targetPowers: [Double](repeating: 1, count: 25))
    }

    /// The session with the amount of t0 at `percent`, or of each track with `all`.
    static func session(_ base: Session, percent: Int, all: Bool = false) throws -> Session {
        var session = base
        let tracks = all ? base.tracks.map(\.id) : ["t0"]
        try session.setMatchAmount(#require(VoiceMatch.Amount(percent)), tracks: tracks)
        return session
    }

    static func p95(_ times: [Duration]) -> Duration { times.sorted()[times.count * 95 / 100] }

    /// The chunk cases: 1x, 4x, a crossfade with a match change in each chunk (the Amount drag:
    /// 1 kernel design and 2 renders), and both.
    @Test(
        .enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"), arguments: [48_000, 96_000])
    func chunkCasesFitTheBudget(rate: Int) throws {
        let package = try Self.fixture(rate: rate, seconds: Self.chunks * 4 / 10 + 2)
        try Self.timeChunks(package, package.session, rate: rate, label: "") {
            try Self.session(package.session, percent: 1 + $0 % 99)
        }
    }

    /// (name, speed, crossfade, p95 budget in ms at 48 kHz) of each chunk case.
    static let chunkCases = [
        ("1x", 1, false, 10.0), ("4x", 4, false, 25.0), ("crossfade", 1, true, 25.0), ("4x crossfade", 4, true, 25.0),
    ]

    /// The chunk cases of a track with a detector, with the budgets of criterion C6 of decision 0084.
    static let detectorCases = [
        ("1x", 1, false, 10.0), ("2x", 2, false, 25.0), ("4x", 4, false, 25.0), ("crossfade", 1, true, 25.0),
        ("4x crossfade", 4, true, 35.0),
    ]

    /// A stereo buffer of `span` frames at `rate`.
    static func buffer(rate: Int, span: Int) throws -> AVAudioPCMBuffer {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 2))
        return try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(span)))
    }

    /// Times the chunk cases of `session`, each with a new reader, and checks each p95. A crossfade
    /// chunk sets `edit(index)`, renders, sets the session before, renders the chunk again, and sets
    /// `edit(index)` back. `label` starts the case name after the rate.
    static func timeChunks(
        _ package: MixPackage, _ session: Session, rate: Int, label: String,
        cases: [(String, Int, Bool, Double)] = chunkCases, edit: (Int) throws -> Session
    ) throws {
        let chunk = rate / 10
        let span = chunk * 4 + 2
        let (buffer, fade) = (try Self.buffer(rate: rate, span: span), try Self.buffer(rate: rate, span: span))
        let scale = rate == 48_000 ? 1.0 : 2.5
        for (name, speed, crossfade, budget) in cases {
            let reader = MixReader(package: package.url, session: session, span: span)
            let clock = ContinuousClock()
            var (times, previous, peak) = ([Duration](), session, Float(0))
            for index in 0..<Self.chunks {
                let first = index * chunk * speed
                let range = Frames(first)..<Frames(first + chunk * speed + (speed == 1 ? 1 : 2))
                let next = try crossfade ? edit(index) : previous
                let start = clock.now
                if crossfade { reader.session = next }
                reader.render(range, into: buffer)
                if crossfade {
                    reader.session = previous
                    reader.render(range, into: fade)
                    reader.session = next
                }
                times.append(clock.now - start)
                previous = next
                peak = max(peak, abs(buffer.floatChannelData![0][chunk / 4]))
            }
            let limit = Duration.milliseconds(min(50, budget * scale))
            print("MixReaderMatchBenchmark \(rate) Hz \(label)\(name): p95 \(Self.p95(times)), budget \(limit)")
            #expect(peak > 0, "the chunks hold audio")
            expectWithinBudget(Self.p95(times), limit, "voice match \(rate) Hz \(label)\(name): p95 \(Self.p95(times))")
        }
    }

    /// Criterion C10 of decision 0083: the EQ cases at 48 kHz, with the EQ of the largest L of probe
    /// U1d, whose L is at most 0.7 x C. The chunk cases run 8 stereo tracks with the match and the
    /// EQ, then with the EQ only; a crossfade chunk changes the mid gain of t0 (one EQ design). An
    /// EQ edit of the 8 matched tracks designs 8 EQ kernels before a crossfade chunk: p95 50 ms. One
    /// drag step sets a new mid gain of t0, which designs one EQ kernel: p95 1.3 ms.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func eqCasesFitTheBudget() throws {
        let rate = 48_000
        let eq = try EQSectionsTests.longest.eq()
        let context = MatchFilter(sampleRate: rate).contextFrames
        let cut = EQSections(eq, sampleRate: rate).impulseResponse(context: context).count
        print("MixReaderMatchBenchmark EQ cut length \(cut) frames, 0.7 x C \(context * 7 / 10) frames")
        #expect(cut * 10 <= context * 7, "the EQ of the bench has L \(cut), over 0.7 x C")
        /// The bench EQ with the mid gain at `tenths`.
        func midGain(_ tenths: Int) throws -> TrackEQ {
            let mid = try TrackEQ.Peak(hertz: eq.mid.hertz, gain: #require(TrackEQ.Gain(tenths: tenths)), q: eq.mid.q)
            return try TrackEQ(highPass: eq.highPass, low: eq.low, mid: mid, high: eq.high)
        }
        let package = try Self.fixture(rate: rate, seconds: Self.chunks * 4 / 10 + 2)
        let all = Set(package.session.tracks.map(\.id))
        let matched = equalized(package.session, eq, tracks: all)
        var eqOnly = matched
        try eqOnly.removeMatch(tracks: Array(all))
        for (label, session) in [("match and EQ ", matched), ("EQ ", eqOnly)] {
            try Self.timeChunks(package, session, rate: rate, label: label) {
                try equalized(session, midGain(120 - $0 % 99), tracks: ["t0"])
            }
        }
        let chunk = rate / 10
        let buffer = try Self.buffer(rate: rate, span: chunk * 4 + 2)
        let reader = MixReader(package: package.url, session: matched, span: chunk * 4 + 2)
        let clock = ContinuousClock()
        var (edits, steps, old) = ([Duration](), [Duration](), matched)
        for run in 0..<Self.runs {
            let new = try equalized(matched, midGain(119 - run % 99), tracks: all)
            let range = Frames(chunk)..<Frames(2 * chunk + 1)
            let start = clock.now
            reader.session = new
            reader.render(range, into: buffer)
            reader.session = old
            reader.render(range, into: buffer)
            reader.session = new
            edits.append(clock.now - start)
            old = new
        }
        for run in 0..<Self.runs * 4 {
            let new = try equalized(old, midGain(120 - run % 99), tracks: ["t0"])
            let start = clock.now
            reader.session = new
            steps.append(clock.now - start)
            old = new
        }
        for (name, times, budget) in [("EQ edit of 8 tracks", edits, 50_000), ("EQ drag step", steps, 1_300)] {
            let line = "\(rate) Hz \(name): p95 \(Self.p95(times))"
            print("MixReaderMatchBenchmark \(line), budget \(Duration.microseconds(budget))")
            expectWithinBudget(Self.p95(times), .microseconds(budget), line)
        }
    }

    /// Criterion C6 of decision 0084: 8 stereo tracks at 48 kHz, each with the tilt match at amount
    /// 75, the EQ of the largest L, and a compressor at amount 100, then with only the compressor.
    /// Budgets: p95 10 ms at 1x, 25 ms at 2x, at 4x, and with a crossfade, and 35 ms for a 4x
    /// crossfade. A crossfade chunk changes the amount of t0. The match pass of a piece gives the
    /// M + G frames before it, the EQ history, and the piece: one block at 1x, 2 at 4x as with no
    /// compressor, and 2 at 2x (1 with no compressor). Criterion C5 of decision 0085 runs the first
    /// set again with a pan of -30 on each track, with the same budgets.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func compressorCasesFitTheBudget() throws {
        let rate = 48_000
        let eq = try EQSectionsTests.longest.eq()
        let context = MatchFilter(sampleRate: rate).contextFrames
        let cut = EQSections(eq, sampleRate: rate).impulseResponse(context: context).count
        let memory = CompressorDetector.memory(sampleRate: rate)
        let chunk = rate / 10
        /// The match blocks of a read of `frames`: a block gives 2 C output frames.
        func blocks(_ frames: Int, compressed: Bool) -> Int {
            (frames + cut - 1 + (compressed ? memory : 0) + 2 * context - 1) / (2 * context)
        }
        let (one, two, four) = (chunk + 1, 2 * chunk + 2, 4 * chunk + 2)
        print(
            "MixReaderMatchBenchmark compressor M + G \(memory) frames, match blocks at 1x, 2x, 4x: "
                + "\(blocks(one, compressed: true)), \(blocks(two, compressed: true)), \(blocks(four, compressed: true))"
        )
        #expect(blocks(one, compressed: true) == 1 && blocks(one, compressed: false) == 1, "1x: one match block")
        #expect(blocks(four, compressed: true) == blocks(four, compressed: false), "4x: no added match block")
        #expect(blocks(two, compressed: true) == 2 && blocks(two, compressed: false) == 1, "2x: one added block")
        let package = try Self.fixture(rate: rate, seconds: Self.chunks * 4 / 10 + 2)
        let all = Set(package.session.tracks.map(\.id))
        let loudest = try MixReaderCompressorTests.compressor(100)
        let chained = MixReaderCompressorTests.with(loudest, eq: eq, package.session, tracks: all)
        var compressorOnly = MixReaderCompressorTests.with(loudest, package.session, tracks: all)
        try compressorOnly.removeMatch(tracks: Array(all))
        var panned = chained
        for index in panned.tracks.indices { panned.tracks[index].pan = try TrackPan(-30) }
        for (label, session) in [
            ("match, EQ, and compressor ", chained), ("compressor ", compressorOnly),
            ("match, EQ, compressor, and pan ", panned),
        ] {
            try Self.timeChunks(package, session, rate: rate, label: label, cases: Self.detectorCases) {
                try MixReaderCompressorTests.with(
                    MixReaderCompressorTests.compressor(100 - $0 % 99), session, tracks: ["t0"])
            }
        }
    }

    /// Criterion C6 of decision 0086: the cases of 0084 C6 with a de-ess at 2,000 Hz and 40 dB on
    /// each of the 8 tracks, between the EQ and the compressor, then with only the de-ess, with the
    /// same budgets. The de-ess memory M_d is at most M + G, so the match pass keeps the blocks of
    /// 0084 C6. A clip-end case: each clip is a full-scale 2,000 Hz burst that ends 5 % into a 1x
    /// chunk, and the rest of the chunk is digital silence: p95 at most 10 ms, as for each 1x chunk.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func deessCasesFitTheBudget() throws {
        let rate = 48_000
        let (memory, deessMemory) = (
            CompressorDetector.memory(sampleRate: rate), DeEssDetector.memory(sampleRate: rate)
        )
        print("MixReaderMatchBenchmark de-ess M_d \(deessMemory) frames, M + G \(memory) frames")
        #expect(deessMemory <= memory, "M_d is at most M + G, so the match pass keeps its blocks")
        let (eq, deess) = (try EQSectionsTests.longest.eq(), try MixReaderDeEssTests.deess(2_000, 40))
        let loudest = try MixReaderCompressorTests.compressor(100)
        let package = try Self.fixture(rate: rate, seconds: Self.chunks * 4 / 10 + 2)
        let all = Set(package.session.tracks.map(\.id))
        let chained = MixReaderDeEssTests.with(deess, compressor: loudest, eq: eq, package.session, tracks: all)
        var deessOnly = MixReaderDeEssTests.with(deess, package.session, tracks: all)
        try deessOnly.removeMatch(tracks: Array(all))
        for (label, session, isChain) in [
            ("match, EQ, de-ess, and compressor ", chained, true), ("de-ess ", deessOnly, false),
        ] {
            try Self.timeChunks(package, session, rate: rate, label: label, cases: Self.detectorCases) {
                MixReaderDeEssTests.with(
                    try MixReaderDeEssTests.deess(2_000, 40 - $0 % 39), compressor: isChain ? loudest : nil,
                    eq: isChain ? eq : nil, session, tracks: ["t0"])
            }
        }
        let chunk = rate / 10
        let ends = try MixPackage(sampleRate: rate)
        let frames = rate * (Self.chunks / 10 + 2)
        let tone = (0..<frames).map { Float(0.999 * sin(2 * Double.pi * 2_000 * Double($0) / Double(rate))) }
        try ends.addFile("tone", channels: [tone, tone])
        for track in 0..<8 {
            let id = TrackID("t\(track)")
            try ends.session.addTrack(id, name: id.rawValue, layout: .stereo)
            for index in 1..<(frames / chunk - 1) {
                let end = index * chunk + chunk / 20
                try ends.session.place(
                    Clip(
                        id: ClipID("\(id.rawValue)-\(index)"), file: "tone", start: Frames(end - chunk / 2),
                        offset: Frames(end - chunk / 2), length: Frames(chunk / 2)), on: id)
            }
        }
        ends.session = MixReaderDeEssTests.with(deess, compressor: loudest, eq: eq, ends.session, tracks: all)
        try Self.timeChunks(ends, ends.session, rate: rate, label: "clip end ", cases: [("1x", 1, false, 10.0)]) {
            _ in ends.session
        }
    }

    /// The cases of 8 new kernels: a cold start (a new reader with its 8 designs and its first
    /// refill of 3 chunks) and a Match of 8 tracks (8 new curves, then a crossfade chunk), at 1x and
    /// 4x. At 96 kHz they only print (C13: the app makes only 48 kHz sessions).
    @Test(
        .enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"), arguments: [48_000, 96_000])
    func newKernelCasesFitTheBudget(rate: Int) throws {
        let chunk = rate / 10
        let package = try Self.fixture(rate: rate, seconds: 6)
        let span = chunk * 4 + 2
        let (buffer, fade) = (try Self.buffer(rate: rate, span: span), try Self.buffer(rate: rate, span: span))
        let clock = ContinuousClock()
        for speed in [1, 4] {
            let read = chunk * speed + (speed == 1 ? 1 : 2)
            var cold: [Duration] = []
            for _ in 0..<Self.runs {
                let start = clock.now
                let reader = MixReader(package: package.url, session: package.session, span: span)
                for index in 0..<3 { reader.render(Frames(index * read)..<Frames((index + 1) * read), into: buffer) }
                cold.append(clock.now - start)
            }
            let reader = MixReader(package: package.url, session: package.session, span: span)
            var (match, old) = ([Duration](), package.session)
            for run in 0..<Self.runs {
                let new = try Self.session(package.session, percent: 1 + run, all: true)
                let range = Frames(read)..<Frames(2 * read)
                let start = clock.now
                reader.session = new
                reader.render(range, into: buffer)
                reader.session = old
                reader.render(range, into: fade)
                reader.session = new
                match.append(clock.now - start)
                old = new
            }
            for (name, times) in [("cold start", cold), ("Match of 8 tracks", match)] {
                let line = "\(rate) Hz \(name) at \(speed)x: p95 \(Self.p95(times))"
                print("MixReaderMatchBenchmark \(line), budget \(rate == 48_000 ? "50 ms" : "none")")
                if rate == 48_000 { expectWithinBudget(Self.p95(times), .milliseconds(50), line) }
            }
        }
    }
}
