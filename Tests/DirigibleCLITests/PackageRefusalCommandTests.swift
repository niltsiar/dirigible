import DirigibleCore
import Foundation
import Testing

/// The commands refuse a package from another person that breaks a rule of the package format
/// (decision 0003), with exit 2 and no output of its content.
struct PackageRefusalCommandTests {
    /// A placed take WAV that is a FIFO: `info` refuses the package at once, and does not wait for a
    /// writer in the read of its raw capture.
    @Test func aFIFOPoolFileStopsInfoAtOnce() async throws {
        let package = try await InfoCommandTests.rawPackage(bows: [1.07e-3])
        let wav = package.url.appending(path: "Clips/take1-1-1.wav").path
        try #require(unlink(wav) == 0 && mkfifo(wav, 0o644) == 0)

        let result = try await dirigible(
            shell: #"exec "$0" "$@""#, dirigibleBinary.path, "info", package.path)

        #expect(
            result
                == CLIResult(
                    status: 2, stdout: "", stderr: "Error: \(Self.unsafeItemText(package, "Clips/take1-1-1.wav"))\n"))
    }

    /// The files of `victim/` beside the package of `pruneEscape()`, by name.
    static let victim = ["notes.txt": Data("victim notes".utf8), "old.wav": Data("RIFF".utf8)]

    /// `Clips` is a link to `../victim`, and the pool entry
    /// `notes.txt` has no clip.
    static func pruneEscape() throws -> TemporaryPackage {
        let package = try TemporaryPackage()
        let folder = package.folder.appending(path: "victim")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        for (name, data) in victim { try data.write(to: folder.appending(path: name)) }
        try FileManager.default.createDirectory(at: package.url, withIntermediateDirectories: false)
        try Data(
            """
            <?xml version="1.0" encoding="UTF-8"?>
            <session xmlns="https://github.com/niltsiar/dirigible/session" version="12" sampleRate="48000">
              <files>
                <file id="f1" path="notes.txt" channels="1" length="1"/>
              </files>
            </session>

            """.utf8
        ).write(to: package.sessionXML)
        try FileManager.default.createSymbolicLink(
            atPath: package.url.appending(path: "Clips").path, withDestinationPath: "../victim")
        return package
    }

    static func victimFiles(_ package: TemporaryPackage) throws -> [String: Data] {
        let folder = package.folder.appending(path: "victim")
        var result: [String: Data] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
            result[name] = try Data(contentsOf: folder.appending(path: name))
        }
        return result
    }

    /// The refusal text of an item that is a link, a special file, or of the wrong kind, with no prefix.
    static func unsafeItemText(_ package: TemporaryPackage, _ item: String) -> String {
        "\(package.path)/\(item) is a link, a special file, or an item of the wrong kind, so Dirigible does not open "
            + "the package. Replace that item with a plain file or folder, or remove it."
    }
}
