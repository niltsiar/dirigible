import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

extension SessionImportTests {
    /// C11 of run track-gate: the import copies the noise gate of each source track, its bypass
    /// included, and a paste of the same clips into another package does not (decision 0088 D9).
    @Test func importCopiesTheNoiseGateAndAPasteCopiesNone() throws {
        let source = try Self.package("Guest")
        try source.addFile("f1", channels: [sine(seconds: 1, rate: 48_000)])
        try source.addTrack("t1", clip: "A", file: "f1", start: 0, offset: 0, length: 48_000)
        try source.addTrack("t2", clip: "B", file: "f1", start: 0, offset: 0, length: 24_000)
        let value: NoiseGate = try #require(NoiseGate(threshold: -62, range: 14))
        let gate = TrackNoiseGate(value, isBypassed: true)
        try source.session.setNoiseGate(["t1": gate])
        try source.session.write(to: source.url)
        let excerpt = try source.session.excerpt(of: 0..<48_000, on: ["t1", "t2"])

        let imported = try run(source.url)
        let pasted = try pasteClipboard(
            Clipboard(excerpt, package: source.url, origin: PackageID(lockFileOf: source.url)), from: source.url,
            into: target.session, in: target.url, identity: PackageID(lockFileOf: target.url), mode: .over(at: 0),
            on: .unselected, freeBytes: { .max })

        #expect(imported.tracks.map { imported.session.track($0)?.noiseGate } == [gate, .off], "C11: import")
        #expect(pasted.tracks.map { pasted.session.track($0)?.noiseGate } == [.off, .off], "C11: a paste")
    }
}
