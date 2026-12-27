import AVFoundation
import DirigibleAudio
import DirigibleCore
import Foundation
import Testing

/// `dirigible export --loudness` (run 9a criterion 18, decision 0032).
struct ExportLoudnessCommandTests {
    /// One stereo track with a clip of 20 s of a 1 kHz sine at `dBFS` (-infinity: silence).
    static func package(dBFS: Double) throws -> TemporaryPackage {
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "f1", path: "f1.wav", layout: .stereo, length: 960_000))
        try session.addTrack("t1", name: "Host", layout: .stereo)
        try session.place(Clip(id: "c1", file: "f1", start: 0, offset: 0, length: 960_000), on: "t1")
        let package = try TemporaryPackage(session)
        try LoudnessCommandTests.writeWAV(package.url.appending(path: "Clips/f1.wav"), seconds: 20, dBFS: dBFS)
        return package
    }

    /// The integrated loudness of an audio file.
    static func loudness(_ url: URL) throws -> LUFS? {
        let buffer = try readBuffer(url)
        var meter = try #require(LoudnessMeter(sampleRate: Int(buffer.format.sampleRate), layout: .stereo))
        meter.feed(buffer)
        return meter.result().integrated
    }

    @Test func aSilentPackageHasNoMeasurement() async throws {
        let package = try Self.package(dBFS: -.infinity)
        let out = package.folder.appending(path: "ep.wav")

        let result = try await package.run("export", "PKG", "--out", out.path, "--loudness", "podcast")

        let line = "loudness none, true peak none, gain +0.0 dB\n"
        #expect(result == CLIResult(status: 0, stdout: line, stderr: ""), "\(result)")
    }
}
