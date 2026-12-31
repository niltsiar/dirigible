import Testing

@testable import DirigibleCore

/// The automatic crossfade at an edge of a recorded range (decision 0036, C13): `edgeCrossfade(after:in:)`.
extension CrossfadeTests {
    enum EdgeJoin: CaseIterable {
        case rate48000, rate44100, shortHandle, noHandle, fadeOut, fadeIn, gap, seamless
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
        case .gap: (b.start, expected) = (5_001, 0)
        case .seamless: (b.file, b.offset, expected) = ("fa", 5_000, 0)
        }
        for clip in [a, b] { try session.place(clip, on: "t1") }
        let length = session.edgeCrossfade(after: 0, in: session.tracks[0].clips)
        #expect(length == expected)
        if length != .zero { try session.setCrossfades(["A": length]) }
    }
}
