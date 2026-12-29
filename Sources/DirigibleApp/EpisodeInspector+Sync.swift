import DirigibleAudio
import DirigibleCore
import Foundation

/// The take sync lines of the Episode inspector (decision 0061), as `dirigible info` gives them:
/// one line for each take with audio, in take order, then one line for each anchor read fault.
/// `text` gives the value of a key.
func takeSyncLines(
    _ sync: [Int: TakeSync], faults: [FinalizeError], sampleRate: Int, locale: Locale = .current,
    text: (L10n) -> String = { $0.text }
) -> [String] {
    let style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(3)).grouping(.never)
        .sign(strategy: .always()).rounded(rule: .toNearestOrAwayFromZero).locale(locale)
    return sync.sorted { $0.key < $1.key }.map { take, state in
        switch state {
        case .inSync(let offset):
            String(format: text(.episodeTakeSyncIn), take, (Double(offset) / Double(sampleRate)).formatted(style))
        case .broken(let from, _):
            String(format: text(.episodeTakeSyncBroken), take, takeSyncClock(from, rate: sampleRate))
        }
    } + faults.map { String(format: text(.episodeTakeSyncFault), $0.fault.file) }
}
