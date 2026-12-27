import Foundation
import Testing

@testable import DirigibleCore

/// The URL and the image of a marker in the session and in `session.xml` version 7 (run
/// 2026-10-11-chapters-in-file, criteria C1, C2).
struct MarkerFieldTests {
    let package = TestTemp.root
        .appending(path: "MarkerFieldTests-\(UUID().uuidString)/Markers.dirigible")

    static let image = "0B3C5B2E-6F1A-4D2B-9E57-1C8F2A9D4E60.png"

    static func chapter(url: String? = nil, image: String? = nil) throws -> Marker {
        Marker(
            id: "c1", name: "Intro", position: 48_000, kind: .chapter, url: try url.map(WebURL.init),
            image: try image.map(ArtworkName.init))
    }

    /// A URL of `count` ASCII bytes.
    static func url(bytes count: Int) -> String {
        let head = "https://example.com/"
        return head + String(repeating: "a", count: count - head.utf8.count)
    }

    /// The XML text of a session with `marker`, with its version attribute set to `version` and
    /// each pair of `replacing` applied.
    func xml(_ marker: Marker, version: Int, replacing: [(String, String)] = []) throws -> Data {
        var session = Session(sampleRate: 48_000)
        try session.setMarker(marker)
        try session.write(to: package)
        var text = try String(contentsOf: package.appending(path: "session.xml"), encoding: .utf8)
        text = text.replacingOccurrences(of: "version=\"\(session.fileVersion)\"", with: "version=\"\(version)\"")
        for (old, new) in replacing { text = text.replacingOccurrences(of: old, with: new) }
        return Data(text.utf8)
    }
}
