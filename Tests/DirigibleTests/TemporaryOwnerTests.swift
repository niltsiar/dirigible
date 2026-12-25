import AppKit
import Foundation
import Testing

/// The owners of the state that a test shares with the account: a preference domain and a named pasteboard.
@MainActor struct TemporaryOwnerTests {
    @Test func aPreferenceDomainGoesWithItsOwner() throws {
        let domain: String
        let file: URL
        do {
            let owner = TemporaryDefaults()
            domain = owner.domain
            file = owner.file
            owner.defaults.set("kept", forKey: "key")
            owner.defaults.synchronize()
            #expect(FileManager.default.fileExists(atPath: owner.file.path), "the write makes the file")
            #expect(!owner.file.path.contains("/Library/Preferences/"), "\(owner.file.path)")
        }

        #expect(!FileManager.default.fileExists(atPath: file.path), "the file stays after its owner")
        let next = try #require(UserDefaults(suiteName: domain))
        #expect(next.string(forKey: "key") == nil, "the value stays after its owner")
    }

    @Test func aPasteboardGoesWithItsOwner() {
        let name: NSPasteboard.Name
        do {
            let owner = TemporaryPasteboard()
            name = owner.board.name
            owner.board.clearContents()
            owner.board.setString("words", forType: .string)
            #expect(owner.board.string(forType: .string) == "words")
        }

        // A read by name makes the pasteboard again.
        let next = NSPasteboard(name: name)
        defer { next.releaseGlobally() }
        #expect(next.string(forType: .string) == nil, "the words stay after their owner")
    }
}
