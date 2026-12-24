import AppKit

/// The display of the Mac that runs the tests. A display link ticks, and a window draws all of its
/// content for a capture, only on a display that is on, in a session that is not locked.
enum DisplayState {
    static var isOn: Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return CGDisplayIsAsleep(CGMainDisplayID()) == 0 && session?["CGSSessionScreenIsLocked"] as? Bool != true
    }

    static let off = "the display is off or locked, and this test reads it: unlock the Mac and run it again"
}
