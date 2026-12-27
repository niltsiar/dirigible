import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// C18 of decision 0076: the lane menu of one clip with a reference track has Sync Clip to Track.
extension LaneMenuTests {
    /// The item runs the command of the menu, so a click opens the sheet for that clip.
    @Test func theSyncItemOpensTheSheet() async throws {
        let (model, _, window, view) = try await lanes()
        let menu = try menu(view, 120, 10)
        let item = try #require(menu.items.first { $0.title == L10n.menuToolsSyncClip.text })
        #expect(item.isEnabled)
        _ = (item.target as AnyObject).perform(item.action, with: item)
        #expect(model.syncDraft?.reference == "t2", "\(String(describing: model.syncDraft))")
        window.close()
        await model.close()
    }
}
