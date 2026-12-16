import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// `session` with `eq` on each track of `tracks`.
private func equalized(_ session: Session, _ eq: TrackEQ, tracks: Set<TrackID>) -> Session {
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

/// A package at `rate` with stereo track t1: a noise clip over `clip`.
private func noisePackage(rate: Int = 48_000, clip: Range<Int>) throws -> MixPackage {
    let package = try MixPackage(sampleRate: rate)
    try package.addFile(
        "n", channels: [MixReaderMatchTests.noise(clip.count, seed: 1), MixReaderMatchTests.noise(clip.count, seed: 2)])
    try package.addTrack(
        "t1", layout: .stereo, clip: "A", file: "n", start: Frames(clip.lowerBound), offset: 0,
        length: Frames(clip.count))
    return package
}

/// Criteria C3 to C7 and C9 of decision 0083 D2: the EQ in the track stage of `MixReader`.
struct MixReaderEQTests {
    /// C3: at 44.1, 48, and 96 kHz, an EQ-only track renders, within 1e-5 at each frame, its render
    /// with no EQ through the cookbook sections run from frame 0, for the Voice preset and the EQ
    /// of the longest L. A sine at the center of a peak gets the peak gain within 0.05 dB.
    @Test func theStagePlaysTheCookbookFilter() throws {
        var problems: [String] = []
        var voiceAt48: (played: [Float], plain: [Float]) = ([], [])
        for rate in [44_100, 48_000, 96_000] {
            let clip = rate / 4..<(rate / 4 + rate)
            let range = 0..<Frames(clip.upperBound + 2 * MatchFilter(sampleRate: rate).contextFrames)
            let package = try noisePackage(rate: rate, clip: clip)
            let plain = try package.mix(range)
            for spec in [EQSectionsTests.voice, EQSectionsTests.longest] {
                let played = try package.mix(range, session: equalized(package.session, spec.eq(), tracks: ["t1"]))
                for channel in 0..<2 {
                    let error = maxError(played[channel], cookbookRun(spec.sections(rate: rate), plain[channel]))
                    if error > 1e-5 { problems.append("\(rate) Hz, \(spec), channel \(channel): \(error)") }
                }
                if rate == 48_000, spec.mid == EQSectionsTests.voice.mid { voiceAt48 = (played[0], plain[0]) }
            }
        }
        #expect(problems.isEmpty, "\(problems.count) renders off the cookbook: \(problems.prefix(3))")
        var near = EQSectionsTests.voice
        near.mid = (3_000, 21, 100)
        let gap = maxError(voiceAt48.played, cookbookRun(near.sections(rate: 48_000), voiceAt48.plain))
        #expect(gap > 1e-4, "the oracle with the mid at +2.1 dB is \(gap) from the Voice render")
        // (EQ, frequency, the peak gain in dB): the gain of a cookbook peak at its center.
        let peaks = [
            (Spec(low: (200, -90, 50)), 200.0, -9.0), (Spec(mid: (1_000, 60, 100)), 1_000, 6),
            (Spec(high: (8_000, 120, 300)), 8_000, 12),
        ]
        for (spec, frequency, gain) in peaks {
            let sine = (0..<72_000).map { Float(0.5 * sin(2 * Double.pi * frequency * Double($0) / 48_000)) }
            let package = try MixPackage()
            try package.addFile("s", channels: [sine])
            try package.addTrack("t1", clip: "A", file: "s", start: 0, offset: 0, length: 72_000)
            let played = try package.mix(0..<72_000, session: equalized(package.session, spec.eq(), tracks: ["t1"]))
            func rms(_ samples: ArraySlice<Float>) -> Double {
                (samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(samples.count)).squareRoot()
            }
            let heard = 20 * log10(rms(played[0][24_000..<72_000]) / rms(sine[24_000..<72_000]))
            #expect(abs(heard - gain) <= 0.05, "a sine at \(frequency) Hz gets \(heard) dB for \(gain) dB")
        }
    }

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
        /// The largest difference of `part` from `whole` at `start`, over both channels.
        func error(_ part: [[Float]], _ whole: [[Float]], at start: Int) -> Float {
            let count = part[0].count
            return max(
                maxError(part[0], Array(whole[0][start..<start + count])),
                maxError(part[1], Array(whole[1][start..<start + count])))
        }
        for track: TrackID in ["t1", "t2"] {
            func newReader() -> MixReader { MixReader(package: package.url, session: package.session, tracks: [track]) }
            let whole = try package.render(newReader(), 0..<Frames(length))
            let dry = try package.render(
                MixReader(package: package.url, session: plain, tracks: [track]), 0..<Frames(length))
            #expect(maxError(whole[0], dry[0]) > 1e-3, "\(track): the EQ plays")
            for (name, size, step) in patterns {
                let reader = newReader()
                var (start, largest) = (0, Float(0))
                while start + size <= length {
                    let part = try package.render(reader, Frames(start)..<Frames(start + size))
                    largest = max(largest, error(part, whole, at: start))
                    start += step
                }
                #expect(largest <= 1e-5, "\(track): \(name) chunks are \(largest) from one render")
            }
            let backward = newReader()
            var (start, largest) = (length - 4_801, Float(0))
            while start >= 0 {
                let part = try package.render(backward, Frames(start)..<Frames(start + 4_801))
                largest = max(largest, error(part, whole, at: start))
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

    /// C5 (b): after a hard clip end of an EQ-only track, the ring ends at L: some frame in
    /// [end, end + L - 1) is not 0, and each frame from end + L - 1 on is bit 0, also in the piece
    /// that holds the clip. A piece whose window [start - (L - 1), end) holds no clip reads nothing.
    @Test func theRingEndsAtTheKernelLength() throws {
        let zero = try #require(Gain(dB: 0))
        let envelope = try #require(GainEnvelope([.init(frame: 0, gain: zero)]))
        let package = try noisePackage(clip: 10_000..<50_000)
        try package.session.setEnvelopes(["A": envelope])
        package.session = equalized(package.session, try EQSectionsTests.voice.eq(), tracks: ["t1"])
        let (end, ring) = (50_000, cutLength(EQSectionsTests.voice, rate: 48_000))
        let mix = try package.mix(0..<Frames(end + 2 * ring + 4_800))
        for channel in 0..<2 {
            let rings = mix[channel][end..<(end + ring - 1)].contains { $0 != 0 }
            let (before, after) = (mix[channel][..<10_000], mix[channel][(end + ring - 1)...])
            let silent = before.allSatisfy { $0 == 0 } && after.allSatisfy { $0 == 0 }
            #expect(rings, "channel \(channel) rings in [end, end + L - 1), L \(ring)")
            #expect(silent, "channel \(channel) is bit 0 before the clip and from end + L - 1 on, L \(ring)")
        }
        #if DEBUG
            let reader = package.reader()
            let after = try package.render(reader, Frames(end + ring - 1)..<Frames(end + ring + 4_799))
            let zeros = after.allSatisfy { $0.allSatisfy { $0 == 0 } }
            #expect(reader.envelopeParts == 0 && zeros, "a window with no clip reads nothing and writes zeros")
            _ = try package.render(reader, Frames(end + ring - 2)..<Frames(end + ring + 4_798))
            #expect(reader.envelopeParts == 1, "a window with the last clip frame reads it")
        #endif
    }

    /// C6: a bypassed EQ and an EQ with each gain at 0 dB play the bits of the flat EQ, on a matched
    /// and on a plain track. Near input: a mid band at +0.1 dB plays on each.
    @Test func aFlatOrBypassedEQIsBitEqual() throws {
        let package = try MixReaderMatchTests.package(clip: 10_000..<70_000)
        try package.addFile("r", channels: [ramp(frames: 60_000)])
        try package.addTrack("t2", clip: "B", file: "r", start: 5_000, offset: 0, length: 60_000)
        let flat = try package.mix(0..<90_000)
        var bypassed = EQSectionsTests.voice
        bypassed.bypassed = true
        let zeroGains = Spec(low: (200, 0, 70), mid: (3_000, 0, 100), high: (10_000, 0, nil))
        for spec in [bypassed, zeroGains] {
            let session = equalized(package.session, try spec.eq(), tracks: ["t1", "t2"])
            let same = try package.mix(0..<90_000, session: session) == flat
            #expect(same, "\(spec) on a matched and a plain track")
        }
        let near = try Spec(mid: (1_000, 1, 100)).eq()
        for track: TrackID in ["t1", "t2"] {
            let session = equalized(package.session, near, tracks: [track])
            let differs = try package.mix(0..<90_000, session: session) != flat
            #expect(differs, "a mid band at +0.1 dB plays on \(track)")
        }
    }

    /// A chain with no stage left is no chain (decision 0086): in a 32 kHz session, an EQ-only track
    /// whose one band is at 16,000 Hz, over 0.45 x the rate, renders the bits of the plain mix, not
    /// 0. Near input: the band at 14,399 Hz plays.
    @Test func anEQWithNoSectionPlaysThePlainMix() throws {
        let package = try noisePackage(rate: 32_000, clip: 4_000..<40_000)
        let range = Frames(0)..<Frames(48_000)
        let plain = try package.mix(range)
        let over = equalized(package.session, try Spec(high: (16_000, 60, nil)).eq(), tracks: ["t1"])
        let played = try package.mix(range, session: over)
        #expect(played == plain, "an EQ with no section plays the plain mix")
        #expect(played[0].contains { $0 != 0 }, "the plain mix is not silence")
        let under = equalized(package.session, try Spec(high: (14_399, 60, nil)).eq(), tracks: ["t1"])
        #expect(try package.mix(range, session: under) != plain, "a band at 14,399 Hz plays")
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
        /// C9: the render designs nothing. The init designs the match and the EQ kernel; 10 renders
        /// design none; a new EQ value designs one; a crossfade back to the session before designs none.
        @Test func theRenderDesignsNothing() throws {
            let package = try MixReaderMatchTests.package(clip: 10_000..<70_000)
            let voice = equalized(package.session, TrackEQ.Preset.voice.eq, tracks: ["t1"])
            let warm = equalized(package.session, TrackEQ.Preset.warm.eq, tracks: ["t1"])
            let reader = MixReader(package: package.url, session: voice)
            let filter = try #require(reader.trackStage?.filter)
            #expect(filter.designs == 2, "the init designs the match and the EQ kernel")
            for start in stride(from: 0, to: 48_000, by: 4_800) {
                _ = try package.render(reader, Frames(start)..<Frames(start + 4_800))
            }
            #expect(filter.designs == 2, "10 renders design nothing")
            reader.session = warm
            #expect(filter.designs == 3, "a new EQ value designs one kernel")
            reader.session = voice
            _ = try package.render(reader, 9_600..<14_400)
            reader.session = warm
            #expect(filter.designs == 3, "a crossfade back to the session before designs nothing")
        }
    #endif
}
