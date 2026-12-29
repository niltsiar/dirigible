import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// C18, C19, C14: one item of each kind at one path of a package copy. Each pair runs once, in a
/// seeded order, in a `dirigible` child that the hang bound ends, and gives the exit of the tables of
/// `cases-cli.md` (decision 0003 item rules), never a signal and never a wait on a FIFO. Nothing in
/// `Elsewhere/`, where the link targets are, changes. Cells of the backlog items 1787 and 1788
/// expect the present behavior.
struct PackageItemFuzzTests {

    enum Kind: String, Sendable {
        case regular, folder, linkToRegular, linkToFolder, linkToFIFO, dangling, fifo, hardLink, selfLink, none
    }

    enum TempState: Sendable { case gone, stays, changed }

    /// The expected end of a child: exit 0, exit 2, or exit 2 with the path in the `Error:` line.
    struct Cell: Sendable {
        var exit: Int32
        var names = false
        var temp: TempState?

        init(_ code: Character) {
            exit = code == "0" ? 0 : 2
            names = code == "n"
        }
    }

    struct ItemCase: Sendable {
        var part: String
        var path: String
        var kind: Kind
        var arguments: [String]
        var cell: Cell
        var note = ""
    }

    static let backupName = "session-20261009T081530.250Z.xml"

    /// The session of `MCPToolTests` with a pool file in `Clips/sub`, a transcript, the folders of
    /// a package, and one backup whose session names `r.wav`, which `session.xml` does not name.
    static func fixture() throws -> (package: TemporaryPackage, transcript: String) {
        let package = try MCPToolTests().package
        var session = try package.read()
        try session.addFile(AudioFile(id: "s", path: "sub/n.wav", layout: .mono, length: 480_000))
        let words = try #require(FileWords.Word(file: "f", range: 0..<1000, text: "hello"))
        try session.addTranscript(FileWords([words], read: ["f": [0..<1000]]), name: "T", derived: [])
        try session.write(to: package.url)
        let transcript = try #require(session.transcripts.values.first).file
        for name in ["Clips/sub", "Transcripts", "Backups", "Artwork", "Capture"] {
            try FileManager.default.createDirectory(
                at: package.url.appending(path: name), withIntermediateDirectories: true)
        }
        var past = session
        try past.addFile(AudioFile(id: "r", path: "r.wav", layout: .mono, length: 1000))
        try past.checkedData().write(to: package.url.appending(path: "Backups/\(backupName)"))
        return (package, "\(transcript)")
    }

    /// Puts `kind` at `path` of `package`, in place of what is there. Link targets go to `elsewhere`.
    static func place(_ kind: Kind, at path: String, package: URL, elsewhere: URL, token: Int, bytes: Data) throws {
        let url = package.appending(path: path)
        let fileManager = FileManager.default
        let original = try? Data(contentsOf: url)
        var info = stat()
        if lstat(url.path, &info) == 0 { try fileManager.removeItem(at: url) }
        let target = elsewhere.appending(path: "target-\(token)")
        switch kind {
        case .none: break
        case .regular: try bytes.write(to: url)
        case .folder: try fileManager.createDirectory(at: url, withIntermediateDirectories: false)
        case .linkToRegular:
            try bytes.write(to: target)
            try fileManager.createSymbolicLink(at: url, withDestinationURL: target)
        case .linkToFolder:
            try fileManager.createDirectory(at: target, withIntermediateDirectories: false)
            try fileManager.createSymbolicLink(at: url, withDestinationURL: target)
        case .linkToFIFO:
            try #require(mkfifo(target.path, 0o644) == 0)
            try fileManager.createSymbolicLink(at: url, withDestinationURL: target)
        case .dangling: try fileManager.createSymbolicLink(at: url, withDestinationURL: target)
        case .fifo: try #require(mkfifo(url.path, 0o644) == 0)
        case .hardLink:
            // The write temp name of a take links to the pool file that it would replace.
            let source = path == temp ? package.appending(path: "Clips/victim.wav") : target
            if path != temp { try (original ?? bytes).write(to: target) }
            try #require(link(source.path, url.path) == 0)
        case .selfLink:
            try fileManager.createSymbolicLink(atPath: url.path, withDestinationPath: url.lastPathComponent)
        }
    }

    static func shuffled(_ cases: [ItemCase], seed: UInt64) -> [ItemCase] {
        var random = SplitMix(seed: seed)
        return cases.shuffled(using: &random)
    }

    /// The cells of a row, one letter for each kind: `0` exit 0, `2` exit 2, `n` exit 2 that names the path.
    static func row(_ kinds: [Kind], _ cells: String) -> [Kind: Cell] {
        Dictionary(uniqueKeysWithValues: zip(kinds, cells.filter { $0 != " " }.map(Cell.init)))
    }

    // MARK: Part 5

    static let temp = "Clips/.take1-1-1.wav.tmp"
    static let victim = Data("victim wav".utf8)

    /// A pending take with one armed track and one closed segment, `Clips/`, and `Clips/victim.wav`.
    static func pendingTake() throws -> TemporaryPackage {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.setRecording(
            Recording(take: 1, playheadFrame: 0, takeStartHostTimeNanos: takeStart, armedTracks: ["t1"]))
        let package = try TemporaryPackage(session)
        try package.writeSegment(arm: 1)
        let clips = package.url.appending(path: "Clips")
        try FileManager.default.createDirectory(at: clips, withIntermediateDirectories: true)
        try victim.write(to: clips.appending(path: "victim.wav"))
        return package
    }
}
