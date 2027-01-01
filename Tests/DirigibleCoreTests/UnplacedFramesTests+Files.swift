import Testing

@testable import DirigibleCore

/// A ripple trim of a clip whose listed frames are of another file.
extension UnplacedFramesTests {
    /// Reading 1 has 2 frames of "h" and 8 of "g", and its first 3 frames are unplaced. The clip of "g" gets 2 frames,
    /// and one of them is in the list. The two files have the same frame numbers. Control: no look at the file.
    @Test func aListedFrameOfAnotherFileStays() throws {
        let parts = [
            Clip(id: "old", file: "h", start: 0, offset: 20, length: 2),
            Clip(id: "other", file: "g", start: 2, offset: 22, length: 8),
        ]
        var session = try ReadingUseTests.session(old: parts)
        try Self.cover(100..<103, in: &session)
        try session.useReading(1, of: "p")
        try session.removeClips(["Z"])
        let clip = try #require(ReadingUseTests.clips(session, linked: true).first)

        try session.rippleTrim(clip.id, edge: .start, by: -2, on: ["t", "u"], naming: [])
        #expect(Self.counts(session) == [3, 0])
        #expect(PassageRippleTests.linked(session) == [[103, 112, 3]])
        #expect(try PassageRippleTests.parts(PassageRippleTests.listed(session)) == [[0, 20, 2], [3, 21, 9]])
    }

    /// The effect file starts at the frame 1 023 of "h", so the frame 2 020 of "h" is its frame 997. Controls: no look
    /// at the root file, and no look at the start of the effect file in it.
    @Test func aRippleTrimOfAClipWithAnEffectTakesItsListedFrames() throws {
        var old = ReadingUseTests.old
        old.offset = 2_020
        var session = try ReadingUseTests.session(old: [old])
        try Self.cover(100..<103, in: &session)
        try session.useReading(1, of: "p")
        try session.removeClips(["Z"])
        let clip = try #require(ReadingUseTests.clips(session, linked: true).first)
        let runs = try session.clipRuns(of: [clip.id]).map {
            RenderedRun(run: $0, stem: "h NR", treatment: Treatment(.noise(.standard)), addedGain: .zero)
        }
        _ = try session.repoint(runs)

        try session.rippleTrim(clip.id, edge: .start, by: -2, on: ["t", "u"], naming: [])
        let reading = try PassageRippleTests.listed(session)
        #expect(Self.counts(session) == [3, 0])
        #expect(PassageRippleTests.linked(session) == [[103, 112, 3]])
        #expect(PassageRippleTests.parts(reading) == [[2, 2_020, 1], [3, 998, 9]])
        #expect(reading.clips.map(\.file) == ["h", "h NR"])
    }
}
