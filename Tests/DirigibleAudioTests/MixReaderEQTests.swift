import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// `session` with `eq` on each track of `tracks`.
func equalized(_ session: Session, _ eq: TrackEQ, tracks: Set<TrackID>) -> Session {
    var session = session
    for index in session.tracks.indices where tracks.contains(session.tracks[index].id) {
        session.tracks[index].eq = eq
    }
    return session
}

/// `samples` through the cookbook `sections` in Double, in direct form I, from a zero state at frame
/// 0 and with no cut: the oracle of criterion C3.
private func cookbookRun(_ sections: [[Double]], _ samples: [Float]) -> [Double] {
    var signal = samples.map(Double.init)
    for k in sections {
        var (x1, x2, y1, y2) = (0.0, 0.0, 0.0, 0.0)
        for n in signal.indices {
            let x = signal[n]
            let y = k[0] * x + k[1] * x1 + k[2] * x2 - k[3] * y1 - k[4] * y2
            (x2, x1, y2, y1) = (x1, x, y1, y)
            signal[n] = y
        }
    }
    return signal
}

/// L of `spec` at `rate` from the cookbook: the smallest m with the sum of |h(k)| for k >= m at
/// 1e-5 or less, over 2 C frames of h.
private func cutLength(_ spec: Spec, rate: Int) -> Int {
    let context = MatchFilter(sampleRate: rate).contextFrames
    let h = cookbookRun(spec.sections(rate: rate), [1] + [Float](repeating: 0, count: 2 * context - 1))
    var (length, tail) = (h.count, 0.0)
    while length > 0, tail + abs(h[length - 1]) <= 1e-5 {
        tail += abs(h[length - 1])
        length -= 1
    }
    return length
}

/// Criteria C3 to C7 and C9 of decision 0083 D2: the EQ in the track stage of `MixReader`.
struct MixReaderEQTests {
    /// C4 (0074 rubric 1 and D2): an EQ-only track with the EQ of the longest L and a matched track
    /// with the Voice preset each render the same samples, within 1e-5, for each read pattern of the
    /// Player, reverse play included, and a range read twice gives the same bits.
    @Test func oneOutputForEachReadPattern() throws {
        let package = try MixPackage()
        try package.addFile(
            "n", channels: [MixReaderMatchTests.noise(320_000, seed: 1), MixReaderMatchTests.noise(320_000, seed: 2)])
        try package.addTrack("t1", layout: .stereo, clip: "A", file: "n", start: 24_000, offset: 0, length: 126_000)
        try package.session.place(Clip(id: "B", file: "n", start: 160_000, offset: 150_000, length: 120_000), on: "t1")
        try package.addTrack(
            "t2", layout: .stereo, clip: "C", file: "n", start: 30_000, offset: 10_000, length: 200_000)
        try package.session.setMatch(["t2": MixReaderMatchTests.match()])
        let plain = package.session
        package.session = equalized(package.session, try EQSectionsTests.longest.eq(), tracks: ["t1"])
        package.session = equalized(package.session, try EQSectionsTests.voice.eq(), tracks: ["t2"])
        let length = 300_000
        let patterns = [
            ("4,800 every 4,800", 4_800, 4_800), ("4,801 every 4,799", 4_801, 4_799),
            ("48,000 every 48,000", 48_000, 48_000),
        ]
        for track: TrackID in ["t1", "t2"] {
            func newReader() -> MixReader { MixReader(package: package.url, session: package.session, tracks: [track]) }
            let whole = try package.render(newReader(), 0..<Frames(length))
            let dry = try package.render(
                MixReader(package: package.url, session: plain, tracks: [track]), 0..<Frames(length))
            #expect(maxError(whole[0], dry[0]) > 1e-3, "\(track): the EQ plays")
            for (name, size, step) in patterns {
                let largest = try MixReaderCompressorTests.chunkError(
                    package, newReader(), whole, size: size, step: step, from: 0, to: length)
                #expect(largest <= 1e-5, "\(track): \(name) chunks are \(largest) from one render")
            }
            let backward = newReader()
            var (start, largest) = (length - 4_801, Float(0))
            while start >= 0 {
                let part = try package.render(backward, Frames(start)..<Frames(start + 4_801))
                largest = max(largest, MixReaderCompressorTests.error(part, whole, at: start))
                start -= 4_801
            }
            #expect(largest <= 1e-5, "\(track): 4,801-frame chunks in falling order are \(largest) from one render")
            let again = newReader()
            for start in stride(from: 0, to: length - 4_800, by: 48_000) {
                let range = Frames(start)..<Frames(start + 4_800)
                let same = try package.render(again, range) == package.render(again, range)
                #expect(same, "\(track): the crossfade read again at \(start)")
            }
        }
    }

    /// C7: a matched track with the Voice preset renders its gated match render through the cookbook,
    /// within 1e-5, and bit 0 from end + R + L - 1 on. With a flat match, it renders the EQ-only
    /// track within 1e-5 at each frame, past the hard clip end too, where the EQ still rings.
    @Test func theEQFollowsTheGatedMatch() throws {
        let (clip, gateRamp) = (20_000..<34_400, MixReaderMatchTests.rampLength)
        let package = try MixReaderMatchTests.package(clip: clip)
        let voice = try EQSectionsTests.voice.eq()
        let (range, ring) = (Frames(0)..<Frames(60_000), cutLength(EQSectionsTests.voice, rate: 48_000))
        let gated = try package.mix(range)
        let played = try package.mix(range, session: equalized(package.session, voice, tracks: ["t1"]))
        let sections = EQSectionsTests.voice.sections(rate: 48_000)
        for channel in 0..<2 {
            let error = maxError(played[channel], cookbookRun(sections, gated[channel]))
            #expect(error <= 1e-5, "channel \(channel) is \(error) from the gated match through the cookbook")
            let silent = played[channel][(clip.upperBound + gateRamp + ring - 1)...].allSatisfy { $0 == 0 }
            #expect(silent, "channel \(channel) is bit 0 from end + R + L - 1")
        }
        let zeroCurve = try #require(ThirdOctave.Gains(decibels: [Double](repeating: 0, count: 25)))
        var flatMatch = package.session
        try flatMatch.setMatch(["t1": MixReaderMatchTests.match(zeroCurve)])
        var eqOnly = package.session
        try eqOnly.removeMatch(tracks: ["t1"])
        let both = try package.mix(range, session: equalized(flatMatch, voice, tracks: ["t1"]))
        let alone = try package.mix(range, session: equalized(eqOnly, voice, tracks: ["t1"]))
        for channel in 0..<2 {
            let error = maxError(both[channel], alone[channel])
            #expect(error <= 1e-5, "a flat match plus the Voice EQ is \(error) from the EQ alone, channel \(channel)")
        }
        let tail = alone[0][(clip.upperBound + gateRamp)..<(clip.upperBound + ring - 1)].contains { abs($0) > 1e-5 }
        #expect(tail, "the EQ rings over 1e-5 past end + R")
    }

    #if DEBUG
    #endif
}
