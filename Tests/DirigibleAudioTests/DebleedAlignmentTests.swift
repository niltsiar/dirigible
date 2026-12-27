import Accelerate
import DirigibleCore
import Testing

@testable import DirigibleAudio

/// The lag of bleed under host speech (decision 0087 D4) on `BleedConversation`: the C5, C16, and
/// C23 bars of the run, which the probe of the fixture voices set.
struct DebleedAlignmentTests {
    typealias Conversation = BleedConversation
    static let rate = Conversation.rate
    static let bleedCells = try? cells(mic: Conversation.mic(Conversation.bleed(decibels: 20)))

    static func cells(
        mic: [Float], reference: [Float] = Conversation.guest, kind: BleedLag.ReferenceKind = .app
    ) throws -> [BleedLag.Cell] {
        try BleedLag.cells(
            mic: BleedArraySource(mic), reference: BleedArraySource(reference), sampleRate: rate, kind: kind)
    }

    static func matched(_ cells: [BleedLag.Cell]) -> Int {
        cells.filter { if case .match = $0 { true } else { false } }.count
    }

    static func milliseconds(_ lag: Frames) -> Double { Double(lag.count) * 1000 / Double(rate) }

    /// A pair of 30 s is one cell.
    @Test func shortPairFindsLag() throws {
        let mics = (bleed: Conversation.mic(Conversation.bleed(decibels: 20)), zero: Conversation.mic())
        var (lags, zeroLags) = ([Double](), 0)
        for pair in 0..<20 {
            let seconds = pair * 30..<pair * 30 + 30
            let reference = Conversation.cut(Conversation.guest, seconds)
            let found = try Self.cells(mic: Conversation.cut(mics.bleed, seconds), reference: reference)
            if case .lag(let lag) = BleedLag.pairLag(found, sampleRate: Self.rate, kind: .app) {
                lags.append(Self.milliseconds(lag) - Conversation.directPath)
            }
            let zero = try Self.cells(mic: Conversation.cut(mics.zero, seconds), reference: reference)
            if BleedLag.pairLag(zero, sampleRate: Self.rate, kind: .app) != .noLag { zeroLags += 1 }
        }
        #expect(lags.count >= 10, "\(lags.count) of 20 pairs")
        #expect(lags.allSatisfy { $0 >= -2 && $0 <= 25 }, "lag errors \(lags) ms")
        #expect(zeroLags == 0, "zero bleed: \(zeroLags) of 20 pairs")
        let half = [Float](repeating: 0.1, count: Self.rate / 2)
        #expect(try Self.cells(mic: half, reference: half) == [.noSpeech], "a pair under the lag range")
    }

    /// No guest path in the mic: an unrelated reference, a far-end echo, and a burst that both hold.
    @Test func correlatedNonBleedFindsNoLag() throws {
        let echo = Conversation.path(Conversation.host, seed: 9, milliseconds: 250, decibels: -40)
        var burst = [Double](repeating: 0, count: Conversation.seconds * Self.rate)
        let sound = BleedFixture.voice(seed: 4, count: 4 * Self.rate)
        for second in stride(from: 15, to: 590, by: 45) {
            burst.replaceSubrange(second * Self.rate..<(second + 4) * Self.rate, with: sound)
        }
        let bursts = vDSP.doubleToFloat(Conversation.level(burst, decibels: -42))
        let sets = [
            ("unrelated reference", Conversation.mic(Conversation.bleed(decibels: 20)), Conversation.unrelatedGuest()),
            ("far-end echo", Conversation.mic(), vDSP.add(Conversation.guest, echo)),
            ("shared burst", Conversation.mic(bursts), vDSP.add(Conversation.guest, bursts)),
        ]
        for (name, mic, reference) in sets {
            let found = try Self.cells(mic: mic, reference: reference)
            #expect(Self.matched(found) == 0, "\(name): \(Self.matched(found)) cells")
        }
        let control = try #require(Self.bleedCells)
        #expect(Self.matched(control) >= 3, "the true reference: \(Self.matched(control)) cells")
    }
}
