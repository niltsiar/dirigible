import AVFoundation
import DirigibleCore
import os

/// How `autoLevel` measures a set of clips.
public enum LevelMode: Sendable {
    /// Each clip gets the target alone.
    case eachClip
    /// The clips of one track get one delta, so the gain differences between them stay, unless a
    /// gain reaches the ±20 dB limit.
    case equallyPerTrack
}

/// The result of `autoLevel` for one clip.
public enum ClipLevel: Hashable, Sendable {
    /// The reading that Auto Level levelled and the gain of the returned session. A change under
    /// `levelTolerance` keeps the old gain, so this gain is then the old gain.
    case leveled(LUFS, Gain)
    /// No block passes the gates. The clip keeps its gain.
    case noMeasurement
    /// The file is missing or does not read. The clip keeps its gain.
    case unreadable
}

/// The counts of one Auto Level (decision 0031): the clips whose gain changed, the leveled clips
/// at the ±20 dB limit (changed or not), and the clips with no measurement or no readable file.
public struct LevelReport: Hashable, Sendable {
    public private(set) var changed = 0
    public private(set) var atLimit = 0
    public private(set) var unmeasured = 0

    /// Counts the `levels` of `autoLevel` against the gains of `before`.
    public init(_ levels: [ClipID: ClipLevel], before: Session) {
        for (clip, level) in levels {
            guard case .leveled(_, let gain) = level else {
                unmeasured += 1
                continue
            }
            if gain != before.clip(clip)?.clip.gain { changed += 1 }
            // The tolerance can keep an old gain a little under the clamp.
            if abs(gain.dB) >= Gain.levelLimit - levelTolerance { atLimit += 1 }
        }
    }

    /// True when no clip changed, none is at the limit, and each has a measurement: each clip
    /// already has its Auto Level gain.
    public var isEmpty: Bool { changed == 0 && atLimit == 0 && unmeasured == 0 }

    init(changed: Int, atLimit: Int, unmeasured: Int) {
        (self.changed, self.atLimit, self.unmeasured) = (changed, atLimit, unmeasured)
    }
}

/// The target loudness of a track layout (decision 0008).
func clipTarget(_ layout: ChannelLayout) -> Double { LoudnessTarget.podcast.integrated(for: layout).value }

/// A new gain nearer than this to the old gain keeps the old gain, so a second level of the same
/// clips changes nothing.
let levelTolerance = 0.05

/// Gives each clip of `clips` the gain `clipTarget - measured`, clamped to ±20 dB (decisions
/// 0008 and 0031). A clip keeps its gain when the new gain differs by less than
/// `levelTolerance` dB. It ignores an ID that is not in `session`. It measures each clip with its
/// ride, with and without its envelope, and levels the louder reading, so a duck never raises the
/// gain.
/// - `.eachClip` levels the reading of each clip without its gain.
/// - `.equallyPerTrack` adds its gain to the reading of each clip, joins the blocks of the clips of
///   one track, and adds one delta to the gain of each measured clip of that track. `targets` gives
///   the target of a track in LUFS in place of `clipTarget`.
/// A clip with no measurement, a missing file, or a read fault keeps its gain. It never throws.
/// It reads the files of all clips in parallel and blocks until the end, so never call it on the
/// main actor or on a real-time thread.
///
/// `progress` gets the frames done over the frames of all clips (decision 0049). It runs on the
/// threads of the clips, after the lock opens, so a value can come after a larger one: the caller
/// keeps the largest. Each iteration reads `isCancelled` first, and `clipReadings` reads
/// it before each block. A cancel leaves the other clips unmeasured, so the result is not a level:
/// the caller reads its flag again after the return and keeps nothing.
public func autoLevel(
    _ clips: Set<ClipID>, _ mode: LevelMode, targets: [TrackID: Double] = [:], of session: Session, in package: URL,
    progress: @escaping @Sendable (Double) -> Void = { _ in }, isCancelled: @escaping @Sendable () -> Bool = { false }
) -> (session: Session, levels: [ClipID: ClipLevel]) {
    let found = session.tracks.flatMap { track in
        track.clips.filter { clips.contains($0.id) }.map { (clip: $0, track: track) }
    }
    let total = Double(max(1, found.reduce(0) { $0 + $1.clip.length.count }))
    // No entry: the file is missing or does not read. A short file measures the frames it has.
    let state = OSAllocatedUnfairLock(initialState: (measured: [ClipID: Loudness](), done: 0))
    DispatchQueue.concurrentPerform(iterations: found.count) { index in
        guard !isCancelled() else { return }
        let clip = found[index].clip
        var counted = 0
        let step = { (frames: Int) in
            let delta = frames - counted
            counted = frames
            // The report can write to stdout, so it runs after the lock opens.
            let done = state.withLock { state in
                state.done += delta
                return state.done
            }
            progress(Double(done) / total)
        }
        // A throw is a cancel or no free descriptor: the clip has no entry and no more progress.
        guard
            let (heard, ridden, fault) = try? clipReadings(
                clip, in: session, package: package, progress: step, isCancelled: isCancelled)
        else { return }
        if fault != .missing, fault != .unreadable {
            let value = louder(heard, ridden)
            let loudness = mode == .eachClip ? value : value.withGain(clip.gain)
            state.withLock { $0.measured[clip.id] = loudness }
        }
        // A missing, short, or unreadable file counts its whole length as done.
        step(clip.length.count)
    }
    let results = state.withLock { $0.measured }

    var gains: [ClipID: Gain] = [:]
    var levels: [ClipID: ClipLevel] = [:]
    let groups =
        mode == .eachClip ? found.map { [$0] } : Dictionary(grouping: found, by: \.track.id).values.map { $0 }
    for group in groups {
        let readable = group.filter { results[$0.clip.id] != nil }
        for item in group where results[item.clip.id] == nil { levels[item.clip.id] = .unreadable }
        let union = Loudness(union: readable.compactMap { results[$0.clip.id] })
        guard let integrated = union.integrated else {
            for item in readable { levels[item.clip.id] = .noMeasurement }
            continue
        }
        let track = group[0].track
        let delta = (targets[track.id] ?? clipTarget(track.layout)) - integrated.value
        for item in readable {
            let base = mode == .eachClip ? 0 : item.clip.gain.dB
            // Nil only for a value that is not finite: the clamp keeps it in `Gain.range`.
            guard results[item.clip.id]?.integrated != nil,
                var gain = Gain(dB: min(max(base + delta, -Gain.levelLimit), Gain.levelLimit))
            else {
                levels[item.clip.id] = .noMeasurement
                continue
            }
            if abs(gain.dB - item.clip.gain.dB) < levelTolerance { gain = item.clip.gain }
            gains[item.clip.id] = gain
            levels[item.clip.id] = .leveled(integrated, gain)
        }
    }
    var leveled = session
    // Each clip is in `session`, so the edit cannot throw.
    try? leveled.setGains(gains)
    return (leveled, levels)
}

/// The two readings of `clip` without the clip gain, from one read of its frames, with the faults
/// of `clipLoudness`: heard has the envelope and the ride, ridden has the ride and no envelope.
/// With no envelope point, one meter gives both.
private func clipReadings(
    _ clip: Clip, in session: Session, package: URL, progress: (Int) -> Void, isCancelled: () -> Bool
) throws(POSIXError) -> (heard: Loudness, ridden: Loudness, fault: MediaFault?) {
    let heard = [clip.envelope, clip.ride]
    let (meters, fault) = try meterRead(
        clip.file, frames: clip.offset..<(clip.offset + clip.length), in: session, package: package, keepsSteps: false,
        layers: clip.envelope.isEmpty ? [heard] : [heard, [clip.ride]], progress: progress,
        isCancelled: isCancelled
    ) { try $0.read(into: $1, frameCount: $2) }
    let readings = meters?.map { $0.result() } ?? []
    let first = readings.first ?? Loudness(blocks: [])
    return (first, readings.last ?? first, fault)
}

/// The reading with the louder gated value. A reading with no gated block loses; `a` wins a tie.
private func louder(_ a: Loudness, _ b: Loudness) -> Loudness {
    guard let bValue = b.integrated else { return a }
    guard let aValue = a.integrated else { return b }
    return bValue > aValue ? b : a
}
