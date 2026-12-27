import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// C10 c of run live-deess (decision 0086): `renderRequest`, the one entry of a render request,
/// refuses a new de-ess render, and the rebuild of a stored de-ess level still runs (decision 0064
/// D6). Fixture: the sibilant speech of `RepairFixtures` on the mono clip `c1`.
extension EffectRenderTests {
    func sibilantFixture() throws -> RenderFixture {
        let fixture = try RenderFixture()
        let speech = sibilantSpeech()
        try fixture.add("f1", [speech], track: "t1", clips: [("c1", 0, speech.count)])
        return fixture
    }

    /// A rumble request through `renderRequest` on a clip with a stored de-ess level rebuilds that
    /// level from the root as (rumble, de-ess), and the new file has the samples of a render of both
    /// effects within 1e-6.
    @Test func aRumbleRequestRebuildsAStoredDeEssLevel() throws {
        let (fixture, direct) = (try sibilantFixture(), try sibilantFixture())
        let deess = try #require(DeEss(hertz: 6_000, decibels: 10))
        let stored = try repair(fixture, ["c1"], Treatment(.deess(deess))).session
        let both = try #require(Treatment([.rumble(.standard), .deess(deess)]))

        let outcome = try renderRequest(
            ["c1"], request: ClipRenderRequest(Treatment(.rumble(.standard))), of: stored, in: fixture.package.url,
            freeBytes: { .max }, isDownloaded: { _ in true })
        let expected = try repair(direct, ["c1"], both).session

        #expect(outcome.session.origins(of: "c1").map(\.treatment) == [both], "C10: the de-ess level is rebuilt")
        let rebuilt = try fixture.samples(try #require(outcome.session.clip("c1")?.clip.file), in: outcome.session)
        let wanted = try direct.samples(try #require(expected.clip("c1")?.clip.file), in: expected)
        try #require(rebuilt.count == wanted.count, "\(rebuilt.count) frames, not \(wanted.count)")
        #expect(maxError(rebuilt, wanted) <= 1e-6, "C10: error \(maxError(rebuilt, wanted))")
    }
}
