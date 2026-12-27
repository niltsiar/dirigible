import DirigibleAudio
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleCLI
@testable import DirigibleMCP

/// `dirigible clip sync` (decision 0076, C11). Track `guest` holds clip `C` (file `c`, 90 s of noise)
/// at 30 s, and track `ref` holds clip `R` (file `r`, 150 s). The reference variants hold the audio
/// of `C` at 10 s with background noise, so the lag is -20 s (-960000 frames).
struct SyncCommandTests {
    static let rate = 48_000
    static let (clipSeconds, referenceSeconds) = (90, 150)

    /// Seeded noise of `seconds`, uniform in -`amplitude`...`amplitude`.
    static func noise(seed: UInt64, seconds: Int, amplitude: Float) -> [Float] {
        var (state, samples) = (seed, [Float]())
        samples.reserveCapacity(seconds * rate)
        for _ in 0..<seconds * rate {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let unit = Double(state >> 11) / Double(1 << 53) * 2 - 1
            samples.append(Float(unit) * amplitude)
        }
        return samples
    }

    /// The reference files, written once: `r-full` holds all of `C` at 10 s at half gain, `r-first` holds
    /// its first 30 s (so 1 of the 3 excerpts matches), and `r-other` is noise with nothing of `C`.
    private static let audio: Result<URL, any Error> = Result {
        let folder = TestTemp.root.appending(path: "SyncCommandTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let clip = noise(seed: 1, seconds: clipSeconds, amplitude: 0.3)
        try writeFloatWAV(folder.appending(path: "c.wav"), [clip])
        for (name, copied) in [("r-full", clip.count), ("r-first", 30 * rate)] {
            var reference = noise(seed: 2, seconds: referenceSeconds, amplitude: 0.1)
            for index in 0..<copied { reference[10 * rate + index] += 0.5 * clip[index] }
            try writeFloatWAV(folder.appending(path: "\(name).wav"), [reference])
        }
        try writeFloatWAV(
            folder.appending(path: "r-other.wav"), [noise(seed: 3, seconds: referenceSeconds, amplitude: 0.3)])
        return folder
    }

    /// The package of the header. With a `reference`, the WAV files are in `Clips/`; with nil, no file exists.
    static func package(reference: String? = nil) throws -> TemporaryPackage {
        let length = { (seconds: Int) in Frames(seconds * rate) }
        var session = Session(sampleRate: rate)
        for (file, track, id, start, frames) in [
            ("r", "ref", "R", 0, length(referenceSeconds)), ("c", "guest", "C", 30, length(clipSeconds)),
        ] {
            try session.addFile(AudioFile(id: FileID(file), path: "\(file).wav", layout: .mono, length: frames))
            try session.addTrack(TrackID(track), name: track, layout: .mono)
            try session.place(
                Clip(id: ClipID(id), file: FileID(file), start: length(start), offset: 0, length: frames),
                on: TrackID(track))
        }
        let package = try TemporaryPackage(session)
        guard let reference else { return package }
        let clips = package.url.appending(path: "Clips")
        try FileManager.default.createDirectory(at: clips, withIntermediateDirectories: true)
        let folder = try audio.get()
        try FileManager.default.copyItem(at: folder.appending(path: "c.wav"), to: clips.appending(path: "c.wav"))
        try FileManager.default.copyItem(
            at: folder.appending(path: "\(reference).wav"), to: clips.appending(path: "r.wav"))
        return package
    }

    /// No match exits 1, says so, and writes nothing.
    @Test func noMatchExits1AndChangesNothing() async throws {
        let package = try Self.package(reference: "r-other")
        let before = try package.xml()

        let result = try await package.run("clip", "sync", "PKG", "C", "--to", "ref")

        #expect(
            result
                == CLIResult(
                    status: 1, stdout: "", stderr: "Error: No match: the clip audio was not found on the track.\n"))
        #expect(try package.xml() == before)
    }

    /// A clip file or a reference file that is missing exits 2 with the file and the fault, and
    /// changes nothing.
    @Test(arguments: ["c", "r"])
    func aMissingFileExits2(file: String) async throws {
        let package = try Self.package(reference: "r-full")
        try FileManager.default.removeItem(at: package.url.appending(path: "Clips/\(file).wav"))
        let before = try package.xml()

        let result = try await package.run("clip", "sync", "PKG", "C", "--to", "ref")

        #expect(
            result
                == CLIResult(status: 2, stdout: "", stderr: "Error: file \(file) is missing; no clip moved.\n"),
            "\(result)")
        #expect(try package.xml() == before)
    }
}
