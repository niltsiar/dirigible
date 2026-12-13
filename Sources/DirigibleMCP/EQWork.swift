import DirigibleCore
import Foundation

/// The work of a `track_eq` call or a `dirigible track eq` command after its arguments are checked
/// (decision 0083 D7). It is the one owner of the value rules and of the lines of the command and the
/// tool.
package struct EQWork: Sendable {
    /// The high-pass of an option: off, or on at its corner.
    package enum Pass: Sendable {
        case off
        case on(TrackEQ.HighPass)
    }

    package let tracks: [TrackID]
    package let preset: TrackEQ.Preset?
    package let highPass: Pass?
    package let low: TrackEQ.Band?
    package let mid: TrackEQ.Peak?
    package let high: TrackEQ.Band?
    package let bypass: Bool?

    package static let presetRule = "A preset is flat, voice, phone, or warm."
    static let highPassRule = "A high-pass is off or a whole number of Hz from 40 to 400."
    private static let numbers =
        " Hz is a whole number, dB is from -12.0 to +12.0 with at most 1 decimal, and Q has at most 2 decimals."
    static let lowRule =
        "A low band is shelf:<Hz>:<dB> or peak:<Hz>:<dB>:<Q>, with Hz from \(TrackEQ.lowHertz.lowerBound) to "
        + "\(TrackEQ.lowHertz.upperBound) and a peak Q from 0.50 to \(TrackEQ.lowPeakQLimit.text)." + numbers
    static let midRule =
        "A mid band is <Hz>:<dB>:<Q>, with Hz from \(TrackEQ.midHertz.lowerBound) to \(TrackEQ.midHertz.upperBound) "
        + "and Q from 0.50 to 3.00." + numbers
    static let highRule =
        "A high band is shelf:<Hz>:<dB> or peak:<Hz>:<dB>:<Q>, with Hz from \(TrackEQ.highHertz.lowerBound) to "
        + "\(TrackEQ.highHertz.upperBound) and a peak Q from 0.50 to 3.00." + numbers

    /// Checks the arguments: the text of a refusal, for exit 64 or a tool error. One or more tracks,
    /// and a preset, a high-pass, a band, or a bypass. Each band must fit its range.
    package static func parse(
        tracks: [String], preset: TrackEQ.Preset?, highPass: String?, low: String?, mid: String?, high: String?,
        bypass: Bool?
    ) -> Result<EQWork, ToolError> {
        guard !tracks.isEmpty else { return .failure(ToolError("Give one or more tracks.")) }
        let given: [Bool] = [preset != nil, highPass != nil, low != nil, mid != nil, high != nil, bypass != nil]
        guard given.contains(true) else {
            return .failure(ToolError("Give a preset, a high-pass, a band, or a bypass."))
        }
        var seen = Set<TrackID>()
        let ids = tracks.map { TrackID($0) }.filter { seen.insert($0).inserted }
        var pass: Pass?
        if let highPass {
            if highPass == "off" {
                pass = .off
            } else if let corner = digits(highPass[...]).flatMap(TrackEQ.HighPass.init(hertz:)) {
                pass = .on(corner)
            } else {
                return .failure(ToolError(highPassRule))
            }
        }
        let flat = TrackEQ.flat
        var lowBand: TrackEQ.Band?
        if let low {
            guard let band = band(low), fits(low: band, mid: flat.mid, high: flat.high) else {
                return .failure(ToolError(lowRule))
            }
            lowBand = band
        }
        var midPeak: TrackEQ.Peak?
        if let mid {
            guard let peak = peak(mid), fits(low: flat.low, mid: peak, high: flat.high) else {
                return .failure(ToolError(midRule))
            }
            midPeak = peak
        }
        var highBand: TrackEQ.Band?
        if let high {
            guard let band = band(high), fits(low: flat.low, mid: flat.mid, high: band) else {
                return .failure(ToolError(highRule))
            }
            highBand = band
        }
        return .success(
            EQWork(
                tracks: ids, preset: preset, highPass: pass, low: lowBand, mid: midPeak, high: highBand,
                bypass: bypass))
    }

    /// `old` after the work: the preset first, then each option that is given.
    package func eq(from old: TrackEQ) -> TrackEQ {
        let base = preset?.eq ?? old
        var pass = base.highPass
        switch highPass {
        case nil: break
        case .off?: pass = nil
        case .on(let corner)?: pass = corner
        }
        let new: TrackEQ
        do throws(TrackEQ.Field) {
            new = try TrackEQ(
                highPass: pass, low: low ?? base.low, mid: mid ?? base.mid, high: high ?? base.high,
                isBypassed: bypass ?? base.isBypassed)
        } catch {
            preconditionFailure("parse checked the \(error.rawValue) band against its range")
        }
        return new
    }

    /// The new EQ of each track as one edit, and one line for each track: `<track>: eq <text>`. An
    /// unknown track throws and changes nothing.
    package func edit(_ session: inout Session) throws(SessionError) -> [String] {
        var eqs: [TrackID: TrackEQ] = [:]
        var lines: [String] = []
        for id in tracks {
            guard let track = session.track(id) else { throw .unknownTrack(id) }
            let new = eq(from: track.eq)
            eqs[id] = new
            lines.append("\(id): eq \(new.text)")
        }
        try session.setEQ(eqs)
        return lines
    }

    /// True when the bands fit their ranges. The init of `TrackEQ` checks each band alone, so a band
    /// that fits here fits next to each other valid band.
    private static func fits(low: TrackEQ.Band, mid: TrackEQ.Peak, high: TrackEQ.Band) -> Bool {
        (try? TrackEQ(highPass: nil, low: low, mid: mid, high: high)) != nil
    }

    /// `shelf:<Hz>:<dB>` or `peak:<Hz>:<dB>:<Q>`.
    private static func band(_ text: String) -> TrackEQ.Band? {
        let fields = text.split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count >= 3, let hertz = digits(fields[1]), let gain = gain(fields[2]) else { return nil }
        if fields[0] == "shelf", fields.count == 3 { return TrackEQ.Band(hertz: hertz, gain: gain, shape: .shelf) }
        guard fields[0] == "peak", fields.count == 4, let q = q(fields[3]) else { return nil }
        return TrackEQ.Band(hertz: hertz, gain: gain, shape: .peak(q))
    }

    /// `<Hz>:<dB>:<Q>`.
    private static func peak(_ text: String) -> TrackEQ.Peak? {
        let fields = text.split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 3, let hertz = digits(fields[0]), let gain = gain(fields[1]), let q = q(fields[2])
        else { return nil }
        return TrackEQ.Peak(hertz: hertz, gain: gain, q: q)
    }

    private static func gain(_ text: Substring) -> TrackEQ.Gain? {
        steps(text, places: 1, signed: true).flatMap(TrackEQ.Gain.init(tenths:))
    }

    private static func q(_ text: Substring) -> TrackEQ.Q? {
        steps(text, places: 2, signed: false).flatMap(TrackEQ.Q.init(hundredths:))
    }

    /// The value of 1 to 6 ASCII digits, else nil.
    private static func digits(_ text: Substring) -> Int? {
        guard (1...6).contains(text.utf8.count) else { return nil }
        var value = 0
        for byte in text.utf8 {
            guard byte >= UInt8(ascii: "0"), byte <= UInt8(ascii: "9") else { return nil }
            value = value * 10 + Int(byte - UInt8(ascii: "0"))
        }
        return value
    }

    /// A decimal number in steps of a tenth (`places` 1) or a hundredth (`places` 2), with at most
    /// `places` decimals: "12", "-3.5", "+2.0", "1.40". `signed` allows one + or - first.
    private static func steps(_ text: Substring, places: Int, signed: Bool) -> Int? {
        var body = text
        var sign = 1
        if signed, let first = body.first, first == "-" || first == "+" {
            sign = first == "-" ? -1 : 1
            body = body.dropFirst()
        }
        let parts = body.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard let whole = digits(parts[0]) else { return nil }
        var scale = 1
        for _ in 0..<places { scale *= 10 }
        guard parts.count == 2 else { return sign * whole * scale }
        let decimals = parts[1]
        guard decimals.utf8.count <= places, let fraction = digits(decimals) else { return nil }
        var factor = 1
        for _ in decimals.utf8.count..<places { factor *= 10 }
        return sign * (whole * scale + fraction * factor)
    }
}

extension TrackEQ {
    /// `flat` for the flat EQ. Else `high-pass <Hz> Hz` or `high-pass off`, then the low, mid, and
    /// high band with the shape, the Hz, the gain, and the Q of a peak, with `, bypassed` after it:
    /// the `eq` line of `info` and the lines of `track eq`.
    package var text: String {
        guard self != .flat else { return "flat" }
        let pass = if let highPass { "high-pass \(highPass.hertz) Hz" } else { "high-pass off" }
        let parts = [
            pass, Self.bandText("low", low), "mid \(mid.hertz) Hz \(mid.gain.text) Q \(mid.q.text)",
            Self.bandText("high", high),
        ]
        return parts.joined(separator: ", ") + (isBypassed ? ", bypassed" : "")
    }

    private static func bandText(_ name: String, _ band: Band) -> String {
        switch band.shape {
        case .shelf: "\(name) shelf \(band.hertz) Hz \(band.gain.text)"
        case .peak(let q): "\(name) peak \(band.hertz) Hz \(band.gain.text) Q \(q.text)"
        }
    }
}

extension TrackEQ.Gain {
    /// `+2.0 dB`, `-3.5 dB`, or `0.0 dB`.
    var text: String {
        let size = tenths.magnitude
        let sign = tenths > 0 ? "+" : tenths < 0 ? "-" : ""
        return "\(sign)\(size / 10).\(size % 10) dB"
    }
}

extension TrackEQ.Q {
    /// Two decimals: `0.70`, `1.40`.
    var text: String {
        let rest = hundredths % 100
        return "\(hundredths / 100)." + (rest < 10 ? "0" : "") + "\(rest)"
    }
}
