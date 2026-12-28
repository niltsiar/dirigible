import DirigibleAudio
import DirigibleCore
import DirigibleMCP
import DirigibleTimeline
import Foundation

/// The values of the Reduce Bleed sheet (decision 0087 D8): the clips of one track, the Reference
/// popup, and the Strength. The draft keeps no analysis: the `Studio` preview owns it (decision 0087 D12).
struct ReduceBleedDraft: Equatable {
    /// A track that the Reference popup lists.
    struct Reference: Equatable {
        let track: TrackID
        let name: String
        let isApp: Bool
    }

    static let strengths = Debleed.strengths

    let clips: [ClipID]
    /// The tracks of the clips. More than one is a static fault.
    private let clipTracks: Set<TrackID>
    /// The tracks that can be the reference: not the track of a clip. The app tracks come first.
    let references: [Reference]
    /// The tracks of `references` with a take file of a device in the takes of the clips.
    private let deviceTracks: Set<TrackID>
    private(set) var reference: TrackID?
    var strength = ClipRenderWork.standardStrength
    /// The last refusal of a Preview. A finding of the alignment shows as a line and keeps the
    /// buttons on; any other refusal is a static fault.
    var refusal: DebleedRefusal?
    /// The line of the last preview fault that is no refusal, until the next preview starts.
    var previewFault: String?

    /// `clips` are the clips of the selection, in track order. The one app track is preselected.
    /// `map` is the take map of `session`.
    init(clips: [ClipID], in session: Session, map: TakeMap) {
        self.clips = clips
        let tracks = Set(clips.compactMap { session.clip($0)?.track })
        clipTracks = tracks
        let others = session.tracks.filter { !tracks.contains($0.id) }.map { track in
            let isApp = if case .app = track.route { true } else { false }
            return Reference(track: track.id, name: track.name, isApp: isApp)
        }
        references = others.filter(\.isApp) + others.filter { !$0.isApp }
        let apps = references.filter(\.isApp)
        reference = apps.count == 1 ? apps[0].track : nil
        deviceTracks = Set(
            others.map(\.track).filter { Debleed.hasDeviceReference($0, of: clips, in: session, map: map) })
    }

    /// The draft of the clips that the sheet takes from `selection`. Nil with no clip.
    init?(selection: Selection, in session: Session, map: TakeMap) {
        let clips = Self.takes(selection, in: session)
        guard !clips.isEmpty else { return nil }
        self.init(clips: clips, in: session, map: map)
    }

    /// The clips of `selection` that the sheet takes, by the rule of Auto Level (decision 0031): a range
    /// takes each whole clip that it touches. A clip on an app track, or on a track whose role the render
    /// refuses, is left out.
    static func takes(_ selection: Selection, in session: Session) -> [ClipID] {
        guard let selected = selection.live(in: session).clipsToLevel(in: session) else { return [] }
        return session.tracks.filter(takesClips(of:)).flatMap { $0.clips.map(\.id) }.filter(selected.contains)
    }

    /// True for a track that can hold a room recording: not an app track, which records no room, and
    /// not a track whose role the render refuses (a music or effects track).
    private static func takesClips(of track: Track) -> Bool {
        if case .app = track.route { return false }
        return Effect.Kind.debleed.accepts(track.role)
    }

    /// A choice in the popup. A refusal of the old reference does not hold for the new one.
    mutating func select(_ track: TrackID?) {
        reference = track
        refusal = nil
    }

    /// The line that says why Preview and Reduce Bleed are off, or nil when they are on.
    var staticFault: L10n? {
        if clipTracks.count > 1 { return .sheetDebleedOneTrack }
        if references.isEmpty { return .sheetDebleedNoReference }
        if let refusal, !refusal.isFinding { return L10n.debleedLine(refusal) }
        return reference == nil ? .sheetDebleedPick : nil
    }

    /// The line of an alignment finding of the last Preview, or nil.
    var finding: L10n? {
        guard let refusal, refusal.isFinding else { return nil }
        return L10n.debleedLine(refusal)
    }

    var canPreview: Bool { staticFault == nil && !clips.isEmpty }
    var canApply: Bool { canPreview }

    /// The clip that Preview plays.
    var previewClip: ClipID? { canPreview ? clips.first : nil }

    /// The request of Preview and Reduce Bleed, or nil with no reference or a Strength outside its range.
    var request: ClipRenderRequest? {
        reference.flatMap { ClipRenderWork.debleedRequest(reference: $0, strength: strength) }
    }

    /// True when the reference recorded a device, not an app, in the take of the clips: its mic can hold
    /// the voice of the host. The capture decides, not the route of the track now, as in the command.
    var showsDeviceCaption: Bool { reference.map { deviceTracks.contains($0) } ?? false }

    /// The sheet title with the count of clips. `text` gives the value of a key, so a test can read a table.
    func title(text: (L10n) -> String = { $0.text }) -> String {
        clips.count == 1
            ? text(.sheetDebleedTitleOne) : String(format: text(.sheetDebleedTitleMany), locale: .current, clips.count)
    }
}

extension DebleedRefusal {
    /// True for a refusal that the alignment finds: the sheet shows it after a Preview and leaves
    /// Reduce Bleed on (decision 0087 D8).
    var isFinding: Bool {
        switch self {
        case .noBleed, .noDriftFit, .deviceLead, .skipped: true
        case .ownTrack, .noAppTrack, .appTracks, .noTakeTime, .noReferenceTake, .ownRecording, .media,
            .severalTracks:
            false
        }
    }
}

extension L10n {
    /// The line of a debleed refusal. No text says "failed" or "error": a refusal is a finding.
    static func debleedLine(_ refusal: DebleedRefusal) -> L10n {
        switch refusal {
        case .ownTrack, .appTracks: .sheetDebleedPick
        case .noAppTrack: .sheetDebleedNoReference
        case .noTakeTime: .sheetDebleedNoTake
        case .noReferenceTake: .sheetDebleedNoReferenceTake
        case .ownRecording: .sheetDebleedOwnRecording
        case .deviceLead: .sheetDebleedHost
        case .noBleed: .sheetDebleedNoBleed
        case .noDriftFit: .sheetDebleedDrift
        case .media: .sheetDebleedMedia
        case .severalTracks: .sheetDebleedOneTrack
        case .skipped(_, .noPair): .debleedNoGuestOne
        case .skipped(_, .noDriftFit): .debleedDriftOne
        case .skipped(_, .overlap): .debleedOverlapOne
        }
    }

    /// The counts of a Reduce Bleed run: "Reduced bleed in 2 clips. 1 clip had no guest speech." A
    /// reduced count of 0 reads "Nothing changed."; a skipped count of 0 has no sentence. With a nil
    /// `reduced`, for a Repair Sound, only the skipped counts show. `text` gives the value of a key, so a
    /// test can read a table.
    static func debleedResult(
        reduced: Int?, noGuest: Int, overlap: Int, drift: Int = 0, text: (L10n) -> String = { $0.text }
    ) -> String {
        func sentence(_ count: Int, one: L10n, many: L10n) -> String {
            count == 1 ? text(one) : String(format: text(many), locale: .current, count)
        }
        let skips: [(count: Int, one: L10n, many: L10n)] = [
            (noGuest, .debleedNoGuestOne, .debleedNoGuestMany), (overlap, .debleedOverlapOne, .debleedOverlapMany),
            (drift, .debleedDriftOne, .debleedDriftMany),
        ]
        var lines: [String] = []
        if let reduced {
            lines.append(
                reduced == 0
                    ? text(.debleedReducedNone)
                    : sentence(reduced, one: .debleedReducedOne, many: .debleedReducedMany))
        }
        lines += skips.filter { $0.count > 0 }.map { sentence($0.count, one: $0.one, many: $0.many) }
        return lines.joined(separator: " ")
    }
}
