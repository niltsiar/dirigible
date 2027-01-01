import Foundation
import Testing

@testable import DirigibleApp

/// A text names a control as the control does, in each table (decision 0010, **Checks**).
extension LocalizationTests {
    /// A text that names a command has the name that the menu or the button shows.
    @Test func aTextNamesACommandAsItsTitleDoes() throws {
        for language in AppLanguage.allCases.map(\.rawValue) {
            let table = try stringsTable(language)
            for (text, titles) in namedCommands {
                let value = try #require(table[text.rawValue], "\(language) \(text.rawValue)")
                for title in titles {
                    let name = try #require(table[title.rawValue], "\(language) \(title.rawValue)")
                        .trimmingCharacters(in: CharacterSet(charactersIn: "\u{2026}").union(.whitespaces))
                    #expect(value.contains(name), "\(language) \(text.rawValue): \(name) in \(value)")
                }
            }
        }
    }

    /// The readout of a drag and the label at the playhead start with the label of the clip field.
    @Test func aClipValueHasOneName() throws {
        let pairs: [(field: L10n, longer: L10n)] = [
            (.inspectorFadeIn, .timelineReadoutFadeIn), (.inspectorFadeOut, .timelineReadoutFadeOut),
            (.inspectorGain, .timelineReadoutGain), (.inspectorGain, .inspectorGainAtPlayhead),
        ]
        for language in AppLanguage.allCases.map(\.rawValue) {
            let table = try stringsTable(language)
            for (field, longer) in pairs {
                let name = try #require(table[field.rawValue], "\(language) \(field.rawValue)")
                let text = try #require(table[longer.rawValue], "\(language) \(longer.rawValue)")
                #expect(text.lowercased().hasPrefix(name.lowercased()), "\(language): \(name) and \(text)")
            }
        }
    }
}

/// The texts that name a command, with the titles that they name.
private let namedCommands: [(text: L10n, titles: [L10n])] = [
    (.trackFollowHelp, [.menuTrack, .menuTrackFollowRipples]),
    (.trackFollowTurnOff, [.menuTrackFollowRipples]),
    (.alertFollowOverlapBody, [.menuTrackFollowRipples]),
    (.errorRippleFollowOnly, [.menuTrackFollowRipples]),
    (.sheetDenoiseMixedNoise, [.sheetDenoiseApply]),
    (.sheetDenoiseMixedHum, [.sheetDenoiseApply]),
    (.errorDenoiseTrackRole, [.sheetDenoiseApply]),
    (.sheetDebleedNoTake, [.sheetDebleedApply]),
    (.sheetDebleedDevice, [.sheetDebleedApply]),
    (.binsEmptyHint, [.menuEditAddToBin]),
    (.favoritesEmptyHint, [.menuEditAddToFavorites]),
    (.errorExportArtwork, [.menuFileEpisodeInfo]),
    (.bannerExportTitleMissing, [.menuFileEpisodeInfo]),
    (.bannerSavesNothing, [.transportStop]),
    (.errorExportChapterImage, [.menuMarkers, .menuMarkersInfo]),
    (.alertPlaceNoClip, [.menuUnplacedPlacePlayhead]),
    (.takeRangeLost, [.menuFileRevertTo]),
    (.errorSegmentNoSidecar, [.menuUnplacedPlacePlayhead]),
    (.errorSegmentNewerAnchor, [.menuUnplacedPlacePlayhead]),
    (.errorSegmentNoAlignment, [.menuUnplacedPlacePlayhead]),
    (.sheetRepairDeclipNote, [.menuToolsLevel]),
    (.errorStudioMatchNoTarget, [.menuTrackMatch]),
    (.matchRefusedTrack, [.menuTrackMatch]),
    (.trackMatchReferenceHelp, [.menuTrackMatchReference]),
    (.trackStateRetryStopped, [.menuRecordMonitor]),
    (.emptyCall, [.menuTrackAddCall]),
    (.panelExportNoteTitle, [.menuFileEpisodeInfo]),
    (.sheetTranscribeNoteNone, [.sheetTranscribeReplaceExisting]),
    (.errorTranscriptUnloaded, [.menuFileImportTranscript]),
]
