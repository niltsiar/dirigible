import Foundation
import Testing

@testable import DirigibleCore

/// A clip moves onto the file that a render made from its run (decision 0054). At 48 kHz the handle
/// on each side of a clip is 10 s, 480 000 frames.
struct RepointTests: StereoClipSuite {
    let noise = Treatment(.noise(.standard))

    /// One `RenderedRun` for each run of `clips`, with the stems "<file> NR", "<file> NR 2", and so on.
    func rendered(_ session: Session, _ clips: [ClipID]) throws -> [RenderedRun] {
        try session.clipRuns(of: clips).enumerated().map { index, run in
            RenderedRun(
                run: run, stem: "\(run.file) NR\(index == 0 ? "" : " \(index + 1)")", treatment: noise, addedGain: .zero
            )
        }
    }

    /// C1. The new file names the capture of its source file. The source file stays while the
    /// origin of the new file names it (decision 0057 D7).
    @Test func newFileKeepsCapture() throws {
        var session = Session(sampleRate: 48_000)
        try session.addCapture(
            Capture(
                id: "k1", deviceUID: "usb-1", deviceName: "USB Mic", hostTimeNanos: 1, sampleTime: 0,
                nominalSampleRate: 48_000, measuredSampleRate: 48_000, latency: 0))
        try session.addTrack("t", name: "Host", layout: .stereo)
        try session.addFile(AudioFile(id: "f", path: "f.wav", layout: .stereo, length: 2_000_000, capture: "k1"))
        try session.place(Clip(id: "A", file: "f", start: 0, offset: 100_000, length: 100_000), on: "t")

        _ = try session.repoint(rendered(session, ["A"]))

        #expect(session.files["f NR"]?.capture == "k1")
        #expect(throws: SessionError.fileIsSource("f", of: "f NR")) { try session.removeFile("f") }
    }

    /// C1. A moved clip trims out to the edges of its new file, which is the handle for a one-clip
    /// run: one frame more is refused.
    @Test func trimExtendsIntoHandle() throws {
        var session = try session(at: 1_000_000, clips: [("A", 1_000_000, 100_000)])
        _ = try session.repoint(rendered(session, ["A"]))

        try session.trim("A", to: 520_000..<1_580_000)
        let trimmed = try #require(session.clip("A")?.clip)
        #expect(trimmed.offset == 0 && trimmed.length.count == 1_060_000)
        #expect(throws: SessionError.clipOutsideFile("A")) { try session.trim("A", to: 519_999..<1_100_000) }
        #expect(throws: SessionError.clipOutsideFile("A")) { try session.trim("A", to: 1_000_000..<1_580_001) }
    }

    /// C1. A crossfade between two moved clips stays, also when its half is longer than the 10 s
    /// handle: the run covers the half, so the new file holds the media that the crossfade reads.
    @Test func crossfadesStayInTheHandle() throws {
        var session = try session(clips: [("A", 1_000_000, 700_000), ("B", 4_100_000, 800_000)])
        try session.setCrossfades(["A": 1_200_000])
        let runs = try rendered(session, ["A", "B"])

        _ = try session.repoint(runs)

        #expect(session.files["f NR"]?.length == 1_780_000, "520 000 to 2 300 000 of f")
        #expect(session.files["f NR 2"]?.length == 1_880_000, "3 500 000 to 5 380 000 of f")
        #expect(session.clip("A")?.clip.crossfades == Crossfades(start: 0, end: 1_200_000))
        #expect(session.clip("B")?.clip.crossfades == Crossfades(start: 1_200_000, end: 0))
        #expect(session.clip("A")?.clip.offset == 480_000 && session.clip("B")?.clip.offset == 600_000)
    }

    /// C1. Two clips that play on in one file stay a seamless join in the new file, and Heal joins
    /// them there exactly when it joined the source clips: with equal envelope gain at the join, not
    /// with different gain.
    @Test(arguments: [(-6.0, true), (-12.0, false)])
    func seamlessJoinStaysSeamless(rightGain: Double, heals: Bool) throws {
        var session = try session(clips: [])
        let envelopes = [envelope([(1_000_000, -6)]), envelope([(1_100_000, rightGain)])]
        try session.place(
            Clip(id: "A", file: "f", start: 0, offset: 1_000_000, length: 100_000, envelope: envelopes[0]), on: "t")
        try session.place(
            Clip(id: "B", file: "f", start: 100_000, offset: 1_100_000, length: 100_000, envelope: envelopes[1]),
            on: "t")
        #expect(session.tracks[0].clips.canHeal(after: 0) == heals, "the source clips")

        _ = try session.repoint(rendered(session, ["A", "B"]))

        #expect(session.tracks[0].clips.join(after: 0) == .seamless)
        #expect(session.tracks[0].clips.canHeal(after: 0) == heals)
    }
}
