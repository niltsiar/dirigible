import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// Mute and solo C5 (decision 0039): a mute or solo change during play crossfades the first chunk
/// that the Player schedules after the update. Each update comes right after the play starts. The
/// play schedules `Player.depth` chunks, and a tick schedules no more before a pull, so the
/// crossfade chunk is output frames 14,400..<19,200.
extension PlayerTests {
    /// Output frame k of n is old x (1 - k/n) + new x k/n.
    func crossfade(_ old: [[Float]], _ new: [[Float]]) -> [[Float]] {
        zip(old, new).map { (a: [Float], b: [Float]) -> [Float] in
            let n = Float(a.count)
            return a.indices.map { (k: Int) -> Float in
                let t = Float(k) / n
                return a[k] * (1 - t) + b[k] * t
            }
        }
    }
}

extension Player {
    /// Tests only: the output frames that the feed scheduled.
    var scheduledFrames: Int { feed?.scheduled ?? 0 }
}
