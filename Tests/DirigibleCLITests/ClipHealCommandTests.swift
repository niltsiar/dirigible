import DirigibleCore
import Foundation
import Testing

/// `dirigible clip heal` and the tool `clip_heal` on the files. Track `t1` has a clip of
/// 4 pieces of 1 s, and track `t2` has two clips of two files (a butt join).
struct ClipHealCommandTests {
    let package: TemporaryPackage

    init() throws {
        var session = Session(sampleRate: 48_000)
        for id in ["f1", "f2"] as [FileID] {
            try session.addFile(AudioFile(id: id, path: "\(id).wav", layout: .mono, length: 480_000))
        }
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.addTrack("t2", name: "Music", layout: .mono)
        try session.place(Clip(id: "c1", file: "f1", start: 0, offset: 0, length: 192_000), on: "t1")
        try session.splitClips(at: [48_000, 96_000, 144_000], on: ["t1"])
        try session.place(Clip(id: "m1", file: "f1", start: 0, offset: 0, length: 48_000), on: "t2")
        try session.place(Clip(id: "m2", file: "f2", start: 48_000, offset: 0, length: 48_000), on: "t2")
        package = try TemporaryPackage(session)
    }

    private func lengths(_ track: TrackID) throws -> [Int] {
        try package.read().track(track).map { $0.clips.map(\.length.count) } ?? []
    }

    /// The output is the ID of each healed clip. `--track` keeps the other tracks, and a
    /// join at `--to` heals.
    @Test func aHealJoinsThePiecesAndWritesTheIDs() async throws {
        let ranged = try await package.run("clip", "heal", "PKG", "--track", "t1", "--from", "48000", "--to", "96000")
        #expect(ranged == CLIResult(status: 0, stdout: "c1\n", stderr: ""))
        #expect(try lengths("t1") == [144_000, 48_000], "the joins at 48 000 and 96 000 healed")

        let all = try await package.run("clip", "heal", "PKG")
        #expect(all == CLIResult(status: 0, stdout: "c1\n", stderr: ""))
        #expect(try lengths("t1") == [192_000] && lengths("t2") == [48_000, 48_000], "the butt join stays")
    }
}
