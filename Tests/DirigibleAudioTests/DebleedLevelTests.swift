import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// The debleed level of a clip (decisions 0057, 0064 D6, 0087): its place in the origin chain, the
/// unchanged rule, and the resolve of the request (criteria C12 and C14 of the bleed-removal run).
struct DebleedLevelTests {
    static let call = Debleed(reference: "call", decibels: 10, files: ["take1-2-1"])!
    static let noise = Effect.noise(.standard)

    /// The effects of each level that `levelRequests` builds again, bottom first.
    static func rebuilt(_ request: ClipRenderRequest, on chain: [[Effect]]) -> (lowest: Int, levels: [[EffectRequest]])?
    {
        levelRequests(request, on: chain.map { Treatment($0)! }).map { ($0.lowest, $0.requests.map(\.effects)) }
    }

    static func levels(_ levels: [Effect]...) -> [[EffectRequest]] { levels.map { $0.map(EffectRequest.effect) } }

    let debleed = ClipRenderRequest(Treatment(.debleed(Self.call)))

    /// Item 16: with a declip level the debleed level goes directly above it, and each later level
    /// renders again on it. With no declip level it is the bottom level.
    @Test func debleedLevelSitsAboveDeclip() throws {
        let above = try #require(Self.rebuilt(debleed, on: [[Self.noise], [.declip(.standard)]]))
        let bottom = try #require(Self.rebuilt(debleed, on: [[Self.noise]]))

        #expect(above.lowest == 0 && above.levels == Self.levels([.debleed(Self.call)], [Self.noise]))
        #expect(bottom.lowest == 0 && bottom.levels == Self.levels([.debleed(Self.call)], [Self.noise]))
        #expect(Self.rebuilt(debleed, on: [[.declip(.standard)]]) == nil)
        #expect(Self.rebuilt(debleed, on: []) == nil)
    }

    /// Item 16: a stored level of declip and a later kind splits into the declip level and the rest,
    /// with the debleed level between them.
    @Test func splitDeclipLevelKeepsLaterKindsAbove() throws {
        let split = try #require(Self.rebuilt(debleed, on: [[.declip(.standard), .rumble(.standard)]]))

        #expect(
            split.lowest == 0
                && split.levels == Self.levels([.declip(.standard)], [.debleed(Self.call)], [.rumble(.standard)]))
    }

    /// Item 16: a declip request on a debleeded clip goes in a new level under the debleed level, so
    /// the debleed level renders again on the declip output. It never joins the debleed level.
    @Test func declipRequestRendersDebleedAgain() throws {
        let declip = ClipRenderRequest(Treatment(.declip(.standard)))

        let rebuilt = try #require(Self.rebuilt(declip, on: [[Self.noise], [.debleed(Self.call)]]))

        #expect(
            rebuilt.lowest == 1
                && rebuilt.levels == Self.levels([.declip(.standard)], [.debleed(Self.call)], [Self.noise]))
    }

    /// C12: a kind after debleed joins a later level or goes on top, and the debleed level does not
    /// render again.
    @Test func laterKindNeverReadsReference() throws {
        let rumble = ClipRenderRequest(Treatment(.rumble(.standard)))

        let joined = try #require(Self.rebuilt(rumble, on: [[Self.noise], [.debleed(Self.call)]]))

        #expect(joined.lowest == 0 && joined.levels == Self.levels([.rumble(.standard), Self.noise]))
        #expect(Self.rebuilt(rumble, on: [[.debleed(Self.call)]]) == nil)
    }

    /// The call fixture of `DebleedRequestTests` with the mic clip on a stored debleed level of
    /// `debleed`, and its package with the take anchors.
    static func debleeded(_ debleed: Debleed = call) throws -> (fixture: DebleedRequestTests.Fixture, package: URL) {
        var fixture = try DebleedRequestTests.Fixture.call()
        let origin = RenderOrigin(
            source: "take1-1-1", offset: 0, treatment: Treatment(.debleed(debleed)), addedGain: .zero)
        let length = Frames(DebleedRequestTests.Fixture.length)
        try fixture.session.addFile(
            AudioFile(id: "mic RB", path: "mic RB.wav", layout: .mono, length: length, origin: origin))
        try fixture.session.removeClips(["take1-1-1"])
        try fixture.session.place(Clip(id: "take1-1-1", file: "mic RB", start: 0, offset: 0, length: length), on: "mic")
        let package = try fixture.package([:])
        try FileManager.default.createDirectory(
            at: package.appending(path: captureFolderName), withIntermediateDirectories: true)
        for case .success(let recording) in fixture.anchors.values { try TakeAnchor.write(recording, in: package) }
        return (fixture, package)
    }

    static func request(_ named: TrackID? = nil) -> ClipRenderRequest {
        ClipRenderRequest([.debleed(reference: named, decibels: 10)])!
    }

    /// C14, item 23: a request with no reference takes the one app track of the session that the
    /// render reads, and its take files from the anchors of the package. The near input: the named
    /// track resolves to itself.
    @Test func referenceResolvedUnderLock() throws {
        let (fixture, package) = try Self.debleeded()

        for named in [nil, "call"] as [TrackID?] {
            let resolved = try Self.request(named).resolved(["take1-1-1"], in: fixture.session, package: package)
            #expect(resolved.effects == [.effect(.debleed(Self.call))], "\(String(describing: named))")
        }
    }

    /// Plan gate 2 item 5: `renderRequest` resolves the request before the plan, so a session with no
    /// app track refuses with the resolve refusal.
    @Test func renderRequestRefusesUnresolvedReference() throws {
        let (debleeded, package) = try Self.debleeded()
        var fixture = debleeded
        try fixture.session.setRoute(.device(uid: "usb", channels: .mono(1)), track: "call")

        #expect(throws: ClipRenderError.debleed(.noAppTrack)) {
            try renderRequest(
                ["take1-1-1"], request: Self.request(), of: fixture.session, in: package, freeBytes: { .max },
                isDownloaded: { _ in true })
        }
    }

    /// C14: a public request with a Strength outside 0 to 20 dB is nil.
    @Test func strengthOutsideRangeMakesNoRequest() {
        #expect(ClipRenderRequest([.debleed(reference: nil, decibels: -1)]) == nil)
        #expect(ClipRenderRequest([.debleed(reference: nil, decibels: 21)]) == nil)
        #expect(ClipRenderRequest([.debleed(reference: nil, decibels: 0)]) != nil)
        #expect(ClipRenderRequest([.debleed(reference: nil, decibels: 20)]) != nil)
    }

    /// C14: a debleed request for no clip renders nothing and keeps the session.
    @Test func requestForNoClipRendersNothing() throws {
        let (fixture, package) = try Self.debleeded()

        let outcome = try renderRequest(
            [], request: Self.request(), of: fixture.session, in: package, freeBytes: { .max },
            isDownloaded: { _ in true })

        #expect(outcome.session == fixture.session && outcome.made.isEmpty && outcome.clips.isEmpty)
    }

    /// Item 18: the same request on a debleeded clip renders nothing, and the outcome holds the
    /// resolved treatment. The near input: another Strength renders.
    @Test func sameRequestRendersNothing() throws {
        let (fixture, package) = try Self.debleeded()

        let outcome = try renderRequest(
            ["take1-1-1"], request: Self.request(), of: fixture.session, in: package, freeBytes: { .max },
            isDownloaded: { _ in true })
        let louder = try ClipRenderRequest([.debleed(reference: nil, decibels: 12)])!
            .resolved(["take1-1-1"], in: fixture.session, package: package)
        let changed = try clipRenderPlan(["take1-1-1"], request: louder, in: fixture.session)

        #expect(outcome.unchanged == ["take1-1-1"] && outcome.made.isEmpty && outcome.session == fixture.session)
        #expect(outcome.treatment == Treatment(.debleed(Self.call)))
        #expect(changed.unchanged.isEmpty && changed.levels.count == 1)
    }

    /// Item 18: the same request with a segment placed on the reference track has another set of
    /// reference take files, so it renders again.
    @Test func newReferenceTakeFileRendersAgain() throws {
        let (debleeded, package) = try Self.debleeded()
        var fixture = debleeded
        try fixture.add(take: 1, arm: 2, segment: 2, uid: DebleedRequestTests.Fixture.tap, on: "call")

        let resolved = try Self.request().resolved(["take1-1-1"], in: fixture.session, package: package)
        let plan = try clipRenderPlan(["take1-1-1"], request: resolved, in: fixture.session)

        let files = try #require(Debleed(reference: "call", decibels: 10, files: ["take1-2-1", "take1-2-2"]))
        #expect(resolved.effects == [.effect(.debleed(files))])
        #expect(plan.unchanged.isEmpty && plan.levels.count == 1)
    }
}
