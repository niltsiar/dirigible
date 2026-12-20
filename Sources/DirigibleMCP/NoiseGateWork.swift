import DirigibleCore
import Foundation

/// The work of a `track_gate` call or a `dirigible track gate` command after its arguments are
/// checked (decision 0088 D9). It is the one owner of the value rules and of the lines of the command
/// and the tool.
package struct NoiseGateWork: Sendable {
    /// The threshold of an option: off, or on at a threshold in `NoiseGate.thresholds`.
    package enum Threshold: Sendable {
        case off
        case on(Int)
    }

    package let tracks: [TrackID]
    package let threshold: Threshold?
    /// In `NoiseGate.ranges`.
    package let range: Int?
    package let bypass: Bool?

    static let thresholdRule = "A threshold is off or a whole number from -80 to -20."
    package static let rangeRule = "A range is a whole number from 1 to 20."
    static let offRangeRule = "A threshold of off removes the noise gate, so it takes no range."

    /// Checks the arguments: the text of a refusal, for exit 64 or a tool error. One or more tracks,
    /// and a threshold, a range, or a bypass. The threshold is `off` or "-" and ASCII digits in
    /// `NoiseGate.thresholds`, and the range is in `NoiseGate.ranges`. A threshold of `off` takes no
    /// range.
    package static func parse(tracks: [String], threshold: String?, range: Int?, bypass: Bool?)
        -> Result<NoiseGateWork, ToolError>
    {
        guard !tracks.isEmpty else { return .failure(ToolError("Give one or more tracks.")) }
        guard threshold != nil || range != nil || bypass != nil else {
            return .failure(ToolError("Give a threshold, a range, or a bypass."))
        }
        var seen = Set<TrackID>()
        let ids = tracks.map { TrackID($0) }.filter { seen.insert($0).inserted }
        var setting: Threshold?
        if let threshold {
            if threshold == "off" {
                setting = .off
            } else if threshold.hasPrefix("-"), let value = digits(String(threshold.dropFirst())),
                NoiseGate.thresholds.contains(-value)
            {
                setting = .on(-value)
            } else {
                return .failure(ToolError(thresholdRule))
            }
        }
        if let range, !NoiseGate.ranges.contains(range) { return .failure(ToolError(rangeRule)) }
        if case .off? = setting, range != nil { return .failure(ToolError(offRangeRule)) }
        return .success(NoiseGateWork(tracks: ids, threshold: setting, range: range, bypass: bypass))
    }

    /// The value of `text` when it is 1 to 3 ASCII digits.
    package static func digits(_ text: String) -> Int? {
        guard (1...3).contains(text.utf8.count), text.utf8.allSatisfy({ (0x30...0x39).contains($0) }) else {
            return nil
        }
        return Int(text)
    }

    /// `old` after the work: each option that is given. A threshold or a range on an off track starts
    /// from `NoiseGate.standard`. `off` is never bypassed.
    package func gate(from old: TrackNoiseGate) -> TrackNoiseGate {
        let value: Int?
        switch threshold {
        case .off?: return .off
        case .on(let given)?: value = given
        case nil: value = nil
        }
        let isBypassed = bypass ?? old.isBypassed
        guard value != nil || range != nil else { return TrackNoiseGate(old.value, isBypassed: isBypassed) }
        // `parse` keeps each given value in its range.
        return TrackNoiseGate(old.changed(threshold: value, range: range)!.value, isBypassed: isBypassed)
    }

    /// The new noise gate of each track as one edit, and one line for each track:
    /// `<track>: gate <text>`. An unknown track throws and changes nothing.
    package func edit(_ session: inout Session) throws(SessionError) -> [String] {
        var gates: [TrackID: TrackNoiseGate] = [:]
        var lines: [String] = []
        for id in tracks {
            guard let track = session.track(id) else { throw .unknownTrack(id) }
            let new = gate(from: track.noiseGate)
            gates[id] = new
            lines.append("\(id): gate \(new.text)")
        }
        try session.setNoiseGate(gates)
        return lines
    }
}

extension TrackNoiseGate {
    /// `off`, or the threshold and the range with `, bypassed` after them: the `gate` line of `info`
    /// and the lines of `track gate`.
    package var text: String {
        guard let value else { return "off" }
        return "\(value.threshold) dBFS, range \(value.range) dB" + (isBypassed ? ", bypassed" : "")
    }
}
