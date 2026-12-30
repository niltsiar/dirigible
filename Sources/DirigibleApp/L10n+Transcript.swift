import DirigibleCore

/// The texts of a refused correction of transcript words (decision 0023, Transcript pane).
extension L10n {
    /// The line under the field of the correction. `CorrectedText` and `Session.correctWords` throw these errors.
    static func correctionMessage(for error: SessionError) -> String {
        switch error {
        case .unknownWord, .wordsNotTogether: errorCorrectChanged.text
        case .correctionCrossesBorder: errorCorrectBorder.text
        case .noRoomForWords: errorCorrectRoom.text
        case .invalidText: errorCorrectText.text
        default: message(for: error, name: { $0.rawValue })
        }
    }
}
