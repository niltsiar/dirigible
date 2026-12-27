import AudioToolbox
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// The files of a clip render (decision 0054): the refusals before the first write, the cleanup
/// of each fault and cancel, and the progress.
struct EffectRenderFileTests {
    /// A package with the 30 s mono noise file "f1" and the clip "c1" of 5 s at 10 s on "t1".
    func fixture(role: Track.Role? = nil) throws -> RenderFixture {
        let fixture = try RenderFixture()
        try fixture.add(
            "f1", [seededNoise(frames: 1_440_000, level: 0.01, seed: 11)], track: "t1", role: role,
            clips: [("c1", 480_000, 240_000)])
        return fixture
    }

    /// C6: free bytes equal to the new file and the margin render; one byte less refuses and writes
    /// nothing. The span is 25 s: 1,200,000 frames of 3 bytes.
    @Test func spaceCheckBeforeWrite() throws {
        let fixture = try fixture()
        let needed = 1_200_000 * 3 + diskMargin
        let before = try fixture.hashes()

        #expect(throws: ClipRenderError.space(needed: needed, free: needed - 1)) {
            try fixture.render(["c1"], freeBytes: needed - 1)
        }
        #expect(try fixture.hashes() == before)
        #expect(try fixture.render(["c1"], freeBytes: needed).made.count == 1)
    }

    /// Groups render as the runs of all their clips: a clip in two groups, and two groups whose
    /// clips 5 s apart share one handle, give one file. Two treatments in one run refuse before any
    /// write.
    @Test func groupsRenderTheRunsOfAllTheirClips() throws {
        let fixture = try RenderFixture()
        try fixture.add(
            "f1", [seededNoise(frames: 2_400_000, level: 0.01, seed: 16)], track: "t1",
            clips: [("a", 720_000, 48_000), ("b", 1_008_000, 48_000)])
        let (twelve, six) = (Treatment(.noise(.standard)), Treatment(.noise(try #require(NoiseReduction(decibels: 6)))))
        func render(_ groups: [(clips: [ClipID], treatment: Treatment)]) throws(ClipRenderError) -> ClipRenderOutcome {
            try renderClips(
                groups, of: fixture.package.session, in: fixture.package.url, freeBytes: { .max },
                isDownloaded: { _ in true })
        }
        let before = try fixture.hashes()

        #expect(throws: ClipRenderError.mixedTreatments(clips: ["a", "b"])) {
            try render([(["a"], twelve), (["b"], six)])
        }
        #expect(try fixture.hashes() == before)
        let outcome = try render([(["a"], twelve), (["b", "a"], twelve)])
        #expect(outcome.made.map(\.lastPathComponent) == ["f1 NR.wav"], "fail value: .frameOutOfRange")
        #expect(outcome.clips.map(\.clip) == ["a", "b"])
    }

    /// C7c: a Core refusal comes before the first read and the first write: a transcript that did
    /// not load and an unknown clip leave `Clips/` as it was and call no progress.
    @Test func sessionRefusalLeavesNoFile() throws {
        let fixture = try fixture()
        var unloaded = fixture.package.session
        unloaded.transcripts[TranscriptID(1)] = Transcript(id: TranscriptID(1), name: "t1", words: nil)
        let before = try fixture.hashes()
        var reads = 0

        #expect(throws: ClipRenderError.session(.transcriptNotLoaded([TranscriptID(1)]))) {
            try fixture.render(["c1"], of: unloaded, progress: { _ in reads += 1 })
        }
        #expect(throws: ClipRenderError.session(.unknownClip("nope"))) {
            try fixture.render(["c1", "nope"], progress: { _ in reads += 1 })
        }
        #expect(try fixture.hashes() == before)
        #expect(reads == 0, "a refused render writes no frame")
    }

    /// C13: a clip on a music or an effects track refuses before any read or write; a clip on a
    /// dialogue track and one on a track with no role render.
    @Test(arguments: [Track.Role.music, .effects])
    func musicClipRefused(role: Track.Role) throws {
        let fixture = try fixture(role: role)
        try fixture.add(
            "f2", [seededNoise(frames: 480_000, level: 0.01, seed: 14)], track: "t2", role: .dialogue,
            clips: [("d", 0, 96_000)])
        try fixture.add(
            "f3", [seededNoise(frames: 480_000, level: 0.01, seed: 15)], track: "t3", clips: [("n", 0, 96_000)])
        let before = try fixture.hashes()
        var reads = 0

        #expect(throws: ClipRenderError.trackRole(clip: "c1", role: role)) {
            try fixture.render(["d", "c1", "n"], progress: { _ in reads += 1 })
        }
        #expect(try fixture.hashes() == before)
        #expect(reads == 0)
        #expect(try fixture.render(["d", "n"]).made.count == 2)
    }

    /// C2b: a second pass that still peaks at a 24-bit end code, as from a unit that renders louder
    /// the second time, throws, and no file stays. The probe gate1-a4-a7 found two instances equal.
    @Test func secondPassOverFullScaleFails() throws {
        let fixture = try RenderFixture()
        let voice = try hotVoice(in: fixture.package.folder.url)
        try fixture.add("f1", [voice], track: "t1", clips: [("c1", 0, voice.count)])
        let before = try fixture.hashes()

        #expect(throws: ClipRenderError.stillOverFullScale(file: "Clips/f1 NR.wav")) {
            try renderClips(
                [(["c1"], Treatment(.noise(.standard)))], of: fixture.package.session, in: fixture.package.url,
                freeBytes: { .max }, isDownloaded: { _ in true }, secondPassGain: 1.001)
        }
        #expect(try fixture.hashes() == before)
    }

    /// A new WAV that does not read back stops the render with the errno, and no file stays. The
    /// temp WAV goes to mode 0 at the first block read; its writer keeps the open file.
    @Test func readBackFaultLeavesNoFile() throws {
        let fixture = try fixture()
        let temporary = fixture.package.url.appending(path: "\(clipsFolderName)/\(temporaryWAV(of: "f1 NR"))")
        let before = try fixture.hashes()

        #expect(throws: ClipRenderError.write(file: "\(clipsFolderName)/f1 NR.wav", errno: EACCES)) {
            try fixture.render(["c1"], readFault: ReadFault(stem: "f1 NR", block: 0) { chmod(temporary.path, 0) })
        }
        #expect(try fixture.hashes() == before)
    }
}

/// The effects of a treatment and the roles that it takes (C13, C16).
struct TreatmentTests {
    /// C17b: the stem suffix is " HR" for hum alone, and " NR" for noise and for noise with hum.
    @Test func humAloneSuffixIsHR() throws {
        let both = try #require(Treatment([.hum(.hz60), .noise(.standard)]))
        #expect(Treatment(.hum(.hz50)).suffix == " HR")
        #expect(Treatment(.noise(.standard)).suffix == " NR" && both.suffix == " NR")
        #expect(Treatment(.hum(.hz50)).accepts(.music) && Treatment(.hum(.hz50)).accepts(.effects))
        #expect(!both.accepts(.music), "noise with hum refuses music")
    }
}
