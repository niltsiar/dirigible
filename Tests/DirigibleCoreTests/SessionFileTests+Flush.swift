import Foundation
import Testing

@testable import DirigibleCore

/// A save is on the disk when it returns: it flushes the file, its folder, and the parent folder of
/// a new package (decision 0003).
extension SessionFileTests {
    private func savedText() throws -> String { try String(contentsOf: sessionXML, encoding: .utf8) }

    private func saveOldText() throws {
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: sessionXML)
    }

    /// Mode 0300 on the parent: the new package and its files are made, and only the open of the
    /// parent for its flush fails.
    @Test func aNewPackageWhoseParentDoesNotFlushThrows() throws {
        let parent = package.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        chmod(parent.path, 0o300)
        defer { chmod(parent.path, 0o755) }
        let session = Session(sampleRate: 48_000)

        #expect(throws: SessionFileError.writeFailed(step: "open", errno: EACCES)) {
            try session.write(to: package)
        }

        #expect(try Session(xml: Data(contentsOf: sessionXML)) == session, "the file came before the fault")
    }

    @Test func theFileFlushComesBeforeTheRename() throws {
        try saveOldText()
        #expect(throws: SessionFileError.writeFailed(step: "fsync", errno: EIO)) {
            try replaceDurably(sessionXML, with: Data("new".utf8), flush: { _ in EIO })
        }
        #expect(try savedText() == "old", "a file that did not flush does not replace the old file")
        var textAtFlush: [String] = []

        try replaceDurably(sessionXML, with: Data("new".utf8)) { _ in
            textAtFlush.append((try? savedText()) ?? "none")
            return nil
        }

        #expect(textAtFlush == ["old", "new"], "a flush of the file, the rename, then a flush of the folder")

        var codes: [Int32?] = [nil, EIO]
        #expect(throws: SessionFileError.writeFailed(step: "fsync", errno: EIO)) {
            try replaceDurably(sessionXML, with: Data("new".utf8), flush: { _ in codes.removeFirst() })
        }
    }
}
