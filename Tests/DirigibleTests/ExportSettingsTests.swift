import DirigibleAudio
import DirigibleCore
import DirigibleMCP
import Foundation
import Testing

@testable import DirigibleApp

/// Export run criterion 29: the pop-ups of the save panel give the export options and the file
/// extension, and each change is stored at once, so a Cancel of the panel keeps it.
@MainActor struct ExportSettingsTests {
    let preferences = TemporaryDefaults()
    var defaults: UserDefaults { preferences.defaults }
    static var intro: String { L10n.exportChapterIntro.text }

    @Test func theOptionsMapAndComeBack() {
        let settings = ExportSettings(defaults: defaults)
        #expect(
            settings.options
                == ExportOptions(
                    format: .mp3(.k128), layout: .stereo, rate: .session, loudness: .podcast, introTitle: Self.intro))
        #expect(settings.fileExtension == "mp3" && settings.contentType.preferredFilenameExtension == "mp3")
        #expect(ExportSettings(defaults: defaults, sessionRate: 96_000).format == .wav, "MP3 has no 96 kHz")

        settings.format = .flac
        settings.bits = .bits16
        #expect(settings.options.format == .flac(.bits16) && settings.fileExtension == "flac")
        settings.format = .aac
        settings.bitRate = .k96
        settings.layout = .mono
        settings.rate = .hz44100
        #expect(
            settings.options
                == ExportOptions(
                    format: .aac(.k96), layout: .mono, rate: .hz44100, loudness: .podcast, introTitle: Self.intro))
        #expect(settings.fileExtension == "m4a" && settings.contentType.preferredFilenameExtension == "m4a")

        // The panel closes with Cancel: nothing else runs. The next panel shows the same values.
        let again = ExportSettings(defaults: defaults)
        #expect(
            again.options
                == ExportOptions(
                    format: .aac(.k96), layout: .mono, rate: .hz44100, loudness: .podcast, introTitle: Self.intro))
        again.format = .wav
        again.rate = .hz48000
        #expect(
            ExportSettings(defaults: defaults).options
                == ExportOptions(
                    format: .wav(.bits16), layout: .mono, rate: .hz48000, loudness: .podcast, introTitle: Self.intro))

        // MP3 run criterion 14: MP3 takes the bit rate, and comes back from the defaults.
        again.format = .mp3
        again.bitRate = .k96
        #expect(again.options.format == .mp3(.k96))
        #expect(again.fileExtension == "mp3" && again.contentType == .mp3)
        #expect(ExportSettings(defaults: defaults).options.format == .mp3(.k96))
    }

    /// The panel says before Save that the file gets no title tag. A split export has no such line.
    @Test func theTitleNoteFollowsTheFormat() throws {
        let untitled = Session(sampleRate: 48_000)
        var episode = Episode()
        episode.title = try EpisodeLine("Pilot")
        var titled = untitled
        titled.setEpisode(episode)
        func shows(_ session: Session, _ format: ExportSettings.Format, _ files: ExportFiles = .one) -> Bool {
            let settings = ExportSettings(
                defaults: nil, lacksTitle: { ExportText.lacksTitleTag(session, format: $0) })
            settings.format = format
            settings.files = files
            return settings.showsTitleNote
        }

        #expect(shows(untitled, .mp3) && shows(untitled, .aac))
        #expect(!shows(untitled, .wav) && !shows(untitled, .flac))
        #expect(!shows(titled, .mp3))
        #expect(!shows(untitled, .mp3, .chapters))
    }
}
