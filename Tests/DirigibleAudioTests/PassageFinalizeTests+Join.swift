import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// One take over more than one passage (decision 0090, C17). `PassageStoreTests` has the rule.
extension PassageFinalizeTests {
    /// The user records two sentences again, and then the paragraph.
    @Test func aTakeOverTwoPassagesKeepsEachReading() throws {
        let fixture = try RangeTake()
        try fixture.segment(at: 0, seconds: 2)
        let sentences: [(start: Frames, end: Frames, seconds: Double)] = [
            (240_000, 336_000, 2), (48_000, 384_000, 7),
        ]
        for (index, next) in sentences.enumerated() {
            try fixture.next(
                index + 2, after: finalizeTake(of: fixture.package.read(), in: fixture.package.url).session,
                from: next.start,
                over: Recording.Range(end: next.end, length: .fixed))
            try fixture.segment(take: index + 2, at: 0, seconds: next.seconds)
        }
        #expect(try fixture.package.read().passages.map(\.id) == ["take-1-1", "take-2-1"])

        let session = try finalizeTake(of: fixture.package.read(), in: fixture.package.url).session

        #expect(session.passages.map(\.id) == ["take-1-1"])
        #expect(session.passages.first?.playing == 5)
        #expect(Self.readings(session).map(\.number) == [1, 2, 3, 5])
        #expect(Self.readings(session).allSatisfy { $0.length == 336_000 })
        #expect(
            Self.readings(session).map { $0.clips.map(\.file) } == [
                ["old", "old", "old", "take2-1-1", "old"], ["old", "take1-1-1", "old", "take2-1-1", "old"],
                ["old", "take1-1-1", "old", "old", "old"], ["take3-1-1"],
            ])
    }
}
