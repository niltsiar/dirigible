import Foundation
import Testing

@testable import DirigibleCore

/// The swap of readings (decision 0090, C18, C19, and C24). A wrong swap loses or moves the audio of the user.
struct ReadingUseTests {
    static let old = Clip(id: "old", file: "h", start: 0, offset: 20, length: 10)

    /// Reading 2 of the passage "p" plays: "A" at 100 to 110 on "t", between the clips "X" and "Y". Reading 1 has
    /// `length` frames and the clips `old`. The clip "W" on "u" and the marker "m" start at 300. At 100 Hz, 10 ms is
    /// 1 frame, so no edge gets a crossfade.
    static func session(old: [Clip] = [Self.old], length: Frames = 10, new: [Clip]? = nil) throws -> Session {
        var session = Session(sampleRate: 100)
        for id in ["f", "g", "h"] as [FileID] {
            try session.addFile(AudioFile(id: id, path: "\(id).wav", layout: .mono, length: 1_000))
        }
        try session.addTrack("t", name: "Host", layout: .mono)
        try session.addTrack("u", name: "Guest", layout: .mono)
        let new = new ?? [Clip(id: "A", file: "f", start: 0, offset: 500, length: 10)]
        for clip in new {
            var clip = clip
            clip.link = PassageLink(passage: "p", position: clip.start)
            clip.start = clip.start + 100
            try session.place(clip, on: "t")
        }
        try session.place(Clip(id: "X", file: "g", start: 50, offset: 0, length: 50), on: "t")
        try session.place(Clip(id: "Y", file: "g", start: 110, offset: 500, length: 90), on: "t")
        try session.place(Clip(id: "W", file: "g", start: 300, offset: 0, length: 50), on: "u")
        try session.setMarker(Marker(id: "m", name: "m", position: 300, kind: .marker))
        let readings = [Reading(number: 1, length: length, clips: old), Reading(number: 2, length: 10, clips: new)]
        session.passages = [
            try Passage(id: "p", layout: .mono, playing: 2, readings: readings, files: session.files)
        ]
        return session
    }

    /// Each frame that sounds: its place, its file, and its file frame. Two parts sound as the clip that they are of.
    static func sound(_ clips: some Sequence<Clip>) -> [String] {
        clips.flatMap { clip in
            (0..<clip.length.count).map { "\(clip.start.count + $0) \(clip.file) \(clip.offset.count + $0)" }
        }
    }

    /// The clips of `track` in the passage, or the other ones.
    static func clips(_ session: Session, on track: Int = 0, linked: Bool) -> [Clip] {
        session.tracks[track].clips.filter { ($0.link != nil) == linked }
    }

    /// The clips of each track with no link. A swap back gives each clip its place in the passage as its position,
    /// and a moved part had another one.
    static func unlinked(_ session: Session) -> [[Clip]] {
        session.tracks.map { track in
            track.clips.map { clip in
                var clip = clip
                clip.link = nil
                return clip
            }
        }
    }

    enum Edit: CaseIterable {
        case none, trimStart, trimEnd, slip, split, rollStart, rollEnd, trimOutside, overEnd, overStart
        case firstPartLater, lastPartLater, closeGaps, lastPartEarlier, lastPartFirst, shuffledPart

        /// The start of the passage after the edit, its covered frames at each end, and the move of the later audio
        /// in a swap to reading 1.
        var result: (start: Int, head: Int, tail: Int, moved: Int) {
            switch self {
            case .none, .trimStart, .trimEnd, .slip, .split, .shuffledPart: (100, 0, 0, 0)
            case .rollStart: (100, 1, 0, 0)
            case .rollEnd: (100, 0, 0, -2)
            case .trimOutside: (98, 0, 0, -2)
            case .overEnd: (100, 0, 3, 0)
            case .overStart: (100, 3, 0, 0)
            case .firstPartLater: (102, 0, 0, 2)
            case .lastPartLater: (100, 0, 0, -4)
            case .closeGaps: (100, 0, 0, 2)
            case .lastPartEarlier: (100, 0, 0, 1)
            case .lastPartFirst: (95, 0, 0, 0)
            }
        }

        func apply(to session: inout Session) throws {
            switch self {
            case .none: break
            case .trimStart: try session.trim("A", to: 102..<110)
            case .trimEnd: try session.trim("A", to: 100..<108)
            case .slip: try session.slip(["A"], by: 2)
            case .split: try session.split("A", at: 105)
            case .rollStart: try session.roll("X", by: 1)
            case .rollEnd: try session.roll("A", by: 2)
            case .trimOutside:
                try session.clear(98..<100, on: ["t"])
                try session.trim("A", to: 98..<110)
            case .overEnd:
                try session.place(Clip(id: "Z", file: "g", start: 107, offset: 200, length: 3), on: "t")
            case .overStart:
                try session.place(Clip(id: "Z", file: "g", start: 100, offset: 200, length: 3), on: "t")
            case .firstPartLater:
                try session.split("A", at: 105)
                try session.clear(103..<105, on: ["t"])
                try session.move("A", to: "t", start: 102)
            case .lastPartLater:
                let last = try session.split("A", at: 105)
                try session.move(last, to: "t", start: 109)
            case .closeGaps:
                let last = try session.split("A", at: 105)
                try session.clear(103..<105, on: ["t"])
                try session.closeGaps(["A", last])
            case .lastPartEarlier:
                let last = try session.split("A", at: 105)
                try session.nudge([last], by: -1)
            case .lastPartFirst:
                let last = try session.split("A", at: 105)
                try session.move(last, to: "t", start: 95)
            case .shuffledPart:
                let last = try session.split("A", at: 103)
                try session.move("A", to: "u", start: 0)
                try session.move(last, to: "t", start: 100)
                try session.move("A", to: "t", start: 107)
            }
        }
    }

    /// The fixed orders of the model that end in a swap, with the numbers of the table in S10a. Controls: the list
    /// does not get the clips of now, and the later audio moves by the length in the list.
    @Test(arguments: Edit.allCases) func aSwapAndASwapBackGiveTheSameSession(edit: Edit) throws {
        var session = try Self.session()
        try edit.apply(to: &session)
        let before = session
        let (start, head, tail, moved) = edit.result

        let use = try session.useReading(1, of: "p")
        #expect([use.coveredAtStart, use.coveredAtEnd, use.moved].map(\.count) == [head, tail, moved])
        #expect(
            Self.sound(Self.clips(session, linked: true))
                == (head..<(10 - tail)).map { "\(start + $0) h \(20 + $0)" }, "reading 1")
        let end = Frames(start + 10 - moved - tail)
        for track in 0..<2 {
            let others = Self.clips(before, on: track, linked: false).map { clip in
                var clip = clip
                if clip.start >= end { clip.start = clip.start + Frames(moved) }
                return clip
            }
            #expect(Self.clips(session, on: track, linked: false) == others, "the other clips of track \(track)")
        }
        #expect(session.markers["m"]?.position == Frames(300 + moved))
        _ = try session.checkedData()

        let back = try session.useReading(2, of: "p")
        #expect(back.moved == Frames(-moved))
        #expect(Self.unlinked(session) == Self.unlinked(before))
        #expect(session.markers == before.markers)
        let readings = session.passages[0].readings
        #expect(readings.map(\.length) == [10, Frames(10 - moved)] && session.passages[0].playing == 2)
        #expect(Self.sound(readings[0].clips) == Self.sound([Self.old]), "the list has all of reading 1")
        if edit == .none { #expect(session == before) }
    }

    /// The frames under a neighbor are in no clip of the timeline. Control: the covered part is not in the list.
    @Test(arguments: [100, 107] as [Frames]) func theCoveredPartComesBackAfterTheNeighborGoes(start: Frames) throws {
        var session = try Self.session()
        try session.place(Clip(id: "Z", file: "g", start: start, offset: 200, length: 3), on: "t")
        try session.useReading(1, of: "p")
        try session.removeClips(["Z"])
        let back = try session.useReading(2, of: "p")
        #expect(back == ReadingUse(coveredAtStart: 0, coveredAtEnd: 0, moved: 0))
        #expect(Self.sound(Self.clips(session, linked: true)) == (0..<10).map { "\(100 + $0) f \(500 + $0)" })
        _ = try session.checkedData()
    }

    enum Level: CaseIterable { case gain, envelope, ride, effect, otherFile }

    /// A level edit changes only the clip on the timeline, and the covered part is in the list. Control: the
    /// covered part keeps the level of the list.
    @Test(arguments: Level.allCases) func theCoveredPartGetsTheLevelOfTheClipBesideIt(level: Level) throws {
        // With `otherFile`, reading 2 has a second part from another recording, and the neighbor covers all of it.
        let segments = [
            Clip(id: "A", file: "f", start: 0, offset: 500, length: 7),
            Clip(id: "B", file: "h", start: 7, offset: 600, length: 3, gain: Gain(dB: 4)!),
        ]
        var session = try Self.session(new: level == .otherFile ? segments : nil)
        let curve = envelope([(500, -3), (509, 3)])
        let gains: [Double]
        switch level {
        case .gain:
            try session.setGain(Gain(dB: -6)!, clip: "A")
            gains = [-6, -6]
        case .envelope:
            try session.setEnvelopes(["A": curve])
            gains = [0, 0]
        case .ride:
            try session.setRides(["A": curve])
            gains = [0, 0]
        case .effect:
            let runs = try session.clipRuns(of: ["A"]).map {
                RenderedRun(run: $0, stem: "f NR", treatment: Treatment(.noise(.standard)), addedGain: Gain(dB: 3)!)
            }
            _ = try session.repoint(runs)
            try session.setGain(Gain(dB: -2)!, clip: "A")
            gains = [-2, -5]
        case .otherFile:
            try session.setGain(Gain(dB: -6)!, clip: "A")
            gains = [-6, 4]
        }
        try session.place(Clip(id: "Z", file: "g", start: 107, offset: 200, length: 3), on: "t")
        try session.useReading(1, of: "p")
        try session.removeClips(["Z"])
        try session.useReading(2, of: "p")

        let clips = Self.clips(session, linked: true)
        #expect(clips.map(\.range) == [100..<107, 107..<110])
        #expect(clips.map(\.gain.dB) == gains)
        #expect(clips.map(\.envelope) == [GainEnvelope](repeating: level == .envelope ? curve : .empty, count: 2))
        #expect(clips.map(\.ride) == [GainEnvelope](repeating: level == .ride ? curve : .empty, count: 2))
    }

    enum Voice: CaseIterable { case outside, inside, insideOfAFollowTrack, insideAtOneLength }

    /// Reading 1 has 6 frames, or 10 in the last case. Control: with no check, the ripple cuts the other voice.
    @Test(arguments: Voice.allCases) func anotherVoiceStopsOnlyASwapThatMovesAudio(voice: Voice) throws {
        let length: Frames = voice == .insideAtOneLength ? 10 : 6
        var clip = Self.old
        clip.length = length
        var session = try Self.session(old: [clip], length: length)
        let start: Frames = voice == .outside ? 95 : 103
        try session.place(Clip(id: "V", file: "g", start: start, offset: 0, length: 5), on: "u")
        if voice == .insideOfAFollowTrack { try session.setFollowTrack(true, tracks: ["u"]) }
        let before = session
        guard voice != .inside else {
            #expect(throws: SessionError.readingRefused("p", .otherVoice("u"))) { try session.useReading(1, of: "p") }
            #expect(session == before)
            return
        }
        let moved = length - 10
        let use = try session.useReading(1, of: "p")
        #expect(use.moved == moved)
        #expect(Self.clips(session, linked: true).map(\.range) == [100..<(100 + length)])
        #expect(Self.clips(session, linked: false).map(\.start) == [50, 110 + moved])
        #expect(session.tracks[1].clips.map(\.start) == [start, 300 + moved] && session.clip("V")?.clip.length == 5)
        try session.useReading(2, of: "p")
        #expect(session == before)
    }

    enum Refused: CaseIterable {
        case unknownPassage, unknownReading, twoTracks, foreignClip, silenceLeft, lessThanTheCover
    }

    @Test(arguments: Refused.allCases) func aRefusedSwapNamesItsReasonAndChangesNothing(state: Refused) throws {
        var session = try Self.session()
        let error: SessionError
        switch state {
        case .unknownPassage: error = .unknownPassage("q")
        case .unknownReading: error = .readingRefused("p", .noReading(3))
        case .twoTracks:
            let last = try session.split("A", at: 105)
            try session.move(last, to: "u", start: 105)
            error = .readingRefused("p", .twoTracks)
        case .foreignClip:
            try session.place(Clip(id: "Z", file: "g", start: 104, offset: 200, length: 2), on: "t")
            error = .readingRefused("p", .foreignClip("Z"))
        case .silenceLeft:
            session = try Self.session(old: [Clip(id: "old", file: "h", start: 0, offset: 20, length: 5)])
            try session.place(Clip(id: "Z", file: "g", start: 100, offset: 200, length: 5), on: "t")
            error = .readingRefused("p", .covered(1))
        case .lessThanTheCover:
            // 3 covered frames at each end of a reading of 5: the frame in the middle is under both neighbors.
            session = try Self.session(
                old: [Clip(id: "old", file: "h", start: 0, offset: 20, length: 5)], length: 5)
            for (id, start) in [("Z", 100), ("Z2", 107)] as [(ClipID, Frames)] {
                try session.place(Clip(id: id, file: "g", start: start, offset: 200, length: 3), on: "t")
            }
            error = .readingRefused("p", .covered(1))
        }
        let before = session
        #expect(throws: error) {
            try session.useReading(state == .unknownReading ? 3 : 1, of: state == .unknownPassage ? "q" : "p")
        }
        #expect(session == before)
    }

    @Test func aSwapToTheReadingThatPlaysChangesNothing() throws {
        var session = try Self.session()
        try session.trim("A", to: 102..<110)
        let before = session
        let use = try session.useReading(2, of: "p")
        #expect(use.moved == 0)
        #expect(session == before)
    }

    /// The old clip was cut from "X", so it can have its ID. Control: two clips of the session have one ID.
    @Test func aStoredClipWithATakenIDGetsANewOne() throws {
        var session = try Self.session(old: [Self.old.copy(id: "X")])
        let before = session
        for _ in 0..<2 {
            try session.useReading(1, of: "p")
            #expect(session.tracks[0].clips.map(\.id) == ["X", "X@100", "Y"])
            _ = try session.checkedData()
            try session.useReading(2, of: "p")
            #expect(session.tracks == before.tracks)
        }
    }

    @Test func aRemovalKeepsTheReadingThatPlays() throws {
        var session = try Self.session()
        let third = Reading(number: 3, length: 10, clips: [Self.old])
        session.passages = [
            try Passage(
                id: "p", layout: .mono, playing: 2, readings: session.passages[0].readings + [third],
                files: session.files)
        ]
        let before = session
        #expect(throws: SessionError.readingRefused("p", .plays(2))) { try session.removeReading(2, of: "p") }
        #expect(throws: SessionError.readingRefused("p", .noReading(4))) { try session.removeReading(4, of: "p") }
        #expect(session == before)

        try session.removeReading(1, of: "p")
        #expect(session.passages[0].readings.map(\.number) == [2, 3] && session.passages[0].playing == 2)
        #expect(session.tracks == before.tracks)

        try session.removeReading(3, of: "p")
        #expect(session.passages.isEmpty && Self.clips(session, linked: true).isEmpty)
        #expect(Self.unlinked(session) == Self.unlinked(before))
        _ = try session.checkedData()
    }

    /// A split, a trim, a move, or a new neighbor near the passage. An edit that throws changes nothing.
    static func randomEdit(_ session: inout Session, using random: inout SplitMix) {
        let clip = session.tracks.flatMap(\.clips).randomElement(using: &random)!
        let frame = Frames(Int.random(in: 94...116, using: &random))
        let delta = Frames(Int.random(in: -3...3, using: &random))
        switch Int.random(in: 0..<5, using: &random) {
        case 0: _ = try? session.split(clip.id, at: frame)
        case 1: try? session.trim(clip.id, to: min(clip.start + delta, clip.end - 1)..<clip.end)
        case 2: try? session.trim(clip.id, to: clip.start..<max(clip.end + delta, clip.start + 1))
        case 3: try? session.move(clip.id, to: "t", start: frame)
        default:
            let new = Clip(id: ClipID("n\(frame)"), file: "g", start: frame, offset: 300, length: 3)
            try? session.place(new, on: "t")
        }
    }

    /// The rules `roundTrip`, `laterStays`, `listValid`, and `allHeld` of the model, on edits that no table has. After a
    /// ripple trim at each edge, reading 1 has each of its frames one time.
    @Test func aSwapBackGivesTheSameAudioAfterRandomEdits() throws {
        var random = SplitMix(seed: 91)
        var (swaps, covered, moves) = (0, 0, 0)
        for step in 0..<1_000 {
            let length = Int.random(in: 4...12, using: &random)
            let cut = Int.random(in: 1..<length, using: &random)
            let parts = [
                Clip(id: "old", file: "h", start: 0, offset: 20, length: Frames(cut)),
                Clip(id: "X", file: "g", start: Frames(cut), offset: 700, length: Frames(length - cut)),
            ]
            var session = try Self.session(old: parts, length: Frames(length))
            for _ in 0..<Int.random(in: 0...6, using: &random) {
                Self.randomEdit(&session, using: &random)
            }
            let before = session
            guard let use = try? session.useReading(1, of: "p") else {
                try #require(session == before, "case \(step): a refusal changes nothing")
                continue
            }
            swaps += 1
            if use.coveredAtStart + use.coveredAtEnd > 0 { covered += 1 }
            if use.moved != 0 { moves += 1 }
            _ = try session.checkedData()
            let (kept, others) = (Self.clips(before, linked: false), Self.clips(session, linked: false))
            let isKept = zip(kept, others).allSatisfy {
                let move = $1.start - $0.start
                return $0.id == $1.id && $0.length == $1.length && (move == 0 || move == use.moved)
            }
            try #require(kept.count == others.count && isKept, "case \(step): the other clips")

            var open = session
            try open.removeClips(others.map(\.id).filter { $0.rawValue.hasPrefix("n") })
            var longer = open
            try open.useReading(2, of: "p")
            let isWhole = Self.sound(open.passages[0].readings[0].clips) == Self.sound(parts)
            try #require(isWhole, "case \(step): reading 1 with no neighbor")

            let playing = Self.clips(longer, linked: true).map(\.id)
            let (first, last) = (try #require(playing.first), try #require(playing.last))
            let (head, tail) = (Int.random(in: 1...4, using: &random), Int.random(in: 1...4, using: &random))
            try longer.rippleTrim(first, edge: .start, by: Frames(-head), on: ["t", "u"], naming: [])
            try longer.rippleTrim(last, edge: .end, by: Frames(tail), on: ["t", "u"], naming: [])
            try longer.useReading(2, of: "p")
            let heard = UnplacedFramesTests.media(longer.passages[0].readings[0].clips)
            try #require(Set(heard).count == heard.count, "case \(step): a frame two times")
            try #require(Set(heard).isSuperset(of: UnplacedFramesTests.media(parts)), "case \(step): a lost frame")

            let back = try session.useReading(2, of: "p")
            try #require(back.moved == .zero - use.moved, "case \(step)")
            let isEqual = Self.unlinked(session) == Self.unlinked(before)
            try #require(isEqual, "case \(step): the swap back")
        }
        #expect(min(swaps, covered, moves) >= 100, "\(swaps) swaps, \(covered) covered, \(moves) with a move")
    }
}
