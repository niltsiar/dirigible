import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// C8 (decision 0084 D4): a change of the compressor of a heard track crossfades the next chunk;
/// the same change on a muted track steps.
extension PlayerTests {
    /// The compressor at amount 50 with one value changed: the amount or the bypass.
    func compressorChanges() throws -> [(String, TrackCompressor)] {
        let amount = try TrackCompressor.Amount(50)
        return [
            ("the amount", TrackCompressor(amount: try TrackCompressor.Amount(51))),
            ("the bypass", TrackCompressor(amount: amount, isBypassed: true)),
            ("off", .off),
        ]
    }

    func with(_ compressor: TrackCompressor, _ session: Session) -> Session {
        MixReaderCompressorTests.with(compressor, session, tracks: ["t1"])
    }

    @Test func compressorChangeCrossfades() throws {
        let old = with(TrackCompressor(amount: try TrackCompressor.Amount(50)), package.session)
        #expect(Player.mixChanged(from: package.session, to: old), "a new compressor")
        for (name, compressor) in try compressorChanges() {
            #expect(Player.mixChanged(from: old, to: with(compressor, old)), "\(name)")
        }
        #expect(!Player.mixChanged(from: old, to: old))
    }

    @Test func mutedTrackCompressorSteps() throws {
        var muted = package.session
        try muted.setMuted(true, tracks: ["t1"])
        let old = with(TrackCompressor(amount: try TrackCompressor.Amount(50)), muted)
        #expect(!Player.mixChanged(from: muted, to: old), "a new compressor on a muted track")
        for (name, compressor) in try compressorChanges() {
            #expect(!Player.mixChanged(from: old, to: with(compressor, old)), "\(name) on a muted track")
        }
    }
}
