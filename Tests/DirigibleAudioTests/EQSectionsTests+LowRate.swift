import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// C14 of run release-9-hardening (decision 0083 D2): under 2,000 Hz an EQ makes no section, and from
/// there each EQ rings within the match context, so no render stops the program.
extension EQSectionsTests {
    /// Two bands under 0.45 x 1,000 Hz. At 1,000 Hz their response is 480 frames long, over the context
    /// of 256.
    private static let lowBands = Spec(low: (300, 120, 50), mid: (449, 120, 300))

    /// C14 a: at 1,000 and 1,999 Hz no slot has a section, and a render at 1,000 Hz plays the input.
    /// Fail: the render stops the test process at the precondition of `impulseResponse`.
    @Test func anEQUnderTheLowestRatePlaysTheInput() throws {
        let eq = try Self.lowBands.eq()
        for rate in [1_000, 1_999] {
            let made = EQSections(eq, sampleRate: rate).slots.count { $0 != nil }
            #expect(made == 0, "\(made) sections at \(rate) Hz")
        }
        let package = try MixPackage(sampleRate: 1_000)
        try package.addFile("f1", channels: [eighthNoise(4_000, seed: 14)])
        try package.addTrack("t1", clip: "c1", file: "f1", start: 0, offset: 0, length: 4_000)
        let plain = try package.mix(0..<4_000)
        #expect(plain[0].contains { $0 != 0 }, "control: the input is not silence")
        var session = package.session
        try session.setEQ(["t1": eq])

        let same = try package.mix(0..<4_000, session: session) == plain

        #expect(same, "the EQ changes the render at 1,000 Hz")
    }

    /// C14 b, near input: at 2,000 Hz the two bands have their sections, and the ring fits.
    @Test func anEQAtTheLowestRateHasItsSections() throws {
        let sections = EQSections(try Self.lowBands.eq(), sampleRate: 2_000)

        #expect(sections.slots.map { $0 != nil } == [false, true, true, false])
        let context = MatchFilter(sampleRate: 2_000).contextFrames
        let length = sections.impulseResponse(context: 2 * context).count
        #expect(length <= context, "the EQ rings for \(length) frames, over \(context)")
    }

    /// C14 c: at each low rate, the slowest corners of each band, alone and together, ring within the
    /// context. The mid band and the high band go up to the highest whole Hz under 0.45 x the rate. A
    /// response over twice the context has no precondition here, so a miss is a value and not a stop.
    /// The probe of the run gives 495 to 653 frames, so 490 shows that the sweep has the slow corners.
    @Test func theRingOfALowRateFitsTheContext() throws {
        for rate in [2_000, 2_222, 2_998, 2_999, 3_000, 3_001, 4_444, 4_445, 4_500] {
            let context = MatchFilter(sampleRate: rate).contextFrames
            var largest = (length: 0, spec: Spec())
            for spec in Self.slowCorners(under: (45 * rate - 1) / 100) {
                let sections = EQSections(try spec.eq(), sampleRate: rate)
                let length = sections.impulseResponse(context: 2 * context).count
                if length > largest.length { largest = (length, spec) }
            }
            #expect(largest.length >= 490, "control: at \(rate) Hz the sweep rings for \(largest)")
            #expect(largest.length <= context, "at \(rate) Hz, over the context of \(context): \(largest)")
        }
    }

    /// Each combination of the slow corners of the four bands, with the mid and the high band also at
    /// `top` Hz, the highest frequency that makes a section. A high band under its 2,000 Hz stays there.
    private static func slowCorners(under top: Int) -> [Spec] {
        let lows: [(Int, Int, Int?)] = [
            (100, 0, nil), (60, 120, 80), (60, -120, 50), (500, 120, 80), (500, 120, 50),
        ]
        let mids = [(1_000, 0, 100), (250, 120, 300), (250, 120, 50), (top, 120, 300)]
        let highs: [(Int, Int, Int?)] = [(8_000, 0, nil), (max(2_000, top), 120, 300)]
        var specs: [Spec] = []
        for highPass in [nil, 40, 400] as [Int?] {
            for low in lows {
                for mid in mids {
                    for high in highs { specs.append(Spec(highPass: highPass, low: low, mid: mid, high: high)) }
                }
            }
        }
        return specs
    }
}
