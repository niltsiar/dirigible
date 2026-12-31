import Testing

@testable import DirigibleCore

/// The automatic crossfade at an edge of a recorded range (decision 0036, C13): `edgeCrossfade(after:in:)`.
extension CrossfadeTests {
    enum EdgeJoin: CaseIterable {
        case rate48000, rate44100, shortHandle, noHandle, fadeOut, fadeIn, otherFades, gap, seamless
    }

    /// `setCrossfades` takes each length that is not 0. Control: 441 frames at 44.1 kHz are odd, so it throws.
    @Test(arguments: EdgeJoin.allCases) func anEdgeGetsTenMillisecondsOrLess(join: EdgeJoin) throws {
        var session = Session(sampleRate: join == .rate44100 ? 44_100 : 48_000)
        for id in ["fa", "fb"] as [FileID] {
            try session.addFile(AudioFile(id: id, path: "\(id).wav", layout: .mono, length: 10_000))
        }
        try session.addTrack("t1", name: "Host", layout: .mono)
        var a = Clip(id: "A", file: "fa", start: 1_000, offset: 1_000, length: 4_000)
        var b = Clip(id: "B", file: "fb", start: 5_000, offset: 1_000, length: 4_000)
        let expected: Frames
        switch join {
        case .rate48000: expected = 480
        case .rate44100: expected = 440
        case .shortHandle: (b.offset, expected) = (100, 200)
        case .noHandle: (b.offset, expected) = (0, 0)
        case .fadeOut: (a.fades, expected) = (Fades(fadeIn: 0, fadeOut: 300)!, 0)
        case .fadeIn: (b.fades, expected) = (Fades(fadeIn: 300, fadeOut: 0)!, 0)
        case .otherFades: (a.fades, expected) = (Fades(fadeIn: 4_000, fadeOut: 0)!, 0)
        case .gap: (b.start, expected) = (5_001, 0)
        case .seamless: (b.file, b.offset, expected) = ("fa", 5_000, 0)
        }
        for clip in [a, b] { try session.place(clip, on: "t1") }
        let length = session.edgeCrossfade(after: 0, in: session.tracks[0].clips)
        #expect(length == expected)
        if length != .zero { try session.setCrossfades(["A": length]) }
    }

    enum Short: CaseIterable { case neighbor, reading }

    /// The clip before the passage, or the clip of reading 1, has 300 frames and a fade of 200 at its other edge.
    /// Control: the crossfade has 480 frames, and the fade gets 60.
    @Test(arguments: Short.allCases) func aSwapLeavesTheFadeAtTheOtherEdge(short: Short) throws {
        var session = Session(sampleRate: 48_000)
        for id in ["f", "g", "h"] as [FileID] {
            try session.addFile(AudioFile(id: id, path: "\(id).wav", layout: .mono, length: 100_000))
        }
        try session.addTrack("t", name: "Host", layout: .mono)
        var neighbor = Clip(id: "X", file: "g", start: 9_700, offset: 1_000, length: 300)
        var old = Clip(id: "old", file: "h", start: 0, offset: 1_000, length: 10_000)
        switch short {
        case .neighbor: neighbor.fades = Fades(fadeIn: 200, fadeOut: 0)!
        case .reading:
            (neighbor.start, neighbor.length) = (5_000, 5_000)
            (old.length, old.fades) = (300, Fades(fadeIn: 0, fadeOut: 200)!)
        }
        let new = Clip(id: "A", file: "f", start: 0, offset: 1_000, length: 10_000)
        var take = new
        (take.start, take.link) = (10_000, PassageLink(passage: "p", position: 0))
        for clip in [neighbor, take] { try session.place(clip, on: "t") }
        session.passages = [
            try Passage(
                id: "p", layout: .mono, playing: 2,
                readings: [
                    Reading(number: 1, length: 10_000, clips: [old]), Reading(number: 2, length: 10_000, clips: [new]),
                ], files: session.files)
        ]

        try session.useReading(1, of: "p")
        #expect(session.tracks[0].clips.map(\.fades) == [neighbor.fades, old.fades])
        #expect(session.clip("X")?.clip.crossfades.end == 200)
        try session.useReading(2, of: "p")
        #expect(session.tracks[0].clips.map(\.fades) == [neighbor.fades, new.fades])
        #expect(session.passages[0].readings[0].clips == [old])
    }
}
