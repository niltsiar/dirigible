import DirigibleAudio
import DirigibleCore
import Foundation

/// What a running take replaces (decision 0017, **Record-over warning**).
extension SessionWindow {
    /// The names of the armed tracks with audio that the running take replaces, in view or not: after its start, or
    /// in its range. Empty with no take, and for a take that appends.
    var takeReplaces: [String] {
        guard let studio, case .recording = studio.transport, let recording = studio.session.recording else {
            return []
        }
        return recordOverTracks(
            studio.session, recording.armedTracks, from: recording.playheadFrame, to: recording.range?.end
        ).map(\.name)
    }

    /// The second line of the take banner, or nil when the take replaces nothing.
    var takeReplacesText: String? {
        let names = takeReplaces
        guard !names.isEmpty, let studio, let recording = studio.session.recording else { return nil }
        return recordOverText(
            names, from: recording.playheadFrame, to: recording.range?.end, rate: studio.session.sampleRate)
    }

    /// An item of the record-over chip. Each item first saves the typed drafts, as a ruler press
    /// does. Show Clip shows the clip with the first start in the warning, and its lane.
    func recordOver(_ action: RecordOverAction) {
        commitDrafts()
        switch action {
        case .goToEnd: transport(.seek(.end))
        case .turnOffRecord(let track): armed.remove(track)
        case .showClip:
            guard let studio else { return }
            let tracks = studio.session.tracks
            let reached = shown.recordOver.reached.compactMap { reached -> (lane: Int, start: Frames)? in
                guard let lane = tracks.firstIndex(where: { $0.id == reached.track }),
                    let clip = tracks[lane].clips.first(where: { $0.id == reached.clip })
                else { return nil }
                return (lane, clip.start)
            }
            guard let first = reached.min(by: { $0.start < $1.start }) else { return }
            timelineView?.reveal(frame: max(studio.playhead, first.start), lane: first.lane)
        }
    }

    /// Esc before the start of a pre-roll take ends the take, as Stop does (decision 0070). While a take over a
    /// selection starts, it cancels the start, also at the microphone prompt. False with no such take.
    func cancelPreRoll() -> Bool {
        if startsRangeTake, !canStop {
            agentRecord.start = nil
            studio?.cancelStart()
            return true
        }
        guard studio?.preRollFrame != nil else { return false }
        Task { await stop() }
        return true
    }
}

/// The line that a take replaces audio on the tracks `names`: all of it after `start`, or the range up to `end`.
/// `text` gives the value of a key.
func recordOverText(
    _ names: [String], from start: Frames, to end: Frames?, rate: Int, text: (L10n) -> String = { $0.text }
) -> String {
    let list = ListFormatter.localizedString(byJoining: names)
    guard let end else {
        return String(format: text(.consentRecordOver), list, timeDisplayText(start, rate: rate, playing: false))
    }
    return String(
        format: text(.takeReplacesRange), list, rangeTimeText(start, rate: rate, .down),
        rangeTimeText(end, rate: rate, .up))
}

/// An end of a range in a text: m:ss, or h:mm:ss from one hour, with the tenths when they are not zero.
/// The start takes `.down` and the end `.up`, so the text never names less than the range.
func rangeTimeText(_ frame: Frames, rate: Int, _ rounding: FloatingPointRoundingRule) -> String {
    let tenths = (Double(frame.count * 10) / Double(rate)).rounded(rounding)
    return rulerLabel(tenths / 10, tenths: Int(tenths) % 10 != 0)
}
