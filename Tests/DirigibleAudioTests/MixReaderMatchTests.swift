import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// Criteria C2 to C4, C19, and C26 of decision 0074 (D1, D2): the match stage of a track in
/// `MixReader`. The oracle filters the unmatched render of the track over the range plus the
/// context with one `MatchFilter` call, then gates it, so a render that fits the span of its reader
/// gives the oracle bit for bit.
struct MixReaderMatchTests {
    static let context = 8_192
    static let rampLength = 768
    static let tilt = ThirdOctave.Gains(decibels: (0..<25).map { -12 + Double($0) })!
    static let curves = [tilt] + [mirrorTilt, peakAt1k, notchAt80].map { ThirdOctave.Gains(decibels: $0)! }

    /// A match at amount 100 with flat target powers.
    static func match(_ curve: ThirdOctave.Gains = tilt) throws -> VoiceMatch {
        try VoiceMatch(
            amount: #require(VoiceMatch.Amount(100)), isBypassed: false, reference: "Host 01", curve: curve.decibels,
            targetPowers: [Double](repeating: 1, count: 25))
    }

    /// Noise from -0.5 to 0.5, each value a multiple of 2^-23, so a 24-bit WAV holds it exactly.
    static func noise(_ frames: Int, seed: UInt64 = 1) -> [Float] {
        var state = seed
        return (0..<frames).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Float(Int(state >> 41) - 4_194_304) / 8_388_608
        }
    }

    /// The gate of D2 at a frame `distance` frames outside an edge with ramp `length`.
    static func gate(_ distance: Int, _ length: Int = rampLength) -> Float {
        distance <= 0
            ? 1 : distance < length ? Float(0.5 * (1 + cos(Double.pi * Double(distance) / Double(length)))) : 0
    }

    /// The ungated stage output of track `track` over `range`: its unmatched render over the range
    /// plus the context, zeros before frame 0, through one filter call.
    static func ungated(_ package: MixPackage, _ track: TrackID, _ range: Range<Int>) throws -> [[Float]] {
        var session = package.session
        try session.removeMatch(tracks: [track])
        let match = try #require(package.session.tracks.first { $0.id == track }?.match)
        let gains = match.gains(at: match.amount)
        let low = max(0, range.lowerBound - context)
        let plain = try package.render(
            MixReader(package: package.url, session: session, tracks: [track]),
            Frames(low)..<Frames(range.upperBound + context))
        let filter = MatchFilter(sampleRate: package.session.sampleRate)
        let kernel = filter.kernel(gains)
        return plain.map { channel in
            let input = [Float](repeating: 0, count: low - (range.lowerBound - context)) + channel
            var output = [Float](repeating: 0, count: range.count)
            input.withUnsafeBufferPointer { input in
                output.withUnsafeMutableBufferPointer { filter.filter(input, through: kernel, into: $0) }
            }
            return output
        }
    }

    /// A package with one stereo noise file of 120,000 frames and track t1 with clip A on it.
    static func package(clip range: Range<Int>, curve: ThirdOctave.Gains = tilt) throws -> MixPackage {
        let package = try MixPackage()
        try package.addFile("n", channels: [noise(120_000, seed: 1), noise(120_000, seed: 2)])
        try package.addTrack(
            "t1", layout: .stereo, clip: "A", file: "n", start: Frames(range.lowerBound), offset: 0,
            length: Frames(range.count))
        try package.session.setMatch(["t1": match(curve)])
        return package
    }

    @Test func oneOutputForEachReadPattern() throws {
        let package = try MixPackage()
        try package.addFile("n", channels: [Self.noise(600_000, seed: 1), Self.noise(600_000, seed: 2)])
        try package.addTrack("t1", layout: .stereo, clip: "A", file: "n", start: 24_000, offset: 0, length: 226_000)
        try package.session.place(Clip(id: "B", file: "n", start: 260_000, offset: 300_000, length: 260_000), on: "t1")
        try package.session.setMatch(["t1": Self.match()])
        let whole = try package.mix(0..<480_000)
        let ungated = try Self.ungated(package, "t1", 0..<480_000)
        let gates = (0..<480_000).map { t in
            max(Self.gate(max(24_000 - t, t - 250_000 + 1)), Self.gate(max(260_000 - t, t - 520_000 + 1)))
        }
        for channel in 0..<2 {
            let expected = zip(ungated[channel], gates).map { $0 * $1 }
            #expect(maxError(whole[channel], expected) <= 1e-5, "one call against the oracle, channel \(channel)")
        }
        #expect(whole[0][100_000] != 0)
        for (size, step) in [(4_800, 4_800), (4_801, 4_799), (48_000, 48_000)] {
            let reader = package.reader()
            var (start, error) = (0, Float(0))
            while start + size <= 480_000 {
                let part = try package.render(reader, Frames(start)..<Frames(start + size))
                for channel in 0..<2 {
                    error = largerError(error, maxError(part[channel], Array(whole[channel][start..<start + size])))
                }
                start += step
            }
            #expect(error <= 1e-5, "chunks of \(size) every \(step) frames")
        }
        let reader = package.reader()
        for start in stride(from: 0, to: 480_000, by: 48_000) {
            let range = Frames(start)..<Frames(start + 4_800)
            let (first, again) = try (package.render(reader, range), package.render(reader, range))
            #expect(first == again, "the crossfade read again at \(start)")
            #expect(maxError(first[0], Array(whole[0][start..<start + 4_800])) <= 1e-5)
        }
    }

    @Test func bypassIsBitEqual() throws {
        let package = try Self.package(clip: 10_000..<70_000)
        var plain = package.session
        try plain.removeMatch(tracks: ["t1"])
        try package.session.setMatchBypassed(true, tracks: ["t1"])
        #expect(try package.mix(0..<90_000) == package.mix(0..<90_000, session: plain))
    }

    @Test func gateFollowsTheEdgeFade() throws {
        let package = try Self.package(clip: 20_000..<50_000)
        try package.session.setFades(["A": #require(Fades(fadeIn: 1_920, fadeOut: 1_200))])
        let mix = try package.mix(0..<60_000)
        let ungated = try Self.ungated(package, "t1", 0..<60_000)
        var (start, end) = (Float(0), Float(0))
        for distance in 1..<2_400 {
            let (before, after) = (20_000 - distance, 50_000 - 1 + distance)
            start = largerError(start, abs(mix[0][before] - ungated[0][before] * Self.gate(distance, 1_920)))
            end = largerError(end, abs(mix[0][after] - ungated[0][after] * Self.gate(distance, 1_200)))
        }
        #expect(start <= 1e-7, "the ramp of the 40 ms fade-in")
        #expect(end <= 1e-7, "the ramp of the 25 ms fade-out")
        #expect(abs(mix[0][20_000 - 1_000]) > 0, "a frame past 16 ms outside the faded start")
    }

    /// Clips that touch make one extent; a gap shorter than two ramps takes the larger ramp.
    @Test func touchingClipsMakeOneExtent() throws {
        let package = try Self.package(clip: 10_000..<20_000)
        try package.addFile("m", channels: [Self.noise(40_000, seed: 5), Self.noise(40_000, seed: 6)])
        try package.session.place(Clip(id: "B", file: "m", start: 20_000, offset: 0, length: 10_000), on: "t1")
        try package.session.place(Clip(id: "C", file: "m", start: 31_000, offset: 20_000, length: 10_000), on: "t1")
        let mix = try package.mix(0..<50_000)
        let ungated = try Self.ungated(package, "t1", 0..<50_000)
        #expect(Array(mix[0][10_000..<30_000]) == Array(ungated[0][10_000..<30_000]))
        let gap = (30_000..<31_000).map { frame in
            abs(mix[0][frame] - ungated[0][frame] * max(Self.gate(frame - 30_000 + 1), Self.gate(31_000 - frame)))
        }
        #expect(gap.largestError()! <= 1e-7, "the gap of 1,000 frames takes the larger ramp")
    }
}
