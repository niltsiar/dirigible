import DirigibleAudio
import DirigibleCore

/// The warning lines of the last take, with one text for the commands and for `session_info`. `order` gives the order
/// of the tracks. A cancelled take has no line of its result.
package func takeWarnings(
    _ take: TakeResult?, _ reports: [RangeReport], order: [TrackID], sampleRate: Int
) -> [String] {
    let take = take?.isCancelled == true ? nil : take
    var lines = take?.end == .diskLow ? ["the take stopped early because the disk is almost full."] : []
    lines += gapWarnings(take?.gaps ?? [:], order: order)
    lines += order.compactMap { track in
        take?.droppedFrames[track].map { "track \"\(track)\" lost \($0) frames in the take." }
    }
    lines += order.compactMap { track in
        take?.silent[track].map {
            "track \"\(track)\" got only silence from \($0); check System Audio Recording in Privacy & Security."
        }
    }
    lines += order.filter { take?.noSignal.contains($0) ?? false }.map {
        "track \"\($0)\" got no signal; check the microphone."
    }
    lines += order.filter((take?.lateStarts(besides: reports) ?? []).contains).map {
        "track \"\($0)\" started recording late, so the start of the take is missing from it."
    }
    return lines + rangeWarnings(reports, order: order, sampleRate: sampleRate)
}

package func gapWarnings(_ gaps: [TrackID: TakeResult.Gap], order: [TrackID]) -> [String] {
    order.compactMap { track in
        switch gaps[track] {
        case .deviceLost: "track \"\(track)\" lost its device during the take."
        case .writeFailed: "track \"\(track)\" had a write error during the take."
        case nil: nil
        }
    }
}

/// `newer` is the version of a sidecar that this app is too old to read.
package func unplacedWarning(_ segment: SegmentName, newer: Int? = nil) -> String {
    "\(captureFolderName)/\(segment.cafName) is not on the timeline"
        + (newer.map { ": its sidecar was made by a newer version of Dirigible (version \($0))" } ?? "") + "."
}

package func pendingWarning(_ error: StudioError, package: String) -> String {
    "\(error.message(package: package)) The take is still pending."
}

package func secondCopyWarning(_ cause: SecondCopyCause) -> String {
    let text =
        switch cause {
        case .notAvailable: "its folder or disk is not there"
        case .full: "its disk is full"
        case .writeFailed(let status): "a write error (status \(status))"
        case .tooSlow: "its disk is too slow, so frames were dropped"
        case .unfinished: "it did not end by the stop deadline"
        }
    return "the second copy is not complete: \(text)."
}

/// Each warning that the window of `studio` shows for its last take.
@MainActor
func liveTakeWarnings(_ studio: Studio, package: String) -> [String] {
    let session = studio.session
    var lines: [String] = []
    if studio.pendingTake != nil, let error = studio.takeError {
        lines.append(pendingWarning(error, package: package))
    }
    lines += studio.unplacedSegments.map { unplacedWarning($0) }
    lines += takeWarnings(
        studio.lastTake, studio.rangeReports, order: session.tracks.map(\.id), sampleRate: session.sampleRate)
    if let take = studio.lastTake, !take.isCancelled, case .incomplete(_, let cause)? = take.secondCopy {
        lines.append(secondCopyWarning(cause))
    }
    return lines
}
