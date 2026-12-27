import Accelerate

/// The 600 s conversation of the lag tests on the voices of `BleedFixture`: turns of 4 to 12 s, with
/// an overlap (double talk) of 1 to 3 s at 30% of the changes; the host starts. The host is at
/// -22 dBFS and the guest at -20 dBFS (active RMS), the noise floor at -65 dBFS. The bleed is the
/// guest through a room of RT60 0.3 s with its direct path 50 ms after the reference frame. The
/// run-folder probe `lag.py` makes the same signals.
public enum BleedConversation {
    public static let rate = BleedFixture.rate
    public static let seconds = 600
    /// The direct path of the bleed after the reference frame.
    public static let directPath = 50.0

    private static let count = seconds * rate
    public static let (host, guest) = voices()
    private static let noise = vDSP.doubleToFloat(vDSP.multiply(pow(10, -65.0 / 20), gauss(stream: 99, count: count)))
    private static let bleedPath = path(guest, seed: 1, milliseconds: directPath, decibels: 0)

    /// The host plus `extra` plus the noise floor, as the mic of a run.
    public static func mic(_ extra: [Float]? = nil) -> [Float] {
        vDSP.add(host, extra.map { vDSP.add($0, noise) } ?? noise)
    }

    /// The bleed `decibels` under the host level; `inverted` flips its sign.
    public static func bleed(decibels: Double, inverted: Bool = false) -> [Float] {
        vDSP.multiply(Float((inverted ? -1 : 1) * pow(10, (-22 - decibels) / 20)), bleedPath)
    }

    /// `signal` through the room of `seed` (RT60 0.3 s) with its direct path at `milliseconds`, which
    /// can be negative (then the path leads the signal), at an active RMS of `decibels` dBFS.
    public static func path(_ signal: [Float], seed: UInt64, milliseconds: Double, decibels: Double) -> [Float] {
        let delay = Int((milliseconds / 1000 * Double(rate)).rounded())
        let room = BleedFixture.room(rt60: 0.3, seed: seed, delay: max(0, delay))
        let out = convolve(vDSP.floatToDouble(signal), room)
        return vDSP.doubleToFloat(
            level(delay >= 0 ? out : Array(out.dropFirst(-delay)) + repeatElement(0, count: -delay), decibels: decibels)
        )
    }

    /// `signal` scaled to an active RMS of `decibels` dBFS.
    public static func level(_ signal: [Double], decibels: Double) -> [Double] {
        vDSP.multiply(pow(10, decibels / 20) / activeRMS(signal), signal)
    }

    /// The frames of `seconds` of `signal`.
    public static func cut(_ signal: [Float], _ seconds: Range<Int>) -> [Float] {
        Array(signal[seconds.lowerBound * rate..<seconds.upperBound * rate])
    }

    /// A third voice in the guest turns at the guest level: a reference with no path to the mic.
    public static func unrelatedGuest() -> [Float] {
        vDSP.doubleToFloat(
            level(vDSP.multiply(BleedFixture.voice(seed: 3, count: count), turns().guest), decibels: -20))
    }

    private static func voices() -> (host: [Float], guest: [Float]) {
        let masks = turns()
        let host = level(vDSP.multiply(BleedFixture.voice(seed: 1, count: count), masks.host), decibels: -22)
        let guest = level(vDSP.multiply(BleedFixture.voice(seed: 2, count: count), masks.guest), decibels: -20)
        return (vDSP.doubleToFloat(host), vDSP.doubleToFloat(guest))
    }

    /// 1 in the host turns and in the guest turns. Turn j reads the uniforms 3j to 3j + 2 of stream
    /// 4000: a length of 4 + 8 u0 s, and an overlap of 1 + 2 u2 s with the next turn when u1 is under 0.3.
    private static func turns() -> (host: [Double], guest: [Double]) {
        var masks = ([Double](repeating: 0, count: count), [Double](repeating: 0, count: count))
        var (time, turn) = (0.0, 0)
        while time < Double(seconds) {
            let u = (0..<3).map { uniform(stream: 4000, index: 3 * turn + $0) }
            let length = 4 + 8 * u[0]
            let overlap = u[1] < 0.3 ? 1 + 2 * u[2] : 0
            let frames = Int(time * Double(rate))..<Int(min(Double(seconds), time + length) * Double(rate))
            if turn % 2 == 0 {
                masks.0.replaceSubrange(frames, with: repeatElement(1, count: frames.count))
            } else {
                masks.1.replaceSubrange(frames, with: repeatElement(1, count: frames.count))
            }
            time += length - overlap
            turn += 1
        }
        return masks
    }
}
