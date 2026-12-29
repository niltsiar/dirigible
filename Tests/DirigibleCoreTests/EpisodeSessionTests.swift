import Foundation
import Testing

@testable import DirigibleCore

/// The episode in the session and in `session.xml` version 6 (decision 0045, criteria C1, C2).
struct EpisodeSessionTests {
    let package = TestTemp.root
        .appending(path: "EpisodeSessionTests-\(UUID().uuidString)/Episode.dirigible")

    static func fullEpisode() throws -> Episode {
        var episode = Episode()
        episode.title = try EpisodeLine("Episodio 12: Café & <ñandú>")
        episode.show = try EpisodeLine("The \"Show\"")
        episode.author = try EpisodeLine("Ana Pérez")
        episode.composer = try EpisodeLine("Iñaki & <Trío>")
        episode.number = try EpisodeNumber(12)
        episode.season = try EpisodeNumber(3)
        episode.date = try CalendarDate("2026-10-09")
        episode.language = try LanguageCode("spa")
        episode.copyright = try EpisodeLine("© 2026 Ana")
        episode.explicit = true
        episode.summary = EpisodeNotes("Short\ndescription")
        episode.notes = EpisodeNotes("  a\n\n\tb  ")
        episode.episodeURL = try WebURL("https://example.com/ep12")
        episode.feedURL = try WebURL("https://example.com/feed.xml")
        episode.guid = try EpisodeLine("urn:uuid:1234")
        episode.artwork = try ArtworkName("0B3C5B2E-6F1A-4D2B-9E57-1C8F2A9D4E60.png")
        return episode
    }

    /// The XML text of a session with `episode`, with its version attribute set to `version`.
    func xml(_ episode: Episode, version: Int) throws -> Data {
        var session = Session(sampleRate: 48_000)
        session.setEpisode(episode)
        try session.write(to: package)
        let text = try String(contentsOf: package.appending(path: "session.xml"), encoding: .utf8)
        return Data(
            text.replacingOccurrences(of: "version=\"\(session.fileVersion)\"", with: "version=\"\(version)\"").utf8)
    }

    @Test func anEpisodeRoundTripsThroughSessionXML() throws {
        let episode = try Self.fullEpisode()
        var session = Session(sampleRate: 48_000)
        session.setEpisode(episode)

        try session.write(to: package)
        let read = try Session(contentsOf: package)

        #expect(read.episode == episode, "read back: \(read.episode)")
        #expect(read == session)
        let text = try String(contentsOf: package.appending(path: "session.xml"), encoding: .utf8)
        #expect(text.contains("<notes>  a\n\n\tb  </notes>"), "the notes are element text")
    }

    @Test func anEmptyEpisodeKeepsTheVersionAndOneFieldGivesSix() throws {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.setMuted(true, tracks: ["t1"])
        session.setEpisode(Episode())
        #expect(session.fileVersion == 5, "an empty episode keeps version 5 of a muted track")

        var episode = Episode()
        episode.explicit = true
        session.setEpisode(episode)
        #expect(session.fileVersion == 6, "the explicit flag alone gives version 6")
        try session.write(to: package)
        #expect(
            try String(contentsOf: package.appending(path: "session.xml"), encoding: .utf8).contains("version=\"6\""))
        #expect(Session(sampleRate: 48_000).fileVersion == 1)
    }

    /// C1 of run complete-tags: the composer alone raises the version, and it reads back.
    @Test func aComposerRoundTripsAndRaisesTheVersion() throws {
        var session = Session(sampleRate: 48_000)
        var episode = Episode()
        episode.composer = try EpisodeLine("Iñaki & <Trío>")
        session.setEpisode(episode)
        #expect(session.fileVersion == 29)

        try session.write(to: package)
        let text = try String(contentsOf: package.appending(path: "session.xml"), encoding: .utf8)
        #expect(text.contains("version=\"29\""))
        #expect(try Session(contentsOf: package) == session)

        episode = try Self.fullEpisode()
        episode.composer = nil
        session.setEpisode(episode)
        #expect(session.fileVersion == 6, "an episode with no composer keeps version 6")
    }

    /// C2 of run complete-tags.
    @Test func theReaderRefusesAComposerBeforeItsVersion() throws {
        let episode = try Self.fullEpisode()
        #expect(throws: SessionFileError.invalidValue(element: "episode", attribute: "composer")) {
            try Session(xml: try xml(episode, version: 28))
        }
        #expect(throws: SessionFileError.unsupportedVersion(29), "a version 28 build") {
            try Session(xml: try xml(episode, version: 29), newest: 28)
        }
        #expect(try Session(xml: try xml(episode, version: 29)).episode == episode)
    }

    @Test func theReaderRefusesAnEpisodeBeforeVersionSix() throws {
        var episode = try Self.fullEpisode()
        episode.composer = nil
        #expect(throws: SessionFileError.invalidValue(element: "episode", attribute: "version")) {
            try Session(xml: try xml(episode, version: 5))
        }
        #expect(throws: SessionFileError.unsupportedVersion(6)) {
            try Session(xml: try xml(episode, version: 6), newest: 5)
        }
        #expect(try Session(xml: try xml(episode, version: 6)).episode == episode)
    }

    /// Seeded round trip: random field sets read back equal.
    @Test func randomEpisodesRoundTrip() throws {
        var random = SplitMix(seed: 45)
        let full = try Self.fullEpisode()
        let keys: [WritableKeyPath<Episode, EpisodeLine?>] = [
            \.title, \.show, \.author, \.composer, \.copyright, \.guid,
        ]
        for _ in 0..<20 {
            var episode = Episode()
            for key in keys where Bool.random(using: &random) { episode[keyPath: key] = full[keyPath: key] }
            if Bool.random(using: &random) {
                episode.number = try EpisodeNumber(Int.random(in: 1...999, using: &random))
            }
            if Bool.random(using: &random) { episode.notes = full.notes }
            if Bool.random(using: &random) { episode.episodeURL = full.episodeURL }
            episode.explicit = Bool.random(using: &random)
            var session = Session(sampleRate: 48_000)
            session.setEpisode(episode)
            try session.write(to: package)
            #expect(try Session(contentsOf: package).episode == episode)
        }
    }
}
