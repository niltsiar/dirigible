import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// C8 c of run live-deess (decision 0086 D6): a de-ess that enters or leaves the stages of an
/// entry, and a corner change, are a stage change, so they dip the monitor through the dry input,
/// and the detector starts from zero state. A cut change keeps the detector. The input is the tones
/// of `ListenRingMixMatchTests` on channel 1 of a mono track at 48 kHz: the 3,150 Hz and 5 kHz
/// tones are over the 2,000 Hz corner. A ramp lasts 240 frames.
struct ListenRingMixDeEssTests {
    /// Each `expectDip` takes the de-ess off or on at push 9 and back at push 17. The reference of
    /// push 9 and the reference of push 17 hear silence before that push, so their detectors are at
    /// zero state there. A bypass reaches the push as no de-ess, as an off de-ess does.
    @Test func aDeEssChangeDipsThroughDry() throws {
        let (low, high) = (try ListenPushTests.deess(2_000, 40), try ListenPushTests.deess(6_000, 40))
        let full = try ListenPushTests.compressor(100)
        let voice = EQSectionsTests.voice
        let match = try ListenRingMixMatchTests.cascade()
        typealias Stages = ListenRingMixEQTests.Stages
        try ListenRingMixEQTests.expectDip(
            from: Stages(eq: voice, deess: low), to: Stages(eq: voice), "C8 c: the de-ess off and on under the EQ")
        try ListenRingMixEQTests.expectDip(
            from: Stages(eq: voice), to: Stages(eq: voice, deess: low), "C8 c: the de-ess on and off under the EQ")
        try ListenRingMixEQTests.expectDip(
            from: Stages(match: match, deess: low), to: Stages(match: match),
            "C8 c: the de-ess off and on under a match")
        try ListenRingMixEQTests.expectDip(
            from: Stages(eq: voice, deess: high), to: Stages(eq: voice, deess: low),
            "C8 c: the corner from 6,000 to 2,000 Hz and back")
        try ListenRingMixEQTests.expectDip(
            from: Stages(eq: voice, compressor: full, deess: low), to: Stages(eq: voice, compressor: full),
            "C8 c: the de-ess off and on beside a compressor")
    }
}
