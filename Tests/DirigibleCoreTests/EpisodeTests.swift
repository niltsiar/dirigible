import Foundation
import Testing

@testable import DirigibleCore

/// The typed episode fields (decision 0045, criterion C3): each type refuses a bad value at the
/// boundary, with a message, and a whitespace-only text is no value.
struct EpisodeTests {
    /// Expects `body` to throw an `EpisodeFieldError` whose message has `text`.
    func expectRefused(
        _ text: String, sourceLocation: SourceLocation = #_sourceLocation,
        _ body: () throws -> Void
    ) {
        do {
            try body()
            Issue.record("no refusal; expected \"\(text)\"", sourceLocation: sourceLocation)
        } catch {
            let message = (error as? EpisodeFieldError)?.message ?? "\(error)"
            #expect(message.contains(text), "message: \(message)", sourceLocation: sourceLocation)
        }
    }

    @Test func aLanguageCodeHasThreeLowercaseLettersAndMapsBCodesToTCodes() throws {
        #expect(try LanguageCode("spa").code == "spa")
        #expect(try LanguageCode("fre").code == "fra")
        #expect(try LanguageCode("ger").code == "deu")
        // The reader does not use ICU data: any three lowercase letters pass.
        #expect(try LanguageCode("xxx").code == "xxx")
        for bad in ["es", "xx1", "SPA", "spañ", "span"] {
            expectRefused("three lowercase letters") { _ = try LanguageCode(bad) }
        }
    }
}
