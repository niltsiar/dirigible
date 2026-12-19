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

    @Test(arguments: [
        (decibels: 20.0, inverted: false, minimum: 3), (decibels: 20, inverted: true, minimum: 5),
        (decibels: 50, inverted: false, minimum: 0),
    ])
    func findsLagUnderHost(decibels: Double, inverted: Bool, minimum: Int) throws {
        let found = try Self.cells(mic: Conversation.mic(Conversation.bleed(decibels: decibels, inverted: inverted)))
        let outcome = BleedLag.pairLag(found, sampleRate: Self.rate, kind: .app)
        #expect(Self.matched(found) >= minimum, "b\(decibels) inverted \(inverted): \(Self.matched(found)) cells")
        guard minimum > 0 else {
            #expect(outcome == .noLag, "b\(decibels): \(outcome)")
            return
        }
        guard case .lag(let lag) = outcome else {
            Issue.record("b\(decibels) inverted \(inverted): \(outcome)")
            return
        }
        let error = Self.milliseconds(lag) - Conversation.directPath
        #expect(error >= -2 && error <= 20, "b\(decibels) inverted \(inverted): lag error \(error) ms")
    }

    @Test func zeroBleedFindsNoLag() throws {
        let found = try Self.cells(mic: Conversation.mic())
        let speech = found.filter { $0 != .noSpeech }.count
        #expect(speech == 10 && Self.matched(found) == 0, "\(speech) speech cells, \(Self.matched(found)) matched")
        #expect(BleedLag.pairLag(found, sampleRate: Self.rate, kind: .app) == .noLag)
        let bleed = try #require(Self.bleedCells)
        guard case .lag = BleedLag.pairLag(bleed, sampleRate: Self.rate, kind: .app) else {
            Issue.record("the bleed 20 dB under the host gives no lag")
            return
        }
    }

    @Test func matchRuleBoundaries() throws {
        #expect(BleedLag.isMatch(MatchScore(peak: 0.08, ratio: 1.5)))
        #expect(BleedLag.isMatch(MatchScore(peak: -0.08, ratio: 1.5)))
        #expect(!BleedLag.isMatch(MatchScore(peak: 0.067, ratio: 2.40)), "under the score")
        #expect(!BleedLag.isMatch(MatchScore(peak: 0.303, ratio: 1.29)), "under the ratio")
        let lead = Conversation.mic(Conversation.path(Conversation.guest, seed: 1, milliseconds: -20, decibels: -42))
        let app = try Self.cells(mic: lead, kind: .app)
        #expect(BleedLag.pairLag(app, sampleRate: Self.rate, kind: .app) == .noLag, "a lag of -20 ms is outside -10 ms")
        let device = try Self.cells(mic: lead, kind: .device)
        guard case .deviceLead(let lag) = BleedLag.pairLag(device, sampleRate: Self.rate, kind: .device) else {
            Issue.record("a device search from -50 ms finds no lead")
            return
        }
        #expect(abs(Self.milliseconds(lag) + 20) <= 0.1, "lead \(Self.milliseconds(lag)) ms")
    }

    /// A pair of 30 s is one cell.
    @Test func shortPairFindsLag() throws {
        let mics = (bleed: Conversation.mic(Conversation.bleed(decibels: 20)), zero: Conversation.mic())
        var (lags, zeroLags) = ([Double](), 0)
        for pair in 0..<20 {
            let seconds = pair * 30..<pair * 30 + 30
            let reference = BleedArraySource(Conversation.cut(Conversation.guest, seconds))
            let found = try BleedLag.find(
                mic: BleedArraySource(Conversation.cut(mics.bleed, seconds)), reference: reference,
                sampleRate: Self.rate, kind: .app)
            if case .lag(let lag) = found { lags.append(Self.milliseconds(lag) - Conversation.directPath) }
            let zero = try BleedLag.find(
                mic: BleedArraySource(Conversation.cut(mics.zero, seconds)), reference: reference,
                sampleRate: Self.rate, kind: .app)
            if zero != .noLag { zeroLags += 1 }
        }
        #expect(lags.count >= 10, "\(lags.count) of 20 pairs")
        #expect(lags.allSatisfy { $0 >= -2 && $0 <= 25 }, "lag errors \(lags) ms")
        #expect(zeroLags == 0, "zero bleed: \(zeroLags) of 20 pairs")
    }

    /// C16: a pair under the lag range (1 s plus the earliest lag) gives `.noSpeech`. The 2 s pair of
    /// the same tone shows that the tone is speech.
    @Test(arguments: [BleedLag.ReferenceKind.app, .device])
    func pairUnderLagRangeHasNoSpeech(kind: BleedLag.ReferenceKind) throws {
        let tone = (0..<2 * Self.rate).map { Float(0.1 * sin(2 * Double.pi * 440 * Double($0) / Double(Self.rate))) }
        let half = Array(tone[0..<Self.rate / 2])

        let short = try Self.cells(mic: half, reference: half, kind: kind)
        let long = try Self.cells(mic: tone, reference: tone, kind: kind)

        #expect(short == [.noSpeech])
        #expect(long.count == 1 && long[0] != .noSpeech, "2 s pair: \(long)")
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

    /// The host 10 dB under the co-host in a co-host mic: its path leads the mic.
    @Test(arguments: [3.0, 12.0])
    func deviceReferenceWithHostRefuses(path: Double) throws {
        let mic = Conversation.mic(Conversation.path(Conversation.guest, seed: 1, milliseconds: path, decibels: -42))
        let reference = vDSP.add(
            Conversation.guest, Conversation.path(Conversation.host, seed: 5, milliseconds: path, decibels: -30))
        let found = try Self.cells(mic: mic, reference: reference, kind: .device)
        guard case .deviceLead(let lag) = BleedLag.pairLag(found, sampleRate: Self.rate, kind: .device) else {
            Issue.record("path \(path) ms: no device lead")
            return
        }
        #expect(abs(Self.milliseconds(lag) + path) <= 0.1, "path \(path) ms: lead \(Self.milliseconds(lag)) ms")
    }

    /// The host 30 dB under the co-host: the bleed lag wins, and the canceller at that lag keeps the host.
    @Test(arguments: [3.0, 12.0])
    func quietHostDeviceReferenceRenders(path: Double) throws {
        let mic = Conversation.mic(Conversation.path(Conversation.guest, seed: 1, milliseconds: path, decibels: -42))
        let leak = Conversation.path(Conversation.host, seed: 5, milliseconds: path, decibels: -50)
        let found = try Self.cells(mic: mic, reference: vDSP.add(Conversation.guest, leak), kind: .device)
        guard case .lag(let lag) = BleedLag.pairLag(found, sampleRate: Self.rate, kind: .device) else {
            Issue.record("path \(path) ms: no lag")
            return
        }
        #expect(abs(Self.milliseconds(lag) - path) <= 0.1, "path \(path) ms: lag \(Self.milliseconds(lag)) ms")
        let fixture = BleedFixture(directPath: path)
        let reference = vDSP.add(
            fixture.reference, Conversation.path(fixture.host, seed: 5, milliseconds: path, decibels: -50))
        let advance = Int(30 * Double(Self.rate) / 1000) - lag.count
        let aligned = Array(reference.dropFirst(advance)) + repeatElement(0, count: advance)
        let output = DebleedQualityTests.directions(mic: fixture.mic, reference: aligned).output
        let doubleTalk = fixture.hostSISDR(output, in: BleedFixture.doubleTalk)
        let hostOnly = fixture.hostSISDR(output, in: BleedFixture.hostOnly)
        #expect(doubleTalk >= 35, "path \(path) ms: double-talk SI-SDR \(doubleTalk) dB")
        #expect(hostOnly >= 35, "path \(path) ms: host-only SI-SDR \(hostOnly) dB")
    }

    /// The agreement rule on 60 cell results with reference speech.
    @Test func oneFalseCellOfSixtyGivesNoLag() {
        let quiet = BleedLag.Cell.noMatch(MatchScore(peak: 0.02, ratio: 1.1))
        let score = MatchScore(peak: 0.1, ratio: 4)
        func pair(_ lags: [Int], speech: Int = 60) -> BleedLag.Outcome {
            let matches = lags.map { BleedLag.Cell.match(lag: Frames($0 * Self.rate / 1000), score: score) }
            let cells = matches + Array(repeating: quiet, count: speech - lags.count)
            return BleedLag.pairLag(
                cells + Array(repeating: .noSpeech, count: 60 - speech), sampleRate: Self.rate, kind: .app)
        }
        #expect(pair([50]) == .noLag, "one matched cell")
        #expect(pair([70, 50]) == .lag(Frames(50 * Self.rate / 1000)), "two cells 20 ms apart")
        #expect(pair([50, 71]) == .noLag, "two cells 21 ms apart")
        #expect(pair([50], speech: 9) == .lag(Frames(50 * Self.rate / 1000)), "one matched cell of 9 speech cells")
    }
}
