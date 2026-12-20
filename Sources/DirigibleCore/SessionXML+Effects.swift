import Foundation

/// `<eq highPass low mid high>` (decision 0083 D6): a band is its shape word, whole Hz, and the gain in
/// tenths, then the Q in hundredths for a peak. `highPass` is written only when on, and
/// `bypassed="true"` only on a bypassed EQ.
func eqElement(_ eq: TrackEQ) -> XMLElement {
    func band(_ band: TrackEQ.Band) -> String {
        let common = "\(band.hertz) \(decimal(band.gain.tenths, places: 1))"
        switch band.shape {
        case .shelf: return "shelf \(common)"
        case .peak(let q): return "peak \(common) \(decimal(q.hundredths, places: 2))"
        }
    }
    let node = element("eq")
    if let highPass = eq.highPass { add(("highPass", String(highPass.hertz)), to: node) }
    let mid = eq.mid
    let midText = "\(mid.hertz) \(decimal(mid.gain.tenths, places: 1)) \(decimal(mid.q.hundredths, places: 2))"
    add(("low", band(eq.low)), to: node)
    add(("mid", midText), to: node)
    add(("high", band(eq.high)), to: node)
    if eq.isBypassed { add(("bypassed", "true"), to: node) }
    return node
}

/// `<deess hz decibels>` in `<track>` (decision 0086), and `bypassed="true"` only on a bypassed de-ess.
/// Nil for `off`, so a track with no de-ess keeps its old text (0024 P6).
func deessElement(_ deess: TrackDeEss) -> XMLElement? {
    guard let value = deess.value else { return nil }
    let node = element("deess", ("hz", String(value.hertz)), ("decibels", String(value.decibels)))
    if deess.isBypassed { add(("bypassed", "true"), to: node) }
    return node
}

/// `<noisegate threshold range>` in `<track>` (decision 0088 D8), and `bypassed="true"` only on a
/// bypassed noise gate. Nil for `off`, so a track with no noise gate keeps its old text (0024 P6).
func noiseGateElement(_ gate: TrackNoiseGate) -> XMLElement? {
    guard let value = gate.value else { return nil }
    let node = element("noisegate", ("threshold", String(value.threshold)), ("range", String(value.range)))
    if gate.isBypassed { add(("bypassed", "true"), to: node) }
    return node
}

/// `<compressor amount>` (decision 0084 D6), and `bypassed="true"` only on a bypassed compressor. Nil
/// for `off`, so a track with no compressor keeps its old text (0024 P6).
func compressorElement(_ compressor: TrackCompressor) -> XMLElement? {
    guard let amount = compressor.amount else { return nil }
    let node = element("compressor", ("amount", String(amount.value)))
    if compressor.isBypassed { add(("bypassed", "true"), to: node) }
    return node
}

/// `<debleed track decibels>` in `<origin>` (decision 0087 D7), with one `<file id>` child for each
/// reference take file, in take order.
func debleedElement(_ debleed: Debleed) -> XMLElement {
    let node = element("debleed", ("track", debleed.reference.rawValue), ("decibels", String(debleed.decibels)))
    for file in debleed.files { node.addChild(element("file", ("id", file.rawValue))) }
    return node
}

/// `steps` with `places` decimals, from the digits of the whole number: -5 and 1 place give "-0.5",
/// 70 and 2 places give "0.70".
private func decimal(_ steps: Int, places: Int) -> String {
    var digits = String(steps.magnitude)
    if digits.count <= places { digits = String(repeating: "0", count: places + 1 - digits.count) + digits }
    digits.insert(".", at: digits.index(digits.endIndex, offsetBy: -places))
    return steps < 0 ? "-" + digits : digits
}
