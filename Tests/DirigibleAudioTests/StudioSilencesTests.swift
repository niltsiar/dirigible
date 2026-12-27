import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The silence scan of Tools > Find Silences... through `Studio.scanSilences` (decision 0066,
/// criteria C1 to C4, C6 to C8, and C31). Each fixture track is mono with one clip of its audio
/// from frame 0, on the 50 ms window grid. A tone part is a 1 kHz sine at its peak level; a DC
/// part has its RMS level exactly, so a window has that mean square.
@MainActor
struct StudioSilencesTests {
    static let threshold = Gain(dB: -40)!

    /// A package with one mono track `t<n>` (clip `c<n>`, file `f<n>`) for each sample list.
    static func package(_ tracks: [[Float]], rate: Int = 48_000) throws -> MixPackage {
        let package = try MixPackage(sampleRate: rate)
        for (index, samples) in tracks.enumerated() {
            let (file, length) = (FileID("f\(index + 1)"), Frames(samples.count))
            try package.addFile(file, channels: [samples])
            try package.addTrack(
                TrackID("t\(index + 1)"), clip: ClipID("c\(index + 1)"), file: file, start: 0, offset: 0, length: length
            )
        }
        try package.session.write(to: package.url)
        return package
    }

    /// The samples of a mono tone of `parts`.
    static func sine(_ parts: [(seconds: Double, dBFS: Double)], rate: Int = 48_000) -> [Float] {
        tone(parts, rate: rate, layout: .mono)[0]
    }

    /// Constant samples with each part at its RMS level.
    static func dc(_ parts: [(seconds: Double, dBFS: Double)]) -> [Float] {
        parts.flatMap { Array(repeating: Float(pow(10, $0.dBFS / 20)), count: Int(($0.seconds * 48_000).rounded())) }
    }

    /// Three silences of 1.5 s, 1 s, and 2 s: 48 000 ..< 120 000, 144 000 ..< 192 000, and
    /// 216 000 ..< 312 000. The session ends at 336 000.
    static func threeSilences() -> [Float] {
        sine([(1, -20), (1.5, -.infinity), (0.5, -20), (1, -.infinity), (0.5, -20), (2, -.infinity), (0.5, -20)])
    }

    static let threeRows: [Range<Frames>] = [48_000..<120_000, 144_000..<192_000, 216_000..<312_000]

    static func scan(
        _ studio: Studio, tracks: Set<TrackID>? = nil, threshold: Gain = threshold, minLength: Frames = 48_000
    ) async throws(StudioError) -> SilenceScan {
        try await studio.scanSilences(tracks: tracks, range: nil, threshold: threshold, minLength: minLength)
    }

    /// C6: the scan holds `.findingSilences`, so an edit and a take start are busy; the banner
    /// Cancel ends it with no row, no change, no save, and no undo entry.
    @Test func theScanHoldsItsTransportAndCancelChangesNothing() async throws {
        let package = try Self.package([Self.threeSilences()])
        try package.session.setRoute(Route.device(uid: "mic", channels: .mono(1)), track: "t1")
        try package.session.write(to: package.url)
        let studio = try await Studio.open(package.url)
        defer { withExtendedLifetime(package) {} }
        studio.environment = .test(TestHAL([StopLevelTests.mic]))
        let (before, bytes) = (studio.session, try package.sessionBytes())
        let gate = AsyncGate()
        defer { gate.open() }
        studio.environment.beforeFinalize = { await gate.wait() }

        let scanning = Task { try await Self.scan(studio) }
        await gate.entered()
        #expect(studio.transport == .findingSilences, "scan hold: \(studio.transport)")
        #expect(throws: StudioError.busy) { try studio.edit(ripple: false) { _ throws(SessionError) in } }
        await #expect(throws: StudioError.busy) {
            try await studio.startTake(
                armed: ["t1"], devices: [StopLevelTests.mic], playhead: 0, hostTimeNanos: takeStart)
        }
        studio.cancelReadJob()
        gate.open()
        let result = await scanning.result

        switch result {
        case .success(let scan): Issue.record("a cancelled scan gave rows: \(scan.silences)")
        case .failure(let error): #expect(error as? StudioError == .silencesCancelled, "\(error)")
        }
        #expect(studio.transport == .idle && studio.session.recording == nil, "after the cancel: \(studio.transport)")
        let unchanged = studio.session == before
        #expect(unchanged && !studio.canUndo, "a cancelled scan changed the session")
        #expect(try package.sessionBytes() == bytes, "a cancelled scan saved")
    }

    /// C31: a -38.0 dBFS floor with one -50.0 dBFS window has no silence at -40 dBFS. The least
    /// threshold that gives one is the floor; -37.9 dBFS gives a row.
    @Test func anEmptyScanGivesTheQuietestLevel() async throws {
        let package = try Self.package([Self.dc([(1, -38), (0.05, -50), (1, -38)])])
        let studio = try await Studio.open(package.url)
        defer { withExtendedLifetime(package) {} }

        let empty = try await Self.scan(studio)
        let quietest = try #require(empty.quietest, "no quietest level")
        let dB = 10 * log10(Double(quietest.meanSquare))
        #expect(empty.silences.isEmpty && abs(dB + 38) < 0.1, "\(empty.silences), \(dB) dBFS")

        let found = try await Self.scan(studio, threshold: Gain(dB: -37.9)!)
        #expect(found.silences.count == 1 && found.quietest == nil, "\(found.silences)")
    }
}
