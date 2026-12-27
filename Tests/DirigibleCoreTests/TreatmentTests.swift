import Testing

@testable import DirigibleCore

/// The stored render values in Core, which the session reader parses (decision 0057 D10).
struct TreatmentTests {
    static let debleed = Effect.debleed(Debleed(reference: "t2", decibels: 10, files: ["ref"])!)
}
