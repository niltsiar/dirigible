import DirigibleAudio
import DirigibleCore

/// The one range rule of `render`, `export`, `export-stems`, `chapters export`, and the range
/// reads (decisions 0019 and 0062): `to` is at most the session end, and `from` is before it. The
/// range also ends at `Frames.limit` at most, because a clip can start there and so the session
/// end can pass it.
package enum SessionRange {
    /// `from ..< end` of `session`, with `end` the least of `to`, the session end, and
    /// `Frames.limit`, and the checks in this order: each of `tracks` is in the session, `from` is
    /// 0 or more, `from` is before the session end, and `end` is more than `from`. An empty
    /// `tracks` checks no track.
    package static func resolve(
        from: Int, to: Int?, tracks: [TrackID], in session: Session, spelling: OptionSpelling
    ) throws(ToolError) -> Range<Frames> {
        if let unknown = tracks.first(where: { session.track($0) == nil }) {
            throw ToolError(ExportText.noTrackMessage(unknown))
        }
        let sessionEnd = session.end.count
        guard from >= 0 else { throw ToolError(rangeMessage(end: session.end, spelling: spelling)) }
        guard from < sessionEnd else { throw ToolError(fromMessage(end: session.end, spelling: spelling)) }
        let end = min(to ?? sessionEnd, sessionEnd, Frames.limit.count)
        guard end > from else { throw ToolError(rangeMessage(end: session.end, spelling: spelling)) }
        return Frames(from)..<Frames(end)
    }

    /// The `ExportSource` of `resolve` and `tracks`, for `export`, `render`, `export-stems`, and the
    /// `meter` read. An empty `tracks` is every track.
    package static func source(
        from: Int, to: Int?, tracks: [TrackID], in session: Session, spelling: OptionSpelling
    ) throws(ToolError) -> ExportSource {
        let range = try resolve(from: from, to: to, tracks: tracks, in: session, spelling: spelling)
        guard let source = ExportSource(range: range, tracks: tracks.isEmpty ? nil : Set(tracks)) else {
            throw ToolError(rangeMessage(end: session.end, spelling: spelling))
        }
        return source
    }

    /// The `to` argument of `render`, `export`, `export_stems`, and `chapters_export`.
    static let toParam = Param<Int?>.optional(
        "to", "The frame after the last frame. The default and the most is the session end.", .integer())

    /// The refusal of a range that is empty or starts under 0.
    package static func rangeMessage(end: Frames, spelling o: OptionSpelling) -> String {
        "The range must be 0 or more, with \(o("to")) more than \(o("from")); the session end is \(end)."
    }

    /// The refusal of a `from` at or after the session end.
    package static func fromMessage(end: Frames, spelling o: OptionSpelling) -> String {
        "\(o("from")) must be before the session end, frame \(end)."
    }
}
