import DirigibleAudio
import Foundation

/// The Language pop-up of the sheet (UI council C-3 and U21).
enum TranscribeLanguages {
    /// The whisper codes of the preferred languages of the user, in order, with no repeat.
    static func preferred(_ identifiers: [String], supported: [String] = WhisperLanguage.codes) -> [String] {
        var seen: [String] = []
        for identifier in identifiers {
            guard let code = Locale.Language(identifier: identifier).languageCode?.identifier,
                supported.contains(code), !seen.contains(code)
            else { continue }
            seen.append(code)
        }
        return seen
    }

    /// The first selection: the last choice, else the app language when whisper supports it, else
    /// Automatic. A wrong detection from silence or crosstalk costs a full rerun.
    static func first(stored: String?, appLanguage: String?, supported: [String] = WhisperLanguage.codes)
        -> WhisperLanguage
    {
        if stored == "auto" { return .automatic }
        if let stored, supported.contains(stored) { return .code(stored) }
        if let appLanguage, let code = Locale.Language(identifier: appLanguage).languageCode?.identifier,
            supported.contains(code)
        {
            return .code(code)
        }
        return .automatic
    }

    static func stored(_ language: WhisperLanguage) -> String {
        switch language {
        case .automatic: "auto"
        case .code(let code): code
        }
    }

    /// The name of a code in the language of the app, else the code.
    static func name(_ code: String, locale: Locale = .current) -> String {
        locale.localizedString(forLanguageCode: code) ?? code
    }

    /// All codes by name.
    static func byName(_ codes: [String], locale: Locale = .current) -> [String] {
        codes.sorted {
            name($0, locale: locale).localizedStandardCompare(name($1, locale: locale)) == .orderedAscending
        }
    }
}
