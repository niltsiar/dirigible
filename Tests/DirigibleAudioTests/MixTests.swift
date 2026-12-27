import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The session mix of decision 0016 (timeline-playback criteria 1 to 4): clips at their frames,
/// silence elsewhere. Tolerance: ± 1e-6 per sample with no gain (a 24-bit WAV read into float32
/// is exact).
struct MixTests {
    /// A mono track with one clip: file frames 500..<5300 at timeline 1000.
    func monoClip() throws -> (MixPackage, [Float]) {
        let package = try MixPackage()
        let samples = ramp(frames: 6000)
        try package.addFile("f1", channels: [samples])
        try package.addTrack("t1", clip: "c1", file: "f1", start: 1000, offset: 500, length: 4800)
        return (package, samples)
    }

    @Test func aMonoClipPlaysOnBothChannelsAtItsFrame() throws {
        let (package, samples) = try monoClip()
        let out = try package.mix(0..<6000)
        let clip = Array(samples[500..<5300])
        for channel in out {
            #expect(maxError(Array(channel[1000..<5800]), clip) <= 1e-6)
            #expect(channel[0..<1000].allSatisfy { $0 == 0 })
            #expect(channel[5800..<6000].allSatisfy { $0 == 0 })
        }
    }

    @Test func aRangeWithNoClipIsSilent() throws {
        let (package, _) = try monoClip()
        let out = try package.mix(6000..<9000)
        #expect(out.count == 2)
        #expect(out.allSatisfy { $0.count == 3000 && $0.allSatisfy { $0 == 0 } })
    }

    @Test func clipGainAndTrackGainMultiply() throws {
        let (package, samples) = try monoClip()
        let unity = try package.mix(1000..<5800)
        #expect(maxError(unity[0], Array(samples[500..<5300])) <= 1e-6, "0 dB gives 1.0 x")
        let half = try #require(Gain(dB: -6.0206))
        try package.session.setGain(half, track: "t1")
        try package.session.setGain(half, clip: "c1")
        let quarter = try package.mix(1000..<5800)
        for channel in quarter {
            #expect(maxError(channel, samples[500..<5300].map { $0 * 0.25 }) <= 1e-4, "-12.04 dB gives 0.25 x")
        }
    }

    @Test func missingMediaRendersSilenceAndKeepsOtherTracks() throws {
        let package = try MixPackage()
        let (gone, kept) = (ramp(frames: 3000), ramp(frames: 3000, channel: 1))
        try package.addFile("gone", channels: [gone])
        try package.addFile("kept", channels: [kept])
        try package.addTrack("t1", clip: "c1", file: "gone", start: 0, offset: 0, length: 3000)
        try package.addTrack("t2", clip: "c2", file: "kept", start: 0, offset: 0, length: 3000)
        try FileManager.default.removeItem(at: package.url.appending(path: "Clips/gone.wav"))
        let reader = package.reader()
        let out = try package.render(reader, 0..<3000)
        #expect(out.allSatisfy { maxError($0, kept) <= 1e-6 }, "only the kept track sounds")
        #expect(reader.faults == ["gone": .missing])
    }

    @Test func aShortFilePlaysItsRealFramesThenSilence() throws {
        let package = try MixPackage()
        let samples = ramp(frames: 6000)
        try package.addFile("f1", channels: [samples])
        try package.addTrack("t1", clip: "c1", file: "f1", start: 0, offset: 0, length: 6000)
        let real = try package.truncate("f1", toBytes: 9000)
        #expect(real > 0 && real < 3000)
        // Two chunks, as the Player reads: the second starts past the real end (probe E6c).
        let reader = package.reader()
        let first = try package.render(reader, 0..<3000)
        let second = try package.render(reader, 3000..<6000)
        let out = zip(first, second).map { $0 + $1 }
        for channel in out {
            #expect(maxError(Array(channel[0..<real]), Array(samples[0..<real])) <= 1e-6, "the real frames")
            #expect(channel[real...].allSatisfy { $0 == 0 }, "silence after the real frames")
        }
        #expect(reader.faults == ["f1": .short(Frames(real))])
    }

    /// The descriptors of this process whose path is in `folder`. `F_GETPATH` gives the real path
    /// (/private/var, not /var).
    func openDescriptors(in folder: URL) throws -> Int {
        let real = try #require(realpath(folder.path, nil))
        defer { free(real) }
        let prefix = String(cString: real) + "/"
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        return (0..<getdtablesize()).filter {
            fcntl($0, F_GETPATH, &buffer) == 0 && String(cString: &buffer).hasPrefix(prefix)
        }
        .count
    }

    /// 40 pool files, one clip each, 100 frames apart. The reader keeps at most 32 files open,
    /// and a file that it closed opens again with the same frames. Control: the first render
    /// opens each file (the ramp of file k is at frame 100 k). Found by the code gate.
    @Test func theReaderKeepsAtMost32FilesOpen() throws {
        let package = try MixPackage()
        for k in 0..<40 {
            try package.addFile(FileID("f\(k)"), channels: [ramp(frames: 100, channel: k)])
            try package.addTrack(
                TrackID("t\(k)"), clip: ClipID("c\(k)"), file: FileID("f\(k)"), start: Frames(100 * k), offset: 0,
                length: 100)
        }
        let expected = (0..<40).flatMap { ramp(frames: 100, channel: $0) }
        let reader = package.reader()
        // Control: the count sees a descriptor that a handle holds.
        let handle = try FileHandle(forReadingFrom: package.url.appending(path: "\(clipsFolderName)/f0.wav"))
        #expect(try openDescriptors(in: package.url) == 1)
        try handle.close()

        let first = try package.render(reader, 0..<4000)
        #expect(try openDescriptors(in: package.url) <= 32)
        let second = try package.render(reader, 0..<4000)

        for out in [first, second] {
            #expect(maxError(out[0], expected) <= 1e-6 && maxError(out[1], expected) <= 1e-6)
        }
        #expect(reader.faults == [:])
        #expect(try openDescriptors(in: package.url) <= 32)
    }

    // MARK: Fades (decision 0035)

    /// Fades C11: clip gain -6 dB, track gain +2 dB, and the fades multiply.
    @Test func fadeAndGainMultiply() throws {
        let package = try fadedPackage()
        try package.session.setGain(#require(Gain(dB: -6)), clip: "c1")
        try package.session.setGain(#require(Gain(dB: 2)), track: "t2")
        let out = try package.mix(0..<7000)
        let expected = try fadedMix(0..<7000, gain: pow(10, -4.0 / 20))
        for channel in out { #expect(maxError(channel, expected) <= 1e-6, "0.5 * fin * fout * 10^(-4/20)") }
    }

    /// Fades C14: the gain factors at the end of a clip of 2^30 + 7 frames, with no media, are within the
    /// B1 tolerance of `Fades.gain`.
    @Test func aFadeAtTheEndOfALongClipIsExact() throws {
        let length = Frames((1 << 30) + 7)
        let fades = try #require(Fades(fadeIn: 480, fadeOut: 48_000))
        // A part at the clip end, and one inside the fade-out: a Float start can round to the
        // right value at the end only.
        for from in [length - Frames(4800), length - Frames(30_001)] {
            var factors = [Float](repeating: 0, count: 4800)
            factors.withUnsafeMutableBufferPointer {
                gainFactors(fades, curves: .sine, length: length, from: from, gain: 1, into: $0)
            }
            let expected = (0..<4800).map { Float(fades.gain(at: from + Frames($0), length: length, curves: .sine)) }
            #expect(maxError(factors, expected) <= 1e-6, "the gain factors at the end of a long clip")
        }
    }

    /// The two copies of the curve (decisions 0035 and 0036): the vector `gainFactors` equals
    /// `Fades.gain` within the B1 tolerance across a whole clip with both fades, from the clip start
    /// and from a part start inside each fade, for each curve at each edge.
    @Test(arguments: [(Fades.Curve.sine, Fades.Curve.sine), (.linear, .linear), (.linear, .sine), (.sine, .linear)])
    func theGainFactorsEqualFadesGain(start: Fades.Curve, end: Fades.Curve) throws {
        let (fades, curves) = (try #require(Fades(fadeIn: 480, fadeOut: 960)), Fades.Curves(start: start, end: end))
        for (from, count) in [(0, 4800), (100, 700), (4000, 800)] {
            var factors = [Float](repeating: 0, count: count)
            factors.withUnsafeMutableBufferPointer {
                gainFactors(fades, curves: curves, length: 4800, from: Frames(from), gain: 0.5, into: $0)
            }
            let expected = (from..<from + count).map {
                Float(0.5 * fades.gain(at: Frames($0), length: 4800, curves: curves))
            }
            #expect(maxError(factors, expected) <= 1e-6, "\(curves): the gain factors from \(from) equal Fades.gain")
        }
        let half = start == .linear ? 0.5 : sin(Double.pi / 4)
        #expect(abs(fades.gain(at: 240, length: 4800, curves: curves) - half) <= 1e-12, "\(start): k = 240 of 480")
    }

    // MARK: Crossfades (decision 0036)

    /// A clip with a gain and both fades renders the same samples before a split, after two splits,
    /// and after a heal, over the clip and 1 s on each side. The clip count shows that the heal ran.
    @Test func aHealedClipSoundsTheSame() throws {
        let package = try MixPackage()
        try package.addFile("f1", channels: [ramp(frames: 40_000)])
        try package.addTrack("t1", clip: "c1", file: "f1", start: 48_000, offset: 1_000, length: 30_000)
        try package.session.setGain(#require(Gain(dB: -4.5)), clip: "c1")
        try package.session.setFades(["c1": #require(Fades(fadeIn: 480, fadeOut: 960))])
        let range: Range<Frames> = 0..<126_000
        let whole = try package.mix(range)
        try package.session.splitClips(at: [60_000, 70_000], on: ["t1"])
        #expect(package.session.track("t1")?.clips.count == 3)
        let split = try package.mix(range)

        try package.session.heal()

        #expect(package.session.track("t1")?.clips.count == 1)
        let healed = try package.mix(range)
        #expect(whole[0].contains { $0 != 0 }, "the fixture sounds")
        for channel in 0..<2 {
            #expect(maxError(split[channel], whole[channel]) <= 1e-6, "split, channel \(channel)")
            #expect(maxError(healed[channel], whole[channel]) <= 1e-6, "healed, channel \(channel)")
        }
    }
}
