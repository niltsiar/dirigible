import DirigibleCore
import Foundation

/// The disk rule of a take (decision 0004): the watch of the free space and the record time.
extension Studio {
    /// Each check interval: stops the take when the free space is less than the WAV bytes of the take
    /// plus 1 GB. Before the stop, it ends the jobs of the other studios on that volume
    /// (`endOtherExports`) and checks again. A volume that gives no answer, as a pulled disk, stops
    /// nothing: it only clears `recordTimeLeft` until the next answer, and sets `savesNothing` at the
    /// second check in a row that finds `recordsNothing`. It also sets `recordTimeLeft` of the `channels`
    /// of the take for the window subtitle, and writes `disk threshold` once at each fall of the free
    /// space under a `diskThresholds` value.
    func watchDisk(channels: Int) -> Task<Void, Never> {
        let (lock, environment, writers) = (lock, environment, Array(writers.values))
        let rate = session.sampleRate
        return Task { [weak self] in
            // The thresholds that the free space of the last check was under.
            var under = 0
            // The checks in a row with no file. One alone can fall in a renewal of the lock.
            var unsaved = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: environment.diskCheckInterval)
                var wav: Int64 = 0
                for writer in writers { wav += writer.wavBytes }
                let answer = await freeBytes(of: lock, environment)
                // The stop cancels on the main actor, so a tick after it sets nothing.
                guard !Task.isCancelled else { return }
                // An answer alone opens no file, so it does not end the state.
                unsaved = self?.recordsNothing == true && (answer == nil || unsaved > 1) ? unsaved + 1 : 0
                self?.savesNothing = unsaved > 1
                guard let free = answer else {
                    self?.recordTimeLeft = nil
                    continue
                }
                let now = diskThresholds.count { free < $0 }
                for threshold in diskThresholds[min(under, now)..<now] {
                    environment.log.note(.disk, "threshold", ["below": .number(threshold), "free": .number(free)])
                }
                under = now
                self?.recordTimeLeft = DirigibleAudio.remainingRecordTime(
                    free: free, wav: wav, channels: channels, rate: rate)
                guard free < wav + diskMargin else { continue }
                // Capture comes first (decision 0019): the next check counts the space again.
                if await self?.endOtherExports(onVolumeOf: lock) == true { continue }
                // That call can take seconds, and a job that an earlier check gave up can end in it.
                guard let left = await freeBytes(of: lock, environment), left < wav + diskMargin else { continue }
                // The take can end during that call, and another take can record now.
                guard !Task.isCancelled else { return }
                environment.log.note(
                    .take, "stopped", ["cause": .text("diskLow"), "free": .number(free), "wav": .number(wav)])
                try? await self?.stop(.diskLow)
                return
            }
        }
    }

    /// No file gets the audio of the take: a track has a write error, each other track records no more,
    /// and the second copy of each track is stopped.
    private var recordsNothing: Bool {
        let ended: Set<LiveTrack.State> = [.writeFailed, .deviceLost, .notStarted]
        let copies = secondCopyTakes[generation].map { armed.count - $0.arms.stopped } ?? 0
        return copies == 0 && liveStates.values.contains(.writeFailed) && liveStates.values.allSatisfy(ended.contains)
    }

    /// The WAV bytes that the finalize of the pending take needs (`wavBytes(of:in:sampleRate:)`) and
    /// the free bytes of the volume now. Nil with no pending take.
    public func pendingSpace() async -> (needed: Int64, free: Int64)? {
        guard let take = pendingTake?.take else { return nil }
        return (
            await pendingWAVBytes(take: take, of: lock, sampleRate: session.sampleRate),
            await freeBytes(of: lock, environment) ?? 0
        )
    }

    /// The record time that the free space gives the armed tracks: 7 bytes for each sample and
    /// channel after 1 GB and the WAV bytes of a pending take (decision 0004). Nil when a track
    /// is not in the session or no track is armed. ponytail: the session rate for every track;
    /// a device at a higher rate uses its CAF bytes faster.
    public func remainingRecordTime(armed: [TrackID]) async -> Duration? {
        var channels = 0
        for id in armed {
            guard let track = session.track(id) else { return nil }
            channels += track.layout.channelCount
        }
        guard channels > 0 else { return nil }
        let free = await freeBytes(of: lock, environment) ?? 0
        var pending: Int64 = 0
        if let take = pendingTake?.take {
            pending = await pendingWAVBytes(take: take, of: lock, sampleRate: session.sampleRate)
        }
        return DirigibleAudio.remainingRecordTime(
            free: free, wav: pending, channels: channels, rate: session.sampleRate)
    }
}

/// The free bytes whose fall under each value writes one `disk threshold` line, from the highest.
let diskThresholds: [Int64] = [5_000_000_000, 2_000_000_000]

/// The record time that `free` bytes give `channels` channels at `rate`: 7 bytes for each sample
/// and channel (a CAF and its WAV) after 1 GB and the WAV bytes `wav` (decision 0004). Never
/// below 0.
public func remainingRecordTime(free: Int64, wav: Int64, channels: Int, rate: Int) -> Duration {
    let perSecond = Int64(channels * rate * 7)
    guard perSecond > 0 else { return .zero }
    return .seconds(Double(max(0, free - diskMargin - wav)) / Double(perSecond))
}
