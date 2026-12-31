import DirigibleAudio
import DirigibleCore
import Foundation

/// The take sync lines of the Episode inspector (decision 0061): one line for each take that is out of sync, in
/// take order, then one line for each anchor read fault. A take in sync has no line. `text` gives the value of a
/// key.
func takeSyncLines(
    _ sync: [Int: TakeSync], faults: [FinalizeError], sampleRate: Int, text: (L10n) -> String = { $0.text }
) -> [String] {
    sync.sorted { $0.key < $1.key }.compactMap { take, state -> String? in
        guard case .broken(let from, _) = state else { return nil }
        return String(format: text(.episodeTakeSyncBroken), take, takeSyncClock(from, rate: sampleRate))
    } + faults.map { String(format: text(.episodeTakeSyncFault), $0.fault.file) }
}
