import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// C18 of decision 0053: the lane menu has Duplicate.
extension LaneMenuTests {
    /// Duplicate is the last item of group 1 with a range or a clip set, and it is enabled. It is no
    /// ripple, so a pending or split take does not hide it, but no selection and a take do. Control:
    /// the same call with `selection` false.
    @Test func duplicateIsLastInTheFirstGroup() {
        func menu(
            selection: Bool = true, clips: Bool = false, ripple: Bool = true, canEdit: Bool = true
        ) -> [[LaneMenu.Item]] {
            groups(selection: selection, clips: clips, split: false, canEdit: canEdit, canRipple: ripple)
        }
        func first(_ groups: [[LaneMenu.Item]]) -> [TimelineCommand] { groups[0].map(\.command) }
        #expect(first(menu()) == [.cut, .copy, .paste, .fill, .insert, .replace, .duplicate], "a range")
        #expect(first(menu(clips: true)) == [.cut, .copy, .paste, .insert, .duplicate], "a clip set")
        #expect(first(menu(ripple: false)) == [.copy, .paste, .fill, .duplicate], "pending take, range")
        #expect(first(menu(clips: true, ripple: false)) == [.cut, .copy, .paste, .duplicate], "pending take, set")
        #expect(menu()[0].last == LaneMenu.Item(command: .duplicate, enabled: true))
        #expect(first(menu(selection: false)) == [.cut, .copy, .paste, .insert], "no selection")
        #expect(!menu(canEdit: false).joined().map(\.command).contains(.duplicate), "a take")
    }
}
