import AVFoundation
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// A stop save that fails and a crash at each removal step (decision 0071, C4 and C5): each
/// segment keeps its WAV in the session or its CAF with frames, at the instant of the fault and
/// after an open of the package and of a copy made at that instant.
@MainActor
struct RawRemovalCrashTests {
    static let segments = [SegmentName(stem: "take1-1-1")!, SegmentName(stem: "take1-2-1")!]

    /// True when a clip of `session` uses the WAV of `name` and the WAV is in `Clips/`, or when
    /// the CAF of `name` has frames.
    static func hasAudio(_ name: SegmentName, session: Session, in package: URL) -> Bool {
        let wav = "\(name.stem).wav"
        let placed =
            session.tracks.contains { $0.clips.contains { session.files[$0.file]?.path == wav } }
            && FileManager.default.fileExists(atPath: package.appending(path: "Clips/\(wav)").path)
        let caf = try? AVAudioFile(forReading: package.appending(path: "Capture/\(name.cafName)"))
        return placed || (caf?.length ?? 0) > 0
    }

    static func record(_ name: SegmentName, in package: URL) throws -> FinalizeRecord? {
        try Sidecar.decode(Data(contentsOf: package.appending(path: "Capture/\(name.sidecarName)")))?.finalized
    }

    static func hasCAF(_ name: SegmentName, in package: URL) -> Bool {
        FileManager.default.fileExists(atPath: package.appending(path: "Capture/\(name.cafName)").path)
    }

    /// Opens `package` as the app does after a crash, checks that each segment has audio, and
    /// returns the session that the open recovered.
    static func reopened(_ package: URL, _ comment: String) async throws -> Session {
        let studio = try await Studio.open(package)
        await studio.rawSweep
        #expect(studio.takeError == nil, "\(comment)")
        #expect(studio.session.recording == nil, "\(comment)")
        #expect(studio.unplacedSegments == [], "\(comment)")
        for name in segments {
            #expect(hasAudio(name, session: studio.session, in: package), "\(name): \(comment)")
        }
        let session = studio.session
        await studio.settle()
        return session
    }

    /// C5: a stop save that fails after the finalize keeps every CAF, the take stays pending, and
    /// no sweep job starts.
    @Test func aFailedStopSaveKeepsEveryCAF() async throws {
        let take = try RawRemovalStopTests()
        let studio = try await Studio.open(take.url)
        let steps = RawRemovalStopTests.Steps()
        defer { steps.first.open() }
        let root = take.url.path
        defer { chmod(root, 0o755) }
        do {
            // The save of session.xml writes in the package root.
            try await take.recordAndStop(studio, steps: steps, beforeFinalize: { chmod(root, 0o555) })
            Issue.record("the stop did not throw")
        } catch StudioError.file(.writeFailed(_, let code)) {
            #expect(code == EACCES)
        }
        chmod(root, 0o755)

        await studio.rawSweep

        #expect(studio.pendingTake?.take == 1)
        #expect(steps.seen.isEmpty, "a sweep job started: \(steps.seen)")
        for name in Self.segments {
            let caf = try AVAudioFile(forReading: take.capture.appending(path: name.cafName))
            #expect(caf.length > 0, "\(name) keeps its CAF")
        }
        await studio.settle()
    }
}
