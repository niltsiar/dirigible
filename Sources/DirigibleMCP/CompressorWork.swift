import DirigibleCore
import Foundation

/// The work of a `track_compressor` call or a `dirigible track compressor` command after its
/// arguments are checked (decision 0084 D7). It is the one owner of the value rules and of the lines
/// of the command and the tool.
package struct CompressorWork: Sendable {
    /// The amount of an option: off, or on at its amount.
    package enum Setting: Sendable {
        case off
        case on(TrackCompressor.Amount)
    }

    package let tracks: [TrackID]
    package let amount: Setting?
    package let bypass: Bool?

    static let amountRule = "An amount is off or a whole number from 1 to 100."

    /// Checks the arguments: the text of a refusal, for exit 64 or a tool error. One or more tracks,
    /// and an amount or a bypass. The amount is `off` or ASCII digits in `Amount.range`.
    package static func parse(tracks: [String], amount: String?, bypass: Bool?) -> Result<CompressorWork, ToolError> {
        guard let ids = uniqueTrackIDs(tracks) else { return .failure(ToolError("Give one or more tracks.")) }
        guard amount != nil || bypass != nil else { return .failure(ToolError("Give an amount or a bypass.")) }
        var setting: Setting?
        if let amount {
            if amount == "off" {
                setting = .off
            } else if (1...3).contains(amount.utf8.count), amount.utf8.allSatisfy({ (0x30...0x39).contains($0) }),
                let value = Int(amount), let checked = try? TrackCompressor.Amount(value)
            {
                setting = .on(checked)
            } else {
                return .failure(ToolError(amountRule))
            }
        }
        return .success(CompressorWork(tracks: ids, amount: setting, bypass: bypass))
    }

    /// `old` after the work: each option that is given. `off` is never bypassed.
    package func compressor(from old: TrackCompressor) -> TrackCompressor {
        let new: TrackCompressor.Amount? =
            switch amount {
            case nil: old.amount
            case .off?: nil
            case .on(let value)?: value
            }
        return TrackCompressor(amount: new, isBypassed: bypass ?? old.isBypassed)
    }

    /// The new compressor of each track as one edit, and one line for each track:
    /// `<track>: compressor <text>`. An unknown track throws and changes nothing.
    package func edit(_ session: inout Session) throws(SessionError) -> [String] {
        var compressors: [TrackID: TrackCompressor] = [:]
        var lines: [String] = []
        for id in tracks {
            guard let track = session.track(id) else { throw .unknownTrack(id) }
            let new = compressor(from: track.compressor)
            compressors[id] = new
            lines.append("\(id): compressor \(new.text)")
        }
        try session.setCompressor(compressors)
        return lines
    }
}

/// The IDs of `tracks` in order, each one time, or nil for no track.
func uniqueTrackIDs(_ tracks: [String]) -> [TrackID]? {
    var seen = Set<TrackID>()
    return tracks.isEmpty ? nil : tracks.map { TrackID($0) }.filter { seen.insert($0).inserted }
}

extension TrackCompressor {
    /// `off`, or the amount with `, bypassed` after it: the `compressor` line of `info` and the lines
    /// of `track compressor`.
    package var text: String {
        guard let amount else { return "off" }
        return "\(amount.value)" + (isBypassed ? ", bypassed" : "")
    }
}
