import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore
@testable import DirigibleMCP

/// The one range rule of `render`, `export`, `export-stems`, `chapters export`, and the range
/// reads (decisions 0019 and 0062): `SessionRange.resolve`.
struct SessionRangeTests {
    /// Tracks `h` with a clip at 0..<48000, so the session end is 48000, and `e`, empty.
    static func session() throws -> Session {
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "f", path: "f.wav", layout: .mono, length: 48_000))
        for id: TrackID in ["h", "e"] { try session.addTrack(id, name: id.rawValue, layout: .mono) }
        try session.place(Clip(id: "c", file: "f", start: 0, offset: 0, length: 48_000), on: "h")
        try session.setMarker(Marker(id: "m", name: "Late", position: 47_999, kind: .chapter))
        return session
    }

    static func resolve(
        from: Int = 0, to: Int? = nil, in session: Session, _ spelling: OptionSpelling = .cli
    ) -> Result<Range<Frames>, ToolError> {
        Result { () throws(ToolError) in
            try SessionRange.resolve(from: from, to: to, in: session, spelling: spelling)
        }
    }

    static func source(
        from: Int = 0, to: Int? = nil, tracks: [TrackID] = [], in session: Session, _ spelling: OptionSpelling = .cli
    ) -> Result<ExportSource, ToolError> {
        Result { () throws(ToolError) in
            try SessionRange.source(from: from, to: to, tracks: tracks, in: session, spelling: spelling)
        }
    }

    static func text<Value>(_ result: Result<Value, ToolError>) -> String? {
        if case .failure(let error) = result { error.message } else { nil }
    }

    /// A `to` at or past the session end gives the session end, up to the largest Int.
    @Test(arguments: [nil, 48_000, 48_001, (1 << 40) + 1, Int.max] as [Int?])
    func aToPastTheEndIsTheEnd(to: Int?) throws {
        let session = try Self.session()
        #expect(try Self.resolve(to: to, in: session).get() == 0..<48_000)
        #expect(try Self.resolve(from: 47_999, to: to, in: session).get() == 47_999..<48_000)
    }

    /// A session whose last clip starts at `Frames.limit`: its end is 48 000 frames past the limit.
    static func sessionPastTheLimit() throws -> Session {
        var session = try Self.session()
        try session.place(Clip(id: "far", file: "f", start: .limit, offset: 0, length: 48_000), on: "e")
        return session
    }

    /// The range ends at `Frames.limit` at most, so `ExportSource` takes it: a render with no `to`
    /// cuts at the limit and is not refused with a text about `--to`.
    @Test func aSessionEndPastTheLimitCutsAtTheLimit() throws {
        let session = try Self.sessionPastTheLimit()
        let limit = Frames.limit.count
        #expect(session.end > .limit)
        for to in [nil, limit, limit + 1, Int.max] as [Int?] {
            #expect(try Self.resolve(to: to, in: session).get() == 0..<Frames.limit, "\(String(describing: to))")
        }
        #expect(try Self.resolve(from: limit - 1, in: session).get() == Frames(limit - 1)..<Frames.limit)
        let range = SessionRange.rangeMessage(end: session.end, spelling: .cli)
        #expect(Self.text(Self.resolve(from: limit, in: session)) == range)
        let export = ExportWork(
            out: "/tmp/x.wav", options: .render, from: 0, to: nil, tracks: [], replace: false, allowMissing: false)
        #expect(try export.source(in: session).range == 0..<Frames.limit)
        #expect(try StemsWorkTests.work().source(in: session).range == 0..<Frames.limit)
    }

    /// A `to` inside the session stays.
    @Test func aToInsideTheSessionStays() throws {
        #expect(try Self.resolve(from: 10, to: 20, in: Self.session()).get() == 10..<20)
    }

    @Test(arguments: [OptionSpelling.cli, .tool])
    func aFromAtOrAfterTheEndIsRefused(spelling: OptionSpelling) throws {
        let name = spelling("from")
        let session = try Self.session()
        for from in [48_000, 48_001, Int.max] {
            #expect(
                Self.text(Self.resolve(from: from, to: Int.max, in: session, spelling))
                    == "\(name) must be before the session end, frame 48000.")
        }
        let empty = Session(sampleRate: 48_000)
        #expect(
            Self.text(Self.resolve(from: 0, to: 48_000, in: empty, spelling))
                == "\(name) must be before the session end, frame 0.")
    }

    @Test func aFromUnderZeroAndAnEmptyRangeKeepTheRangeText() throws {
        let session = try Self.session()
        let cli = "The range must be 0 or more, with --to more than --from; the session end is 48000."
        let tool = "The range must be 0 or more, with to more than from; the session end is 48000."
        for (from, to) in [(-1, nil), (-1, 100), (5, 5), (200, 100)] as [(Int, Int?)] {
            #expect(
                Self.text(Self.resolve(from: from, to: to, in: session)) == cli, "\(from) \(String(describing: to))")
            #expect(Self.text(Self.resolve(from: from, to: to, in: session, .tool)) == tool)
        }
        #expect(SessionRange.rangeMessage(end: 48_000, spelling: .cli) == cli)
        #expect(SessionRange.rangeMessage(end: 48_000, spelling: .tool) == tool)
        #expect(!tool.contains("--") && !tool.contains("dirigible "))
    }

    /// The range checks run in this order: `from` under 0, `from` at or after the end, then `to` at
    /// or under `from`.
    @Test func theRangeChecksRunInOrder() throws {
        let session = try Self.session()
        let range = SessionRange.rangeMessage(end: 48_000, spelling: .cli)
        let from = "--from must be before the session end, frame 48000."
        #expect(Self.text(Self.resolve(from: -1, to: -5, in: session)) == range)
        #expect(Self.text(Self.resolve(from: 48_000, to: 10, in: session)) == from)
        #expect(Self.text(Self.resolve(from: 10, to: 10, in: session)) == range)
    }

    /// The source entry refuses an unknown track before the range checks, and gives the tracks of
    /// the source: none for no track, else the set.
    @Test(arguments: [OptionSpelling.cli, .tool])
    func theSourceChecksTheTracksFirst(spelling: OptionSpelling) throws {
        let session = try Self.session()
        let unknown = "The session has no track nope."
        for (from, to) in [(-1, 5), (48_000, 10), (10, 10), (0, nil)] as [(Int, Int?)] {
            #expect(
                Self.text(Self.source(from: from, to: to, tracks: ["h", "nope"], in: session, spelling)) == unknown,
                "\(from) \(String(describing: to))")
        }
        #expect(
            Self.text(Self.source(from: 10, to: 10, tracks: ["e"], in: session, spelling))
                == SessionRange.rangeMessage(end: 48_000, spelling: spelling))
        let all = try Self.source(in: session, spelling).get()
        #expect(all.range == 0..<48_000 && all.tracks == nil)
        let some = try Self.source(from: 5, to: 9, tracks: ["e", "h"], in: session, spelling).get()
        #expect(some.range == 5..<9 && some.tracks == ["e", "h"])
    }

    /// The export, stems, and chapters work cut one range for one (from, to), and refuse one text.
    @Test func theCallersGiveOneRange() throws {
        let session = try Self.session()
        let pairs = [(0, nil), (0, 48_000), (0, 48_001), (100, (1 << 40) + 1), (47_999, Int.max)] as [(Int, Int?)]
        for (from, to) in pairs {
            let expected = try Self.resolve(from: from, to: to, in: session).get()
            let export = ExportWork(
                out: "/tmp/x.wav", options: .render, from: from, to: to, tracks: [], replace: false,
                allowMissing: false)
            let stems = try StemsWorkTests.work(from: from, to: to)
            let chapters = try ChaptersWork(out: "/tmp/x.json", from: from, to: to, replace: false)
            #expect(try export.source(in: session).range == expected, "export \(from) \(String(describing: to))")
            #expect(try stems.source(in: session).range == expected, "stems \(from) \(String(describing: to))")
            #expect(try chapters.source(in: session).range == expected, "chapters \(from) \(String(describing: to))")
        }
        for (from, to) in [(48_000, nil), (-1, nil), (5, 5)] as [(Int, Int?)] {
            let expected = try #require(Self.text(Self.resolve(from: from, to: to, in: session, .tool)))
            let export = ExportWork(
                out: "/tmp/x.wav", options: .render, from: from, to: to, tracks: [], replace: false,
                allowMissing: false)
            let stems = try StemsWorkTests.work(from: from, to: to, spelling: .tool)
            let chapters = try ChaptersWork(out: "/tmp/x.json", from: from, to: to, replace: false)
            #expect(Self.text(Result { () throws(ToolError) in try export.source(in: session).range }) == expected)
            #expect(Self.text(Result { () throws(ToolError) in try stems.source(in: session).range }) == expected)
            #expect(
                Self.text(
                    Result { () throws(ToolError) in
                        do throws(ChaptersWork.Refusal) { return try chapters.source(in: session).range } catch {
                            throw ToolError(error.text)
                        }
                    }) == expected)
        }
    }
}
