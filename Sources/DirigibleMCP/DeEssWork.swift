import DirigibleAudio
import DirigibleCore
import Foundation

/// The work of a `track_deess` call or a `dirigible track deess` command after its arguments are
/// checked (decision 0086). It is the one owner of the value rules and of the lines of the command
/// and the tool.
package struct DeEssWork: Sendable {
    /// The cut of an option: off, or the largest cut in dB, in `DeEss.decibelRange`.
    package enum Cut: Sendable {
        case off
        case on(Int)
    }

    package let tracks: [TrackID]
    package let cut: Cut?
    /// In `DeEss.hertzRange`.
    package let hertz: Int?
    package let bypass: Bool?

    /// What a session rate under the lowest de-ess frequency needs: the lowest rate whose corner limit
    /// takes 2,000 Hz. The refusal names it, not a limit that the frequency rule refuses.
    static let lowestRateText =
        "the effect needs a session rate of \(lowestRate(takingCorner: DeEss.hertzRange.lowerBound)) Hz or more"

    static let cutRule = "A cut is off or a whole number from 1 to 40."
    static let offHertzRule = "A cut of off removes the de-ess, so it takes no frequency."
    package static let hertzRule = "A frequency is a whole number from 2000 to 16000."

    /// Checks the arguments: the text of a refusal, for exit 64 or a tool error. One or more tracks,
    /// and a cut, a frequency, or a bypass. The cut is `off` or ASCII digits in `DeEss.decibelRange`,
    /// and the frequency is in `DeEss.hertzRange`. A cut of `off` takes no frequency.
    package static func parse(tracks: [String], cut: String?, hertz: Int?, bypass: Bool?)
        -> Result<DeEssWork, ToolError>
    {
        guard !tracks.isEmpty else { return .failure(ToolError("Give one or more tracks.")) }
        guard cut != nil || hertz != nil || bypass != nil else {
            return .failure(ToolError("Give a cut, a frequency, or a bypass."))
        }
        var seen = Set<TrackID>()
        let ids = tracks.map { TrackID($0) }.filter { seen.insert($0).inserted }
        var setting: Cut?
        if let cut {
            if cut == "off" {
                setting = .off
            } else if let value = digits(cut), DeEss.decibelRange.contains(value) {
                setting = .on(value)
            } else {
                return .failure(ToolError(cutRule))
            }
        }
        if let hertz, !DeEss.hertzRange.contains(hertz) { return .failure(ToolError(hertzRule)) }
        if case .off? = setting, hertz != nil { return .failure(ToolError(offHertzRule)) }
        return .success(DeEssWork(tracks: ids, cut: setting, hertz: hertz, bypass: bypass))
    }

    /// The value of `text` when it is 1 to 5 ASCII digits.
    package static func digits(_ text: String) -> Int? {
        guard (1...5).contains(text.utf8.count), text.utf8.allSatisfy({ (0x30...0x39).contains($0) }) else {
            return nil
        }
        return Int(text)
    }

    /// `old` after the work: each option that is given. A cut or a frequency on an off track starts
    /// from `DeEss.standard`. `off` is never bypassed.
    package func deess(from old: TrackDeEss) -> TrackDeEss {
        let decibels: Int?
        switch cut {
        case .off?: return .off
        case .on(let value)?: decibels = value
        case nil: decibels = nil
        }
        let isBypassed = bypass ?? old.isBypassed
        guard decibels != nil || hertz != nil else { return TrackDeEss(old.value, isBypassed: isBypassed) }
        // `parse` keeps each given value in its range.
        return TrackDeEss(old.changed(hertz: hertz, decibels: decibels)!.value, isBypassed: isBypassed)
    }

    /// The new de-ess of each track as one edit, and one line for each track:
    /// `<track>: deess <text>`. An unknown track throws and changes nothing. So does a frequency at
    /// or over 0.45 x the session rate (decision 0064 D9) that the work sets, or that the work leaves
    /// in a de-ess that is not bypassed: the mix plays no such de-ess.
    package func edit(_ session: inout Session) throws(SessionError) -> [String] {
        var deesses: [TrackID: TrackDeEss] = [:]
        var lines: [String] = []
        for id in tracks {
            guard let track = session.track(id) else { throw .unknownTrack(id) }
            let new = deess(from: track.deess)
            let setsHertz = hertz != nil || (track.deess.value == nil && new.value != nil)
            if let value = new.value, setsHertz || new.isInactive(sampleRate: session.sampleRate),
                !value.fits(sampleRate: session.sampleRate)
            {
                throw .deessCornerTooHigh(hertz: value.hertz, limit: cornerLimit(rate: session.sampleRate))
            }
            deesses[id] = new
            lines.append("\(id): deess \(new.text)")
        }
        try session.setDeEss(deesses)
        return lines
    }
}

extension TrackDeEss {
    /// `off`, or the cut and the frequency with `, bypassed` after them: the `deess` line of `info`
    /// and the lines of `track deess`.
    package var text: String {
        guard let value else { return "off" }
        return "\(value.decibels) dB at \(value.hertz) Hz" + (isBypassed ? ", bypassed" : "")
    }
}
