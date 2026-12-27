import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// The level rule of the repair kinds (decision 0064 D6): each requested kind goes to its stored
/// level, else joins the lowest level that holds a later kind, else one new level on top. An equal
/// request across two levels renders nothing.
extension ClipRenderPlanTests {
    func repair(_ effects: Effect...) -> ClipRenderRequest { ClipRenderRequest(Treatment(effects)!) }

    /// The session of `fixture` after a render of each request in order on "c1".
    func stored(_ fixture: RenderFixture, _ requests: ClipRenderRequest...) throws -> Session {
        try requests.reduce(fixture.package.session) { try planned(fixture, $1, of: $0).session }
    }

    /// The render of the plan of `request` on "c1": `renderRequest` with no refusal of a new de-ess
    /// (decision 0086), so a test can store a de-ess level as an old session has it.
    func planned(_ fixture: RenderFixture, _ request: ClipRenderRequest, of session: Session) throws
        -> ClipRenderOutcome
    {
        try levels(fixture, try clipRenderPlan(["c1"], request: request, in: session))
    }

    /// C10: for random request sequences (a random set of kinds and values, random removals, or
    /// Restore Original), after each request the levels hold each kind once, bottom to top in
    /// chain order, with each requested value, no removed kind, and each other stored effect (fail:
    /// the 0057 "With one" branch, broken by noise, then deess, then rumble with a changed deess).
    @Test func levelOrderHoldsForEachRequestSequence() {
        var random = SeededGenerator(seed: 64)
        for sequence in 0..<60 {
            var chain: [Treatment] = []  // top first, as `Session.origins(of:)`
            for step in 0..<12 {
                guard Int.random(in: 0..<10, using: &random) > 0 else {
                    chain = []
                    continue
                }
                let request = randomRequest(&random)
                let before = Set(chain.flatMap(\.effects))

                if let rebuilt = levelRequests(request, on: chain) {
                    chain = rebuilt.requests.reversed().map(\.treatment) + chain[(rebuilt.lowest + 1)...]
                } else {
                    chain.insert(request.treatment, at: 0)
                }

                let context = "sequence \(sequence) step \(step): \(request) gives \(chain)"
                let bottomUp = chain.reversed().map { $0.effects.map(\.kind.rawValue) }
                let ordered = zip(bottomUp, bottomUp.dropFirst()).allSatisfy { $0.max()! < $1.min()! }
                let wanted = before.filter { !request.touched.contains($0.kind) }.union(request.treatment.effects)
                let kept = Set(chain.flatMap(\.effects)) == wanted
                #expect(ordered && kept, "ordered \(ordered), kept \(kept), \(context)")
                guard ordered && kept else { return }
            }
        }
    }

    /// The kinds that the level rule of decision 0064 D6 joins. A debleed level is alone in its level
    /// (decision 0087 D2).
    static let joiningKinds = Effect.Kind.allCases.filter { $0 != .debleed }

    /// A debleed alone at 1 in 5, else a request of 1 to 5 joining kinds with random values; and each
    /// other kind removed at 1 in 4.
    func randomRequest(_ random: inout SeededGenerator) -> ClipRenderRequest {
        let kinds = Self.joiningKinds.filter { _ in Bool.random(using: &random) }
        let chosen =
            Int.random(in: 0..<5, using: &random) == 0
            ? [.debleed] : kinds.isEmpty ? [Self.joiningKinds.randomElement(using: &random)!] : kinds
        let effects: [Effect] = chosen.compactMap { kind in
            switch kind {
            case .debleed:
                .debleed(
                    Debleed(reference: "t2", decibels: .random(in: Debleed.strengths, using: &random), files: ["r"])!)
            case .declip: .declip(Declip(percent: .random(in: Declip.range, using: &random))!)
            case .rumble: .rumble(Rumble(hertz: .random(in: Rumble.range, using: &random))!)
            case .hum: .hum(Hum.allCases.randomElement(using: &random)!)
            case .noise: .noise(NoiseReduction(decibels: .random(in: NoiseReduction.range, using: &random))!)
            case .deess:
                .deess(
                    DeEss(
                        hertz: .random(in: DeEss.hertzRange, using: &random),
                        decibels: .random(in: DeEss.decibelRange, using: &random))!)
            }
        }
        let removed = Effect.Kind.allCases.filter { !chosen.contains($0) && Int.random(in: 0..<4, using: &random) == 0 }
        return ClipRenderRequest(Treatment(effects)!, removing: Set(removed))
    }
}
