import Foundation
import Testing

@testable import DirigibleCore

/// The range of a passage on the timeline (decision 0090, C18 and C19). A swap moves the later audio by this range,
/// so a wrong range moves or loses the audio of other clips.
struct PassageRangeTests {
    /// Reading 2 of the passage "p" plays. It has 10 frames and starts at 100 on "t", and the clip "A" holds the
    /// first `sounding` ones. The clips "X" and "Y" touch its two ends. Reading 1 has another length.
    static func session(sounding: Frames = 10) throws -> Session {
        var session = Session(sampleRate: 48_000)
        for id in ["f", "g"] as [FileID] {
            try session.addFile(AudioFile(id: id, path: "\(id).wav", layout: .mono, length: 1_000))
        }
        try session.addTrack("t", name: "Host", layout: .mono)
        try session.addTrack("u", name: "Guest", layout: .mono)
        let link = PassageLink(passage: "p", position: 0)
        try session.place(Clip(id: "X", file: "g", start: 50, offset: 0, length: 50), on: "t")
        try session.place(Clip(id: "A", file: "f", start: 100, offset: 500, length: sounding, link: link), on: "t")
        try session.place(Clip(id: "Y", file: "g", start: 110, offset: 500, length: 90), on: "t")
        let old = Clip(id: "g", file: "g", start: 0, offset: 50, length: 8)
        let new = Clip(id: "A", file: "f", start: 0, offset: 500, length: sounding)
        session.passages = [
            try Passage(
                id: "p", layout: .mono, playing: 2,
                readings: [
                    Reading(number: 1, length: 8, clips: [old]), Reading(number: 2, length: 10, clips: [new]),
                ], files: session.files)
        ]
        return session
    }

    /// The clips of "p" on "t": the start, the end, and the position of each one.
    static func clips(_ session: Session) -> [[Frames]] {
        session.tracks[0].clips.compactMap { clip in
            clip.link.flatMap { $0.passage == "p" ? [clip.start, clip.end, $0.position] : nil }
        }
    }

    /// The start and the end of the full range, and its covered frames at the start and at the end. A refusal throws.
    static func range(_ session: Session) throws -> [Frames] {
        let range = try session.swapRange(of: "p").range
        return [range.full.lowerBound, range.full.upperBound, range.coveredAtStart, range.coveredAtEnd]
    }

    enum Inside: CaseIterable { case trimStart, trimEnd, slip, silence }

    /// Control: the clip edges give the range.
    @Test(arguments: Inside.allCases) func aTrimDoesNotChangeTheRangeOfAPassage(edit: Inside) throws {
        var session = try Self.session()
        let clips: [[Frames]]
        switch edit {
        case .trimStart:
            try session.trim("A", to: 102..<110)
            clips = [[102, 110, 2]]
        case .trimEnd:
            try session.trim("A", to: 100..<108)
            clips = [[100, 108, 0]]
        case .slip:
            try session.slip(["A"], by: 2)
            try #require(session.clip("A")?.clip.offset == 502)
            clips = [[100, 110, 0]]
        case .silence:
            session = try Self.session(sounding: 7)
            clips = [[100, 107, 0]]
        }
        #expect(Self.clips(session) == clips)
        #expect(try Self.range(session) == [100, 110, 0, 0])
    }

    enum Cover: CaseIterable { case overEnd, overStart, rollOverStart, beforeFrameZero }

    /// A swap leaves the covered frames covered, so they are a part of the range. Control: no frame is covered.
    @Test(arguments: Cover.allCases) func aNeighborCoversFramesOfTheRange(edit: Cover) throws {
        var session = try Self.session()
        let clips: [[Frames]]
        let range: [Frames]
        switch edit {
        case .overEnd:
            try session.place(Clip(id: "Z", file: "g", start: 107, offset: 200, length: 3), on: "t")
            (clips, range) = ([[100, 107, 0]], [100, 110, 0, 3])
        case .overStart:
            try session.place(Clip(id: "Z", file: "g", start: 100, offset: 200, length: 3), on: "t")
            (clips, range) = ([[103, 110, 3]], [100, 110, 3, 0])
        case .rollOverStart:
            try session.roll("X", by: 1)
            (clips, range) = ([[101, 110, 1]], [100, 110, 1, 0])
        case .beforeFrameZero:
            try session.trim("A", to: 102..<110)
            try session.move("A", to: "t", start: 0)
            (clips, range) = ([[0, 8, 2]], [-2, 8, 2, 0])
        }
        #expect(Self.clips(session) == clips)
        #expect(try Self.range(session) == range)
    }

    enum Move: CaseIterable {
        case lastPartFirst, firstPartLater, lastPartLater, closeGaps, lastPartEarlier, shuffledPart, whole
    }

    /// The range has the length of now, not that of the reading. Controls: the length of the reading, and a position
    /// that gives an edge when the parts are in another order.
    @Test(arguments: Move.allCases) func aMovedPartMovesAnEdgeOfTheRange(edit: Move) throws {
        var session = try Self.session()
        let clips: [[Frames]]
        let range: [Frames]
        switch edit {
        case .lastPartFirst:
            try session.move(session.split("A", at: 105), to: "t", start: 95)
            (clips, range) = ([[95, 100, 5], [100, 105, 0]], [95, 105, 0, 0])
        case .firstPartLater:
            try session.split("A", at: 105)
            try session.clear(103..<105, on: ["t"])
            try session.move("A", to: "t", start: 102)
            (clips, range) = ([[102, 105, 0], [105, 110, 5]], [102, 110, 0, 0])
        case .lastPartLater:
            try session.move(session.split("A", at: 105), to: "t", start: 109)
            (clips, range) = ([[100, 105, 0], [109, 114, 5]], [100, 114, 0, 0])
        case .closeGaps:
            let last = try session.split("A", at: 105)
            try session.clear(103..<105, on: ["t"])
            try session.closeGaps(["A", last])
            (clips, range) = ([[100, 103, 0], [103, 108, 5]], [100, 108, 0, 0])
        case .lastPartEarlier:
            try session.nudge([session.split("A", at: 105)], by: -1)
            (clips, range) = ([[100, 104, 0], [104, 109, 5]], [100, 109, 0, 0])
        case .shuffledPart:
            let last = try session.split("A", at: 103)
            try session.move("A", to: "u", start: 0)
            try session.move(last, to: "t", start: 100)
            try session.move("A", to: "t", start: 107)
            (clips, range) = ([[100, 107, 3], [107, 110, 0]], [100, 110, 0, 0])
        case .whole:
            try session.move("A", to: "t", start: 0)
            (clips, range) = ([[0, 10, 0]], [0, 10, 0, 0])
        }
        #expect(Self.clips(session) == clips)
        #expect(try Self.range(session) == range)
    }

    enum Outside: CaseIterable { case rollEnd, trimStart }

    /// Control: the position and the length alone give the range, and the clip is not inside it.
    @Test(arguments: Outside.allCases) func anEdgeOutsideTheReadingMakesTheRangeLonger(edit: Outside) throws {
        var session = try Self.session()
        let clips: [[Frames]]
        let range: [Frames]
        switch edit {
        case .rollEnd:
            try session.roll("A", by: 2)
            (clips, range) = ([[100, 112, 0]], [100, 112, 0, 0])
        case .trimStart:
            try session.clear(98..<100, on: ["t"])
            try session.trim("A", to: 98..<110)
            (clips, range) = ([[98, 110, -2]], [98, 110, 0, 0])
        }
        #expect(Self.clips(session) == clips)
        #expect(try Self.range(session) == range)
    }

    enum Broken: CaseIterable { case clipInside, otherPassageInside, twoTracks, noClip }

    /// The parts on each track still have a range when a swap is refused.
    @Test(arguments: Broken.allCases) func aSwapNeedsOneTrackAndNoOtherClipInside(state: Broken) throws {
        var session = try Self.session()
        let whole = PassageRange(full: 100..<110, visible: 100..<110)
        let refusal: PassageRange.Refusal
        let ranges: [PassageRange?]
        switch state {
        case .clipInside, .otherPassageInside:
            let link = state == .clipInside ? nil : PassageLink(passage: "q", position: 0)
            try session.place(Clip(id: "Z", file: "g", start: 104, offset: 200, length: 2, link: link), on: "t")
            (refusal, ranges) = (.foreignClip("Z"), [whole, nil])
        case .twoTracks:
            try session.move(session.split("A", at: 105), to: "u", start: 105)
            (refusal, ranges) = (.twoTracks, [whole, whole])
        case .noClip:
            try session.removeClips(["A"])
            (refusal, ranges) = (.noClip, [nil, nil])
        }
        #expect(throws: refusal) { _ = try session.swapRange(of: "p") }
        #expect((["t", "u"] as [TrackID]).map { session.passageRange("p", on: $0) } == ranges)
    }

    /// The rule of decision 0090 on sets of clips, with no use of the lane order.
    static func ruleRange(_ lane: ClipLane) -> PassageRange? {
        let own = lane.filter { $0.link != nil }
        let others = lane.filter { $0.link == nil }
        let positions = own.compactMap(\.link?.position)
        guard let a = own.map(\.start).min(), let b = own.map(\.end).max() else { return nil }
        let starts = own.filter { $0.start == a && $0.link?.position == positions.min() }
            .map { $0.start - $0.link!.position }
        let ends = own.filter { $0.end == b && $0.link?.position == positions.max() }
            .map { $0.start + 10 - $0.link!.position }
        let (start, end) = ((starts + [a]).min()!, (ends + [b]).max()!)
        let floor = others.map(\.end).filter { $0 <= a }.max() ?? 0
        let roof = others.map(\.start).filter { $0 >= b }.min() ?? end
        return PassageRange(full: start..<end, visible: max(start, floor)..<min(end, roof))
    }

    @Test func theRangeFollowsTheRuleAfterRandomEdits() throws {
        var random = SplitMix(seed: 90)
        var (covered, moved) = (0, 0)
        for step in 0..<1_000 {
            var session = try Self.session()
            for _ in 0..<10 {
                let clip = session.tracks.flatMap(\.clips).randomElement(using: &random)!
                let frame = Frames(Int.random(in: 96...114, using: &random))
                let delta = Frames(Int.random(in: -3...3, using: &random))
                switch Int.random(in: 0..<4, using: &random) {
                case 0: _ = try? session.split(clip.id, at: frame)
                case 1: try? session.trim(clip.id, to: min(clip.start + delta, clip.end - 1)..<clip.end)
                case 2: try? session.trim(clip.id, to: clip.start..<max(clip.end + delta, clip.start + 1))
                default: try? session.move(clip.id, to: frame.count % 4 == 0 ? "u" : "t", start: frame)
                }
            }
            for track in session.tracks {
                let expected = Self.ruleRange(track.clips)
                try #require(session.passageRange("p", on: track.id) == expected, "case \(step) on \(track.id)")
                guard let expected else { continue }
                if expected.full != expected.visible { covered += 1 }
                if expected.length != 10 { moved += 1 }
            }
        }
        #expect(covered >= 50 && moved >= 50, "\(covered) covered, \(moved) with another length")
    }
}
