import Foundation
import Testing

@testable import DirigibleCore

/// The repair elements of an `<origin>` (decision 0064 D7): `<declip percent>`, `<rumble hz>`, and
/// `<deess hz decibels>`, in chain order, from version 14 on.
extension SessionFileTests {
    /// The four kinds of decision 0064 D2 that sort around `noise`, at values off the standard.
    func allRepairs() throws -> Treatment {
        let deess = try #require(DeEss(hertz: 7_250, decibels: 17))
        let rumble = try #require(Rumble(hertz: 120))
        let declip = try #require(Declip(percent: 95))
        return try #require(Treatment([.deess(deess), .noise(.standard), .rumble(rumble), .declip(declip)]))
    }
}
