import Foundation
import Testing

@testable import DirigibleCore

/// The link of a clip in each edit (decision 0090, C6). A wrong link makes a later swap move or lose audio.
struct PassageLinkTests: StereoClipSuite {
    /// The clip "A" of `session()`. Its first frame is frame 500 of the passage "p".
    static let linked = Clip(
        id: "A", file: "f", start: 10_000, offset: 20_000, length: 10_000,
        link: PassageLink(passage: "p", position: 500))

    /// The mono tracks "t" and "u", the files "f" and "g" of 100 000 frames, and `linked` on "t". It plays
    /// reading 2 of the passage "p".
    static func session() throws -> Session {
        var session = Session(sampleRate: 48_000)
        for id in ["f", "g"] as [FileID] {
            try session.addFile(AudioFile(id: id, path: "\(id).wav", layout: .mono, length: 100_000))
        }
        try session.addTrack("t", name: "Host", layout: .mono)
        try session.addTrack("u", name: "Guest", layout: .mono)
        try session.place(linked, on: "t")
        let old = Clip(id: "g", file: "g", start: 0, offset: 0, length: 10_500)
        let new = Clip(id: "A", file: "f", start: 0, offset: 19_500, length: 10_500)
        session.passages = [
            try Passage(
                id: "p", layout: .mono, playing: 2,
                readings: [
                    Reading(number: 1, length: 10_500, clips: [old]), Reading(number: 2, length: 10_500, clips: [new]),
                ], files: session.files)
        ]
        return session
    }

    /// The start and the position of each linked clip.
    static func places(_ session: Session) -> [[Frames]] {
        session.tracks.flatMap(\.clips).compactMap { clip in clip.link.map { [clip.start, $0.position] } }
    }

    enum Edit: CaseIterable { case cut, split, trim, trimToTheOutside, roll }

    /// Control: the position stays 500 in each clip.
    @Test(arguments: Edit.allCases) func eachEditThatMovesAClipStartMovesItsPosition(edit: Edit) throws {
        var session = try Self.session()
        let expected: [[Frames]]
        switch edit {
        case .cut:
            try session.clear(12_000..<13_000, on: ["t"])
            expected = [[10_000, 500], [13_000, 3_500]]
        case .split:
            try session.split("A", at: 14_000)
            expected = [[10_000, 500], [14_000, 4_500]]
        case .trim:
            try session.trim("A", to: 10_300..<20_000)
            expected = [[10_300, 800]]
        case .trimToTheOutside:
            try session.trim("A", to: 9_000..<20_000)
            expected = [[9_000, -500]]
        case .roll:
            try session.place(Clip(id: "X", file: "g", start: 5_000, offset: 50_000, length: 5_000), on: "t")
            try session.roll("X", by: 200)
            expected = [[10_200, 700]]
        }
        #expect(Self.places(session) == expected)
    }

    /// The clip start stays, and the frames at it change as after a ripple delete of the head. A passage with a part
    /// on another track has no range, so the ripple does not measure the positions again.
    @Test func aRippleTrimMovesThePositionAtTheStartEdgeOnly() throws {
        let cases: [(edge: Fades.Edge, delta: Frames, position: Frames)] = [
            (.start, 3, 503), (.start, -3, 497), (.end, -3, 500),
        ]
        for (edge, delta, position) in cases {
            var session = try Self.session()
            try session.move(session.split("A", at: 15_000), to: "u", start: 40_000)
            try session.rippleTrim("A", edge: edge, by: delta, on: ["t"], naming: [])
            #expect(Self.places(session) == [[10_000, position], [40_000, 5_500]], "\(edge) by \(delta)")
        }
    }

    enum Move: CaseIterable { case slip, effect, restore, nudge, closeGaps, drag }

    /// Control: a slip moves the position by the frames that the audio moved.
    @Test(arguments: Move.allCases) func anEditThatCutsNoFrameLeavesThePosition(move: Move) throws {
        var session = try Self.session()
        let start: Frames
        switch move {
        case .slip:
            try session.slip(["A"], by: 100)
            start = 10_000
        case .effect, .restore:
            let runs = try session.clipRuns(of: ["A"]).map {
                RenderedRun(run: $0, stem: "f NR", treatment: Treatment(.noise(.standard)), addedGain: .zero)
            }
            _ = try session.repoint(runs)
            if move == .restore { try session.restoreOriginals(["A"]) }
            start = 10_000
        case .nudge:
            try session.nudge(["A"], by: 700)
            start = 10_700
        case .closeGaps:
            try session.place(Clip(id: "X", file: "g", start: 5_000, offset: 0, length: 3_000), on: "t")
            try session.closeGaps(["X", "A"])
            start = 8_000
        case .drag:
            try session.move("A", to: "u", start: 30_000)
            start = 30_000
        }
        #expect(Self.places(session) == [[start, 500]])
    }

    /// The cut of the clip moves the position, and the lag of a piece does not. The head that a start under
    /// frame 0 cuts moves it too.
    @Test func aDriftCorrectionMovesThePositionByItsCutsOnly() throws {
        let files = ["f a", "f b"].map { DriftFile(stem: $0, length: 100_000, gain: .zero) }
        var pieces = try Self.session()
        let two = try #require(DriftLines(slope: 0, lags: [100, 200], cuts: [4_000]))
        try pieces.correctDrift("A", lines: two, files: files)
        #expect(Self.places(pieces) == [[10_100, 500], [14_200, 4_500]])

        var early = try Self.session()
        let one = try #require(DriftLines(slope: 0, lags: [-10_300], cuts: []))
        try early.correctDrift("A", lines: one, files: [files[0]])
        #expect(Self.places(early) == [[0, 800]])
    }

    enum Join: CaseIterable { case joined, otherPosition, otherPassage, onlyLeft, onlyRight }

    /// Each join is seamless, as after a swap back to reading 1. Control: with no rule, each one heals.
    @Test(arguments: Join.allCases) func aHealNeedsPositionsThatJoin(join: Join) throws {
        let left = PassageLink(passage: "p", position: 500)
        let links: [PassageLink?] =
            switch join {
            case .joined: [left, PassageLink(passage: "p", position: 5_500)]
            case .otherPosition: [left, PassageLink(passage: "p", position: 5_501)]
            case .otherPassage: [left, PassageLink(passage: "q", position: 5_500)]
            case .onlyLeft: [left, nil]
            case .onlyRight: [nil, left]
            }
        var session = try Self.session()
        try session.removeClips(["A"])
        try session.place(
            Clip(id: "A", file: "f", start: 10_000, offset: 20_000, length: 5_000, link: links[0]), on: "t")
        try session.place(
            Clip(id: "B", file: "f", start: 15_000, offset: 25_000, length: 5_000, link: links[1]), on: "t")
        try #require(session.tracks[0].clips.canHeal(after: 0))

        if join == .joined {
            try session.heal()
            #expect(Array(session.tracks[0].clips) == [Self.linked])
        } else {
            #expect(throws: SessionError.nothingToHeal) { try session.heal() }
        }
    }

    /// The two ways to copy timeline material: a range, and a clip set.
    enum Source: CaseIterable {
        case range, clips

        func excerpt(of session: Session) throws -> Excerpt {
            switch self {
            case .range: try session.excerpt(of: 10_000..<20_000, on: ["t"])
            case .clips: try session.excerpt(of: ["A"])
            }
        }
    }

    @Test(arguments: Source.allCases) func aCopyOfALinkedClipHasNoLink(source: Source) throws {
        var pasted = try Self.session()
        try pasted.paste(try source.excerpt(of: pasted), at: 40_000, on: ["t"])
        #expect(pasted.clip("A@40000") != nil && Self.places(pasted) == [[10_000, 500]])

        var doubled = try Self.session()
        switch source {
        case .range: try doubled.duplicate(10_000..<20_000, on: ["t"])
        case .clips: try doubled.duplicate(["A"])
        }
        #expect(doubled.clip("A@20000") != nil && Self.places(doubled) == [[10_000, 500]])
    }

    /// Control: a bin refuses the clip with `.linkedClip`.
    @Test(arguments: Source.allCases) func aLinkedClipGoesIntoABin(source: Source) throws {
        var session = try Self.session()
        let bin = try session.addBin(named: "Lines")
        try session.addItem(try source.excerpt(of: session), named: "Line", to: bin)
        let isEqual = try session.reopened() == session
        #expect(isEqual, "the session reads back equal")
    }

    /// Control: the clip links to a passage that the other session does not have, and the save throws.
    @Test(arguments: Source.allCases) func aLinkedClipGoesIntoAnotherSession(source: Source) throws {
        let record = AudioFile(id: "f", path: "f.wav", layout: .mono, length: 100_000)
        var other = Session(sampleRate: 48_000)
        try other.addFile(record)
        try other.addTrack("t", name: "Host", layout: .mono)
        try other.paste(try source.excerpt(of: Self.session()).mapped(to: ["f": record]), at: 0, on: ["t"])
        let isEqual = try other.reopened() == other
        #expect(isEqual, "the session reads back equal")
    }

    /// A mono file cannot be in a stereo passage.
    @Test func aSplitStereoClipHasNoLink() throws {
        var session = try session(clips: [])
        let clip = Clip(
            id: "A", file: "f", start: 0, offset: 0, length: 10_000, link: PassageLink(passage: "p", position: 0))
        try session.place(clip, on: "t")
        let pairs = try session.clipRuns(of: ["A"]).map { MonoPair(run: $0, leftStem: "f L", rightStem: "f R") }
        _ = try session.splitStereo(pairs, names: ("L", "R"))
        #expect(session.clip("A L") != nil && session.clip("A R") != nil && Self.places(session).isEmpty)
    }
}
