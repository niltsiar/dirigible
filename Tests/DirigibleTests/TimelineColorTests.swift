import AppKit
import Darwin
import DirigibleCore
import Testing

@testable import DirigibleApp

/// The window server did not show the window at its frame within the limit of the capture.
struct WindowCaptureError: Error, CustomStringConvertible {
    let description: String
}

/// Timeline-layer criterion 5: the lanes show the colors of the `draw(_:)` path of main on screen.
/// A snapshot (`cacheDisplay`) is not the screen: it draws a `draw(_:)` view with color matching
/// (clip red 196), but it copies the contents of a layer with no matching (clip red 209, the
/// same for an sRGB image as for the tagged surface). So the test reads a capture of the window.
@Suite(.serialized) @MainActor struct TimelineColorTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    /// A capture of `window` on screen, in the color space of the display, when the window server
    /// shows the window at its frame. `shot` gives an image and the window server bounds of the
    /// window. The capture API is deprecated in macOS 14 and has no replacement without a
    /// permission prompt, so the test calls it through its symbol, with no deprecation warning.
    /// It takes one more shot, 50 ms after the first shot past the limit. A stall can queue a
    /// main-queue job behind the poll, and that job runs before the last shot.
    static func capture(
        _ window: NSWindow, limit: Duration = .seconds(30),
        shot: @MainActor (NSWindow) throws -> (CGImage?, CGRect?) = shot
    ) async throws -> CGImage {
        let end = ContinuousClock.now + limit
        let frame = screenBounds(of: window)
        let size = (
            Int((frame.width * window.backingScaleFactor).rounded()),
            Int((frame.height * window.backingScaleFactor).rounded())
        )
        var expired = false
        while true {
            let (image, bounds) = try shot(window)
            if let image, bounds == frame, (image.width, image.height) == size { return image }
            guard !expired else {
                let pixels = image.map { "\($0.width) x \($0.height) px" } ?? "no image"
                throw WindowCaptureError(
                    description: "the window server did not show the window at \(frame) (\(size.0) x \(size.1) px) "
                        + "within \(limit): last \(pixels) at \(String(describing: bounds))")
            }
            expired = ContinuousClock.now >= end
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    /// An image of the window and its window server bounds, read before and after the image: nil
    /// when they differ.
    static func shot(_ window: NSWindow) throws -> (CGImage?, CGRect?) {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let symbol = try #require(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"))
        let before = serverBounds(of: window)
        // Options: the one window (8); image: the bounds with no frame (1) at the best resolution (8).
        let image = unsafeBitCast(symbol, to: Capture.self)(.null, 8, UInt32(window.windowNumber), 1 | 8)?
            .takeRetainedValue()
        let after = serverBounds(of: window)
        return (image, before == after ? after : nil)
    }

    /// The bounds of the window in the window list of the window server (top-left origin).
    static func serverBounds(of window: NSWindow) -> CGRect? {
        let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(window.windowNumber))
        guard let info = (list as? [[String: Any]])?.first,
            let bounds = info[kCGWindowBounds as String] as? NSDictionary
        else { return nil }
        return CGRect(dictionaryRepresentation: bounds)
    }

    /// The frame of the window in the coordinates of the window server: the origin at the top left
    /// of the main display.
    static func screenBounds(of window: NSWindow) -> CGRect {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let frame = window.frame
        return CGRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: frame.height)
    }
}
