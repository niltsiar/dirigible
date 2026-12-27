import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The gain envelope in the mix (decision 0060, C5 and C8).
extension MixTests {
    /// The gain in dB of `points` at the file frame `frame`, in Double: linear between two points,
    /// held outside them, 0 with no point.
    static func decibels(_ points: [GainEnvelope.Point], at frame: Int) -> Double {
        guard let first = points.first, let last = points.last else { return 0 }
        if frame <= first.frame.count { return first.gain.dB }
        if frame >= last.frame.count { return last.gain.dB }
        let right = points.firstIndex { $0.frame.count > frame }!
        let (a, b) = (points[right - 1], points[right])
        return a.gain.dB + (b.gain.dB - a.gain.dB) * Double(frame - a.frame.count) / Double((b.frame - a.frame).count)
    }

    /// The envelope of `points`, each a file frame and a gain in dB.
    static func envelope(_ points: [(Int, Double)]) throws -> GainEnvelope {
        var list: [GainEnvelope.Point] = []
        for (frame, dB) in points {
            list.append(GainEnvelope.Point(frame: Frames(frame), gain: try #require(Gain(dB: dB))))
        }
        return try #require(GainEnvelope(list))
    }

    /// The crossfade fixture of `crossfadedPackage` with an envelope, a gain, and an outer fade on A
    /// and B: A alone on the left channel, B alone on the right channel, each a DC 1 signal, so a
    /// channel is the gain of its clip at each frame.
    static func envelopedPackage(
        envelopes: (GainEnvelope, GainEnvelope), gains: (Gain, Gain), fades: (Int, Int), crossfade: Int, track: Gain
    ) throws -> MixPackage {
        let package = try MixPackage()
        let (one, zero) = ([Float](repeating: 1, count: 30_000), [Float](repeating: 0, count: 30_000))
        try package.addFile("left", channels: [one, zero])
        try package.addFile("right", channels: [zero, one])
        try package.session.addTrack("t1", name: "t1", layout: .stereo)
        try package.session.place(
            Clip(
                id: "A", file: "left", start: 1_000, offset: 5_000, length: 10_000, gain: gains.0,
                fades: #require(Fades(fadeIn: Frames(fades.0), fadeOut: 0)), envelope: envelopes.0), on: "t1")
        try package.session.place(
            Clip(
                id: "B", file: "right", start: 11_000, offset: 5_000, length: 10_000, gain: gains.1,
                fades: #require(Fades(fadeIn: 0, fadeOut: Frames(fades.1))), envelope: envelopes.1), on: "t1")
        try package.session.setCrossfades(["A": Frames(crossfade)])
        try package.session.setGain(track, track: "t1")
        return package
    }

    /// The expected mix of `range` in Double: each sounding clip of t1 on its channel, the clip and
    /// track gain times `Fades.gain` times 10^(dB/20) of its envelope plus its ride at the file frame.
    static func envelopedMix(_ session: Session, _ range: Range<Int>) throws -> [[Double]] {
        let track = try #require(session.track("t1"))
        let sounding = track.clips.sounding(in: Frames(range.lowerBound)..<Frames(range.upperBound))
        return try ["A", "B"].map { id in
            let edges = try #require(sounding.first { $0.clip.id == ClipID(id) })
            let clip = edges.clip
            return range.map { t in
                guard clip.range.contains(Frames(t)) else { return 0 }
                let k = t - clip.start.count
                let file = clip.offset.count + k
                let dB =
                    clip.gain.dB + track.gain.dB + decibels(clip.envelope.points, at: file)
                    + decibels(clip.ride.points, at: file)
                return pow(10, dB / 20) * clip.fades.gain(at: Frames(k), length: clip.length, curves: edges.curves)
            }
        }
    }

    /// The mix of `range` from one reader in parts of seeded sizes, and the frames 1,000 ..< 20,200
    /// from the offline Player.
    static func partsAndPlay(
        _ package: MixPackage, _ range: Range<Int>, using random: inout SeededGenerator
    ) async throws -> (parts: [[Float]], played: [[Float]]) {
        let reader = package.reader()
        var parts: [[Float]] = [[], []]
        var start = range.lowerBound
        while start < range.upperBound {
            let end = min(range.upperBound, start + .random(in: 1...6_000, using: &random))
            let part = try package.render(reader, Frames(start)..<Frames(end))
            for channel in 0..<2 { parts[channel] += part[channel] }
            start = end
        }
        let url = package.url
        let player = Player(package: { url }, output: .offline, session: package.session)
        await player.apply(.play(from: 1_000, shuttle: Shuttle(direction: .forward, rate: .one)), number: 1)
        return (parts, await player.renderOffline(frames: 19_200))
    }

    #if DEBUG
    #endif
}
