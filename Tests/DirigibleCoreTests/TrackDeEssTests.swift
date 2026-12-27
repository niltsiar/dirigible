import Foundation
import Testing

@testable import DirigibleCore

/// The stored value of a track de-ess (decision 0086, criterion C1): each range end is a value and
/// the next step is refused, a new track has `off`, a bypass of `off` is `off`, and a change of an
/// `off` de-ess starts from the standard value.
struct TrackDeEssTests {
    /// C1: a bypass of `off` is `off`; a bypassed value keeps the value and plays none.
    @Test func aBypassOfOffIsOff() throws {
        #expect(TrackDeEss(nil, isBypassed: true) == .off)
        let bypassed = TrackDeEss(.standard, isBypassed: true)
        #expect(bypassed.value == .standard && bypassed.isBypassed && bypassed.played == nil)
        #expect(bypassed != TrackDeEss(.standard))
    }
}
