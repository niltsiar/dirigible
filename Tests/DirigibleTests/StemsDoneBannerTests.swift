import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The banners of a stem export (decision 0078): the clip warning comes first, each stem over 0 dBFS
/// is named, and a stop says that no stem was written.
struct StemsDoneBannerTests {
    let folder = URL(filePath: "/Exports/Show Stems", directoryHint: .isDirectory)

    func file(_ name: String, peak: Float) -> StemFile { StemFile(name: name, tracks: ["t1"], samplePeak: peak) }

    func shown(_ files: [StemFile], mixPeak: Float? = nil) -> StemsShown {
        StemsShown(outcome: .done(folder: folder, files: files, mixPeak: mixPeak), revision: 3)
    }

    /// C9: the folder is outside the window, so a clean finish shows one info banner with the stem count
    /// and the folder name. Its text has a form for 1 stem, so 1 does not read "1 stems".
    @Test func aCleanFinishShowsOneInfoBannerNamingTheFolder() throws {
        let files = [file("01 Host.wav", peak: 0.5), file("02 Guest.wav", peak: 0.5)]

        let banners = shown(files).banners

        #expect(banners == [.stemsDone(folder: folder, count: 2)])
        #expect(banners.first?.kind == .info)
        #expect(banners.first?.text == stemsDoneText(2, folder: "Show Stems"), "the text names the folder")
        #expect(banners.first?.announcement == nil, "the end of the run announces its own text once")
        let en = try stringsTable("en")
        #expect(stemsDoneText(2, folder: "Show Stems") { en[$0.rawValue] ?? "" } == "Exported 2 stems to Show Stems.")
        #expect(stemsDoneText(1, folder: "Show Stems") { en[$0.rawValue] ?? "" } == "Exported 1 stem to Show Stems.")
    }

    /// VoiceOver hears the end of a split export and of a stem export in this text.
    @Test func theAnnouncementOfOneFileHasItsOwnText() {
        let one = folder.appending(path: "01 Host.wav")
        let two = folder.appending(path: "02 Guest.wav")

        #expect(exportSetDoneText([one], nil, nil) == "announce.export.set.done.one")
        #expect(exportSetDoneText([one, two], nil, nil) == "announce.export.set.done")
        #expect(exportSetDoneText([one], -16, -16).hasPrefix("announce.export.set.done.one "), "then the loudness")
    }

    @Test func theBannerNamesEachClippedStem() throws {
        let files = [file("01 Host.wav", peak: 1.4), file("02 Guest.wav", peak: 1.1), file("03 Bed.wav", peak: 0.5)]

        let banners = shown(files, mixPeak: 1.3).banners

        #expect(banners.prefix(2) == [.stemsClipped(["01 Host.wav", "02 Guest.wav"]), .stemsMixClipped])
        let (en, es) = (try stringsTable("en"), try stringsTable("es"))
        for table in [en, es] {
            let text = stemsClippedText(["01 Host.wav", "02 Guest.wav"]) { table[$0.rawValue] ?? $0.rawValue }
            #expect(text.contains("01 Host.wav") && text.contains("02 Guest.wav"), Comment(rawValue: text))
        }
        #expect(shown(files, mixPeak: 1).banners.contains(.stemsMixClipped) == false, "a mix peak of 1.0 gives no line")
    }
}
