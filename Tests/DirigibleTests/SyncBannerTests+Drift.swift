import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// Decision 0077 D12: the drift lines of the result banner of Tools > Sync Clip to Track....
extension SyncBannerTests {
    static let first = "Moved the clip 3.4 s earlier."

    func fix(splits: [DriftSplit] = []) -> DriftFix {
        let clips = [ClipID("C")] + splits.indices.map { ClipID("C-\($0 + 2)") }
        return DriftFix(
            slope: 100e-6, across: 2_880, worstResidual: 19.2, splits: splits, clips: clips,
            files: clips.map { _ in "c drift" })
    }
}
