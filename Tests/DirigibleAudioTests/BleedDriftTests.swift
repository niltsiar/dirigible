import Foundation
import Testing

@testable import DirigibleAudio

/// The drift loop of decision 0087 (R4) with a stub measure: a 180 s pair at 48 kHz.
struct BleedDriftTests {
    static let (frames, rate) = (180 * 48_000, 48_000)

    /// Lag frames per frame of a drift of `milliseconds` over the pair.
    static func drift(_ milliseconds: Double) -> Double { milliseconds / 1000 * Double(rate) / Double(frames) }

    /// The loop with the drift that each pass finds, in ms, and the pass 1 error energy of each
    /// pass. Returns the outcome and the fit that each pass measured.
    static func settle(_ found: [Double], energies: [Double] = [3, 2, 1]) -> (BleedDrift.Outcome, fits: [Double]) {
        var fits: [Double] = []
        let outcome = BleedDrift.settle(frames: frames, sampleRate: rate) { fit in
            fits.append(fit)
            return BleedDrift.Measure(drift: drift(found[fits.count - 1]), errorEnergy: energies[fits.count - 1])
        }
        return (outcome, fits)
    }

    @Test func unsettledDriftTakesBestFit() {
        let (renders, fits) = Self.settle([0.2, 0.04, 0.06])
        #expect(fits.count == 3)
        #expect(renders == .fit(Self.drift(0.2)), "the fit that the second pass measured")
        #expect(Self.settle([0.2, 0.08, 0.07]).0 == .finding)
        let (settles, once) = Self.settle([0.02, 0.5, 0.5])
        #expect(settles == .fit(0))
        #expect(once.count == 1)
    }

    /// A head move reads as drift (fits +0.5159 and -0.1403 ms on the fixture). Its resample raises
    /// the pass 1 error energy, so the reference stays as it is.
    @Test func fitThatRaisesErrorKeepsReference() throws {
        let (kept, fits) = Self.settle([0.5159, -0.1403, 0], energies: [1, 2, 3])
        #expect(fits.count == 3)
        #expect(kept == .fit(0))
        let (lowered, loweredFits) = Self.settle([0.5159, -0.1403, 0], energies: [3, 2, 1])
        try #require(loweredFits.count == 3)
        #expect(lowered == .fit(loweredFits[2]))
        #expect(abs(loweredFits[2] - Self.drift(0.3756)) < Self.drift(0.0001))
    }

    /// C17: a pass that finds 0.6 of the pair as drift ends the loop with the drift finding, and no
    /// resample is measured at its sum. A drift of 1000 ppm (180 ms over 180 s) is measured.
    @Test func fitOutsideBoundIsNotMeasured() {
        let (refused, fits) = Self.settle([108_000, 108_000, 108_000])
        #expect(refused == .finding)
        #expect(fits == [0])
        let (renders, measured) = Self.settle([180, 0.01, 0.01])
        #expect(measured == [0, Self.drift(180)])
        #expect(renders == .fit(Self.drift(180)))
    }

    /// C17: at 8 kHz the 4 kHz edge of the drift band is the Nyquist frequency. A pair of noise
    /// with a fixed path of 30 ms and no drift measures under 1 frame of drift over the pair.
    @Test func lowRateMeasureFindsNoDrift() throws {
        let rate = 8_000
        var state: UInt64 = 1
        let reference = (0..<20 * rate).map { _ -> Float in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Float(state >> 40) / Float(1 << 24) - 0.5
        }
        let mic = [Float](repeating: 0, count: 240) + reference.dropLast(240).map { 0.3 * $0 }
        let scratch = TestTemp.root.appending(path: "drift-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let measured = try BleedDrift.measure(
            mic: BleedArraySource(mic), reference: BleedArraySource(reference),
            parameters: BleedCanceller.Parameters(sampleRate: rate), scratch: scratch)

        let frames = measured.drift * Double(mic.count)
        #expect(abs(frames) < 1, "drift \(frames) frames over the pair")
    }
}
