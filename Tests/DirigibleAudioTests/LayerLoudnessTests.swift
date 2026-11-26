import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The clip measure and Auto Level hear the envelope and the ride of a clip at file frames, as the
/// mix plays them. "plain" is the reading of the same clip with no layer point, so the level of
/// the tone cancels. The expected offsets are those of a tone of constant power through the
/// BS.1770 blocks and gates.
struct LayerLoudnessTests {
    /// A layer with one point for each (file frame, dB) pair.
    static func layer(_ points: [(Frames, Double)]) throws -> GainEnvelope {
        var list: [GainEnvelope.Point] = []
        for (frame, dB) in points { list.append(.init(frame: frame, gain: try #require(Gain(dB: dB)))) }
        return try #require(GainEnvelope(list))
    }

    /// An envelope of 0 dB to file frame 359 999, +6 dB from file frame 360 000.
    static func lift() throws -> GainEnvelope { try layer([(359_999, 0), (360_000, 6)]) }

    /// File `f` of 20 s at -30 dBFS, and stereo track `t1` with clip `c1`: start 96 000, offset
    /// 240 000, length 480 000, gain +2 dB, and `envelope` and `ride`.
    static func package(envelope: GainEnvelope, ride: GainEnvelope = .empty) throws -> MixPackage {
        let package = try MixPackage()
        try package.addFile("f", channels: tone([(20, -30)]))
        try package.addTrack(
            "t1", layout: .stereo, clip: "c1", file: "f", start: 96_000, offset: 240_000, length: 480_000,
            envelope: envelope)
        try package.session.setGain(try #require(Gain(dB: 2)), clip: "c1")
        try package.session.setRides(["c1": ride])
        return package
    }

    /// The integrated loudness of `clip` without its gain.
    static func reading(_ clip: Clip, in session: Session, _ package: MixPackage) throws -> Double {
        try #require(try clipLoudness(clip, in: session, package: package.url).loudness.integrated).value
    }

    /// File `f` of `seconds` at `dBFS`, and stereo track `t1` with clip `c` of the whole file: gain 0
    /// and `envelope`.
    static func wholeClip(seconds: Int, dBFS: Double, envelope: GainEnvelope) throws -> MixPackage {
        let package = try MixPackage()
        try package.addFile("f", channels: tone([(Double(seconds), dBFS)]))
        try package.addTrack(
            "t1", layout: .stereo, clip: "c", file: "f", start: 0, offset: 0, length: Frames(seconds * 48_000),
            envelope: envelope)
        return package
    }

    /// The LUFS of a `.leveled` level. Records an issue and gives nil for another level.
    static func leveled(
        _ level: ClipLevel?, _ label: String, sourceLocation: SourceLocation = #_sourceLocation
    ) -> Double? {
        if case .leveled(let lufs, _) = level { return lufs.value }
        Issue.record("\(label): \(String(describing: level)), not leveled", sourceLocation: sourceLocation)
        return nil
    }

    /// The reading of clip `id` of `package` with no envelope point and no ride point.
    static func plain(_ id: ClipID, _ package: MixPackage) throws -> Double {
        var clip = try #require(package.session.clip(id)?.clip)
        (clip.envelope, clip.ride) = (.empty, .empty)
        return try reading(clip, in: package.session, package)
    }

    static func expectNear(
        _ value: Double, _ expected: Double, tolerance: Double, _ label: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let near = abs(value - expected) <= tolerance
        #expect(near, "\(label): \(value), not \(expected)", sourceLocation: sourceLocation)
    }

    /// Records an issue when clip `id` of `session` with its gain does not read `expected` LUFS.
    static func expectHeard(
        _ id: ClipID, in session: Session, _ package: MixPackage, _ expected: Double, _ label: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let clip = try #require(session.clip(id)?.clip)
        let heard = try clipLoudness(clip, in: session, package: package.url).loudness.withGain(clip.gain)
        expectLUFS(heard.integrated, expected, label, sourceLocation: sourceLocation)
    }

    /// A second Auto Level of `first` gives the same session and changes no clip.
    static func expectSecondLevelChangesNothing(
        _ clips: Set<ClipID>, _ mode: LevelMode, _ first: Session, _ package: MixPackage, _ label: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let (second, levels) = autoLevel(clips, mode, of: first, in: package.url)
        let same = second == first
        #expect(same, "\(label): the second level changed the session", sourceLocation: sourceLocation)
        let changed = LevelReport(levels, before: first).changed
        #expect(changed == 0, "\(label): changed count", sourceLocation: sourceLocation)
    }

    /// The offset is +5.13 LU. A read at timeline frames, at clip frames, or with the clip gain in
    /// the value gives another offset.
    @Test func clipMeasureHearsTheEnvelopeAtFileFrames() throws {
        let package = try Self.package(envelope: Self.lift())
        let clip = try #require(package.session.clip("c1")?.clip)
        let offset = try Self.reading(clip, in: package.session, package) - Self.plain("c1", package)
        Self.expectNear(offset, 5.13, tolerance: 0.05, "envelope offset from plain")
    }

    /// A ride of -3 dB alone, then with the envelope of the lift.
    @Test func clipMeasureAddsTheRide() throws {
        for (envelope, expected) in [(GainEnvelope.empty, -3.0), (try Self.lift(), 2.13)] {
            let package = try Self.package(envelope: envelope, ride: Self.layer([(0, -3)]))
            let clip = try #require(package.session.clip("c1")?.clip)
            let offset = try Self.reading(clip, in: package.session, package) - Self.plain("c1", package)
            Self.expectNear(offset, expected, tolerance: 0.05, "ride offset, envelope points \(envelope.points.count)")
        }
    }

    /// The clip with the lift and the ride, alone on its track, reads as the mix of its range.
    @Test func clipMeasureEqualsTheMixOfTheClipAlone() throws {
        let package = try Self.package(envelope: Self.lift(), ride: Self.layer([(0, -3)]))
        let clip = try #require(package.session.clip("c1")?.clip)
        let heard = try clipLoudness(clip, in: package.session, package: package.url).loudness.withGain(clip.gain)
        let mix = try measureMix(of: ["t1"], in: package.session, package: package.url, range: clip.range).measure
        let (clipValue, mixValue) = (try #require(heard.integrated).value, try #require(mix.integrated).value)
        Self.expectNear(clipValue, mixValue, tolerance: 0.01, "clip measure against the mix")
    }

    /// The clip with the lift gets the gain for its heard reading, not for its plain reading.
    @Test func autoLevelHearsALift() throws {
        let package = try Self.package(envelope: Self.lift())
        let plain = try Self.plain("c1", package)
        let first = autoLevel(["c1"], .eachClip, of: package.session, in: package.url).session
        AutoLevelTests.expectGain(first, "c1", -16 - plain - 5.13, "lifted clip")
        try Self.expectHeard("c1", in: first, package, -16, "lifted clip after the level")
        Self.expectSecondLevelChangesNothing(["c1"], .eachClip, first, package, "lifted clip")
    }

    /// Clip A is the clip with the lift, then clip B of a second file at -30 dBFS with no layer.
    /// The union of A with its envelope and B reads 4.889 LU over plain, so both gains are lower.
    @Test func autoLevelPerTrackHearsTheLayers() throws {
        let package = try Self.package(envelope: Self.lift())
        try package.addFile("g", channels: tone([(10, -30)]))
        try package.session.place(Clip(id: "B", file: "g", start: 576_000, offset: 0, length: 480_000), on: "t1")
        let plain = try Self.plain("c1", package)
        let first = autoLevel(["c1", "B"], .equallyPerTrack, of: package.session, in: package.url).session
        AutoLevelTests.expectGain(first, "c1", 2 - 16 - plain - 4.889, "per track A")
        AutoLevelTests.expectGain(first, "B", -16 - plain - 4.889, "per track B")
        Self.expectSecondLevelChangesNothing(["c1", "B"], .equallyPerTrack, first, package, "per track")
    }

    /// Two pieces of file `f` after a Level Over Time and a split share one ride, +4 dB on `p1`
    /// and -4 dB on `p2`. Each piece reads the target with its new gain.
    @Test func autoLevelLevelsTheRideOfEachPiece() throws {
        let package = try MixPackage()
        try package.addFile("f", channels: tone([(20, -30)]))
        try package.addTrack("t1", layout: .stereo, clip: "p1", file: "f", start: 0, offset: 0, length: 240_000)
        try package.session.place(
            Clip(id: "p2", file: "f", start: 240_000, offset: 240_000, length: 240_000), on: "t1")
        let ride = try Self.layer([(239_999, 4), (240_000, -4)])
        try package.session.setRides(["p1": ride, "p2": ride])
        let plain = try Self.plain("p1", package)
        let first = autoLevel(["p1", "p2"], .eachClip, of: package.session, in: package.url).session
        AutoLevelTests.expectGain(first, "p1", -16 - plain - 4, "piece 1")
        AutoLevelTests.expectGain(first, "p2", -16 - plain + 4, "piece 2")
        try Self.expectHeard("p1", in: first, package, -16, "piece 1 after the level")
        try Self.expectHeard("p2", in: first, package, -16, "piece 2 after the level")
    }

    /// A duck of -16 dB on the last 48 s of a 60 s clip at -24 dBFS, and the clip with the lift cut
    /// to -96 dB. Each gets the gain of the clip with no envelope, and the duck clip reports the
    /// reading that was levelled. The cut clip is levelled, not `.noMeasurement`.
    @Test func autoLevelKeepsADuckAsACut() throws {
        let ducked = try Self.wholeClip(seconds: 60, dBFS: -24, envelope: Self.layer([(575_999, 0), (576_000, -16)]))
        let plain = try Self.plain("c", ducked)
        let (first, levels) = autoLevel(["c"], .eachClip, of: ducked.session, in: ducked.url)
        AutoLevelTests.expectGain(first, "c", -16 - plain, "ducked clip")
        if let reading = Self.leveled(levels["c"], "ducked clip") {
            Self.expectNear(reading, plain, tolerance: 0.1, "ducked clip, the levelled reading")
        }
        Self.expectSecondLevelChangesNothing(["c"], .eachClip, first, ducked, "ducked clip")

        let cut = try Self.package(envelope: Self.layer([(0, -96)]))
        let cutPlain = try Self.plain("c1", cut)
        let (session, cutLevels) = autoLevel(["c1"], .eachClip, of: cut.session, in: cut.url)
        _ = Self.leveled(cutLevels["c1"], "clip cut to -96 dB")
        AutoLevelTests.expectGain(session, "c1", -16 - cutPlain, "clip cut to -96 dB")
    }

    /// On track `t1`, clip `c` of a file at -30 dBFS lifted +6 dB, then clip B of a second file at
    /// -30 dBFS ducked -6 dB. `.equallyPerTrack` gives the delta of the same track with no duck on
    /// B: a duck on one clip never changes the gain of another clip.
    @Test func autoLevelPerTrackKeepsADuckInItsClip() throws {
        var deltas: [Double] = []
        for duck in [try Self.layer([(0, -6)]), GainEnvelope.empty] {
            let package = try Self.wholeClip(seconds: 10, dBFS: -30, envelope: Self.layer([(0, 6)]))
            try package.addFile("g", channels: tone([(10, -30)]))
            try package.session.place(
                Clip(id: "B", file: "g", start: 480_000, offset: 0, length: 480_000, envelope: duck), on: "t1")
            let plain = try Self.plain("c", package)
            let first = autoLevel(["c", "B"], .equallyPerTrack, of: package.session, in: package.url).session
            let label = "duck points \(duck.points.count)"
            AutoLevelTests.expectGain(first, "c", -16 - plain - 3.96, "A, \(label)")
            AutoLevelTests.expectGain(first, "B", -16 - plain - 3.96, "B, \(label)")
            deltas.append(try #require(first.clip("B")?.clip.gain.dB))
        }
        Self.expectNear(deltas[0], deltas[1], tolerance: 0.1, "delta with the duck on B against no duck")
    }

    /// A whole-clip envelope cut of -6 dB stays. The gain is -16 minus plain, the levelled reading
    /// is plain, and the clip reads -22 LUFS after the level.
    @Test func autoLevelKeepsAWholeClipCut() throws {
        let package = try Self.wholeClip(seconds: 10, dBFS: -24, envelope: Self.layer([(0, -6)]))
        let plain = try Self.plain("c", package)
        let (first, levels) = autoLevel(["c"], .eachClip, of: package.session, in: package.url)
        AutoLevelTests.expectGain(first, "c", -16 - plain, "cut clip")
        if let reading = Self.leveled(levels["c"], "cut clip") {
            Self.expectNear(reading, plain, tolerance: 0.1, "cut clip, the levelled reading")
        }
        try Self.expectHeard("c", in: first, package, -22, "cut clip after the level")
    }

    /// A whole-clip envelope cut of -6 dB and a ride of -3 dB. The ridden reading is plain minus 3,
    /// so the gain is -16 minus plain plus 3: the ride is levelled and the cut stays.
    @Test func autoLevelLevelsTheRideUnderACut() throws {
        let package = try Self.wholeClip(seconds: 10, dBFS: -24, envelope: Self.layer([(0, -6)]))
        try package.session.setRides(["c": Self.layer([(0, -3)])])
        let plain = try Self.plain("c", package)
        let (first, levels) = autoLevel(["c"], .eachClip, of: package.session, in: package.url)
        AutoLevelTests.expectGain(first, "c", -16 - plain + 3, "cut and ridden clip")
        if let reading = Self.leveled(levels["c"], "cut and ridden clip") {
            Self.expectNear(reading, plain - 3, tolerance: 0.1, "cut and ridden clip, the levelled reading")
        }
        try Self.expectHeard("c", in: first, package, -22, "cut and ridden clip after the level")
    }
}
