import Foundation
import Testing

@testable import DirigibleCore

/// The scratch folder of a debleed render (decision 0087 choice 3) that a crash leaves in the
/// package.
extension SessionFileTests {
    /// A `.debleed-<UUID>.tmp` folder with its files goes. A folder with another name stays: a name
    /// with no UUID, and a name with no leading dot.
    @Test func crashLeftDebleedScratchIsSwept() throws {
        try fullSession().write(to: package)
        let scratch = package.appending(path: ".debleed-\(UUID().uuidString).tmp")
        let kept = [".debleed-x.tmp", "debleed-\(UUID().uuidString).tmp"]
        for folder in [scratch] + kept.map({ package.appending(path: $0) }) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: folder.appending(path: "e.f32").path, contents: Data("x".utf8))
        }

        try fullSession().removeTemporaryFiles(in: package)

        #expect(
            try FileManager.default.contentsOfDirectory(atPath: package.path).sorted()
                == (kept + ["Clips", "session.xml"]).sorted())
    }
}
