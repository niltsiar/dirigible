import Foundation
import Testing
import os

@testable import DirigibleAudio
@testable import DirigibleCore

/// A request for the standard noise reduction, 12 dB.
let twelve = ClipRenderRequest(Treatment(.noise(.standard)))

/// A request for a noise reduction of `decibels`.
func amount(_ decibels: Int) -> ClipRenderRequest {
    ClipRenderRequest(Treatment(.noise(NoiseReduction(decibels: decibels)!)))
}

/// The render plan of a request (decision 0057): a change renders from the source of its level,
/// an equal request renders nothing, and the levels share one space check, one progress, and one
/// cleanup. Each render runs AUSoundIsolation.
struct ClipRenderPlanTests {
    /// The 26 s mono noise file "f1" and the clip "c1" of 1 s at 12 s on "t1". Its run is 2 s to
    /// 23 s, so the file has 3 s past the rendered file on the right.
    func fixture() throws -> RenderFixture {
        let fixture = try RenderFixture()
        try fixture.add(
            "f1", [seededNoise(frames: 1_248_000, level: 0.01, seed: 21)], track: "t1",
            clips: [("c1", 576_000, 48_000)])
        return fixture
    }

    func request(
        _ fixture: RenderFixture, _ clips: [ClipID], _ request: ClipRenderRequest, of session: Session
    ) throws(ClipRenderError) -> ClipRenderOutcome {
        try renderRequest(
            clips, request: request, of: session, in: fixture.package.url, freeBytes: { .max },
            isDownloaded: { _ in true })
    }

    /// Two levels of c1 by hand: 12 dB, then 6 dB on the file of the first level.
    func twoLevels(_ fixture: RenderFixture) -> ClipRenderPlan {
        ClipRenderPlan(
            session: fixture.package.session, lowered: fixture.package.session,
            levels: [[(["c1"], twelve)], [(["c1"], amount(6))]], unchanged: [])
    }

    func levels(
        _ fixture: RenderFixture, _ plan: ClipRenderPlan, freeBytes: Int64 = .max, readFault: ReadFault? = nil,
        progress: @escaping @Sendable (Double) -> Void = { _ in },
        isCancelled: @escaping @Sendable () -> Bool = { false }
    ) throws(ClipRenderError) -> ClipRenderOutcome {
        try renderLevels(
            plan, in: fixture.package.url, freeBytes: { freeBytes }, readFault: readFault,
            isDownloaded: { _ in true }, progress: progress, isCancelled: isCancelled)
    }

    /// C4: two noise levels give one: the request rebuilds the lowest noise level, and the noise
    /// level above it goes.
    @Test func oneKindKeepsOneLevel() throws {
        let fixture = try fixture()
        let stacked = try levels(fixture, twoLevels(fixture)).session
        try #require(stacked.origins(of: "c1").count == 2)

        let changed = try request(fixture, ["c1"], amount(20), of: stacked)

        let origins = changed.session.origins(of: "c1")
        #expect(origins.map(\.source) == ["f1"] && origins.first?.treatment == amount(20).treatment, "\(origins)")
    }

    /// C4: one level with two requests for two adjacent clips of one file renders two files and
    /// no `.mixedTreatments`.
    @Test func adjacentClipsWithTwoRequestsRenderApart() throws {
        let fixture = try RenderFixture()
        try fixture.add(
            "f1", [seededNoise(frames: 1_248_000, level: 0.01, seed: 22)], track: "t1",
            clips: [("a", 576_000, 48_000), ("b", 624_000, 48_000)])
        let plan = ClipRenderPlan(
            session: fixture.package.session, lowered: fixture.package.session,
            levels: [[(["a"], twelve), (["b"], amount(20))]], unchanged: [])

        let outcome = try levels(fixture, plan)

        #expect(outcome.made.count == 2)
        #expect(outcome.session.origins(of: "a").map(\.treatment) == [twelve.treatment])
        #expect(outcome.session.origins(of: "b").map(\.treatment) == [amount(20).treatment])
    }

    /// C21: with a request that removes a kind, a clip with a stored level and a clip with none, in
    /// one run of one file, get one treatment and render into one file (fail: two files).
    @Test func removingRequestRendersOneRunIntoOneFile() throws {
        let fixture = try RenderFixture()
        try fixture.add(
            "f1", [seededNoise(frames: 1_248_000, level: 0.01, seed: 24)], track: "t1",
            clips: [("a", 576_000, 48_000), ("b", 624_000, 48_000)])
        let stored = try request(
            fixture, ["b"], ClipRenderRequest(Treatment(.hum(.hz50))), of: fixture.package.session)
        let humOnly = ClipRenderRequest(Treatment(.hum(.hz60)), removing: [.noise])

        let outcome = try request(fixture, ["a", "b"], humOnly, of: stored.session)

        #expect(outcome.made.count == 1)
        let a = outcome.session.clip("a")?.clip.file
        let b = outcome.session.clip("b")?.clip.file
        #expect(a != nil && a == b, "a: \(String(describing: a)), b: \(String(describing: b))")
        #expect(outcome.session.origins(of: "b").map(\.treatment) == [Treatment(.hum(.hz60))])
    }

    /// A cancel in the second level removes the file of the first level too. The second level
    /// renders "f1 NR NR" from "f1 NR". The space check counts the bytes of both levels.
    @Test func cancelRemovesEachLevel() throws {
        let fixture = try fixture()
        let before = try fixture.listing()
        let needed = 2 * 1_008_000 * 3 + diskMargin
        #expect(throws: ClipRenderError.space(needed: needed, free: needed - 1)) {
            try levels(fixture, twoLevels(fixture), freeBytes: needed - 1)
        }
        let late = LockedBox<Bool>()
        let fault = ReadFault(stem: "f1 NR NR", block: 1) { late.value = true }

        #expect(throws: ClipRenderError.cancelled) {
            try levels(fixture, twoLevels(fixture), readFault: fault, isCancelled: { late.value == true })
        }
        #expect(late.value == true, "the cancel came in the second level")
        #expect(try fixture.listing() == before)
    }
}
