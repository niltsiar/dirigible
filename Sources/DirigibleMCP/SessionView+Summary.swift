import DirigibleAudio
import DirigibleCore
import Foundation

/// The text summary of `info`: one line for the session, the `archive:` line of an archived session
/// (decision 0072), then one line for each object, with an `eq` line under each track whose EQ is
/// not flat (decision 0083), a `deess` line under each track whose de-ess is not off (decision
/// 0086), a `gate` line under each track whose noise gate is not off (decision 0088), a
/// `compressor` line under each track whose compressor is not off (decision 0084), and a
/// `pan` line under each track that is not at the center, as `pan L 30`
/// (decision 0085), then the sync line of each take with audio, the line of each anchor fault
/// (decision 0061), and the `raw` line of each segment that has its CAF (decision 0071).
package func summary(
    of session: Session, name: String, media: [FileID: MediaFault], takeMap: TakeMapRead,
    raw: [SegmentName: RawVerdict], archive: ArchiveState?
) -> String {
    var lines = ["\(name): \(session.sampleRate) Hz"]
    if let archive { lines.append(archive.text) }
    for track in session.tracks {
        var line = "track \(track.id) \(quoted(track.name)) \(track.layout.rawValue) \(track.gain)"
        switch track.route {
        case nil: break
        case .device(let uid, let channels):
            line += " route \(quoted(uid)) \(channels.numbers.map(String.init).joined(separator: ","))"
        case .app(let bundleID): line += " route app \(quoted(bundleID))"
        }
        if track.isMuted { line += " muted" }
        if track.isSoloed { line += " soloed" }
        if track.isFollowTrack { line += " follow" }
        if let role = track.role { line += " role \(role.rawValue)" }
        if let match = track.match { line += " \(match.text)" }
        lines.append(line)
        if track.eq != .flat { lines.append("  eq \(track.eq.text)") }
        if track.deess != .off {
            let limit = cornerLimit(rate: session.sampleRate)
            let inactive =
                track.deess.isInactive(sampleRate: session.sampleRate)
                ? ", inactive: "
                    + (limit >= DeEss.hertzRange.lowerBound
                        ? "the session rate takes \(limit) Hz at most" : DeEssWork.lowestRateText) : ""
            lines.append("  deess \(track.deess.text)\(inactive)")
        }
        if track.noiseGate != .off { lines.append("  gate \(track.noiseGate.text)") }
        if track.compressor != .off { lines.append("  compressor \(track.compressor.text)") }
        if track.pan != .center {
            lines.append("  pan \(track.pan.position < 0 ? "L" : "R") \(abs(track.pan.position))")
        }
        for clip in track.clips {
            lines.append(
                "  clip \(clip.id) file \(clip.file) start \(clip.start) offset \(clip.offset) length \(clip.length) "
                    + "\(clip.gain)"
                    + (clip.fades == .zero ? "" : " fade in \(clip.fades.fadeIn), out \(clip.fades.fadeOut)")
                    + (clip.crossfades.start == .zero ? "" : " crossfade in \(clip.crossfades.start)")
                    + (clip.crossfades.end == .zero ? "" : " crossfade out \(clip.crossfades.end)")
                    + envelopeText(of: clip) + (clip.rideSummary.map { " \($0.text)" } ?? ""))
        }
    }
    for file in session.sortedFiles {
        let capture = file.capture.map { " capture \($0)" } ?? ""
        let state = media[file.id].map { " media \($0.word)" + ($0.length.map { " \($0)" } ?? "") } ?? ""
        lines.append(
            "file \(file.id) \(quoted(file.path)) \(file.layout.rawValue) length \(file.length)\(capture)"
                + "\(originText(of: file))\(driftText(of: file))\(state)")
    }
    for capture in session.sortedCaptures {
        var line =
            "capture \(capture.id) \(quoted(capture.deviceName)) device \(quoted(capture.deviceUID)) "
            + "host time \(capture.hostTimeNanos) sample time \(capture.sampleTime) "
            + "rate \(capture.nominalSampleRate) measured \(capture.measuredSampleRate) latency \(capture.latency)"
        if let rate = capture.resampledFromRate { line += " resampled from \(rate)" }
        if !capture.driftCorrected { line += " drift not corrected" }
        lines.append(line)
    }
    for marker in session.sortedMarkers {
        var line = "marker \(marker.id) \(quoted(marker.name)) \(marker.kind.rawValue) at \(marker.position)"
        if let url = marker.url { line += " url \(quoted(url.text))" }
        if let image = marker.image { line += " image \(quoted(image.path))" }
        lines.append(line)
    }
    for preset in session.exportPresets.map(SessionView.PresetView.init) {
        var line = "preset \(quoted(preset.name)) format \(preset.format)"
        if let bits = preset.bits { line += " bits \(bits)" }
        if let bitRate = preset.bitRate { line += " bitrate \(bitRate)" }
        line += " channels \(preset.channels) rate \(preset.rate)"
        if let loudness = preset.loudness { line += " loudness \(loudness)" }
        lines.append(line)
    }
    if let recording = session.recording {
        let armed = recording.armedTracks.map(\.rawValue).joined(separator: ",")
        let preRoll = recording.isPreRoll ? " pre-roll" : ""
        let range = recording.range.map { " range end \($0.end) \($0.length.rawValue)" } ?? ""
        lines.append(
            "recording take \(recording.take) at \(recording.playheadFrame) "
                + "host time \(recording.takeStartHostTimeNanos) armed \(armed)\(preRoll)\(range)")
    }
    lines += TakeWork.syncLines(takeMap.map.sync, sampleRate: session.sampleRate)
    lines += takeMap.faults.map { TakeWork.faultLine($0.error) }
    lines += raw.sorted { $0.key < $1.key }.map { "raw \($0.key.stem) kept: \($0.value.keptReason)" }
    return lines.map { $0 + "\n" }.joined()
}

/// The gain points of a clip in the `info` text: the points inside the clip window as
/// `<timeline frame>:<dB>`, as `clip envelope` takes them, the count of the points outside it, and
/// with a point outside, the gain at the first and the last frame of the window.
private func envelopeText(of clip: Clip) -> String {
    let inside = clip.pointsInWindow
    let outside = clip.envelope.points.count - inside.count
    var parts = inside.isEmpty ? [] : [" envelope " + inside.map { "\($0.frame):\($0.gain.dB)" }.joined(separator: " ")]
    if outside > 0 {
        parts.append("\(inside.isEmpty ? " " : ", ")\(outside) \(outside == 1 ? "point" : "points") outside the clip")
        let edges = clip.windowEdges
        parts.append(", window edges \(edges.first.frame):\(edges.first.dB) \(edges.last.frame):\(edges.last.dB)")
    }
    return parts.joined()
}

/// Quotes and escapes free text, so a quote or a space in a name keeps one line readable.
private func quoted(_ text: String) -> String { String(reflecting: text) }

extension SessionView {
    /// The compressor of a track: nil when off. `bypassed` is left out when false.
    struct CompressorView: Encodable {
        let amount: Int
        let bypassed: Bool?

        init?(_ compressor: TrackCompressor) {
            guard let amount = compressor.amount else { return nil }
            (self.amount, bypassed) = (amount.value, compressor.isBypassed ? true : nil)
        }
    }

    /// The noise gate of a track: nil when off. `bypassed` is left out when false.
    struct NoiseGateView: Encodable {
        let threshold: Int
        let range: Int
        let bypassed: Bool?

        init?(_ gate: TrackNoiseGate) {
            guard let value = gate.value else { return nil }
            (threshold, range, bypassed) = (value.threshold, value.range, gate.isBypassed ? true : nil)
        }
    }

    /// The de-ess of a track: nil when off. `bypassed` and `inactive` (over the limit of the session
    /// rate, so the mix plays no de-ess) are left out when false.
    struct DeEssView: Encodable {
        let hz: Int
        let decibels: Int
        let bypassed: Bool?
        let inactive: Bool?

        init?(_ deess: TrackDeEss, sampleRate: Int) {
            guard let value = deess.value else { return nil }
            (hz, decibels, bypassed) = (value.hertz, value.decibels, deess.isBypassed ? true : nil)
            inactive = deess.isInactive(sampleRate: sampleRate) ? true : nil
        }
    }
}
