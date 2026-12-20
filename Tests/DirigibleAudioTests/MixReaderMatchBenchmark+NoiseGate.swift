import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

extension MixReaderMatchBenchmark {
    /// Criterion C6 of decision 0088: the cases of 0084 C6 with a de-ess at 2,000 Hz and 40 dB and a
    /// noise gate at -55 dBFS and 20 dB on each of the 8 tracks, after the match, the EQ of the
    /// largest L, and with the compressor at amount 100, then with only the noise gate, with the same
    /// budgets. A crossfade chunk changes the threshold of t0. The noise gate memory M_g is at most
    /// M + G, so the match pass of a 1x and a 4x chunk keeps the blocks of 0084 C6.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func noiseGateCasesFitTheBudget() throws {
        let rate = 48_000
        let (memory, gateMemory) = (
            CompressorDetector.memory(sampleRate: rate), CompressorDetector.gateMemory(sampleRate: rate)
        )
        let eq = try EQSectionsTests.longest.eq()
        let context = MatchFilter(sampleRate: rate).contextFrames
        let cut = EQSections(eq, sampleRate: rate).impulseResponse(context: context).count
        let chunk = rate / 10
        /// The match blocks of a read of `frames` with a detector lead of `lead` frames.
        func blocks(_ frames: Int, lead: Int) -> Int { (frames + cut - 1 + lead + 2 * context - 1) / (2 * context) }
        print("MixReaderMatchBenchmark noise gate M_g \(gateMemory) frames, M + G \(memory) frames")
        #expect(gateMemory <= memory, "M_g is at most M + G, so the noise gate adds no lead")
        #expect(blocks(chunk + 1, lead: memory) == 1, "1x: one match block")
        #expect(blocks(4 * chunk + 2, lead: memory) == blocks(4 * chunk + 2, lead: 0), "4x: no added match block")
        let (deess, loudest) = (try MixReaderDeEssTests.deess(2_000, 40), try MixReaderCompressorTests.compressor(100))
        let package = try Self.fixture(rate: rate, seconds: Self.chunks * 4 / 10 + 2)
        let all = Set(package.session.tracks.map(\.id))
        let gate = try MixReaderNoiseGateTests.gate()
        let chained = MixReaderNoiseGateTests.with(
            gate, deess: deess, compressor: loudest, eq: eq, package.session, tracks: all)
        var gateOnly = MixReaderNoiseGateTests.with(gate, package.session, tracks: all)
        try gateOnly.removeMatch(tracks: Array(all))
        let cases = [
            ("1x", 1, false, 10.0), ("2x", 2, false, 25.0), ("4x", 4, false, 25.0), ("crossfade", 1, true, 25.0),
            ("4x crossfade", 4, true, 35.0),
        ]
        for (label, session) in [
            ("match, EQ, de-ess, compressor, and noise gate ", chained), ("noise gate ", gateOnly),
        ] {
            try Self.timeChunks(package, session, rate: rate, label: label, cases: cases) {
                MixReaderNoiseGateTests.gated(
                    try MixReaderNoiseGateTests.gate(-55 - $0 % 25), session, tracks: ["t0"])
            }
        }
    }
}
