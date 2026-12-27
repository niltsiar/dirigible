import DirigibleCore
import Foundation
import Testing

/// `info`, `info --json`, and `session_info` show the noise gate of each track whose noise gate is
/// not off (decision 0088 D9, C10).
extension InfoCommandTests {
    /// Track `t1` has -40 dBFS and 6 dB, `t2` a bypassed standard noise gate, and `t3` the noise
    /// gate off.
    static func gated() throws -> TemporaryPackage {
        var session = Session(sampleRate: 48_000)
        for track in ["t1", "t2", "t3"] { try session.addTrack(TrackID(track), name: track, layout: .mono) }
        try session.setNoiseGate([
            "t1": try TrackNoiseGateCommandTests.gate(-40, 6),
            "t2": try TrackNoiseGateCommandTests.gate(-55, 20, bypassed: true),
        ])
        return try TemporaryPackage(session)
    }
}
