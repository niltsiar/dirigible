import DirigibleCore
import Foundation
import Testing

/// `info`, `info --json`, and `session_info` show the ride layer of a clip as a summary, never as points
/// (decision 0060).
extension SessionViewTests {
    func points(_ pairs: [(Int, Double)]) throws -> GainEnvelope {
        try #require(GainEnvelope(pairs.map { GainEnvelope.Point(frame: Frames($0.0), gain: Gain(dB: $0.1)!) }))
    }

    /// The JSON object of clip `c1` of a view.
    static func clip(_ text: String) throws -> [String: Any] {
        let view = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        let tracks = try #require(view["tracks"] as? [[String: Any]])
        let clips = try #require(tracks.first?["clips"] as? [[String: Any]])
        return try #require(clips.first)
    }
}
