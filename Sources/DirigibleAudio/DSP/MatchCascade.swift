import DirigibleCore
import Foundation

/// The voice match of the record monitor (decisions 0044 and 0074): a minimum-phase approximation
/// of the band gains with one RBJ peaking section for each band under 0.45 x the rate, in band
/// order, at Q 3.5. Corrections at the band centers move the section settings until the cascade
/// meets each band gain, and the settings of the correction with the smallest center error stay.
/// Each setting stays within +-24 dB, so each pole radius is 0.5243 or more at any rate: the flush
/// margin of `ListenEQ`. The design calls `pow`, `sin`, and `cos` and makes arrays, so it runs off
/// the IO thread.
struct MatchCascade: Sendable {
    /// One section for each band at most.
    static let sectionLimit = ThirdOctave.bandCount
    /// b0, b1, b2, a1, and a2 of a section, with a0 = 1.
    static let coefficientCount = 5

    private static let q = 3.5
    private static let corrections = 16
    private static let relaxation = 0.7
    private static let settingLimit = 24.0

    /// The coefficients of each section, `coefficientCount` values for each, in band order.
    let coefficients: [Double]
    var sectionCount: Int { coefficients.count / Self.coefficientCount }

    init(gains: ThirdOctave.Gains, sampleRate: Double) {
        let bands = ThirdOctave.centers.indices.filter { ThirdOctave.centers[$0] < 0.45 * sampleRate }
        let wanted = bands.map { gains.decibels[$0] }
        let angles = bands.map { 2 * Double.pi * ThirdOctave.centers[$0] / sampleRate }
        let (cosines, sines) = (angles.map(cos), angles.map(sin))
        let (doubleCosines, doubleSines) = (angles.map { cos(2 * $0) }, angles.map { sin(2 * $0) })
        let limit = { (setting: Double) in min(max(setting, -Self.settingLimit), Self.settingLimit) }
        var settings = wanted.map(limit)
        var best = settings
        var bestError = Double.infinity
        var sections = [Double](repeating: 0, count: Self.coefficientCount * bands.count)
        var played = [Double](repeating: 0, count: bands.count)
        for correction in 0...Self.corrections {
            for section in bands.indices {
                Self.peaking(
                    settings[section], cosine: cosines[section], sine: sines[section], into: &sections, section)
            }
            var error = 0.0
            for center in bands.indices {
                var power = 1.0
                for section in bands.indices {
                    let c = Self.coefficientCount * section
                    let (b0, b1, b2, a1, a2) = (
                        sections[c], sections[c + 1], sections[c + 2], sections[c + 3], sections[c + 4]
                    )
                    let numeratorReal = b0 + b1 * cosines[center] + b2 * doubleCosines[center]
                    let numeratorImaginary = b1 * sines[center] + b2 * doubleSines[center]
                    let denominatorReal = 1 + a1 * cosines[center] + a2 * doubleCosines[center]
                    let denominatorImaginary = a1 * sines[center] + a2 * doubleSines[center]
                    power *=
                        (numeratorReal * numeratorReal + numeratorImaginary * numeratorImaginary)
                        / (denominatorReal * denominatorReal + denominatorImaginary * denominatorImaginary)
                }
                played[center] = 10 * log10(power)
                error = max(error, abs(wanted[center] - played[center]))
            }
            if error < bestError { (best, bestError) = (settings, error) }
            guard correction < Self.corrections else { break }
            for section in bands.indices {
                settings[section] = limit(settings[section] + Self.relaxation * (wanted[section] - played[section]))
            }
        }
        for section in bands.indices {
            Self.peaking(best[section], cosine: cosines[section], sine: sines[section], into: &sections, section)
        }
        coefficients = sections
    }

    /// Writes the coefficients of the RBJ peaking section at `setting` dB, normalized by a0, at
    /// index `section` of `sections`.
    private static func peaking(
        _ setting: Double, cosine: Double, sine: Double, into sections: inout [Double], _ section: Int
    ) {
        let amplitude = pow(10, setting / 40)
        let alpha = sine / (2 * q)
        let a0 = 1 + alpha / amplitude
        let c = coefficientCount * section
        sections[c] = (1 + alpha * amplitude) / a0
        sections[c + 1] = -2 * cosine / a0
        sections[c + 2] = (1 - alpha * amplitude) / a0
        sections[c + 3] = -2 * cosine / a0
        sections[c + 4] = (1 - alpha / amplitude) / a0
    }
}
