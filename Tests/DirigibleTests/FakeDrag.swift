import AppKit
import Foundation

@testable import DirigibleApp

/// The pasteboard of the fake drags. A test writes it and enters the drag with no await between.
@MainActor let dropBoard = NSPasteboard.withUniqueName()

/// A drag of `urls` at the lane point `point` of `view`.
@MainActor func fileDrag(_ urls: [URL], at point: NSPoint, in view: TimelineScrollView) -> FakeDrag {
    fileDrag(urls, atWindowPoint: view.lanes.convert(point, to: nil))
}

/// A drag of `urls` at the window point `point`.
@MainActor func fileDrag(_ urls: [URL], atWindowPoint point: NSPoint = .zero) -> FakeDrag {
    dropBoard.clearContents()
    dropBoard.writeObjects(urls.map { $0 as NSURL })
    return FakeDrag(dropBoard, at: point)
}

/// Enters, drops, and ends `drag` on `view`, as AppKit does after an accepted drop, then waits for
/// the import. False when the drag or the drop is refused.
@MainActor func drop(_ drag: FakeDrag, on view: NSView, _ model: SessionWindow) async -> Bool {
    guard view.draggingEntered(drag) == .copy, view.performDragOperation(drag) else { return false }
    view.concludeDragOperation(drag)
    view.draggingEnded(drag)
    await until("the import ends") { model.importJob == nil }
    return true
}

/// A drag that AppKit would give, with a pasteboard and a window point only (probe P5).
@MainActor final class FakeDrag: NSObject, @MainActor NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    let draggingLocation: NSPoint
    var numberOfValidItemsForDrop = 0

    init(_ pasteboard: NSPasteboard, at point: NSPoint) { (draggingPasteboard, draggingLocation) = (pasteboard, point) }

    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation {
        get { .default }
        set {}
    }
    var animatesToDestination: Bool {
        get { false }
        set {}
    }
    func enumerateDraggingItems(
        options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes classArray: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}

extension LaneDrop {
    /// No layer of the drop cue shows.
    var cueHidden: Bool { [tint, line, row, text].allSatisfy(\.isHidden) }
}
