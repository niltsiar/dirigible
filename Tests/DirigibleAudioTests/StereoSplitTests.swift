import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// A package with the stereo file "f1" at 48 kHz, a ramp on each side (`ramp(frames:channel:)`, so
/// a swapped or shifted side shows), and the stereo track "t1" with `clips` (ID, offset, length),
/// each at the timeline frame of its offset.
struct SplitFixture: ClipsFixture {
    let package: MixPackage
    let frames: Int

    init(seconds: Int, clips: [(ClipID, Int, Int)]) throws {
        package = try MixPackage()
        frames = seconds * 48_000
        try package.addFile("f1", channels: [ramp(frames: frames), ramp(frames: frames, channel: 1)])
        try package.session.addTrack("t1", name: "Host", layout: .stereo)
        for (id, offset, length) in clips {
            try package.session.place(
                Clip(id: id, file: "f1", start: Frames(offset), offset: Frames(offset), length: Frames(length)),
                on: "t1")
        }
    }

    func split(
        _ clips: [ClipID], of session: Session? = nil, freeBytes: Int64 = .max,
        progress: @escaping (Double) -> Void = { _ in }, isCancelled: @escaping () -> Bool = { false }
    ) throws(SplitError) -> (session: Session, parts: [SplitPart], made: [URL]) {
        try splitStereo(
            clips, names: ("L", "R"), of: session ?? package.session, in: package.url, freeBytes: { freeBytes },
            progress: progress, isCancelled: isCancelled)
    }

    func has(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: package.url.appending(path: "\(clipsFolderName)/\(name)").path)
    }
}

/// The mono files of a stereo split (decision 0053): the sides, the spans, the stems, the space
/// check, the cleanup of each fault, and the progress.
struct StereoSplitTests {
    /// C4: the left file is channel 0 and the right file channel 1 of the written span, sample for
    /// sample.
    @Test func sidesMatchTheSource() throws {
        let fixture = try SplitFixture(seconds: 30, clips: [("c1", 960_000, 240_000)])

        let (session, parts, _) = try fixture.split(["c1"])

        let part = try #require(parts.first)
        let left = try #require(session.clip(part.left)?.clip.file)
        let right = try #require(session.clip(part.right)?.clip.file)
        let span = 480_000..<1_440_000
        let leftMatches = try fixture.samples(left, in: session) == Array(ramp(frames: fixture.frames)[span])
        let rightMatches =
            try fixture.samples(right, in: session) == Array(ramp(frames: fixture.frames, channel: 1)[span])
        #expect(leftMatches, "the left file is channel 0 of the span")
        #expect(rightMatches, "the right file is channel 1 of the span")
    }

    /// C4b: two clips 65 s apart get two pairs, each with its own span of the source.
    @Test func farClipsWriteTwoPairs() throws {
        let fixture = try SplitFixture(seconds: 90, clips: [("c1", 240_000, 240_000), ("c2", 3_360_000, 240_000)])
        let (session, parts, made) = try fixture.split(["c1", "c2"])
        #expect(made.count == 4 && session.files.count == 5)
        let second = try #require(session.clip(parts[1].left)?.clip.file)
        let matches =
            try fixture.samples(second, in: session) == Array(ramp(frames: fixture.frames)[2_880_000..<4_080_000])
        #expect(matches, "the second pair holds 60 s to 85 s")
        #expect(session.clip(parts[0].left)?.clip.file != second)
    }

    /// C4d: two runs of one file get two stems, and no new file takes a name in `Clips/`. The two
    /// files of a pair share one number, the first that is free for both names.
    @Test func twoRunsOfOneFileGetTwoStems() throws {
        let fixture = try SplitFixture(seconds: 90, clips: [("c1", 240_000, 240_000), ("c2", 3_360_000, 240_000)])
        let stray = fixture.package.url.appending(path: "\(clipsFolderName)/f1 L.wav")
        try Data([1, 2, 3]).write(to: stray)

        let (session, parts, _) = try fixture.split(["c1", "c2"])

        let files = parts.flatMap { [session.clip($0.left)?.clip.file, session.clip($0.right)?.clip.file] }
        #expect(files == ["f1 L 2", "f1 R 2", "f1 L 3", "f1 R 3"])
        #expect(FileManager.default.contents(atPath: stray.path) == Data([1, 2, 3]), "the stray file keeps its bytes")
        #expect(
            try fixture.listing() == ["f1 L 2.wav", "f1 L 3.wav", "f1 L.wav", "f1 R 2.wav", "f1 R 3.wav", "f1.wav"])
    }

    /// C5: the need is 2 x 3 bytes for each frame of the spans, plus the margin, checked before any
    /// write. A dense edit of 500 clips needs the file length, not the sum of the clip spans.
    @Test func spaceCheckBeforeWrite() throws {
        let fixture = try SplitFixture(seconds: 30, clips: [("c1", 960_000, 240_000)])
        let need: Int64 = 960_000 * 2 * 3 + diskMargin
        let before = try fixture.listing()
        #expect(throws: SplitError.space(needed: need, free: need - 1)) {
            try fixture.split(["c1"], freeBytes: need - 1)
        }
        #expect(try fixture.listing() == before, "no file and no temp file")
        #expect(try fixture.split(["c1"], freeBytes: need).made.count == 2)

        let dense = (0..<500).map { (ClipID("c\($0)"), $0 * 5_000, 1_000) }
        let denseFixture = try SplitFixture(seconds: 60, clips: dense)
        let denseNeed: Int64 = 2_880_000 * 2 * 3 + diskMargin
        #expect(throws: SplitError.space(needed: denseNeed, free: denseNeed - 1)) {
            try denseFixture.split(dense.map(\.0), freeBytes: denseNeed - 1)
        }
    }

    /// 0040: a move fault after the left rename keeps the renamed left WAV as an unused file,
    /// unlinks the right temp file, and replaces no file. An item at the right name, made while the
    /// right side is written, makes the right move fail.
    @Test func moveFaultKeepsTheRenamedLeftFile() throws {
        let fixture = try SplitFixture(seconds: 30, clips: [("c1", 960_000, 240_000)])
        let planted = fixture.package.url.appending(path: "\(clipsFolderName)/f1 R.wav")
        let before = try fixture.listing()
        var fault: SplitError?

        do throws(SplitError) {
            _ = try fixture.split(
                ["c1"],
                progress: { _ in
                    guard fixture.has(".f1 R.wav.tmp"), !fixture.has("f1 R.wav") else { return }
                    FileManager.default.createFile(atPath: planted.path, contents: Data("planted".utf8))
                })
        } catch {
            fault = error
        }

        #expect(fault == .write(file: "f1 R.wav", errno: EEXIST))
        #expect(fixture.has("f1 L.wav"), "the renamed left WAV stays")
        #expect(try fixture.listing() == (before + ["f1 L.wav", "f1 R.wav"]).sorted(), "no temp file stays")
        #expect(FileManager.default.contents(atPath: planted.path) == Data("planted".utf8))
    }
}
