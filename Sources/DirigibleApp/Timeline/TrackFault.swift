import DirigibleAudio
import Foundation

/// The text that VoiceOver says for a fault of the track `track`, or nil for a state that is no
/// fault (decision 0023). `source` is the app of an app route, and `text` gives the value of a key.
func trackFaultText(
    _ state: LiveTrack.State, track: String, source: String, text: (L10n) -> String = { $0.text }
) -> String? {
    func say(_ key: L10n, _ arguments: any CVarArg...) -> String {
        String(format: text(key), locale: .current, arguments: arguments)
    }
    return switch state {
    case .recording, .monitoring: nil
    case .deviceLost: say(.announceTrackDeviceLost, track)
    case .writeFailed: say(.announceTrackWriteFailed, track)
    case .notStarted: say(.announceTrackNotStarted, track)
    case .waitingForApp: say(.announceTrackWaiting, track, source)
    case .noSignal: say(.announceTrackNoSignal, track)
    case .retryStopped: say(.trackStateRetryStopped)
    case .noSound: say(.trackStateNoSound, source)
    case .noAccess: say(.trackStateNoAccess, source)
    }
}
