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
}
