import DirigibleCore
import Testing

/// An EQ from steps through the checked init: each band as (Hz, tenths of a dB, hundredths of a
/// Q), with no Q for a shelf. The defaults are the values of the flat EQ.
public func trackEQ(
    highPass: Int? = nil, low: (Int, Int, Int?) = (100, 0, nil), mid: (Int, Int, Int) = (1_000, 0, 100),
    high: (Int, Int, Int?) = (8_000, 0, nil), bypassed: Bool = false,
    sourceLocation: SourceLocation = #_sourceLocation
) throws -> TrackEQ {
    func band(_ value: (Int, Int, Int?)) throws -> TrackEQ.Band {
        let gain = try #require(TrackEQ.Gain(tenths: value.1), sourceLocation: sourceLocation)
        guard let hundredths = value.2 else { return TrackEQ.Band(hertz: value.0, gain: gain, shape: .shelf) }
        let q = try #require(TrackEQ.Q(hundredths: hundredths), sourceLocation: sourceLocation)
        return TrackEQ.Band(hertz: value.0, gain: gain, shape: .peak(q))
    }
    let gain = try #require(TrackEQ.Gain(tenths: mid.1), sourceLocation: sourceLocation)
    let q = try #require(TrackEQ.Q(hundredths: mid.2), sourceLocation: sourceLocation)
    var pass: TrackEQ.HighPass?
    if let highPass {
        let value = try #require(TrackEQ.HighPass(hertz: highPass), sourceLocation: sourceLocation)
        pass = value
    }
    return try TrackEQ(
        highPass: pass, low: band(low), mid: TrackEQ.Peak(hertz: mid.0, gain: gain, q: q), high: band(high),
        isBypassed: bypassed)
}
