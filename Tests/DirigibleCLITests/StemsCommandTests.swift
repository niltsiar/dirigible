import AVFoundation
import DirigibleCore
import Foundation
import Testing

/// `dirigible export-stems` (criteria C1, C2, C5, C9, and C15). Tracks Host and Guest (dialogue),
/// Bed (music), and Sting (no role), each at -12 dB with a clip of `f1.wav` at 0..<20000.
struct StemsCommandTests {
    let package: TemporaryPackage

    init() throws {
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "f1", path: "f1.wav", layout: .mono, length: 20_000))
        try session.addFile(AudioFile(id: "gone", path: "gone.wav", layout: .mono, length: 20_000))
        let tracks: [(TrackID, String, Track.Role?)] = [
            ("h", "Host", .dialogue), ("g", "Guest", .dialogue), ("b", "Bed", .music), ("s", "Sting", nil),
        ]
        for (id, name, role) in tracks {
            try session.addTrack(id, name: name, layout: .mono)
            try session.place(Clip(id: ClipID(id.rawValue), file: "f1", start: 0, offset: 0, length: 20_000), on: id)
            if let role { try session.setRole(role, tracks: [id]) }
            // The four tracks sum under full scale, so no mix line.
            try session.setGain(#require(Gain(dB: -12)), track: id)
        }
        package = try TemporaryPackage(session)
        try RenderCommandTests.writeWAV(package.url.appending(path: "Clips/f1.wav"), frames: 20_000)
    }

    func out(_ name: String) -> URL { package.folder.appending(path: name) }

    func items(_ folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    /// C1: one file for each heard track, in session order; a muted track and a track that is not
    /// soloed get no file.
    @Test func trackStemsAreOneFileForEachHeardTrack() async throws {
        let all = try await package.run("export-stems", "PKG", "--out", out("all").path)
        #expect(
            all
                == CLIResult(
                    status: 0, stdout: "01 Host.wav\th\n02 Guest.wav\tg\n03 Bed.wav\tb\n04 Sting.wav\ts\n", stderr: ""))
        #expect(items(out("all")) == ["01 Host.wav", "02 Guest.wav", "03 Bed.wav", "04 Sting.wav"])
        try package.edit { try $0.setMuted(true, tracks: ["b"]) }
        let muted = try await package.run("export-stems", "PKG", "--out", out("muted").path)
        #expect(muted.status == 0 && muted.stdout == "01 Host.wav\th\n02 Guest.wav\tg\n03 Sting.wav\ts\n")
        #expect(muted.stderr == "Warning: 1 track is muted or not soloed and is not in the export.\n")
        try package.edit { try $0.setSoloed(true, tracks: ["h"]) }
        let solo = try await package.run("export-stems", "PKG", "--out", out("solo").path, "--format", "flac")
        #expect(solo.status == 0 && items(out("solo")) == ["01 Host.flac"])
    }

    /// C5: no stem with a clip in the range exits 1 and makes no folder, no staging folder, and no
    /// lock file.
    @Test func noStemWithAClipExitsOneAndMakesNoFolder() async throws {
        try package.edit { session in
            try session.place(Clip(id: "late", file: "f1", start: 40_000, offset: 0, length: 20_000), on: "s")
        }
        let result = try await package.run(
            "export-stems", "PKG", "--out", out("late").path, "--from", "30000", "--to", "40000")
        #expect(
            result
                == CLIResult(
                    status: 1, stdout: "",
                    stderr: "Error: No track of the set has a clip in the range. No folder was made.\n"))
        #expect(items(package.folder) == ["Show.dirigible"])
    }

    /// A `--to` past the session end is the session end: each file has 20 000 frames, as with the
    /// default.
    @Test(arguments: ["69000", "1099511627777"])
    func aToPastTheEndIsTheSessionEnd(to: String) async throws {
        let past = try await package.run("export-stems", "PKG", "--out", out("past").path, "--to", to)
        let end = try await package.run("export-stems", "PKG", "--out", out("end").path)

        #expect(past.status == 0 && past == end, "\(past)")
        let names = items(out("past"))
        #expect(names == ["01 Host.wav", "02 Guest.wav", "03 Bed.wav", "04 Sting.wav"])
        for name in names {
            let frames = try AVAudioFile(forReading: out("past").appending(path: name)).length
            #expect(frames == 20_000, "\(name) has \(frames) frames")
        }
    }

    /// C6: an `--out` that exists exits 2, and the item does not change.
    @Test func anExistingOutExitsTwoAndDoesNotChange() async throws {
        try FileManager.default.createDirectory(at: out("stems"), withIntermediateDirectories: false)
        try Data("keep".utf8).write(to: out("stems/keep.txt"))
        let result = try await package.run("export-stems", "PKG", "--out", out("stems").path)
        #expect(result == CLIResult(status: 2, stdout: "", stderr: "Error: \(out("stems").path) exists.\n"))
        #expect(items(out("stems")) == ["keep.txt"] && items(package.folder) == ["Show.dirigible", "stems"])
    }

    /// C9: a usage error exits 64 and writes nothing. A missing file of a heard track exits 2 and
    /// names the path; with `--allow-missing`, exit 0 and a warning. A muted track is not read.
    @Test func argumentRefusalsAndMissingFiles() async throws {
        for arguments in [
            ["--format", "mp3"], ["--bits", "20"], ["--by", "stem"], ["--rate", "22050"],
            ["--from", "500", "--to", "100"],
            ["--track", "nope"],
        ] {
            let result = try await package.run(["export-stems", "PKG", "--out", out("bad").path] + arguments)
            #expect(result.status == 64, "\(arguments): \(result)")
        }
        let inside = try await package.run("export-stems", "PKG", "--out", package.url.appending(path: "stems").path)
        #expect(inside.status == 64)
        let long = try await package.run("export-stems", "PKG", "--out", out(String(repeating: "s", count: 207)).path)
        #expect(long.status == 64 && long.stderr.contains("over 206 bytes"), "\(long)")
        #expect(items(package.folder) == ["Show.dirigible"])
        try package.edit { session in
            try session.addTrack("m", name: "Missing", layout: .mono)
            try session.place(Clip(id: "cm", file: "gone", start: 0, offset: 0, length: 20_000), on: "m")
            try session.setMuted(true, tracks: ["m"])
        }
        let muted = try await package.run("export-stems", "PKG", "--out", out("muted").path)
        #expect(muted.status == 0, "a muted track is not read: \(muted)")
        try package.edit { try $0.setMuted(false, tracks: ["m"]) }
        let refused = try await package.run("export-stems", "PKG", "--out", out("refused").path)
        #expect(refused.status == 2 && refused.stderr.contains("gone.wav") && !refused.stderr.contains("Warning"))
        #expect(!items(package.folder).contains("refused"))
        let allowed = try await package.run("export-stems", "PKG", "--out", out("allowed").path, "--allow-missing")
        #expect(allowed.status == 0 && allowed.stderr.contains("Warning: file gone"), "\(allowed)")
        #expect(items(out("allowed")).count == 5)
    }
}
