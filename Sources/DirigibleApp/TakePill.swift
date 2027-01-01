import DirigibleAudio
import SwiftUI

extension RangeTakeClock.State {
    var symbol: String {
        switch self {
        case .wait: "pause.fill"
        case .read: "record.circle"
        case .done: "checkmark"
        }
    }

    var word: L10n {
        switch self {
        case .wait: .takePillWait
        case .read: .takePillRead
        case .done: .takePillDone
        }
    }

    var seconds: Int? {
        switch self {
        case .wait(let seconds), .read(let seconds): seconds
        case .done: nil
        }
    }

    var isFilled: Bool {
        if case .read = self { true } else { false }
    }
}

extension SessionWindow {
    /// The clock of the pill in `place`, or nil when the pill is in the other place or the take has none: a take with no
    /// fixed range, and an agent take.
    func takePillClock(in place: TakePill.Place) -> RangeTakeClock? {
        guard let studio, case .recording(let take) = studio.transport, agentRecord.take?.take != take else {
            return nil
        }
        let showsText = showsTranscript && !studio.session.transcriptNames.isEmpty
        return showsText == (place == .transcript) ? rangeTakeClock : nil
    }

    func countPill(_ place: TakePill.Place) { pillRuns[place, default: 0] += 1 }
}

/// The state and the seconds of a take over a range, in large digits where the person reads (decision 0023). The take
/// banner has the same facts, so VoiceOver skips the pill. A tick runs only the content of its `TimelineView`.
struct TakePill: View {
    enum Place {
        case transcript, headers

        /// The ruler band over the track headers is 24 pt high.
        var digits: Double { self == .transcript ? 24 : 17 }
        var text: Double { self == .transcript ? 15 : 11 }
        var height: Double { self == .transcript ? 30 : 20 }
    }

    /// White on `systemRed` has a contrast of 3.6, too low for the small word. Here it is 5.9.
    private static let red = Color(red: 0.784, green: 0.078, blue: 0.118)

    let model: SessionWindow
    let clock: RangeTakeClock
    let place: Place

    var body: some View {
        TimelineView(.explicit(clock.ticks(every: model.bannerTick))) { _ in
            let _ = model.countPill(place)
            let state = clock.state()
            ViewThatFits(in: .horizontal) {
                pill(state, showsWord: true)
                pill(state, showsWord: false)
            }
        }
        .onDisappear { model.pillRuns[place] = nil }
        .accessibilityHidden(true)
    }

    private func pill(_ state: RangeTakeClock.State, showsWord: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: state.symbol)
            if showsWord { Text(state.word.key) }
            if let seconds = state.seconds {
                Text(verbatim: String(seconds)).font(.system(size: place.digits, weight: .semibold).monospacedDigit())
            }
        }
        .font(.system(size: place.text, weight: .semibold))
        .fixedSize()
        .foregroundStyle(state.isFilled ? Color.white : Color.primary)
        .padding(.horizontal, 8)
        .frame(height: place.height)
        .background {
            if state.isFilled { Capsule().fill(Self.red) } else { Capsule().strokeBorder(.secondary, lineWidth: 1.5) }
        }
    }
}
