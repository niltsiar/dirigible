import AVFoundation
import Accelerate
import Foundation
import Testing
import os

@testable import DirigibleAudio
@testable import DirigibleCore

/// The space check, the scale, and the overlaps of a debleed render (decision 0087 D4 and D12):
/// criteria C12, C13, and C22.
extension DebleedLevelTests {
    /// Adds the declip level file `id` of the take 1 mic from take file frame `offset`, with
    /// `samples` as its mono 32-bit float WAV in `package`.
    static func addDeclip(
        _ id: FileID, offset: Int, _ samples: [Float], to session: inout Session, in package: URL
    ) throws {
        let origin = RenderOrigin(
            source: "take1-1-1", offset: Frames(offset), treatment: Treatment(.declip(.standard)), addedGain: .zero)
        try session.addFile(
            AudioFile(
                id: id, path: "\(id.rawValue).wav", layout: .mono, length: Frames(samples.count), origin: origin))
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
        ]
        let file = try AVAudioFile(
            forWriting: package.appending(path: clipsFolderName).appending(path: "\(id.rawValue).wav"),
            settings: settings)
        try file.write(from: try pcmBuffer([samples]))
    }

    /// The bytes of the files in the scratch folder of `package` now.
    static func scratchBytes(_ package: URL) -> Int64 {
        guard let name = try? scratchFolders(package).first else { return 0 }
        let folder = package.appending(path: name)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.reduce(Int64(0)) { total, name in
            var status = stat()
            return stat(folder.appending(path: name).path, &status) == 0 ? total + Int64(status.st_size) : total
        }
    }

    enum Layout: CaseIterable, Sendable {
        case mono, stereo, declip
    }

    /// C12: the space check before the first write counts the scratch of the run of each mic take
    /// file, the new WAVs, and the 1 GB margin of 0054. At its peak the scratch holds the stitched
    /// reference (4 bytes per frame), e and y of two directions of each channel (16 each), the
    /// output of each channel and the run output WAV (4 and 4 for each channel), and, with a clip
    /// on a declip level, the stitched mic of the channel in work (4). A free space 1 byte under
    /// that refuses with `space` and writes nothing. The near input: the exact space renders, and
    /// the scratch folder never holds more than its count.
    @Test(arguments: Layout.allCases)
    func spaceCountsScratch(layout: Layout) throws {
        let mic = Self.bleed.mic
        let made = try Self.package([(mic, Self.bleed.reference)], right: layout == .stereo ? Self.bleed.host : nil)
        var fixture = made.fixture
        let package = made.package
        let frames = Int64(mic.count)
        let scratch: Int64
        let output: Int64
        switch layout {
        case .mono: (scratch, output) = (frames * (4 + 16 + 4 + 4), frames * 3)
        case .stereo: (scratch, output) = (frames * (4 + 32 + 8 + 8), frames * 6)
        case .declip:
            try Self.addDeclip("mic DC", offset: 0, vDSP.multiply(0.9, mic), to: &fixture.session, in: package)
            try fixture.session.removeClips(["take1-1-1"])
            try fixture.session.place(
                Clip(id: "take1-1-1", file: "mic DC", start: 0, offset: 0, length: Frames(mic.count)), on: "mic")
            (scratch, output) = (frames * (4 + 16 + 4 + 4 + 4), frames * 3)
        }
        let needed = scratch + output + diskMargin
        let before = try Self.contents(package)
        let file = fixture.session.clip("take1-1-1")?.clip.file
        func render(free: Int64, isCancelled: @escaping @Sendable () -> Bool = { false }) throws(ClipRenderError)
            -> ClipRenderOutcome
        {
            try renderRequest(
                ["take1-1-1"], request: Self.request(), of: fixture.session, in: package, freeBytes: { free },
                isDownloaded: { _ in true }, isCancelled: isCancelled)
        }

        #expect(throws: ClipRenderError.space(needed: needed, free: needed - 1)) { try render(free: needed - 1) }
        #expect(try Self.contents(package) == before)
        #expect(try Self.scratchFolders(package).isEmpty)

        let peak = OSAllocatedUnfairLock(initialState: Int64(0))
        let outcome = try render(free: needed) {
            let bytes = Self.scratchBytes(package)
            peak.withLock { $0 = max($0, bytes) }
            return false
        }
        #expect(outcome.session.clip("take1-1-1")?.clip.file != file)
        let most = peak.withLock { $0 }
        #expect(most > 0 && most <= scratch, "scratch peak \(most) of \(scratch) bytes")
    }

    /// True when the scratch folder of `package` holds a direction file of a channel run.
    static func directionFiles(_ package: URL) -> Bool {
        guard let name = try? scratchFolders(package).first else { return false }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: package.appending(path: name).path)) ?? []
        return names.contains { $0.contains("-direction-") }
    }

    /// C13: an output over full scale writes again from the run output at the scale of 0054, with
    /// no canceller pass again: the direction files appear once. The clip gets the dB of the scale
    /// back as added gain, and Restore Original gives back the take file at the gain of the take.
    /// The near input: an output under full scale writes once, with no added gain.
    @Test func overFullScaleWritesAgainFromScratch() throws {
        let peak = vDSP.maximumMagnitude(Self.bleed.mic)
        // The session after the render and its take, the WAV samples of the clip, and the count of
        // canceller runs.
        func render(peak target: Float) throws -> (session: Session, take: Session, samples: [Float], runs: Int) {
            let (fixture, package) = try Self.package([
                (vDSP.multiply(target / peak, Self.bleed.mic), Self.bleed.reference)
            ])
            let seen = OSAllocatedUnfairLock(initialState: (present: false, runs: 0))
            let session = try Self.render(
                ["take1-1-1"], of: fixture.session, in: package,
                isCancelled: {
                    let present = Self.directionFiles(package)
                    seen.withLock { seen in
                        if present, !seen.present { seen.runs += 1 }
                        seen.present = present
                    }
                    return false
                }
            ).session
            let file = try #require(session.clip("take1-1-1")?.clip.file)
            let runs = seen.withLock { $0.runs }
            return (session, fixture.session, try Self.samples(of: file, in: session, package: package), runs)
        }

        let loud = try render(peak: 2)
        let quiet = try render(peak: 0.5)

        let file = try #require(loud.session.clip("take1-1-1")?.clip.file)
        let added = try #require(loud.session.files[file]?.origin?.addedGain)
        #expect(loud.runs == 1 && quiet.runs == 1, "canceller runs: \(loud.runs), \(quiet.runs)")
        #expect(added.dB > 3, "added gain \(added.dB) dB")
        #expect(loud.session.clip("take1-1-1")?.clip.gain == added)
        #expect(vDSP.maximumMagnitude(loud.samples) < 1)
        var restored = loud.session
        try restored.restoreOriginals(["take1-1-1"])
        #expect(restored.clip("take1-1-1")?.clip == loud.take.clip("take1-1-1")?.clip)
        let quietFile = try #require(quiet.session.clip("take1-1-1")?.clip.file)
        #expect(quiet.session.files[quietFile]?.origin?.addedGain == .zero)
        #expect(quiet.session.clip("take1-1-1")?.clip.gain == .zero)
    }

    /// C13, code gate 1 item 9: Repair with De-clip on two clips with stored debleed levels of two
    /// Strengths renders two debleed entries in one request, with two analyses, and each clip keeps
    /// the Strength of its level over the new declip level. Fail: the second analysis finds the files
    /// of the first and refuses with EEXIST.
    @Test func twoStrengthsRenderInOneRequest() throws {
        let made = try Self.package([(Self.bleed.mic, Self.bleed.reference), (Self.bleed.mic, Self.bleed.reference)])
        var session = made.fixture.session
        let strengths: [(clip: ClipID, decibels: Int)] = [("take1-1-1", 10), ("take2-1-1", 14)]
        for (clip, decibels) in strengths {
            let placed = try #require(session.clip(clip)?.clip)
            let debleed = try #require(
                Debleed(reference: "call", decibels: decibels, files: ["take1-2-1", "take2-2-1"]))
            let file = FileID("\(clip.rawValue) RB")
            let origin = RenderOrigin(
                source: placed.file, offset: 0, treatment: Treatment(.debleed(debleed)), addedGain: .zero)
            try session.addFile(
                AudioFile(id: file, path: "\(file.rawValue).wav", layout: .mono, length: placed.length, origin: origin))
            try session.removeClips([clip])
            try session.place(
                Clip(id: clip, file: file, start: placed.start, offset: 0, length: placed.length), on: "mic")
        }

        let outcome = try renderRequest(
            strengths.map(\.clip), request: Self.declip, of: session, in: made.package, freeBytes: { .max },
            isDownloaded: { _ in true })

        for (clip, decibels) in strengths {
            let top = try #require(outcome.session.clip(clip)?.clip.file)
            let origin = try #require(outcome.session.files[top]?.origin)
            #expect(origin.treatment.debleed?.decibels == decibels, "\(clip)")
            #expect(outcome.session.files[origin.source]?.origin?.treatment == Treatment(.declip(.standard)), "\(clip)")
        }
        #expect(outcome.analyses == 2)
        #expect(try Self.scratchFolders(made.package).isEmpty)
    }

    /// C22, lead ruling 2: a pasted copy on a declip level overlaps its original on the take file.
    /// The later clip in timeline order keeps its file, gets no debleed level, and counts with the
    /// overlap reason; the original renders. The near input: a copy that shares the declip level
    /// file of the original renders both clips.
    @Test func overlapWithOtherDeclipIsSkipped() throws {
        let seconds = { (count: Int) in Frames(count * Self.rate) }
        let declip = vDSP.multiply(0.5, Array(Self.bleed.mic[10 * Self.rate..<40 * Self.rate]))
        func session(originalOnDeclip: Bool) throws -> (session: Session, package: URL) {
            var (fixture, package) = try Self.package([(Self.bleed.mic, Self.bleed.reference)])
            try Self.addDeclip("mic DC", offset: 10 * Self.rate, declip, to: &fixture.session, in: package)
            try fixture.session.removeClips(["take1-1-1"])
            let original =
                originalOnDeclip
                ? Clip(id: "take1-1-1", file: "mic DC", start: seconds(10), offset: 0, length: seconds(30))
                : Clip(id: "take1-1-1", file: "take1-1-1", start: 0, offset: 0, length: seconds(60))
            try fixture.session.place(original, on: "mic")
            try fixture.session.place(
                Clip(id: "copy", file: "mic DC", start: seconds(70), offset: seconds(5), length: seconds(20)), on: "mic"
            )
            return (fixture.session, package)
        }
        func debleeded(_ clip: ClipID, _ session: Session) -> Bool {
            session.clip(clip).flatMap { session.files[$0.clip.file]?.origin?.treatment.debleed } != nil
        }

        let other = try session(originalOnDeclip: false)
        let skipped = try Self.render(["copy", "take1-1-1"], of: other.session, in: other.package)
        let shared = try session(originalOnDeclip: true)
        let both = try Self.render(["copy", "take1-1-1"], of: shared.session, in: shared.package)

        #expect(skipped.skipped == ["copy": .overlap])
        #expect(skipped.session.clip("copy")?.clip == other.session.clip("copy")?.clip)
        #expect(debleeded("take1-1-1", skipped.session))
        #expect(both.skipped.isEmpty)
        #expect(debleeded("take1-1-1", both.session) && debleeded("copy", both.session))
    }
}
