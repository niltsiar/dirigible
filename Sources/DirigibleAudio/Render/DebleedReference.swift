import DirigibleCore

/// Why a debleed request does not run (decision 0087 D3 and D4).
public enum DebleedRefusal: Hashable, Sendable {
    /// The request names the track of the mic clip `clip` as the reference.
    case ownTrack(clip: ClipID)
    /// The request names no reference, and no other track records an app.
    case noAppTrack
    /// The request names no reference, and these tracks record an app.
    case appTracks([TrackID])
    /// The root file of the mic clip `clip` has no take time: it is not a take file, or the anchor of
    /// its take is missing or does not read.
    case noTakeTime(clip: ClipID)
    /// The reference track has no take file with take time in `take`, the take of a mic clip.
    case noReferenceTake(take: Int)
    /// In the take of the mic clip `clip`, the reference track holds only recordings of the microphone
    /// of the clip.
    case ownRecording(clip: ClipID)
    /// A pair of the device reference `track` has a lag under 0: its path leads the mic, so it holds
    /// the host voice.
    case deviceLead(track: TrackID)
    /// No segment pair of the request renders, and no pair has a lag with no drift fit: the mic holds
    /// no bleed of the reference.
    case noBleed
    /// No segment pair of the request renders, and a pair has a lag but no drift fit.
    case noDriftFit
    /// The mic or reference take file `file` is not whole.
    case media(file: FileID, fault: MediaFault)
    /// The clips of the request are on two or more tracks (decision 0087 D8).
    case severalTracks
    /// The analysis skips the Preview clip `clip` for `reason`, so the render keeps its file. Only a
    /// Preview throws it: a render counts the skip in its outcome.
    case skipped(clip: ClipID, reason: DebleedSkip)
}

/// The reference of a debleed request on the session that the render reads (decision 0087 D3).
struct DebleedReference: Hashable, Sendable {
    /// A reference take file, with its take time and the kind of its capture.
    struct TakeFile: Hashable, Sendable {
        let id: FileID
        let origin: TakeMap.Origin
        let kind: BleedLag.ReferenceKind
    }

    let track: TrackID
    /// In take order, then by take time.
    let files: [TakeFile]

    /// The reference of the mic clips `clips`: the track `named`, or with none the one track other
    /// than the mic tracks whose route is an app. Its take files are the root files of its clips in
    /// the takes of the mic clips, so a segment placed on another track is not in it, less the files
    /// that `others` takes out. The kind of each file comes from its capture, not from the route of
    /// the track now.
    static func resolve(
        _ session: Session, map: TakeMap, clips: [ClipID], track named: TrackID?
    ) throws(ClipRenderError) -> DebleedReference {
        var mics: [(clip: ClipID, track: TrackID)] = []
        var recordings: [(id: FileID, take: Int)] = []
        for id in clips {
            guard let (clip, track) = session.clip(id) else { throw .session(.unknownClip(id)) }
            let root = session.root(of: clip.file).file
            guard let origin = map.origins[root] else { throw .debleed(.noTakeTime(clip: id)) }
            mics.append((id, track))
            recordings.append((root, origin.take))
        }
        let takes = Set(recordings.map(\.take))
        guard Set(mics.map(\.track)).count <= 1 else { throw .debleed(.severalTracks) }
        let track = try choice(session, named: named, mics: mics)
        var files: [FileID: TakeFile] = [:]
        for clip in track.clips {
            let root = session.root(of: clip.file).file
            guard let origin = map.origins[root], takes.contains(origin.take) else { continue }
            files[root] = TakeFile(id: root, origin: origin, kind: kind(of: root, in: session))
        }
        if let take = takes.sorted().first(where: { take in !files.values.contains { $0.origin.take == take } }) {
            throw .debleed(.noReferenceTake(take: take))
        }
        let sorted = files.values.sorted {
            ($0.origin.take, $0.origin.frame, $0.id.rawValue) < ($1.origin.take, $1.origin.frame, $1.id.rawValue)
        }
        let kept = others(sorted, than: recordings)
        for take in takes.sorted() where !kept.contains(where: { $0.origin.take == take }) {
            // Each take comes from a clip, and `recordings` has the order of `clips`.
            let first = recordings.firstIndex { $0.take == take }!
            throw .debleed(.ownRecording(clip: mics[first].clip))
        }
        return DebleedReference(track: track.id, files: kept)
    }

    /// True for two take files of one microphone in one take: one arm (`SegmentName`). Its segments
    /// follow each other in time (decision 0012), so none is bleed of another. An ID that is no
    /// segment name equals only itself.
    static func sameRecording(_ a: FileID, _ b: FileID) -> Bool {
        guard a != b else { return true }
        guard let a = SegmentName(stem: a.rawValue), let b = SegmentName(stem: b.rawValue) else { return false }
        return (a.take, a.arm) == (b.take, b.arm)
    }

    /// The files of `files` that are a reference for a take file of `mics`: a file of its take that is
    /// not the same recording. With the recording of the mic as its reference, the canceller removes
    /// the voice of the host. `mics` can name one take file for each of its clips: it counts once, because
    /// each compare parses the names.
    static func others(_ files: [TakeFile], than mics: [(id: FileID, take: Int)]) -> [TakeFile] {
        let takes = Dictionary(mics.map { ($0.id, $0.take) }) { first, _ in first }
        return files.filter { file in
            takes.contains { $0.value == file.origin.take && !sameRecording($0.key, file.id) }
        }
    }

    /// The kind of the reference take file `file` from its capture: the capture of an app source has
    /// the device UID `app:<bundle ID>` (`appUID`).
    static func kind(of file: FileID, in session: Session) -> BleedLag.ReferenceKind {
        let uid = session.files[file]?.capture.flatMap { session.captures[$0] }?.deviceUID
        return uid?.hasPrefix(appUID("")) == true ? .app : .device
    }

    /// The reference track of the request (U8): a named track must not hold a mic clip.
    private static func choice(
        _ session: Session, named: TrackID?, mics: [(clip: ClipID, track: TrackID)]
    ) throws(ClipRenderError) -> Track {
        if let named {
            guard let track = session.tracks.first(where: { $0.id == named }) else {
                throw .session(.unknownTrack(named))
            }
            if let own = mics.first(where: { $0.track == named }) { throw .debleed(.ownTrack(clip: own.clip)) }
            return track
        }
        let apps = session.tracks.filter { track in
            guard case .app = track.route else { return false }
            return !mics.contains { $0.track == track.id }
        }
        guard let app = apps.first else { throw .debleed(.noAppTrack) }
        guard apps.count == 1 else { throw .debleed(.appTracks(apps.map(\.id))) }
        return app
    }

    /// The device rule: a pair lag under 0 on any pair refuses the whole request.
    func check(_ lags: [BleedLag.Outcome]) throws(ClipRenderError) {
        for case .deviceLead(_) in lags { throw .debleed(.deviceLead(track: track)) }
    }
}

extension Debleed {
    /// True when a reference take file was recorded from a device, not from an app tap: the front
    /// ends then show the device caption (decision 0087 D3).
    package func hasDeviceReference(in session: Session) -> Bool {
        files.contains { DebleedReference.kind(of: $0, in: session) == .device }
    }

    /// The rule of `hasDeviceReference` before a render, on the take files of `track` that the resolve
    /// of `clips` gives: the sheet caption. False when that resolve refuses.
    package static func hasDeviceReference(_ track: TrackID, of clips: [ClipID], in session: Session, map: TakeMap)
        -> Bool
    {
        guard let reference = try? DebleedReference.resolve(session, map: map, clips: clips, track: track) else {
            return false
        }
        return reference.files.contains { $0.kind == .device }
    }
}
