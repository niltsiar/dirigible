import Foundation
import Testing

@testable import DirigibleApp

/// The language preference (R13, decision 0010): the value of each choice, the read of the app
/// domain, and the write.
struct LanguageChoiceTests {
    /// C1: each language stores its code; System Language stores no key.
    @Test func valueOfEachChoice() {
        #expect(LanguageChoice.system.appleLanguages == nil)
        #expect(LanguageChoice.language(.german).appleLanguages == ["de"])
        #expect(LanguageChoice.language(.english).appleLanguages == ["en"])
        #expect(LanguageChoice.language(.spanish).appleLanguages == ["es"])
        #expect(LanguageChoice.language(.french).appleLanguages == ["fr"])
        #expect(LanguageChoice.language(.italian).appleLanguages == ["it"])
        #expect(LanguageChoice.language(.dutch).appleLanguages == ["nl"])
        #expect(LanguageChoice.language(.portuguese).appleLanguages == ["pt"])
        #expect(LanguageChoice.language(.portuguesePortugal).appleLanguages == ["pt-PT"])
    }

    /// C2: each language sets the key in the app domain; System Language removes it.
    @Test func writeSetsAndRemovesTheKey() {
        let preferences = TemporaryDefaults()
        let (defaults, domain) = (preferences.defaults, preferences.domain)
        let stored = { defaults.persistentDomain(forName: domain)?[LanguageChoice.key] as? [String] }
        LanguageChoice.language(.english).write(to: defaults)
        #expect(stored() == ["en"])
        LanguageChoice.language(.spanish).write(to: defaults)
        #expect(stored() == ["es"])
        #expect(LanguageChoice(defaults, domain: domain) == .language(.spanish))
        LanguageChoice.system.write(to: defaults)
        #expect(stored() == nil)
        #expect(LanguageChoice(defaults, domain: domain) == .system)
    }

    /// With no domain, the view neither reads nor writes: a write through `defaults` alone would
    /// store a choice that the pop-up then does not show (code gate item 1).
    @MainActor @Test func noDomainNeitherReadsNorWrites() {
        let preferences = TemporaryDefaults()
        let defaults = preferences.defaults
        #expect(SettingsView(defaults: defaults, domain: nil).defaults == nil)
        #expect(SettingsView(defaults: defaults, domain: preferences.domain).defaults === defaults)
    }
}
