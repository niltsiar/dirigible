import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// C12 (decision 0074 D6): a change of the voice match of a heard track crossfades the next chunk;
/// a change on a muted track steps.
extension PlayerTests {
    func matched(_ percent: Int = 75) throws -> Session {
        let amount = try #require(VoiceMatch.Amount(percent))
        let match = try VoiceMatch(
            amount: amount, reference: "Host 01", curve: (0..<25).map { -12 + Double($0) },
            targetPowers: [Double](repeating: 1, count: 25))
        var session = package.session
        try session.setMatch(["t1": match])
        return session
    }
}
