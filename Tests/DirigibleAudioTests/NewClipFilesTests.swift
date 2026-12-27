import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The batch of new clip files (decision 0056), in a package folder with no `Clips/` at the start.
struct NewClipFilesTests {
    let folder: TemporaryFolder
    var clips: URL { folder.url.appending(path: clipsFolderName) }

    init() throws { folder = try TemporaryFolder() }

    /// The names in `Clips/`, also hidden ones, sorted.
    var names: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: clips.path)) ?? []).sorted() }

    func bytes(_ name: String) -> Data? { FileManager.default.contents(atPath: clips.appending(path: name).path) }

    /// C3: the second of three names is taken. File 1 is renamed and stays, the taken file keeps
    /// its bytes, and the cleanup removes temps 2 and 3.
    @Test func aTakenNameIsRefusedAndKept() throws {
        try FileManager.default.createDirectory(at: clips, withIntermediateDirectories: true)
        try Data("taken".utf8).write(to: clips.appending(path: "b.wav"))
        var files = try NewClipFiles(in: folder.url, bytes: 0, freeBytes: { 0 })
        for stem in ["a", "b", "c"] { try Data(stem.utf8).write(to: try files.add(stem: stem)) }

        var thrown: NewClipFault?
        do throws(NewClipFault) { try files.commit() } catch { thrown = error }
        files.discard()

        #expect(thrown == .move(file: "b.wav", errno: EEXIST))
        #expect(bytes("b.wav") == Data("taken".utf8), "the taken file keeps its bytes")
        #expect(bytes("a.wav") == Data("a".utf8), "file 1 is renamed and stays")
        #expect(names == ["a.wav", "b.wav"], "temps 2 and 3 are gone")
        #expect(files.made == [clips.appending(path: "a.wav")], "made lists file 1 only")
    }

    /// C4: a flush fault of `Clips/` after the renames keeps each renamed file (0040).
    @Test func aFlushFaultKeepsTheRenamedFiles() throws {
        let folderPath = clips.path
        var files = try NewClipFiles(
            in: folder.url, bytes: 0, freeBytes: { 0 }, flush: { $0 == folderPath ? EIO : nil })
        for stem in ["a", "b"] { try Data(stem.utf8).write(to: try files.add(stem: stem)) }

        var thrown: NewClipFault?
        do throws(NewClipFault) { try files.commit() } catch { thrown = error }
        files.discard()

        #expect(thrown == .flush(errno: EIO))
        #expect(files.made.count == 2 && names == ["a.wav", "b.wav"], "the renamed files stay: \(names)")
    }
}
