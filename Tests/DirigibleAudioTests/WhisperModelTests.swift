import Foundation
import Testing

@testable import DirigibleAudio

struct WhisperModelTests {
    @Test func aFileOfTheWrongSizeGivesNoCheckedModel() throws {
        let folder = try TemporaryFolder()
        try Data(count: 1_000).write(to: folder.url.appending(path: WhisperModel.tinyQ51.fileName))
        #expect(WhisperModel.tinyQ51.checked(in: folder.url) == nil)
        #expect(WhisperModel.base.checked(in: folder.url) == nil)
    }

    /// Gate 1 item 3. A link in the model folder counts with the size and the hash of its target,
    /// not with the size of the link.
    @Test func aLinkToAGoodFileMatchesWithItsTarget() throws {
        let folder = try TemporaryFolder()
        let link = folder.url.appending(path: vadFileName)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: WhisperModelStoreTests.bundledVAD)
        #expect(fileMatches(link, byteCount: vadByteCount, sha256: vadSHA256))
    }
}
