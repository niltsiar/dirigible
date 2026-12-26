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

    /// Mode 0300: the write and the rename work, and only the open of the folder for its flush
    /// fails. The new session in place shows that the open of the temporary file did not fail.
    @Test func aSaveWhoseFolderDoesNotFlushThrows() throws {
        try Session(sampleRate: 48_000).write(to: package)
        let changed = Session(sampleRate: 44_100)
        chmod(package.path, 0o300)
        defer { chmod(package.path, 0o755) }

        #expect(throws: SessionFileError.writeFailed(step: "open", errno: EACCES)) {
            try changed.write(to: package)
        }

        #expect(try Session(xml: Data(contentsOf: sessionXML)) == changed, "the rename came before the fault")
        chmod(package.path, 0o755)
        try changed.write(to: package)
    }

    @Test func aSaveWhoseFileDoesNotFlushKeepsTheOldFile() throws {
        try saveOldText()

        #expect(throws: SessionFileError.writeFailed(step: "fsync", errno: EIO)) {
            try replaceDurably(sessionXML, with: Data("new".utf8), flush: { _ in EIO })
        }

        #expect(try savedText() == "old", "a file that did not flush does not replace the old file")
        #expect(try FileManager.default.contentsOfDirectory(atPath: package.path) == ["session.xml"])
        try replaceDurably(sessionXML, with: Data("new".utf8))
        #expect(try savedText() == "new", "a flush that works replaces the old file")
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
        var textAtFlush: [String] = []

        try replaceDurably(sessionXML, with: Data("new".utf8)) { _ in
            textAtFlush.append((try? savedText()) ?? "none")
            return nil
        }

        #expect(textAtFlush == ["old", "new"], "a flush of the file, the rename, then a flush of the folder")
    }
}
