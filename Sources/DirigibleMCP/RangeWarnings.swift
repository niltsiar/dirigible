import DirigibleAudio
import DirigibleCore

/// The warning lines of the takes over a range, or of a segment that went into the range of its take (decision 0013,
/// **CLI**). `order` gives the order of the tracks. No line changes an exit code.
package func rangeWarnings(_ reports: [RangeReport], order: [TrackID], sampleRate: Int) -> [String] {
    order.flatMap { track in
        reports.filter { $0.track == track }.flatMap { rangeWarnings($0, sampleRate: sampleRate) }
    }
}

private func rangeWarnings(_ report: RangeReport, sampleRate: Int) -> [String] {
    let (track, end) = (report.track, report.end)
    var lines: [String] = []
    if let late = report.late {
        // Rounded up, so a late start never reads 0 ms.
        let ms = (late.count * 1000 + sampleRate - 1) / sampleRate
        lines.append(
            "track \"\(track)\" started \(ms) ms after the playhead, so its first words can be missing. Listen to the "
                + "start of the take. To get the words, record again, and wait a moment before the first word.")
    }
    if let clip = report.speechAfterEnd {
        lines.append(
            "the speech goes on after clip \"\(clip)\", which ends at frame \(end), so its last words can be missing. "
                + "Listen to the end of the clip. To get the words, record again with a later --until.")
    }
    if let old = report.oldAudio {
        lines.append(
            "old audio is left on track \"\(track)\" after the new reading, between frame \(old.lowerBound) and frame "
                + "\(old.upperBound). Play that place, and delete what you do not want.")
    }
    lines += report.noClip.map {
        "file \"\($0.stem)\" is not on the timeline: it has no audio between the playhead and frame \(end)."
    }
    if report.losesReading {
        lines.append(
            "the session does not keep the old reading of track \"\(track)\". A backup has it: see `dirigible backup "
                + "list` and `dirigible backup revert`.")
    }
    return lines
}
