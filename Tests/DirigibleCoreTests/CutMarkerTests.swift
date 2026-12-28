import Foundation
import Testing

@testable import DirigibleCore

/// Cut, and the markers that a paste puts back (Rule M, decision 0037; run right-edits, criteria C13,
/// C14, C16, C19 to C22, and C26). In `rows`, each number is thousands of frames. The tracks "a" and "b"
/// have one clip each, 0..<480, and "s" is empty.
struct CutMarkerTests {
    static let chapters = [("X", 0), ("A", 100), ("B", 250), ("C", 400)]
    static let tracks: [TrackID] = ["a", "b", "s"]

    enum Edit: Sendable {
        case insert(Int)
        case paste(Int)
        case replace(Int, Int)
        /// Delete and Close Gap on every track.
        case delete(Int, Int)
        /// A second Cut: the next paste uses its clipboard.
        case cut(Int, Int)
        /// A take of this length at the session end.
        case take(Int)
        case rename(String, String)
        case deleteFlag(String)
        /// The undo of the last paste.
        case undoPaste
        case undoCut
    }

    /// A Cut of `from`..<`to`, the edits after it, and the markers at the end. "(m)" is a plain marker.
    struct Row: Sendable, CustomTestStringConvertible {
        let name: String
        let from, to: Int
        let edits: [Edit]
        let result: String
        /// The count of the tracks in the session, and the count of them that the Cut and the pastes list.
        let tracks, listed: Int
        /// One more chapter in the session.
        let extra: (String, Int)?

        init(
            _ name: String, _ from: Int, _ to: Int, _ edits: [Edit], _ result: String, tracks: Int = 3,
            listed: Int = 3, extra: (String, Int)? = nil
        ) {
            self.name = name
            self.from = from
            self.to = to
            self.edits = edits
            self.result = result
            self.tracks = tracks
            self.listed = listed
            self.extra = extra
        }

        var testDescription: String { "case \(name)" }
    }

    /// The cases of the plan. The results are the output of its model of the rules, `marker-rules.py`,
    /// except in 14, 15, and the two ties, which come from the text of the rules.
    static let rows: [Row] = [
        Row("1", 100, 250, [], "X 0, A 100 (m), B 100, C 250, end 330"),
        Row("1a", 100, 250, [.insert(100)], "X 0, A 100, B 250, C 400, end 480"),
        Row("1b", 100, 250, [.insert(0)], "A 0, X 150, B 250, C 400, end 480"),
        Row("1c", 100, 250, [.insert(250)], "X 0, B 100, A 250, C 400, end 480"),
        Row("2", 100, 250, [.paste(100)], "X 0, A 100, B 100 (m), C 250, end 330"),
        Row("3", 100, 250, [.replace(100, 250)], "X 0, A 100, B 100 (m), C 250, end 330"),
        Row("4", 100, 250, [.insert(0), .insert(0)], "A 0, A 150, X 300, B 400, C 550, end 630"),
        Row("5", 100, 250, [.insert(0), .undoPaste, .insert(250)], "X 0, B 100, A 250, C 400, end 480"),
        Row("6", 100, 250, [.undoCut, .insert(400)], "X 0, A 100, B 250, A 400, C 550, end 630"),
        Row("7", 80, 120, [.insert(80)], "X 0, A 100, B 250, C 400, end 480"),
        Row("7a", 80, 120, [.insert(0)], "X 40, A 120, B 250, C 400, end 480"),
        Row("8", 80, 120, [.insert(210)], "X 0, A 80, B 250, C 400, end 480"),
        Row("8a", 80, 120, [.paste(80)], "X 0, A 100, B 210, C 360, end 440"),
        Row("8b", 80, 120, [.paste(40)], "X 0, A 60, B 210, C 360, end 440"),
        Row("9", 100, 110, [.insert(150)], "X 0, A 100, B 250, C 400, end 480"),
        Row("10", 100, 249, [.insert(0)], "A 0, X 149, B 250, C 400, end 480"),
        Row("11", 400, 480, [], "X 0, A 100, B 250, C 400 (m), end 400"),
        Row("11a", 400, 480, [.insert(0)], "C 0, X 80, A 180, B 330, end 480"),
        Row("12", 150, 200, [.insert(200)], "X 0, A 100, B 250, C 400, end 480"),
        Row("13", 80, 300, [.insert(180)], "X 0, B 80, A 200, C 400, end 480"),
        Row("14", 100, 250, [.insert(100)], "X 0, A 100, B 250, C 400, end 480", tracks: 1, listed: 1),
        Row("15", 100, 250, [.insert(100)], "X 0, A 250, B 250, C 400, end 480", listed: 2),
        Row("19", 100, 250, [.insert(175)], "X 0, B 100, A 175, C 400, end 480"),
        Row("20", 100, 140, [.delete(100, 210), .insert(0)], "A 0, X 40, B 140, C 290, end 370"),
        Row("21", 100, 140, [.cut(90, 110), .insert(0)], "X 20, A 110, B 210, C 360, end 440"),
        Row("22", 100, 250, [.rename("A", "A new"), .insert(0)], "A new 0, X 150, B 250, C 400, end 480"),
        Row("22a", 100, 140, [.rename("A", "A new"), .insert(0)], "X 40, A new 140, B 250, C 400, end 480"),
        Row("23", 100, 140, [.deleteFlag("A"), .insert(0)], "A 0, X 40, B 250, C 400, end 480"),
        Row("24", 400, 480, [.take(100), .insert(0)], "C 0, X 80, A 180, B 330, end 580"),
        Row("25", 100, 110, [.insert(150), .insert(200)], "X 0, A 100, B 260, C 410, end 490"),
        Row("25a", 100, 250, [.insert(0), .paste(100)], "A 0, A 100, X 150 (m), B 250, C 400, end 480"),
        Row("26", 100, 250, [.paste(90)], "X 0, A 90, B 240, C 250, end 330"),
        Row("27", 100, 250, [.paste(99)], "X 0, A 99, B 249, C 250, end 330"),
        Row("28", 100, 250, [.paste(50)], "X 0, A 50, B 200, C 250, end 330"),
        Row("29", 100, 250, [.paste(200)], "X 0, B 100, A 200, C 250 (m), end 350"),
        Row("30", 100, 250, [.replace(100, 280)], "X 0, A 100, B 100 (m), C 250, end 300"),
        Row("31", 100, 140, [.paste(90)], "X 0, A 90, Q 95 (m), B 210, C 360, end 440", extra: ("Q", 95)),
        Row("32", 80, 250, [.replace(220, 250)], "X 0, B 80, A 240, C 390, end 450"),
        Row("33", 80, 120, [.replace(40, 90)], "X 0, Q 40, A 60, B 200, C 350, end 430", extra: ("Q", 50)),
        Row("34", 80, 120, [.paste(45)], "X 0, Q 50, A 65, B 210, C 360, end 440", extra: ("Q", 50)),
        // Two chapters of the range at one frame, as an edit of some tracks leaves them. The first by ID,
        // A, has the title in an export before the Cut.
        Row("tie", 90, 120, [], "X 0, A 90, D 90 (m), B 220, C 370, end 450", extra: ("D", 100)),
        Row(
            "tie, Insert", 90, 250, [.insert(90)], "X 0, A 100, D 100 (m), B 250, C 400, end 480", extra: ("D", 100)),
    ]

    /// A session with one clip of 0..<`end` on "a" and "b", and a link in each chapter that names it.
    /// `unit` is the frames of one step of `end` and of `chapters`.
    static func session(
        _ chapters: [(String, Int)] = CutMarkerTests.chapters, plain: Set<String> = [], end: Int = 480,
        unit: Int = 1_000, tracks: Int = 3
    ) throws -> Session {
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "f", path: "f.wav", layout: .mono, length: 480_000))
        for id in Self.tracks.prefix(tracks) {
            try session.addTrack(id, name: id.rawValue, layout: .mono)
            guard id != "s" else { continue }
            try session.place(
                Clip(id: ClipID("clip \(id)"), file: "f", start: 0, offset: 0, length: Frames(end * unit)), on: id)
        }
        for (name, position) in chapters {
            try session.setMarker(
                Marker(
                    id: MarkerID("id \(name)"), name: name, position: Frames(position * unit),
                    kind: plain.contains(name) ? .marker : .chapter, url: try WebURL("https://example.com/\(name)")))
        }
        return session
    }

    static func frames(_ from: Int, _ to: Int) -> Range<Frames> { Frames(from * 1_000)..<Frames(to * 1_000) }

    static func insert(_ clipboard: Excerpt, at frame: Frames, on tracks: [TrackID], in session: inout Session) throws {
        try session.rippleInsert(clipboard.length, at: frame, on: session.tracks.map(\.id), naming: tracks)
        try session.paste(clipboard, at: frame, on: tracks)
    }

    /// Each marker with no ID, in the order of the session.
    static func withoutIDs(_ session: Session) -> [Marker] {
        session.sortedMarkers.map {
            Marker(id: "", name: $0.name, position: $0.position, kind: $0.kind, url: $0.url, image: $0.image)
        }
    }

    /// The markers by position, then by name, and the session end, as the model prints them.
    static func text(_ session: Session) -> String {
        func number(_ frames: Frames) -> String {
            frames.count.isMultiple(of: 1_000) ? "\(frames.count / 1_000)" : "\(frames.count) frames"
        }
        let markers = session.markers.values.sorted { ($0.position, $0.name) < ($1.position, $1.name) }
        var parts = markers.map { marker in
            let mark = marker.kind == .chapter ? "" : " (m)"
            return "\(marker.name) \(number(marker.position))\(mark)"
        }
        parts.append("end \(number(session.end))")
        return parts.joined(separator: ", ")
    }

    /// C13, case 1a. Control: with no marker on the clipboard, A stays a plain marker at 250 000.
    @Test func aCutAndAnInsertAtTheJoinGiveTheFirstMarkersAgain() throws {
        var session = try Self.session()
        var chapter = try #require(session.markers["id A"])
        chapter.image = try ArtworkName("0B3C5B2E-6F1A-4D2B-9E57-1C8F2A9D4E60.png")
        try session.setMarker(chapter)
        let first = Self.withoutIDs(session)

        let clipboard = try session.cut(
            100_000..<250_000, copying: ["a", "b"], on: Self.tracks, naming: ["a", "b"])
        #expect(session.end == 330_000, "the Cut ripples")
        try Self.insert(clipboard, at: 100_000, on: ["a", "b"], in: &session)

        #expect(Self.withoutIDs(session) == first)
    }

    /// C13, C14, C16, and C19 to C22. Controls: case 6 finds a paste that takes the first chapter by its
    /// old ID, case 24 a length test with no rule for the session end, case 31 a rule for the older
    /// chapters that does not count the flags of the Cut, and case 15 a carry of an edit of some tracks.
    @Test(arguments: rows)
    func theMarkersGoWithTheirAudio(row: Row) throws {
        let listed = Array(Self.tracks.prefix(row.listed))
        var session = try Self.session(Self.chapters + (row.extra.map { [$0] } ?? []), tracks: row.tracks)
        let start = session
        var pastes: [Session] = []
        var clipboard = try session.cut(Self.frames(row.from, row.to), copying: listed, on: listed, naming: listed)
        for edit in row.edits {
            switch edit {
            case .insert(let at):
                pastes.append(session)
                try Self.insert(clipboard, at: Frames(at * 1_000), on: listed, in: &session)
            case .paste(let at):
                pastes.append(session)
                try session.paste(clipboard, at: Frames(at * 1_000), on: listed)
            case .replace(let from, let to):
                pastes.append(session)
                try session.replace(Self.frames(from, to), with: clipboard, on: listed)
            case .delete(let from, let to): try session.rippleDelete(Self.frames(from, to), on: listed, naming: [])
            case .cut(let from, let to):
                clipboard = try session.cut(Self.frames(from, to), copying: listed, on: listed, naming: listed)
            case .take(let length):
                try session.place(
                    Clip(id: "take", file: "f", start: session.end, offset: 0, length: Frames(length * 1_000)), on: "a")
            case .rename(let name, let new):
                var flag = try #require(session.markers.values.first { $0.name == name })
                flag.name = new
                try session.setMarker(flag)
            case .deleteFlag(let name):
                try session.removeMarker(try #require(session.markers.values.first { $0.name == name }).id)
            case .undoPaste:
                let last = pastes.popLast()
                session = try #require(last)
            case .undoCut: session = start
            }
        }
        #expect(Self.text(session) == row.result)
    }

    /// C26. Chapter A pasted on one track, with B at 100 and Z at 350 after the Cut. An older chapter changes
    /// only when the paste covers each clip of the block, also the clips of a muted track. The last three
    /// rows are controls: no clip that stays is in the block. `silent` has no clip from 80 to 250.
    @Test(
        arguments: [
            ("a track with no clip", "s", [], 90, "X 0, A 90, B 100, C 250, Z 350, end 330"),
            ("the frame of B", "s", [], 100, "X 0, A 100 (m), B 100, C 250, Z 350, end 330"),
            ("one of two tracks", "a", [], 90, "X 0, A 90, B 100, C 250, Z 350, end 330"),
            ("the only track with a clip", "a", ["b"], 90, "X 0, A 90, B 240, C 250, Z 350, end 330"),
            ("no clip in the block", "s", ["a", "b"], 90, "X 0, A 90, B 240, C 250, Z 350, end 330"),
            ("after the last clip", "s", [], 340, "X 0, B 100, C 250, A 340, Z 350 (m), end 490"),
        ] as [(String, TrackID, [TrackID], Int, String)])
    func aPasteBesideOtherAudioChangesNoOlderChapter(
        name: String, target: TrackID, silent: [TrackID], at: Int, result: String
    ) throws {
        var session = try Self.session(Self.chapters + [("Z", 500)])
        let clipboard = try session.cut(Self.frames(100, 250), copying: ["a"], on: Self.tracks, naming: ["a"])
        try session.setMuted(true, tracks: ["b"])
        try session.clear(Self.frames(80, 250), on: silent)

        try session.paste(clipboard, at: Frames(at * 1_000), on: [target])

        #expect(Self.text(session) == result, "\(name)")
    }

    /// C26. The Cut leaves 140 of chapter A at 10, on two tracks. A paste on the third track keeps them.
    @Test func aPasteBesideTheRestOfACutChapterKeepsItsFlag() throws {
        var session = try Self.session(Self.chapters + [("Z", 500)])
        let clipboard = try session.cut(Self.frames(10, 110), copying: ["a"], on: Self.tracks, naming: ["a"])

        try session.paste(clipboard, at: 10_000, on: ["s"])

        #expect(Self.text(session) == "X 0, A 10, B 150, C 300, Z 400, end 380")
    }

    /// C16. The steps of case 1b with a Copy. Control: a carry that each excerpt gets adds A at 0.
    @Test func aCopyCarriesNoMarker() throws {
        var session = try Self.session()
        let copy = try session.excerpt(of: 100_000..<250_000, on: ["a", "b"])
        try Self.insert(copy, at: 0, on: ["a", "b"], in: &session)
        #expect(Self.text(session) == "X 150, A 250, B 400, C 550, end 630")
    }
}

/// The random cuts of C13, C14, and C19: a session of 50 to 89 frames, no edit or one edit after the
/// Cut, and then one or two pastes. The link of a marker names it, also after a rename.
extension CutMarkerTests {
    enum Paste: CaseIterable { case insert, over, replace }

    @Test(arguments: [1, 2, 3] as [UInt64])
    func theMarkersOfARandomCutKeepTheRules(seed: UInt64) throws {
        var random = SplitMix(seed: seed)
        var withChapter = 0
        for step in 0..<300 {
            let fault = try Self.fault(of: &random, withChapter: &withChapter)
            #expect(fault == nil, "seed \(seed) case \(step): \(fault ?? "")")
            if fault != nil { break }
        }
        #expect(withChapter >= 60, "seed \(seed): \(withChapter) pastes brought a chapter")
    }

    /// The rule that one random case breaks, or nil. `withChapter` counts the pastes that bring one.
    static func fault(of random: inout SplitMix, withChapter: inout Int) throws -> String? {
        let end = Int.random(in: 50..<90, using: &random)
        let names = ["A", "B", "C", "D", "E"]
        let places = Array(1..<end).shuffled(using: &random).prefix(5).sorted()
        let plain = Set(names.shuffled(using: &random).prefix(Int.random(in: 0...2, using: &random)))
        var session = try Self.session([("X", 0)] + Array(zip(names, places)), plain: plain, end: end, unit: 1)
        let first = Self.withoutIDs(session)
        let from = Int.random(in: 0..<(end - 1), using: &random)
        let range = Frames(from)..<Frames(Int.random(in: (from + 1)...end, using: &random))
        var clipboard = try session.cut(range, copying: ["a", "b"], on: Self.tracks, naming: ["a", "b"])

        var joined = session
        try Self.insert(clipboard, at: range.lowerBound, on: ["a", "b"], in: &joined)
        if Self.withoutIDs(joined) != first { return "an Insert at the join gives other markers" }

        try Self.edit(&session, &clipboard, using: &random)
        for index in 0..<Int.random(in: 1...2, using: &random) {
            let paste = Paste.allCases.randomElement(using: &random)!
            let last = session.end.count
            let near = min(last, max(0, from + Int.random(in: -20...20, using: &random)))
            let at = Bool.random(using: &random) ? near : Int.random(in: 0...last, using: &random)
            if paste == .replace, at == last { continue }
            let start = Frames(at)
            let before = session
            // The end of the range that the paste covers, in the frames before it.
            let covered: Frames
            switch paste {
            case .insert:
                covered = start
                try Self.insert(clipboard, at: start, on: ["a", "b"], in: &session)
            case .over:
                covered = start + clipboard.length
                try session.paste(clipboard, at: start, on: ["a", "b"])
            case .replace:
                covered = Frames(min(last, at + Int.random(in: 1...40, using: &random)))
                try session.replace(start..<covered, with: clipboard, on: ["a", "b"])
            }
            let added = session.markers.values.filter { before.markers[$0.id] == nil }
            if added.contains(where: { $0.kind == .chapter }) { withChapter += 1 }
            if let fault = Self.fault(
                of: paste, of: clipboard, over: start..<covered, before: before, after: session, isFirst: index == 0)
            {
                return fault
            }
        }
        return nil
    }

    /// No edit, or one: a ripple delete, a second Cut, an insert of silence, a take at the end, or a
    /// renamed or deleted flag of the Cut.
    static func edit(_ session: inout Session, _ clipboard: inout Excerpt, using random: inout SplitMix) throws {
        let last = session.end.count
        let kind = Int.random(in: 0...6, using: &random)
        if (1...3).contains(kind), last > 1 {
            let at = Int.random(in: 0..<(last - 1), using: &random)
            let length = Int.random(in: 1...20, using: &random)
            let range = Frames(at)..<Frames(min(last, at + length))
            switch kind {
            case 1: try session.rippleDelete(range, on: Self.tracks, naming: [])
            case 2: clipboard = try session.cut(range, copying: ["a", "b"], on: Self.tracks, naming: ["a", "b"])
            default: try session.rippleInsert(Frames(length), at: Frames(at), on: Self.tracks, naming: [])
            }
        }
        if kind == 4 {
            let length = Frames(Int.random(in: 1...40, using: &random))
            try session.place(Clip(id: "take", file: "f", start: session.end, offset: 0, length: length), on: "a")
        }
        let flags = session.markers.values.filter { !$0.id.rawValue.hasPrefix("id ") }.sorted { $0.id < $1.id }
        guard kind >= 5, var flag = flags.randomElement(using: &random) else { return }
        flag.name = "renamed"
        if kind == 5 { try session.setMarker(flag) } else { try session.removeMarker(flag.id) }
    }

    /// The rule that `paste` breaks, or nil. `covered` is in the frames before the paste.
    static func fault(
        of paste: Paste, of clipboard: Excerpt, over covered: Range<Frames>, before: Session, after: Session,
        isFirst: Bool
    ) -> String? {
        let start = covered.lowerBound
        let blockEnd = start + clipboard.length
        let chapters = after.sortedMarkers.filter { $0.kind == .chapter }
        let absent = clipboard.markers.filter { before.markers[$0.id] == nil }
        if after.markers.count != before.markers.count + absent.count { return "a marker is lost or doubled" }
        if Set(chapters.map(\.position)).count != chapters.count { return "two chapters at one frame" }
        for marker in clipboard.markers {
            let same = after.markers.values.filter { $0.url == marker.url }
            if isFirst, same.count != 1 { return "a marker of the Cut is not there once" }
            if marker.kind == .chapter, !same.contains(where: { $0.kind == .chapter }) {
                return "a chapter of the Cut is a plain marker"
            }
        }
        let added = after.sortedMarkers.filter { before.markers[$0.id] == nil }
        for marker in added
        where !clipboard.markers.contains(where: { $0.url == marker.url && start + $0.position == marker.position }) {
            return "a marker is not at its place in the block"
        }

        guard let first = added.first(where: { $0.kind == .chapter })?.position else {
            // A Replace joins chapters, so it can change a kind.
            let changed = after.markers.values.contains { marker in
                before.markers[marker.id].map { $0.kind != marker.kind } ?? false
            }
            return changed && paste != .replace ? "a paste with no chapter changes a kind" : nil
        }
        let addedIDs = Set(added.map(\.id))
        if chapters.contains(where: { !addedIDs.contains($0.id) && first <= $0.position && $0.position < blockEnd }) {
            return "an older chapter starts in the block after a pasted one"
        }
        // The title of the audio after the block, when its chapter starts at the block start or later.
        let titled = before.sortedMarkers.last { $0.kind == .chapter && $0.position <= covered.upperBound }
        if covered.upperBound < before.end, let titled, start <= titled.position,
            chapters.last(where: { $0.position <= blockEnd })?.url != titled.url
        {
            return "the audio after the block has another title"
        }
        return nil
    }
}
