import AppKit
import Foundation
import Testing

@testable import DirigibleApp

/// The Index item of the session toolbar.
extension ToolbarWindowTests {
    func indexItem(_ chrome: SessionChrome) throws -> (NSToolbarItem, NSButton) {
        let item = try #require(chrome.toolbar.items.first { $0.itemIdentifier == ToolbarItemID.index.identifier })
        return (item, try #require(item.view as? NSButton))
    }

    @Test func theIndexItemTogglesThePane() async throws {
        let (model, _, chrome) = try await open("index-toggle")
        let (_, button) = try indexItem(chrome)
        #expect(chrome.toolbar.items.first?.itemIdentifier.rawValue == "view.index", "the item is not the first one")
        try #require(!model.leadingPane.shown)
        await until("the item is enabled") { button.isEnabled }
        button.performClick(nil)
        #expect(model.leadingPane.shown, "a click shows the pane")
        await until("the item shows its state") { button.state == .on }
        button.performClick(nil)
        #expect(!model.leadingPane.shown, "a click hides the shown pane")
        await until("the item shows its state") { button.state == .off }
        await model.close()
    }
}
