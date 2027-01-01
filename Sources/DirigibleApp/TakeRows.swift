import DirigibleAudio
import DirigibleCore
import Foundation

/// The rows of the take banner after a take: those of `result`, then those of `reports`. A recovered take has only
/// reports. The track names come from `session`, and `text` gives the value of a key.
func takeRows(
    _ result: TakeResult?, _ reports: [RangeReport], in session: Session, text: (L10n) -> String = { $0.text }
) -> [String] {
    let name = { (track: TrackID) in session.track(track)?.name ?? track.rawValue }
    var rows: [String] = []
    if var result {
        result.lateStarts = result.lateStarts(besides: reports)
        rows = result.bannerLines(name: name, text: text)
    }
    // The row of old audio names no track, so two tracks give it one time.
    let lines = reports.flatMap { $0.bannerLines(name: name, rate: session.sampleRate, text: text) }
    for row in lines where !rows.contains(row) {
        rows.append(row)
    }
    return rows
}

extension RangeReport {
    /// A row for each fact: a late start, speech after the range, old audio that is left after the take, a file with no
    /// sound in the range, and old audio that no reading holds.
    fileprivate func bannerLines(name: (TrackID) -> String, rate: Int, text: (L10n) -> String) -> [String] {
        func row(_ key: L10n, _ arguments: any CVarArg...) -> String {
            String(format: text(key), locale: .current, arguments: arguments)
        }
        var lines: [String] = []
        if late != nil { lines.append(row(.takeLateStart, name(track))) }
        if speechAfterEnd != nil { lines.append(row(.takeRangeSpeech, name(track))) }
        if let oldAudio {
            lines.append(
                row(
                    .takeRangeShort, rangeTimeText(oldAudio.lowerBound, rate: rate, .down),
                    rangeTimeText(oldAudio.upperBound, rate: rate, .up)))
        }
        if !noClip.isEmpty { lines.append(row(.takeRangeNoClip, take, name(track))) }
        if losesReading { lines.append(row(.takeRangeLost, name(track))) }
        return lines
    }
}
