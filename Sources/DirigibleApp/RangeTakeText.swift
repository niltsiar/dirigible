import DirigibleAudio
import DirigibleCore
import Foundation
import SwiftUI

/// The time of a take over a range, for the person who reads. A count is in whole seconds, rounded up.
struct RangeTakeClock: Equatable {
    enum State: Equatable {
        /// The seconds to the start of the range.
        case wait(Int)
        /// The seconds to the end of the range.
        case read(Int)
        /// The range is over, and the old audio plays.
        case done
    }

    /// The start of the range (`Studio.takeStartInstant`).
    let start: ContinuousClock.Instant
    let length: Duration
    /// The pre-roll of the take in seconds. The range starts a short time after it, and the count never shows
    /// that time as one more second.
    let preRoll: Int

    private var end: ContinuousClock.Instant { start.advanced(by: length) }

    private static func seconds(_ duration: Duration) -> Int { Int((duration / .seconds(1)).rounded(.up)) }

    func state(at now: ContinuousClock.Instant = .now) -> State {
        if now < start { return .wait(min(preRoll, Self.seconds(start - now))) }
        return now < end ? .read(Self.seconds(end - now)) : .done
    }

    /// `date`, which is the time `now`, and then each later change of the state. A tick comes 50 ms after its change,
    /// because a tick of SwiftUI that comes early would show the old second until the next tick. A `step` under 1 s adds
    /// ticks between the changes. SwiftUI draws no content for the last date of a schedule, so that date is no change.
    func ticks(at now: ContinuousClock.Instant = .now, date: Date = .now, every step: Double = 1) -> [Date] {
        func times(before last: ContinuousClock.Instant, for length: Duration) -> [ContinuousClock.Instant] {
            let count = Int((length / .seconds(step)).rounded(.up))
            return (0..<count).reversed().map { last.advanced(by: .seconds(-step * Double($0))) }
        }
        let later = (times(before: start, for: .seconds(preRoll)) + times(before: end, for: length)).filter { $0 > now }
        return [date] + later.map { date.addingTimeInterval((($0 - now) / .seconds(1)) + 0.05) } + [.distantFuture]
    }

    /// The text of the take banner. `table` gives the value of a key.
    func text(take: Int, at now: ContinuousClock.Instant = .now, table: (L10n) -> String = { $0.text }) -> String {
        func time(_ seconds: Int) -> String { Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond)) }
        switch state(at: now) {
        case .wait(let seconds): return String(format: table(.takeRangeWait), take, time(seconds))
        case .read(let seconds): return String(format: table(.takeRangeRead), take, time(seconds))
        case .done: return String(format: table(.takeRangeDone), take)
        }
    }
}

extension SessionWindow {
    /// Nil for each take that `recordSelection` did not start, also while the start of an agent take runs.
    var rangeTakeClock: RangeTakeClock? {
        guard let preRoll = rangePreRoll, let studio, let start = studio.takeStartInstant,
            let recording = studio.session.recording, let range = recording.range, range.length == .fixed
        else { return nil }
        let frames = range.end - recording.playheadFrame
        return RangeTakeClock(
            start: start, length: .seconds(Double(frames.count) / Double(studio.session.sampleRate)),
            preRoll: preRoll)
    }
}

/// The banner row of a take of the user over a range. The content of the ticks reads no observed value
/// (`TakeBannerTests`).
struct RangeTakeRow: View {
    let model: SessionWindow
    let clock: RangeTakeClock
    let take: Int
    let detail: String?

    var body: some View {
        TimelineView(.explicit(clock.ticks(every: model.bannerTick))) { _ in
            let _ = model.countBannerRun()
            BannerRow(kind: .recording, text: clock.text(take: take), detail: detail)
        }
    }
}
