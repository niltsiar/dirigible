import DirigibleAudio
import DirigibleCore
import Foundation

/// The bands of the EQ section that have a gain slider (decision 0083 D7).
enum EQBand: CaseIterable {
    case low, mid, high
}

/// The bands that are a shelf or a peak. The mid band is always a peak.
enum EQShelfBand {
    case low, high

    init?(_ band: EQBand) {
        switch band {
        case .low: self = .low
        case .mid: return nil
        case .high: self = .high
        }
    }
}

/// One value of the Details of the EQ section.
enum EQDetail: Equatable {
    case highPass(hertz: Int)
    case hertz(EQBand, Int)
    case q(EQBand, hundredths: Int)
    case shape(EQShelfBand, peak: Bool)
}

/// The part of the EQ whose new value is outside its range (decision 0083 D1).
enum EQRefusal: Error, Equatable {
    case highPass
    case band(TrackEQ.Field)
}

extension TrackEQ.Band.Shape {
    /// The Q of a peak; nil for a shelf.
    var q: TrackEQ.Q? {
        switch self {
        case .shelf: nil
        case .peak(let q): q
        }
    }
}

extension TrackEQ.Gain {
    /// The gain of a slider position: rounded to 0.1 dB, inside -12.0 to +12.0 dB.
    static func slider(_ decibels: Double) -> TrackEQ.Gain {
        let tenths = Int((decibels * 10).rounded())
        return TrackEQ.Gain(tenths: min(120, max(-120, tenths)))!
    }
}

extension TrackEQ {
    /// The Q that a band takes when it becomes a peak: inside the range of each band.
    static let firstPeakQ = Q(hundredths: 70)!

    /// The preset whose values this EQ has, the bypass aside; nil for other values.
    var preset: Preset? { Preset.allCases.first { $0.eq == bypassed(false) } }

    func gain(of band: EQBand) -> Gain {
        switch band {
        case .low: low.gain
        case .mid: mid.gain
        case .high: high.gain
        }
    }

    func hertz(of band: EQBand) -> Int {
        switch band {
        case .low: low.hertz
        case .mid: mid.hertz
        case .high: high.hertz
        }
    }

    /// The Q of a peak band; nil for a shelf.
    func q(of band: EQBand) -> Q? {
        switch band {
        case .low: low.shape.q
        case .mid: mid.q
        case .high: high.shape.q
        }
    }

    /// The same values with `gain` on `band`. The frequencies and the Q stay, so the init accepts it.
    /// A value change plays the EQ, as a preset does: each value method returns an EQ that is not
    /// bypassed, so a drag on a bypassed EQ is heard.
    func setting(_ gain: Gain, of band: EQBand) -> TrackEQ {
        switch band {
        case .low: return try! copy(low: Band(hertz: low.hertz, gain: gain, shape: low.shape))
        case .mid: return try! copy(mid: Peak(hertz: mid.hertz, gain: gain, q: mid.q))
        case .high: return try! copy(high: Band(hertz: high.hertz, gain: gain, shape: high.shape))
        }
    }

    /// The EQ of a gain slider at `tenths` of a dB. The gain that `band` has keeps the EQ as it is, with
    /// its bypass.
    func sliding(to tenths: Int, of band: EQBand) -> TrackEQ {
        let gain = Gain.slider(Double(tenths) / 10)
        return gain == self.gain(of: band) ? self : setting(gain, of: band)
    }

    /// The same values with the low cut `pass`; nil turns it off.
    func withHighPass(_ pass: HighPass?) -> TrackEQ {
        try! TrackEQ(highPass: pass, low: low, mid: mid, high: high)
    }

    func bypassed(_ on: Bool) -> TrackEQ { try! copy(bypassed: on) }

    /// The EQ with `detail`. Throws the part whose new value is outside its range.
    func applying(_ detail: EQDetail) throws(EQRefusal) -> TrackEQ {
        switch detail {
        case .highPass(let hertz):
            guard let pass = HighPass(hertz: hertz) else { throw .highPass }
            return withHighPass(pass)
        case .hertz(let band, let hertz):
            guard let eq = try? settingHertz(hertz, of: band) else { throw .band(band.field) }
            return eq
        case .q(let band, let hundredths):
            guard let q = Q(hundredths: hundredths), let eq = try? settingQ(q, of: band) else {
                throw .band(band.field)
            }
            return eq
        case .shape(.low, let peak):
            return try! copy(low: Band(hertz: low.hertz, gain: low.gain, shape: Self.shape(peak, from: low.shape)))
        case .shape(.high, let peak):
            return try! copy(high: Band(hertz: high.hertz, gain: high.gain, shape: Self.shape(peak, from: high.shape)))
        }
    }

    private func copy(low: Band? = nil, mid: Peak? = nil, high: Band? = nil, bypassed: Bool = false) throws(Field)
        -> TrackEQ
    {
        try TrackEQ(
            highPass: highPass, low: low ?? self.low, mid: mid ?? self.mid, high: high ?? self.high,
            isBypassed: bypassed)
    }

    private func settingHertz(_ hertz: Int, of band: EQBand) throws(Field) -> TrackEQ {
        switch band {
        case .low: return try copy(low: Band(hertz: hertz, gain: low.gain, shape: low.shape))
        case .mid: return try copy(mid: Peak(hertz: hertz, gain: mid.gain, q: mid.q))
        case .high: return try copy(high: Band(hertz: hertz, gain: high.gain, shape: high.shape))
        }
    }

    /// A shelf has no Q, so a Q for a shelf band throws that band.
    private func settingQ(_ q: Q, of band: EQBand) throws(Field) -> TrackEQ {
        switch band {
        case .low:
            guard low.shape.q != nil else { throw .low }
            return try copy(low: Band(hertz: low.hertz, gain: low.gain, shape: .peak(q)))
        case .mid:
            return try copy(mid: Peak(hertz: mid.hertz, gain: mid.gain, q: q))
        case .high:
            guard high.shape.q != nil else { throw .high }
            return try copy(high: Band(hertz: high.hertz, gain: high.gain, shape: .peak(q)))
        }
    }

    /// A peak keeps its Q; a shelf that becomes a peak takes `firstPeakQ`.
    private static func shape(_ peak: Bool, from old: Band.Shape) -> Band.Shape {
        guard peak else { return .shelf }
        return .peak(old.q ?? firstPeakQ)
    }
}

extension EQBand {
    /// The band that `TrackEQ` names when a value of this band is outside its range.
    var field: TrackEQ.Field {
        switch self {
        case .low: .low
        case .mid: .mid
        case .high: .high
        }
    }
}

/// The EQ of the effects popover and the Option-click of the `FX` button (decision 0083 D7). Each
/// change is one studio edit, as a match edit, so a take refuses it.
extension SessionWindow {
    /// The EQ controls act on an idle studio, as the match controls (`canEdit`): a take turns them off.
    func canChangeEQ(_ track: TrackID) -> Bool { idleStudio?.session.track(track) != nil }

    /// Ends the Details field edit of `track`: its typed value is one edit, and the field loses the
    /// focus. Each EQ control edit calls it first, so the control edit comes after the typed value.
    func endDetailsEdit(_ track: TrackID) {
        guard let drafts = detailsDrafts.removeValue(forKey: track) else { return }
        // Only the focused field sets a draft, so this is one value or none.
        for draft in drafts.values { changeEQ(draft, track: track) }
    }

    /// Esc: the typed value goes, and the field loses the focus.
    func dropDetailsEdit(_ track: TrackID) { detailsDrafts[track] = nil }

    /// One edit. A value equal to the session EQ makes no edit. Returns true for an edit.
    @discardableResult func setEQ(_ eq: TrackEQ, track: TrackID) -> Bool {
        guard let old = idleStudio?.session.track(track)?.eq, old != eq else { return false }
        return edit(ripple: false) { session throws(SessionError) in try session.setEQ([track: eq]) } != nil
    }

    /// A slider drag step: the Player and the record monitor play `eq` with no edit and no
    /// autosave. With no play, only the monitor plays it. During a take the studio refuses it.
    func previewEQ(_ eq: TrackEQ, track: TrackID) {
        try? studio?.previewEQ(eq, track: track)
    }

    /// The slider mouse-up: one edit with `eq`, then the end of the preview, so a later edit or an
    /// undo plays the session EQ. Returns true for an edit.
    @discardableResult func commitEQ(_ eq: TrackEQ, track: TrackID) -> Bool {
        defer { studio?.endPreview() }
        return setEQ(eq, track: track)
    }

    /// Sets the gain of `band` to 0 dB and keeps the bypass. With the `revision` of the edit that the
    /// first click of a double-click made, the reset joins that edit and starts from `before`, the EQ of
    /// before that click. After another edit, it is an edit of its own on the session EQ.
    func resetEQGain(of band: EQBand, track: TrackID, joining revision: Int?, before: TrackEQ?) {
        endDetailsEdit(track)
        guard let studio = idleStudio, let current = studio.session.track(track)?.eq else { return }
        func reset(_ eq: TrackEQ) -> TrackEQ { eq.setting(.zero, of: band).bypassed(eq.isBypassed) }
        guard let before, studio.sessionRevision == revision else {
            setEQ(reset(current), track: track)
            return
        }
        do throws(StudioError) {
            try studio.amend { session throws(SessionError) in try session.setEQ([track: reset(before)]) }
        } catch {
            alert = .error(error)
        }
    }

    /// A preset sets its values, so a bypassed EQ plays again. Flat removes the EQ.
    func applyEQPreset(_ preset: TrackEQ.Preset, track: TrackID) {
        endDetailsEdit(track)
        setEQ(preset.eq, track: track)
    }

    /// The low cut takes the 80 Hz of the Voice preset when it comes on, and keeps a frequency that
    /// it has.
    func setHighPass(_ on: Bool, track: TrackID) {
        endDetailsEdit(track)
        guard let eq = studio?.session.track(track)?.eq else { return }
        setEQ(eq.withHighPass(on ? eq.highPass ?? TrackEQ.Preset.voice.eq.highPass : nil), track: track)
    }

    /// The EQ power switch. On starts a flat EQ with the Voice preset, and plays a bypassed EQ with
    /// its values. Off bypasses the EQ.
    func setEQPower(_ on: Bool, track: TrackID) {
        endDetailsEdit(track)
        guard let eq = studio?.session.track(track)?.eq else { return }
        setEQ(on && eq == .flat ? TrackEQ.Preset.voice.eq : eq.bypassed(!on), track: track)
    }

    /// A Details value. A value outside its range beeps, changes nothing, and gives the refused part.
    @discardableResult func changeEQ(_ detail: EQDetail, track: TrackID) -> EQRefusal? {
        guard let eq = studio?.session.track(track)?.eq else { return nil }
        do throws(EQRefusal) {
            let new = try eq.applying(detail)
            setEQ(new, track: track)
            return nil
        } catch {
            beep()
            return error
        }
    }

    /// The chain switch of the popover needs a stage, and no take.
    func canBypassFX(_ track: TrackID) -> Bool {
        guard let session = idleStudio?.session, let current = session.track(track) else { return false }
        return FXState(current, sampleRate: session.sampleRate) != .off
    }

    /// The Option-click of `FX` and the chain switch of the popover, as one edit. With a stage that
    /// plays, each stage that plays is bypassed; with each stage bypassed, each one plays again. A
    /// track with no stage makes no edit.
    func toggleFXBypass(_ track: TrackID) {
        endDetailsEdit(track)
        guard let session = studio?.session, let current = session.track(track) else { return }
        let state = FXState(current, sampleRate: session.sampleRate)
        guard state != .off else { return }
        let bypass = state == .on
        edit(ripple: false) { session throws(SessionError) in
            if let match = current.match, match.isBypassed != bypass {
                try session.setMatchBypassed(bypass, tracks: [track])
            }
            if current.eq != .flat, current.eq.isBypassed != bypass {
                try session.setEQ([track: current.eq.bypassed(bypass)])
            }
            if let value = current.deess.value, current.deess.isBypassed != bypass {
                try session.setDeEss([track: TrackDeEss(value, isBypassed: bypass)])
            }
            if let value = current.noiseGate.value, current.noiseGate.isBypassed != bypass {
                try session.setNoiseGate([track: TrackNoiseGate(value, isBypassed: bypass)])
            }
            if let amount = current.compressor.amount, current.compressor.isBypassed != bypass {
                try session.setCompressor([track: TrackCompressor(amount: amount, isBypassed: bypass)])
            }
        }
    }
}
