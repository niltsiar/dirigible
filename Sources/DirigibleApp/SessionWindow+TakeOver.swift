import DirigibleAudio
import DirigibleCore
import Foundation

/// What a running take replaces (decision 0017, **Record-over warning**).
extension SessionWindow {
    /// The names of the armed tracks with audio after the start of the running take, in view or
    /// not. Empty with no take, and for a take that appends.
    var takeReplaces: [String] {
        guard let studio, case .recording = studio.transport, let recording = studio.session.recording else {
            return []
        }
        return recordOverTracks(studio.session, recording.armedTracks, from: recording.playheadFrame).map(\.name)
    }

    /// The second line of the take banner, or nil when the take replaces nothing.
    var takeReplacesText: String? {
        let names = takeReplaces
        guard !names.isEmpty, let studio, let recording = studio.session.recording else { return nil }
        return L10n.consentRecordOver.format(
            ListFormatter.localizedString(byJoining: names),
            timeDisplayText(recording.playheadFrame, rate: studio.session.sampleRate, playing: false))
    }
}
