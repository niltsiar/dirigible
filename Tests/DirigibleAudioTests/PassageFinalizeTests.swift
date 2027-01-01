import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// The reading that the finalize of a take over a range keeps (decision 0090, C17). `PassageStoreTests` has the rule
/// after each edit.
struct PassageFinalizeTests {
    static let old = Clip(id: "old-t1", file: "old", start: 0, offset: 96_000, length: 96_000)

    static func readings(_ session: Session, _ passage: Int = 0) -> [Reading] {
        session.passages.indices.contains(passage) ? session.passages[passage].readings : []
    }

    @Test func aRangeTakeKeepsTheOldReading() throws {
        let fixture = try RangeTake()
        try fixture.segment(at: 0, seconds: 3)
        let finalized = try finalizeTake(of: fixture.package.read(), in: fixture.package.url).session
        try finalized.write(to: fixture.package.url)

        var session = try fixture.package.read()

        #expect(session == finalized)
        #expect(session.passages.map(\.id) == ["take-1-1"])
        #expect(session.passages.first?.playing == 2)
        #expect(Self.readings(session).map(\.number) == [1, 2])
        #expect(Self.readings(session).first?.clips == [Self.old])
        #expect(session.clip("take1-1-1")?.clip.link == PassageLink(passage: "take-1-1", position: 0))
        #expect(session.tracks.flatMap(\.clips).count { $0.link != nil } == 1)

        try session.useReading(1, of: "take-1-1")
        let lane = RangeTake.lane(session)
        #expect(lane.map(\.range) == [0..<96_000, 96_000..<192_000, 192_000..<480_000])
        #expect(lane.map(\.offset) == [0, 96_000, 192_000])
        #expect(lane.allSatisfy { $0.file == "old" })
    }

    @Test func aSecondTakeAddsAReadingToThePassage() throws {
        let fixture = try RangeTake()
        try fixture.segment(at: 0, seconds: 3)
        try fixture.next(2, after: finalizeTake(of: fixture.package.read(), in: fixture.package.url).session)
        try fixture.segment(take: 2, at: 0, seconds: 3)

        let session = try finalizeTake(of: fixture.package.read(), in: fixture.package.url).session

        #expect(session.passages.map(\.id) == ["take-1-1"])
        #expect(session.passages.first?.playing == 3)
        #expect(Self.readings(session).map(\.number) == [1, 2, 3])
        #expect(Self.readings(session).map { $0.clips.map(\.file) } == [["old"], ["take1-1-1"], ["take2-1-1"]])
    }

    enum Shape: String, CaseIterable, CustomTestStringConvertible {
        case hole, earlyStop, freeWithAGap, freeAfterTheEnd
        var testDescription: String { rawValue }
    }

    /// The list has the old audio under a hole between two segments and under the silence of a free take too.
    @Test(arguments: Shape.allCases) func theOldReadingHasAllTheAudioThatTheTakeReplaced(shape: Shape) throws {
        let isFree = shape == .freeWithAGap || shape == .freeAfterTheEnd
        let fixture = try RangeTake(range: isFree ? FinalizeRangeTests.free : RangeTake.range)
        let length: Frames
        switch shape {
        case .hole:
            try fixture.segment(at: 0, seconds: 0.5)
            try fixture.segment(2, at: 72_000, seconds: 2)
            length = 96_000
        case .earlyStop:
            try fixture.segment(at: 0, seconds: 1)
            length = 48_000
        case .freeWithAGap:
            try fixture.segment(at: 24_000, seconds: 0.5)
            try fixture.segment(2, at: 72_000, seconds: 2)
            length = 168_000
        case .freeAfterTheEnd:
            try fixture.segment(at: 144_000, seconds: 1)
            length = 192_000
        }

        let session = try finalizeTake(of: fixture.package.read(), in: fixture.package.url).session

        var old = Self.old
        if shape == .earlyStop { old.length = 48_000 }
        #expect(Self.readings(session).first?.clips == [old])
        #expect(Self.readings(session).map(\.length) == [old.length, length])
    }

    @Test func eachArmGetsItsOwnPassage() throws {
        let fixture = try RangeTake(tracks: ["t1", "t2"])
        for arm in 1...2 { try fixture.segment(arm: arm, at: 0, seconds: 3) }

        let session = try finalizeTake(of: fixture.package.read(), in: fixture.package.url).session

        #expect(session.passages.map(\.id) == ["take-1-1", "take-1-2"])
        #expect((0...1).map { Self.readings(session, $0).first?.clips.map(\.id) } == [["old-t1"], ["old-t2"]])
        #expect(session.clip("take1-1-1")?.clip.link?.passage == "take-1-1")
        #expect(session.clip("take1-2-1")?.clip.link?.passage == "take-1-2")
    }

    /// The passage has the highest number of the file format, or its new reading does not save. The take of 2 s is
    /// inside it, over 1 s.
    @Test(arguments: [true, false])
    func aFreeTakeWithNoNewReadingMakesThePassageLonger(isRefused: Bool) throws {
        let fixture = try RangeTake(pending: false)
        var session = try fixture.package.read()
        try RangeTake.addPassage(
            96_000..<240_000, playing: isRefused ? Reading.numbers.upperBound : 2, to: &session)
        try fixture.next(1, after: session, from: 120_000, over: Recording.Range(end: 168_000, length: .free))
        try fixture.segment(at: 0, seconds: 2)

        let take = try finalizeTake(of: fixture.package.read(), in: fixture.package.url)
        let bare = try #require(isRefused ? take : take.withoutNewReadings)

        #expect(bare.lostReadings == ["t1"])
        let lane = try #require(bare.session.track("t1")).clips
        #expect(
            lane.map(\.range) == [
                0..<96_000, 96_000..<120_000, 120_000..<216_000, 216_000..<288_000, 288_000..<528_000,
            ])
        #expect(lane.map(\.link?.position) == [nil, 0, nil, 120_000, nil])
        #expect(Self.readings(bare.session).map(\.length) == [144_000, 192_000])
    }

    /// The user deletes the old audio while the take records.
    @Test func aTakeOverAudioThatWentDuringTheTakeMakesNoPassage() throws {
        let fixture = try RangeTake()
        try fixture.edit { try $0.clear(96_000..<192_000, on: ["t1"]) }
        try fixture.segment(at: 0, seconds: 3)

        let session = try finalizeTake(of: fixture.package.read(), in: fixture.package.url).session

        #expect(session.passages.isEmpty)
        #expect(RangeTake.lane(session).count == 3)
    }
}
