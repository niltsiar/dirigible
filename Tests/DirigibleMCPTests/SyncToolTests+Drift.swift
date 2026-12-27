import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleMCP

/// The tool `clip_sync` with `drift` (decision 0077 D12). The drift package is that of
/// `StudioDriftTests` with 300 s of audio: clip `C` (file `c`) is on `t1`, and clip `R` (file
/// `r`, the signal at session time) is on `t2`. The audio of `C` is the same signal on a clock of 100 ppm,
/// 1.2345 s early.
extension SyncToolTests {
    private static let driftRate = 48_000
    private static let driftOffset = Int(1.2345 * Double(driftRate))
    private static let driftSeconds = 300

    /// The WAV files of the drift package, written once for the process.
    private static let driftAudio = Result { try writeDriftAudio() }

    /// The first line and the fix line of a result for `driftPackage`.
    static let movedLine = /moved C by \+1\.\d{3} s \(\d+ frames\), match \d\.\d\d/
    static let fixLine =
        /corrected a drift of \+(?:99\.9|100\.0|100\.1) ppm \(30 ms across the clip\) in one resample; the lag stays within \d\.\d ms of the line/

    /// A package with the drift audio in `Clips/`.
    static func driftPackage() throws -> LivePackage {
        let package = try LivePackage()
        var session = try Session(contentsOf: package.url)
        let length = Frames(driftSeconds * driftRate)
        let reference = Frames(try driftAudio.get().referenceLength)
        for (id, track, start, frames) in [
            ("r", "t2", 0, reference), ("c", "t1", Frames(30 * driftRate - driftOffset), length),
        ] {
            try session.addFile(AudioFile(id: FileID(id), path: "\(id).wav", layout: .mono, length: frames))
            try session.place(
                Clip(id: id == "r" ? "R" : "C", file: FileID(id), start: start, offset: 0, length: frames),
                on: TrackID(track))
        }
        try session.write(to: package.url)
        let clips = package.url.appending(path: "Clips")
        try FileManager.default.createDirectory(at: clips, withIntermediateDirectories: true)
        for file in ["c", "r"] {
            try FileManager.default.copyItem(
                at: try driftAudio.get().folder.appending(path: "\(file).wav"), to: clips.appending(path: "\(file).wav")
            )
        }
        return package
    }

    /// `drift` true on the files gives the lines of `dirigible clip sync --drift` and saves a session
    /// whose clip plays the new file.
    @Test func driftOnAClosedPackage() async throws {
        let package = try Self.driftPackage()

        let answer = await closed(package, drift: true)

        let lines = answer.text.split(separator: "\n").map(String.init)
        #expect(!answer.isError && lines.count >= 2, "\(answer)")
        #expect(lines.first?.wholeMatch(of: Self.movedLine) != nil, "\(answer)")
        #expect(lines.contains { $0.wholeMatch(of: Self.fixLine) != nil }, "\(answer)")
        let session = try Session(contentsOf: package.url)
        let file = try #require(session.clip("C").flatMap { session.files[$0.clip.file] }, "\(answer)")
        #expect(file.path == "c drift.wav" && file.drift?.source == "c", "\(file)")
        #expect(FileManager.default.fileExists(atPath: package.url.appending(path: "Clips/c drift.wav").path))
    }
}

/// The folder of the drift WAV files and the length of the reference file.
private struct DriftAudio {
    let folder: URL
    let referenceLength: Int
}

/// Writes `c.wav` and `r.wav` of the drift package: the signal at session time in `r.wav`, and the
/// same signal at a clock of 1 + 100 ppm from signal second 30 in `c.wav`.
private func writeDriftAudio() throws -> DriftAudio {
    let rate = 48_000
    let length = 300 * rate
    let step = (1 + 100e-6) / Double(rate)
    let referenceLength = Int((30 + Double(length) * step + 30) * Double(rate))
    let folder = TestTemp.root.appending(path: "SyncToolDrift-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let voice = DriftSignal(seed: 1, seconds: 30 + 300 * 1.01 + 60)
    try writeWAV(folder.appending(path: "r.wav"), length: referenceLength) {
        voice.samples(start: Double($0.lowerBound) / Double(rate), step: 1 / Double(rate), count: $0.count)
    }
    try writeWAV(folder.appending(path: "c.wav"), length: length) {
        voice.samples(start: 30 + Double($0.lowerBound) * step, step: step, count: $0.count)
    }
    return DriftAudio(folder: folder, referenceLength: referenceLength)
}
