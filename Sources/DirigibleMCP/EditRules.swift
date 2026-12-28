import DirigibleCore
import Foundation

/// The one owner of each argument rule of the edit commands. The `validate()` of a command and
/// its MCP tool both call it, and each writes its own text (`--from` or `from`). Each rule gives
/// the checked value, or nil when the arguments break it. It also owns the English text that a
/// command and its tool share.
package enum EditRules {
    private static let overlapModes: [(word: String, mode: OverlapMode)] = [
        ("overwrite", .overwrite), ("no-overlap", .noOverlap), ("crossfade", .crossfade),
    ]

    /// The words of `--mode` of `clip move` and `clip nudge`, and `mode` of `clip_move` and `clip_nudge`.
    package static let overlapModeWords = overlapModes.map(\.word)

    /// The mode of a word of `overlapModeWords`, else nil.
    package static func overlapMode(_ word: String) -> OverlapMode? { overlapModes.first { $0.word == word }?.mode }

    /// The words of `track role` and `track_role`: a role, or `none` to remove the role.
    package static let roleWords = Track.Role.allCases.map(\.rawValue) + ["none"]

    /// What a role is and what reads it: the description of `track_role` and the help of `track role`.
    /// It writes each command in CLI words with its tool in parentheses (decision 0011).
    package static let roleNote =
        "A role is a label. It changes no sound. `duck` (tool `duck`) takes the dialogue tracks as the "
        + "speech and the music tracks as the tracks to lower, when it gets no list. A track with no role is "
        + "in no list. `clip denoise` (tool `clip_denoise`) with noise refuses a clip of a music or effects "
        + "track; hum removal alone takes every role. `clip debleed` (tool `clip_debleed`) refuses a clip of "
        + "a music or effects track, and `track match-voice` (tool `track_match_voice`) leaves such a track "
        + "out. `export-stems --by role` (tool `export_stems`) writes one file for each role and one for the "
        + "tracks with no role. The app shows the role as a color strip and a symbol. `info` (tool "
        + "`session_info`) shows the role."

    /// What Auto Level levels: the note of `level` and `loudness`, commands and tools (decision 0008).
    package static let levelNote =
        "Auto Level measures each clip with its ride, with and without its envelope, and levels the louder "
        + "reading, so a duck never raises the gain. A clip with a duck or an envelope cut keeps the cut, "
        + "so it reads under the target after a level."

    /// The line after `OK` in the reply of `track_role`. The command prints nothing.
    package static let roleReply = "The role is a label. It changes no sound."

    /// The role of a word of `roleWords`: `.some(nil)` for `none`, nil for a word that is not in it.
    package static func role(_ word: String) -> Track.Role?? {
        if word == "none" { return .some(nil) }
        return Track.Role(rawValue: word).map { .some($0) }
    }

    /// The Host device of `track add-call`: a device with one channel, or no device.
    package enum HostDevice {
        case none
        case mono(uid: String, channel: Int)
        /// A device with no channels, or channels with no device.
        case unpaired
        /// Two channels: Host takes one.
        case stereo
    }

    /// The ranges of a ripple delete: one `from` and one `to` for each range, paired by order.
    package enum RippleRanges: Equatable {
        case ranges([Range<Frames>])
        /// No `from` and no `to`.
        case missing
        /// The counts of `from` and `to` differ.
        case unpaired
        /// The 1-based number of the first pair whose `from` is not less than its `to`: a ripple
        /// delete of nothing is refused.
        case notIncreasing(range: Int)
    }

    package static func rippleRanges(from: [Int], to: [Int]) -> RippleRanges {
        if from.isEmpty, to.isEmpty { return .missing }
        guard from.count == to.count else { return .unpaired }
        if let index = from.indices.first(where: { from[$0] >= to[$0] }) { return .notIncreasing(range: index + 1) }
        return .ranges(zip(from, to).map { Frames($0)..<Frames($1) })
    }

    package static func isPackagePath(_ url: URL) -> Bool { url.pathExtension == "dirigible" }

    /// More than 0 Hz and 768000 Hz or less. `Session.init` traps on any other rate.
    package static func sampleRate(_ rate: Int) -> Int? { Session.sampleRates.contains(rate) ? rate : nil }

    /// `from <= to`. `Range` traps when the lower bound is above the upper bound.
    package static func frameRange(from: Int, to: Int) -> Range<Frames>? {
        from <= to ? Frames(from)..<Frames(to) : nil
    }

    /// `from...to` of a heal: a join at `to` is in the range. `ClosedRange` traps when `from` is
    /// above `to`.
    package static func joinRange(from: Int, to: Int) -> ClosedRange<Frames>? {
        from <= to ? Frames(from)...Frames(to) : nil
    }

    /// An even number of frames, 0 or more. `Session` refuses a length over the limit.
    package static func crossfadeLength(_ count: Int) -> Frames? { count >= 0 && count % 2 == 0 ? Frames(count) : nil }

    /// One or two numbers. `Session` checks that each channel is 1 or more.
    package static func channels(_ numbers: [Int]) -> Route.Channels? {
        switch numbers.count {
        case 1: .mono(numbers[0])
        case 2: .stereo(numbers[0], numbers[1])
        default: nil
        }
    }

    package static func hostDevice(device: String?, channels: Route.Channels?) -> HostDevice {
        switch (device, channels) {
        case (nil, nil): .none
        case (let uid?, .mono(let channel)?): .mono(uid: uid, channel: channel)
        case (_?, .stereo?): .stereo
        default: .unpaired
        }
    }

    /// Exactly one route form: a device with channels, an app, or none. The outer nil is a call
    /// with no form or with two forms; the inner nil removes the route. No edit leaves the route
    /// unstated, so a layout change never removes a route by accident.
    package static func route(device: String?, channels: Route.Channels?, app: String?, none: Bool) -> Route?? {
        switch (device, channels, app, none) {
        case (let uid?, let channels?, nil, false): .some(.device(uid: uid, channels: channels))
        case (nil, nil, let app?, false): .some(.app(bundleID: app))
        case (nil, nil, nil, true): .some(nil)
        default: nil
        }
    }

    /// An app route needs process taps (macOS 14.2, A14).
    package static func appRouteAllowed(_ app: String?, tapsAvailable: Bool) -> Bool { app == nil || tapsAvailable }

    /// The first ID that is given twice. `Dictionary(uniqueKeysWithValues:)` traps on it.
    package static func firstRepeat<Item: Hashable>(_ items: [Item]) -> Item? {
        var seen: Set<Item> = []
        return items.first { !seen.insert($0).inserted }
    }

    /// A point of an envelope set (decision 0060): a timeline frame 0 or more and a gain in
    /// `Gain.range`. `Session` refuses a frame outside the clip.
    package static func envelopePoint(frame: Int, dB: Double) -> (frame: Frames, gain: Gain)? {
        guard frame >= 0, let gain = Gain(dB: dB) else { return nil }
        return (Frames(frame), gain)
    }

    /// The range of a range gain: `from` less than `to`, so the range has a frame.
    package static func gainRange(from: Int, to: Int) -> Range<Frames>? {
        from < to ? Frames(from)..<Frames(to) : nil
    }

    /// The target range of a Replace or a fill: `at` less than `until`, so an empty range never
    /// becomes an Insert or a fill of no clip.
    package static func targetRange(at: Int, until: Int) -> Range<Frames>? {
        at < until ? Frames(at)..<Frames(until) : nil
    }

    package static func edge(_ word: String) -> Fades.Edge? {
        switch word {
        case "start": .start
        case "end": .end
        default: nil
        }
    }

    /// The tracks of `--track`, or all tracks when there is none (a ripple scope).
    package static func tracks(_ ids: [String], of session: Session) -> [TrackID] {
        ids.isEmpty ? session.tracks.map(\.id) : ids.map { TrackID($0) }
    }

    /// The targets of a clip set paste: `onto`, or the source tracks of the lanes.
    package static func laneTargets(of excerpt: Excerpt, onto: [String]) -> [TrackID] {
        onto.isEmpty ? excerpt.lanes.map(\.source) : onto.map { TrackID($0) }
    }

    /// True when a paste from `source` into `target` needs `--onto` and has none: the source track
    /// IDs do not name tracks of another package (decision 0042). One package (one path, or one
    /// identity) needs none.
    package static func sourceNeedsOnto(source: URL, target: URL, onto: [String]) -> Bool {
        guard onto.isEmpty else { return false }
        let same =
            source.standardizedFileURL.resolvingSymlinksInPath() == target.standardizedFileURL.resolvingSymlinksInPath()
            || PackageID.same(PackageID(lockFileOf: source), PackageID(lockFileOf: target))
        return !same
    }

    /// The paste target for each source track: `onto` in order, or the sources when `onto` is
    /// empty. Nil when there is no source or the counts differ.
    package static func pasteTargets(sources: [String], onto: [String]) -> [String]? {
        guard !sources.isEmpty else { return nil }
        if onto.isEmpty { return sources }
        return onto.count == sources.count ? onto : nil
    }

    /// The range of an import in the made WAV (decision 0040): an offset in `0...Frames.limit`, and
    /// a length in `1...Frames.limit` or nil. The checks come before any `Frames` sum.
    package static func importRange(offset: Int, length: Int?) -> (offset: Frames, length: Frames?)? {
        let limit = Frames.limit.count
        guard (0...limit).contains(offset), (1...limit).contains(length ?? 1) else { return nil }
        return (Frames(offset), length.map { Frames($0) })
    }

    /// A fade edit gives the fade-in, the fade-out, or both.
    package static func fadeGiven(fadeIn: Int?, fadeOut: Int?) -> Bool { fadeIn != nil || fadeOut != nil }
}
