import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// Decision 0077 D10: with a `DriftCause`, the fix moves the clip by the 0076 lag, writes no file,
/// and names the cause.
extension StudioDriftTests {
    /// A clip on a take file, a clip on a rendered file, and a clip with points in 2 cells of 5 (no
    /// fit). Each clip "T" on track "t" plays a copy of the 5 min drift clip.
    @Test func eachCauseMovesTheClipAndWritesNoFile() async throws {
        let voice = Self.voice
        let cases: [(String, DriftCause, (DriftPackage) throws -> Void, DriftPackage.Make?)] = [
            ("take file", .takeFile, { try Self.addCopy("take", of: $0, capture: "take") }, nil),
            (
                "rendered file", .renderedFile,
                { drift in
                    let origin = RenderOrigin(
                        source: "c", offset: 0, treatment: Treatment(.noise(.standard)), addedGain: .zero)
                    try Self.addCopy("rendered", of: drift, origin: origin)
                }, nil
            ),
            (
                "no fit", .noFit(.tooFewPoints), { try Self.addCopy("quiet", of: $0) },
                Self.silentMiddle(voice)
            ),
        ]
        for (name, cause, edit, clip) in cases {
            let drift = try await DriftPackage.make(seconds: 300, voice: voice, clip: clip)
            try edit(drift)
            try await Self.expectMovedByTheLag("T", drift, cause: cause, name)
        }
    }

    /// A split half of a take has a capture that is not its own ID: it is no take file, and it is
    /// not corrected either.
    @Test func aSplitHalfOfATakeIsNotCorrected() async throws {
        let drift = try await DriftPackage.make(seconds: 300)
        try Self.addCopy("half", of: drift, capture: "take")
        #expect(drift.package.session.files["half"]?.isTakeFile == false)
        try await Self.expectMovedByTheLag("T", drift, cause: .takeFile, "split half")
    }

    /// A cancel that comes after the last cancel read of the measure, on a clip with points in 2
    /// cells of 5 (no fit), saves no move.
    @Test func aCancelAfterTheMeasureOfANoFitClipThrows() async throws {
        let voice = Self.voice
        let drift = try await DriftPackage.make(seconds: 300, voice: voice, clip: Self.silentMiddle(voice))
        let (session, url) = (drift.package.session, drift.package.url)
        try await offMainActor {
            final class Flag { var on = false }
            let cancel = Flag()
            #expect(throws: DriftFailure.cancelled) {
                try driftRequest(
                    "C", to: "ref", within: nil, of: session, in: url, freeBytes: { .max },
                    progress: { if $0 >= 0.49 { cancel.on = true } }, isCancelled: { cancel.on })
            }
            #expect(cancel.on, "the measure did not end")
        }
    }

    /// A 12 min clip with no drift whose source skips 5 s at clip minute 5.5: the fix splits the
    /// clip, and each piece is within 1 ms of its line.
    @Test func aPauseWithNoDriftSplitsTheClip() async throws {
        let drift = try await DriftPackage.make(seconds: 720, ppm: 0, pause: 5, at: 330)
        let studio = try await Self.open(drift)

        let fix = try Self.fix(try await studio.correctDrift("C", to: "ref"))

        #expect(fix.clips.count == 2 && fix.splits.count == 1, "\(fix)")
        for clip in fix.clips { try await Self.expectAligned(clip, in: studio.session, drift, points: nil) }
    }
}

extension StudioDriftTests {
    /// The voice of the 5 min clip.
    static let voice = DriftSignal(seed: 1, seconds: 30 + 300 * 1.01 + 60)

    /// The 5 min clip of `voice` with silence from 60 s to 240 s: it has points in 2 cells of 5 (no fit).
    static func silentMiddle(_ voice: DriftSignal) -> DriftPackage.Make {
        { drift, range in
            var samples = voice.clip(drift, range)
            for frame in (60 * drift.rate..<240 * drift.rate).clamped(to: range) {
                samples[frame - range.lowerBound] = 0
            }
            return samples
        }
    }

    /// The fix of `clip` on the package of `drift` names `cause`, moves the clip by the lag of
    /// `syncLag`, writes no file in `Clips/`, and saves the move as one undo entry.
    static func expectMovedByTheLag(
        _ clip: ClipID, _ drift: DriftPackage, cause: DriftCause, _ name: String = ""
    ) async throws {
        let session = drift.package.session
        let url = drift.package.url
        let lag = try await Self.lag(of: clip, in: session, url)
        let start = try #require(session.clip(clip)?.clip.start)
        let studio = try await Self.open(drift)
        let names = Self.clipsNames(url)

        let report = try await studio.correctDrift(clip, to: "ref")

        #expect(report.outcome == .notCorrected(cause), "\(name): \(report.outcome)")
        #expect(report.sync.lag == lag && studio.session.clip(clip)?.clip.start == start + lag, "\(name)")
        #expect(Self.clipsNames(url) == names, "\(name): a file was written")
        #expect(try Session(contentsOf: url) == studio.session && studio.canUndo, "\(name): the move did not save")
    }

    /// Copies the WAV of clip "C" to `<id>.wav`, adds it to the pool as `id` with `capture`,
    /// `origin`, or `drift`, and puts it on the new track "t" as clip "T" at the place of "C". A
    /// capture gets a session capture record.
    static func addCopy(
        _ id: FileID, of drift: DriftPackage, capture: CaptureID? = nil, origin: RenderOrigin? = nil,
        drift link: DriftOrigin? = nil
    ) throws {
        let clips = drift.package.url.appending(path: clipsFolderName)
        try FileManager.default.copyItem(
            at: clips.appending(path: "c.wav"), to: clips.appending(path: "\(id.rawValue).wav"))
        if let capture {
            try drift.package.session.addCapture(
                Capture(
                    id: capture, deviceUID: "mic", deviceName: "Mic", hostTimeNanos: 0, sampleTime: 0,
                    nominalSampleRate: 48_000, measuredSampleRate: 48_000, latency: 0))
        }
        let length = Frames(drift.length)
        try drift.package.session.addFile(
            AudioFile(
                id: id, path: "\(id.rawValue).wav", layout: .mono, length: length, capture: capture, origin: origin,
                drift: link))
        let start = try #require(drift.package.session.clip("C")?.clip.start)
        try drift.package.addTrack("t", clip: "T", file: id, start: start, offset: 0, length: length)
    }

    /// A drift link to "c" at offset 0 with `ratio` and no added gain.
    static func link(ratio: Double, addedGain: Gain = .zero) throws -> DriftOrigin {
        DriftOrigin(source: "c", offset: 0, ratio: try #require(DriftRatio(ratio)), addedGain: addedGain)
    }
}

extension DriftPackage {
    /// The samples of a frame range of the clip file.
    typealias Make = @Sendable (DriftPackage, Range<Int>) -> [Float]
}
