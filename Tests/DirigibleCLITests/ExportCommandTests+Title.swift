import DirigibleCore
import Foundation
import Testing

extension ExportCommandTests {
    /// An episode with a title, so that an MP3 or M4A export of it prints no title warning.
    static func titledEpisode() throws -> Episode {
        var episode = Episode()
        episode.title = try EpisodeLine("Episode 1")
        return episode
    }
}
