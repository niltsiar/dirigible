import DirigibleAudio
import DirigibleCore

/// The debleed request and its result of `dirigible clip debleed` and `clip_debleed` (decision 0087 D8).
extension ClipRenderWork {
    /// The Strength of a request that gives none: the default of the sheet.
    package static let standardStrength = 10

    /// The form of a Strength for the command and the tool.
    package static let strengthExpected = integerForm(Debleed.strengths)

    /// What the render does to the call, for the command help and the tool description (decision 0087 D6).
    package static let callStays = "The render lowers the call and does not remove it: some of the call stays."

    /// What the Strength sets, for the command help and the tool parameter (decision 0087 D6).
    package static let strengthMeaning =
        "The strength is the largest extra cut of the call in dB after the subtraction; at 0, only the "
        + "subtraction runs."

    /// The caption of a device reference: its track can hold the voice of the host. The command prints
    /// it on stderr, the tool puts it in its result, and the sheet shows it.
    package static let deviceCaption =
        "The reference is a device track. If it also records your voice, the bleed reduction cuts your voice. "
        + "Choose the call track when you can."

    /// The one parse of the options of the command and of the tool into a request: the debleed of
    /// `reference`, or with nil the one app track, at `strength`. Nil for a Strength outside
    /// `Debleed.strengths`. The request is resolved under the package lock (decision 0087 D3).
    package static func debleedRequest(reference: TrackID?, strength: Int) -> ClipRenderRequest? {
        guard Debleed.strengths.contains(strength) else { return nil }
        return ClipRenderRequest([.debleed(reference: reference, decibels: strength)])
    }

    /// The reply lines of a render that the app ran: `session` is the session after it.
    package static func lines(of report: ClipRenderReport, in session: Session) -> [String] {
        let debleed = DebleedResult(report.treatment, skipped: report.skipped, in: session)
        return lines(report.clips, repairs: report.repairs, debleed: debleed) + (debleed?.caption.map { [$0] } ?? [])
    }
}

/// What a debleed render tells besides its clip lines (decision 0087 D8): the clips that kept their
/// file, and whether the reference is a device track. A repair that skips a clip with a stored debleed
/// level has one too.
package struct DebleedResult: Sendable {
    let skipped: [ClipID: DebleedSkip]
    let device: Bool
    /// False for a repair: the counts then have no clip with reduced bleed.
    var reduces = true

    /// The caption of a device reference, or nil for an app reference.
    package var caption: String? { device ? ClipRenderWork.deviceCaption : nil }

    /// The counts of the clips: "Reduced bleed in 2 clips. 1 clip had no guest speech." A count of
    /// skipped clips shows only when it is more than 0.
    func summary(reduced: Int) -> String {
        let noGuest = skipped.values.filter { $0 == .noPair }.count
        let overlap = skipped.values.filter { $0 == .overlap }.count
        let drift = skipped.values.filter { $0 == .noDriftFit }.count
        var parts = reduces ? ["Reduced bleed in \(Self.clips(reduced))."] : []
        if noGuest > 0 { parts.append("\(Self.clips(noGuest)) had no guest speech.") }
        if overlap > 0 {
            let verb = overlap == 1 ? "overlaps" : "overlap"
            parts.append("\(Self.clips(overlap)) \(verb) another clip with a different repair.")
        }
        if drift > 0 {
            let verb = drift == 1 ? "drifts" : "drift"
            parts.append("\(Self.clips(drift)) \(verb) too far from the reference track to align.")
        }
        return parts.joined(separator: " ")
    }

    private static func clips(_ count: Int) -> String { count == 1 ? "1 clip" : "\(count) clips" }
}

extension DebleedResult {
    /// The result of a render of `treatment` that gave `session`, or nil when the render asked for no
    /// debleed and skipped no clip.
    init?(_ treatment: Treatment?, skipped: [ClipID: DebleedSkip], in session: Session) {
        let debleed = treatment?.debleed
        guard debleed != nil || !skipped.isEmpty else { return nil }
        self.init(
            skipped: skipped, device: debleed?.hasDeviceReference(in: session) ?? false, reduces: debleed != nil)
    }
}
