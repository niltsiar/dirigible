import AVFoundation
import DirigibleCore
import Foundation

/// The gate verdict of one segment that has its CAF (decision 0071). The text of `info` and
/// `session_info` comes from it.
public enum RawVerdict: Hashable, Sendable {
    /// The segment is in the pending take.
    case pendingTake
    /// No clip of a track or of a reading uses a pool file `<stem>.wav` that refers to the capture.
    case notPlaced
    /// Every clause holds. A CAF that stays waits for the next sweep.
    case removable
    /// G1: the WAV frames on disk do not match the pool file length or the CAF frames, or the CAF
    /// or the WAV does not open.
    case frames
    /// G2: `driftCorrected` is false, the sidecar does not read or has no usable fit, or the rate
    /// choice of the sidecar is not the `resampledFromRate` of the capture.
    case rateChoice
    /// G3: the largest WAV error against the host clock over the checkpoints, in seconds, is over
    /// 1 ms.
    case alignment(Double)
    /// Every clause holds, but the WAV of a build before the clip gain saturated where the CAF
    /// is over full scale, so only the CAF holds those samples (a saturated record in the sidecar).
    case saturated
    /// Every clause holds, but the conversion gain is over 24 dB. The 24-bit steps of the WAV are
    /// then too coarse for the quiet audio of the take, which only the CAF holds in full.
    case coarse
    /// The clip file is the FLAC of an archived pool WAV (decision 0072). The gate reads no FLAC,
    /// so the CAF stays until an unarchive writes a WAV that it can check.
    case archived
}

/// The gate of decision 0071 for one placed segment. `cafFrames` and `wavFrames` are the frame
/// counts on disk; `file` and `capture` are the pool file and the capture of the session.
func rawVerdict(
    sidecar: Sidecar, cafFrames: Int, wavFrames: Int, file: AudioFile, capture: Capture, sessionRate: Int
) -> RawVerdict {
    let header = sidecar.header
    let choice = RateChoice(header: header, checkpoints: sidecar.checkpoints, frames: cafFrames)
    let rate = Double(sessionRate)
    let resampled = choice.source == rate ? nil : choice.source
    // A trusted fit has 2 or more checkpoints, so G3 below never passes on no checkpoints.
    guard capture.driftCorrected, choice.driftCorrected, capture.resampledFromRate == resampled else {
        return .rateChoice
    }
    let expected = Double(cafFrames) * rate / choice.source
    let lengthMatches = resampled == nil ? wavFrames == cafFrames : abs(Double(wavFrames) - expected) < 1
    guard wavFrames == file.length.count, lengthMatches else { return .frames }
    let error = sidecar.checkpoints.reduce(0.0) { worst, checkpoint in
        let host = Double(nanos(from: header.firstHostTimeNanos, to: checkpoint.hostTimeNanos)) / 1e9
        return max(worst, abs(Double(checkpoint.fileFrame) / choice.source - host))
    }
    guard error <= 1e-3 else { return .alignment(error) }
    // At 24 dB, one step of the 24-bit WAV plays at about -114 dBFS.
    if let gain = sidecar.finalized?.conversionGain, gain.dB > 24 { return .coarse }
    return .removable
}

/// The verdict of each segment whose CAF is in `Capture/`. A segment is placed when it is not in
/// the pending take, its pool file has the path `<stem>.wav` and refers to its capture, and a clip
/// of a track or of a reading (decision 0090) uses that pool file; only a placed segment gets the
/// gate. It reads file headers and sidecars and writes nothing, so call it off the main actor.
public func rawCaptures(of session: Session, in package: URL) -> [SegmentName: RawVerdict] {
    var verdicts: [SegmentName: RawVerdict] = [:]
    for name in (try? captureSegments(in: package)) ?? [] {
        verdicts[name] = verdict(of: name, session: session, in: package)
    }
    return verdicts
}

/// The verdict of one segment of `rawCaptures`.
func verdict(of name: SegmentName, session: Session, in package: URL) -> RawVerdict {
    guard name.take != session.recording?.take else { return .pendingTake }
    guard let file = session.files[FileID(name.stem)], file.path == "\(name.stem).wav",
        file.capture == CaptureID(name.stem),
        session.tracks.contains(where: { $0.clips.contains { $0.file == file.id } })
            || session.passages.contains(where: { passage in
                passage.readings.contains { $0.clips.contains { $0.file == file.id } }
            })
    else { return .notPlaced }
    return rawVerdict(of: name, file: file, session: session, in: package)
}

/// `.archived` while `poolFileName` gives the FLAC, also after a WAV open that fails because a job
/// of another process archived the file in between. It opens no FLAC.
private func rawVerdict(of name: SegmentName, file: AudioFile, session: Session, in package: URL) -> RawVerdict {
    let clip = poolFileName(file, in: package)
    guard clip.form == .pool else { return .archived }
    guard let capture = session.captures[CaptureID(name.stem)],
        let data = try? readPackageFile("\(captureFolderName)/\(name.sidecarName)", in: package),
        let sidecar = try? Sidecar.decode(data)
    else { return .rateChoice }
    guard let caf = try? AVAudioFile(forReading: package.appending(path: "\(captureFolderName)/\(name.cafName)")),
        let wav = try? AVAudioFile(forReading: package.appending(path: clip.name))
    else { return poolFileName(file, in: package).form == .flac ? .archived : .frames }
    let verdict = rawVerdict(
        sidecar: sidecar, cafFrames: Int(caf.length), wavFrames: Int(wav.length), file: file, capture: capture,
        sessionRate: session.sampleRate)
    let saturated = sidecar.finalized == nil && sidecar.saturatedFrames == caf.length
    return verdict == .removable && saturated ? .saturated : verdict
}
