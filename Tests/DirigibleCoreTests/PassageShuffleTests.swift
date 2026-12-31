import Foundation
import Testing

@testable import DirigibleCore

/// A shuffle of a clip in a passage (decision 0090, C6 and C18). It is two ripples, and it only moves the clip. The
/// session is that of `ReadingUseTests`.
struct PassageShuffleTests {
    enum Shuffle: CaseIterable {
        case firstPartLast, firstPartBetween, wholeToStart, wholeToOtherTrack

        /// The linked clips and the range of the passage after the shuffle.
        var result: (linked: [[Frames]], range: Range<Frames>) {
            switch self {
            case .firstPartLast: ([[100, 107, 3], [107, 110, 0]], 100..<110)
            case .firstPartBetween: ([[100, 103, 3], [103, 106, 0], [106, 110, 6]], 100..<110)
            case .wholeToStart: ([[0, 10, 0]], 0..<10)
            case .wholeToOtherTrack: ([[200, 210, 0]], 200..<210)
            }
        }

        func apply(to session: inout Session) throws {
            switch self {
            case .firstPartLast:
                try session.split("A", at: 103)
                try session.shuffle("A", to: "t", start: 107)
            case .firstPartBetween:
                try session.splitClips(at: [103, 106], on: ["t"])
                try session.shuffle("A", to: "t", start: 103)
            case .wholeToStart: try session.shuffle("A", to: "t", start: 0)
            case .wholeToOtherTrack: try session.shuffle("A", to: "u", start: 200)
            }
        }
    }

    /// The two fixed orders of the model with a shuffle, a part between two parts, and another track. Controls: the
    /// close or the drop changes the passage, and the close removes a passage with no clip.
    @Test(arguments: Shuffle.allCases) func aShuffleKeepsThePassageOfItsClip(shuffle: Shuffle) throws {
        var session = try ReadingUseTests.session()
        let passages = session.passages
        try shuffle.apply(to: &session)
        let shuffled = session
        let (linked, range) = shuffle.result
        #expect(PassageRippleTests.linked(session) == linked)
        #expect(session.passages == passages)
        #expect(try session.swapRange(of: "p").range.full == range)
        _ = try session.checkedData()

        let use = try session.useReading(1, of: "p")
        #expect(use == ReadingUse(coveredAtStart: 0, coveredAtEnd: 0, moved: 0))
        let start = range.lowerBound.count
        #expect(
            ReadingUseTests.sound(session.tracks.flatMap(\.clips).filter { $0.link != nil })
                == (0..<10).map { "\(start + $0) h \(20 + $0)" }, "reading 1")

        try session.useReading(2, of: "p")
        #expect(ReadingUseTests.unlinked(session) == ReadingUseTests.unlinked(shuffled))
        #expect(session.markers == shuffled.markers)
    }

    /// Control: a shuffle keeps each passage.
    @Test func aPlainClipChangesThePassageThatItComesIntoAndLeaves() throws {
        var session = try ReadingUseTests.session()
        try session.place(Clip(id: "Z", file: "g", start: 0, offset: 200, length: 4), on: "u")

        try session.shuffle("Z", to: "t", start: 105)
        #expect(PassageRippleTests.linked(session) == [[100, 105, 0], [109, 114, 9]])
        let longer = try PassageRippleTests.listed(session)
        #expect(PassageRippleTests.parts(longer) == [[0, 500, 5], [9, 505, 5]])
        #expect(longer.length == 14)

        try session.shuffle("Z", to: "u", start: 0)
        #expect(PassageRippleTests.linked(session) == [[100, 105, 0], [105, 110, 5]])
        let shorter = try PassageRippleTests.listed(session)
        #expect(PassageRippleTests.parts(shorter) == [[0, 500, 5], [5, 505, 5]])
        #expect(shorter.length == 10)
    }

    /// The file frame and the position of each frame of the reading that plays.
    static func places(_ session: Session) -> [String] {
        var places: [String] = []
        for clip in session.tracks.flatMap(\.clips) {
            guard let link = clip.link else { continue }
            places += (0..<clip.length.count).map { "\(clip.offset.count + $0) \(link.position.count + $0)" }
        }
        return places.sorted()
    }

    /// A drop can also split another part of the passage.
    @Test func aShuffleKeepsThePassageAfterRandomEdits() throws {
        var random = SplitMix(seed: 137)
        var (withMoreParts, withASplit) = (0, 0)
        for step in 0..<1_000 {
            var session = try ReadingUseTests.session()
            try session.split("A", at: Frames(Int.random(in: 101...109, using: &random)))
            for _ in 0..<Int.random(in: 0...4, using: &random) {
                ReadingUseTests.randomEdit(&session, using: &random)
            }
            let before = session
            let parts = session.tracks.flatMap(\.clips).filter { $0.link != nil }
            guard let clip = parts.randomElement(using: &random) else { continue }
            let track: TrackID = Bool.random(using: &random) ? "t" : "u"
            let start = Frames(Int.random(in: 90...120, using: &random))
            try session.shuffle(clip.id, to: track, start: start)
            let isKept = Self.places(session) == Self.places(before) && session.passages == before.passages
            try #require(isKept, "case \(step)")
            if parts.count > 1 { withMoreParts += 1 }
            if PassageRippleTests.linked(session).count > parts.count { withASplit += 1 }
        }
        #expect(withMoreParts >= 100 && withASplit >= 20, "\(withMoreParts) with more parts, \(withASplit) split")
    }
}
