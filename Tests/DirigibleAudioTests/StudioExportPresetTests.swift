import AVFoundation
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The export of one file for each preset as one Studio job (decision 0080, criteria E9 and E21).
@MainActor
struct StudioExportPresetTests {
    static let range: Range<Frames> = 0..<48_000

    /// Three presets of three extensions, with no loudness target: one chunk of render for each file.
    static func presets() throws -> [(ref: PresetRef, options: PresetOptions)] {
        [
            (.builtIn(.master), BuiltInPreset.master.options),
            (
                .session(try PresetName("Archive")),
                try PresetOptions(format: .flac(.bits24), layout: .stereo, rate: .session, loudness: nil)
            ),
            (
                .session(try PresetName("Web")),
                try PresetOptions(format: .aac(.k128), layout: .stereo, rate: .session, loudness: nil)
            ),
        ]
    }

    static func targets(_ fixture: ExportStudioFixture) -> [URL] {
        ["Ep.wav", "Ep.flac", "Ep.m4a"].map { fixture.package.folder.url.appending(path: $0) }
    }

    static func startSet(
        _ studio: Studio, _ fixture: ExportStudioFixture, _ presets: [(ref: PresetRef, options: PresetOptions)]
    ) -> Task<[ExportedPreset], any Error> {
        let folder = fixture.package.folder.url
        return Task {
            try await studio.export(
                presets: presets, source: ExportSource(range: range)!, folder: folder, prefix: "Ep", replacing: [:])
        }
    }

    /// E21: the job keeps the preset list of the set, so the preset of the file in hand is at
    /// `exportFile.number - 1`. Control: a list of the first preset for each file. The gate holds
    /// file 2 at its first cancel read (reads 1 to 3 are file 1) until the checks end.
    @Test func theJobKeepsThePresetList() async throws {
        let fixture = try await ExportStudioFixture.make()
        let gate = Gate()
        defer { gate.open() }
        let studio = try await fixture.open(seam: ChunkSeam(at: [4: { gate.waitOnce() }]))
        let presets = Array(try Self.presets().prefix(2))
        #expect(studio.exportPresetRefs == nil)
        let export = Self.startSet(studio, fixture, presets)
        await gate.entered()
        await until("file 2 did not start") { studio.exportFile?.number == 2 }

        let refs = try #require(studio.exportPresetRefs)
        let number = try #require(studio.exportFile?.number)
        #expect(refs[number - 1] == .session(try PresetName("Archive")))
        #expect(studio.exportFile?.count == 2)
        #expect(studio.exportFile?.name == "Ep.flac")
        gate.open()

        let files = try await export.value
        #expect(files.map(\.preset) == presets.map(\.ref))
        #expect(studio.exportPresetRefs == nil)
        #expect(studio.exportFile == nil)
    }
}
