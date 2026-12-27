import DirigibleCore
import Foundation
import Testing

/// `info`, `info --json`, and `session_info` show the compressor of each track whose compressor is
/// not off (decision 0084 D7, C10).
extension InfoCommandTests {
    /// Track `t1` has amount 50, `t2` a bypassed amount 100, and `t3` the compressor off.
    static func compressed() throws -> TemporaryPackage {
        var session = Session(sampleRate: 48_000)
        for track in ["t1", "t2", "t3"] { try session.addTrack(TrackID(track), name: track, layout: .mono) }
        try session.setCompressor([
            "t1": try TrackCompressorCommandTests.compressor(50),
            "t2": try TrackCompressorCommandTests.compressor(100, bypassed: true),
        ])
        return try TemporaryPackage(session)
    }
}
