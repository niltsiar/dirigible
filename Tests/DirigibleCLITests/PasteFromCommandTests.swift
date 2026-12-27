import AVFoundation
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// `clip paste --source` and `clip paste-clips --source` (decision 0042, C15), and the `source`
/// argument of their MCP tools. P has track t1 with clips A (0..<24 000) and C (24 000..<48 000)
/// of file take1-mic (1 s, a tone). Q has track u1 and its own take1-mic (1 s of silence).
struct PasteFromCommandTests {
    let p: TemporaryPackage
    let q: TemporaryPackage

    init() throws {
        p = try Self.package(tone: true, track: "t1", rate: 48_000)
        q = try Self.package(tone: false, track: "u1", rate: 48_000)
    }

    /// A package with one 24-bit WAV `take1-mic` and track `track` with clips A and C of it.
    static func package(tone: Bool, track: TrackID, rate: Int) throws -> TemporaryPackage {
        let package = try TemporaryPackage()
        let clips = package.url.appending(path: clipsFolderName)
        try FileManager.default.createDirectory(at: clips, withIntermediateDirectories: true)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate)))
        buffer.frameLength = AVAudioFrameCount(rate)
        for n in 0..<rate { buffer.floatChannelData![0][n] = tone ? Float(0.25 * sin(Double(n) / 7.6)) : 0 }
        let writer = try ClipWriter(url: clips.appending(path: "take1-mic.wav"), file: "take1-mic.wav", format: format)
        try writer.write(buffer)
        try writer.close()
        var session = Session(sampleRate: rate)
        try session.addFile(AudioFile(id: "take1-mic", path: "take1-mic.wav", layout: .mono, length: Frames(rate)))
        try session.addTrack(track, name: track.rawValue, layout: .mono)
        let half = Frames(rate / 2)
        try session.place(Clip(id: "A", file: "take1-mic", start: 0, offset: 0, length: half), on: track)
        try session.place(Clip(id: "C", file: "take1-mic", start: half, offset: half, length: half), on: track)
        try session.write(to: package.url)
        return package
    }

    func names(_ package: TemporaryPackage) -> [String] {
        DenoiseCommandTests.clips(package)
    }

    func bytes(_ package: TemporaryPackage, _ name: String) -> Data? {
        FileManager.default.contents(atPath: package.url.appending(path: "\(clipsFolderName)/\(name)").path)
    }

    /// C15a: the range form copies the file under a new ID and prints the pasted IDs.
    @Test func pasteFromAnotherPackageCopiesTheFiles() async throws {
        let result = try await q.run(
            "clip", "paste", "PKG", "--source", p.path, "--track", "t1", "--from", "0", "--to", "48000", "--at",
            "96000", "--onto", "u1")

        #expect(result == CLIResult(status: 0, stdout: "A@96000\nC@120000\n", stderr: ""))
        #expect(names(q) == ["take1-mic 2.wav", "take1-mic.wav"])
        #expect(bytes(q, "take1-mic 2.wav") == bytes(p, "take1-mic.wav"))
        let session = try q.read()
        #expect(session.clip("A@96000")?.clip.file == "take1-mic 2" && session.clip("C@120000")?.clip.offset == 24_000)
    }
}
