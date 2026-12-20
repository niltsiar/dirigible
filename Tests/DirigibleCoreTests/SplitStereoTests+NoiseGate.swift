import Foundation
import Testing

@testable import DirigibleCore

extension SplitStereoTests {
    /// C11 of run track-gate: both new tracks copy the noise gate of the source track, its bypass
    /// included (decision 0088 D9). A source track with the noise gate off gives two off tracks.
    @Test func tracksCopyTheNoiseGate() throws {
        let value: NoiseGate = try #require(NoiseGate(threshold: -48, range: 9))
        let gate = TrackNoiseGate(value, isBypassed: true)
        var session = try session(clips: [("A", 1_000_000, 100_000)])
        try session.setNoiseGate(["t": gate])
        var plain = try self.session(clips: [("A", 1_000_000, 100_000)])

        _ = try session.splitStereo(pairs(session, ["A"]), names: ("L", "R"))
        _ = try plain.splitStereo(pairs(plain, ["A"]), names: ("L", "R"))

        #expect(session.tracks.map(\.noiseGate) == [gate, gate, gate], "C11: each mono track")
        #expect(plain.tracks.map(\.noiseGate) == [.off, .off, .off])
    }
}
