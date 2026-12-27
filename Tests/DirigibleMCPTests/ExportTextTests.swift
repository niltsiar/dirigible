import DirigibleAudio
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleMCP

/// The one owner of the texts of `export` and `render`. `ExportCommandTests` pins the same texts
/// through the command.
struct ExportTextTests {
    /// Each option rule gives the text of the command (`ExportCommandTests.eachRefusalHasItsText`),
    /// and its tool spelling names the tool argument (code gate 2 item 5).
    @Test(arguments: [
        (["x.wav", "", "128", "", ""], "bitrate is only for .m4a and .mp3."),
        (["x.flac", "20", "", "", ""], "bits must be 16 or 24."),
        (["x.mp3", "16", "", "", ""], "bits is only for .wav and .flac."),
        (["x.m4a", "", "100", "", ""], "bitrate must be 64, 96, 128, 160, 192, or 256."),
        (["x.ogg", "", "", "", ""], "out must end in .wav, .m4a, .mp3, or .flac."),
        (["x.wav", "", "", "96000", ""], "rate must be 44100 or 48000."),
        (["x.wav", "", "", "", "loud"], "loudness must be podcast, speech, ebu, or atsc."),
    ])
    func theOptionsRefuseWhatTheCommandRefuses(fields: [String], text: String) {
        for (spelling, expected) in [(OptionSpelling.cli, "--" + text), (.tool, text)] {
            let error = #expect(throws: ToolError.self) {
                try ExportText.options(
                    out: fields[0], bits: Int(fields[1]), bitrate: Int(fields[2]), mono: false, rate: Int(fields[3]),
                    loudness: fields[4].isEmpty ? nil : fields[4], spelling: spelling)
            }
            #expect(error?.message == expected, "the \(spelling) text")
        }
    }

    /// C19: a link to a folder in a package does not hide the package.
    @Test func anOutThroughALinkIntoAPackageIsRefused() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clips = folder.appending(path: "Show.dirigible/Clips")
        try FileManager.default.createDirectory(at: clips, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: folder.appending(path: "link"), withDestinationURL: clips)

        #expect(throws: ToolError.self, "a file through a link") {
            try ExportText.checkOutsidePackages(folder.appending(path: "link/take.wav"))
        }
    }
}

/// A new empty folder in the temporary folder. The caller removes it.
private func temporaryFolder() throws -> URL {
    let folder = TestTemp.root.appending(path: "ExportTextTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}
