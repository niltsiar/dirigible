import Foundation
import Testing

@testable import DirigibleCore

/// C11 of run live-deess (decision 0086): both new tracks copy the de-ess of the source track, its
/// bypass included. A source track with the de-ess off gives two off tracks.
extension SplitStereoTests {
    @Test func tracksCopyTheDeEss() throws {
        let deess = try SessionDeEssFileTests.deess(7_500, 30, bypassed: true)
        var session = try session(clips: [("A", 1_000_000, 100_000)])
        try session.setDeEss(["t": deess])
        var plain = try self.session(clips: [("A", 1_000_000, 100_000)])

        _ = try session.splitStereo(pairs(session, ["A"]), names: ("L", "R"))
        _ = try plain.splitStereo(pairs(plain, ["A"]), names: ("L", "R"))

        #expect(session.tracks.map(\.deess) == [deess, deess, deess], "C11: each mono track")
        #expect(plain.tracks.map(\.deess) == [.off, .off, .off])
    }
}
