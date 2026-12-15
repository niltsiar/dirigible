import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// C4 (decision 0085 D5): a pan change of a shared track crossfades the next chunk, heard or not,
/// as a gain change.
extension PlayerTests {
    func with(pan position: Int, _ session: Session) throws -> Session {
        var session = session
        session.tracks[0].pan = try TrackPan(position)
        return session
    }

    @Test func panChangeCrossfades() throws {
        let panned = try with(pan: -30, package.session)
        #expect(Player.mixChanged(from: package.session, to: panned), "a new pan")
        #expect(Player.mixChanged(from: panned, to: try with(pan: 30, panned)), "a pan change")
        #expect(!Player.mixChanged(from: panned, to: panned))
        var muted = package.session
        try muted.setMuted(true, tracks: ["t1"])
        #expect(Player.mixChanged(from: muted, to: try with(pan: -30, muted)), "a pan change of a muted track")
    }
}
