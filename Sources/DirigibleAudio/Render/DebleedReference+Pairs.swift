import AVFoundation
import Accelerate
import DirigibleCore
import Foundation

extension DebleedReference {
    /// A segment pair (decision 0087 D4 step 2): a mic take file against a reference take file of
    /// its take, over the take time that both cover.
    struct Pair: Hashable, Sendable {
        enum Outcome: Hashable, Sendable {
            /// The reference moves by `lag` minus the 30 ms pre-span and is read at the drift fit
            /// `drift`, in lag frames per frame.
            case renders(lag: Frames, drift: Double)
            /// The reference has no speech in the pair.
            case noSpeech
            case noLag
            /// The pair has a lag, and the drift passes find no fit.
            case noDriftFit
        }

        let reference: FileID
        /// The frames of the mic take file.
        let span: Range<Int>
        let outcome: Outcome
    }

    /// The segment pairs of one mic take file, in take time order, and its stitched reference: in
    /// each pair that renders, the reference moved and read at its drift fit; silence elsewhere.
    /// Nil when no pair renders.
    struct Run {
        let mic: FileID
        let pairs: [Pair]
        let reference: BleedScratchFile?
    }

    /// Why no pair of `outcomes` renders: the drift refusal when a pair has a lag and no drift fit,
    /// else the no-bleed refusal. Nil when a pair renders.
    static func refusal(_ outcomes: [Pair.Outcome]) -> DebleedRefusal? {
        if outcomes.contains(where: { if case .renders = $0 { true } else { false } }) { return nil }
        return outcomes.contains(.noDriftFit) ? .noDriftFit : .noBleed
    }

    /// Why a clip that meets the pairs of `outcomes` keeps its file. Nil when a pair renders.
    static func skip(_ outcomes: [Pair.Outcome]) -> DebleedSkip? {
        refusal(outcomes).flatMap { DebleedSkip(.debleed($0)) }
    }

    /// The segment pairs of the mic take files of `clips` against the reference take files that
    /// `others` keeps, aligned before any canceller pass: the media check of each file, the speech
    /// check and the lag of every pair, the device rule over all lags, then the drift passes of each
    /// pair with a lag. The scratch files go to `scratch`. `progress` gets the part done, which
    /// counts a lag read and three drift passes for each pair frame; `isCancelled` is read before
    /// each lag cell, each block of a drift pass, and each block of `stitch`. `stepped` gets `.drift`
    /// before the first drift pass.
    func align(
        _ session: Session, map: TakeMap, clips: [ClipID], package: URL, scratch: URL,
        progress: (Double) -> Void = { _ in }, stepped: (DebleedStep) -> Void = { _ in },
        isCancelled: () -> Bool = { false }
    ) throws(ClipRenderError) -> [Run] {
        var mics: [(id: FileID, origin: TakeMap.Origin)] = []
        for id in clips {
            guard let (clip, _) = session.clip(id) else { throw .session(.unknownClip(id)) }
            let root = session.root(of: clip.file).file
            guard let origin = map.origins[root] else { throw .debleed(.noTakeTime(clip: id)) }
            if !mics.contains(where: { $0.id == root }) { mics.append((root, origin)) }
        }
        mics.sort { ($0.origin.take, $0.origin.frame) < ($1.origin.take, $1.origin.frame) }
        // A stored level can name a take file of its own microphone.
        let files = Self.others(self.files, than: mics.map { ($0.id, $0.origin.take) })
        let reads = try Self.open(mics.map(\.id) + files.map(\.id), session, package: package)
        var found: [(mic: FileID, reference: TakeFile, span: Range<Int>, start: Int, lag: BleedLag.Outcome?)] = []
        for mic in mics {
            for reference in files
            where reference.origin.take == mic.origin.take && !Self.sameRecording(mic.id, reference.id) {
                let first = max(mic.origin.frame, reference.origin.frame)
                let end = min(
                    mic.origin.frame + reads[mic.id]!.length, reference.origin.frame + reads[reference.id]!.length)
                // Two take files of one take with a device change between them can have no common frame.
                guard first < end else { continue }
                let take = first..<end
                let span = take.lowerBound - mic.origin.frame..<take.upperBound - mic.origin.frame
                found.append((mic.id, reference, span, take.lowerBound - reference.origin.frame, nil))
            }
        }
        let total = Double(4 * max(1, found.reduce(0) { $0 + $1.span.count }))
        var (done, stopped) = (0, false)
        // `stopped` holds the stop, because the passes end at a false of their step with no error.
        func step(_ frames: Int) -> Bool {
            progress(Double(done + frames) / total)
            stopped = isCancelled()
            return !stopped
        }
        var anchors = [Int](repeating: 0, count: found.count)
        for index in found.indices {
            let (micFile, pair) = (reads[found[index].mic]!, found[index])
            let cells = try Self.mapped(of: micFile) { () throws(POSIXError) in
                try BleedLag.cells(
                    mic: BleedTakeSpan(file: micFile, start: pair.span.lowerBound, frames: pair.span.count),
                    reference: BleedTakeSpan(
                        file: reads[pair.reference.id]!, start: pair.start, frames: pair.span.count),
                    sampleRate: session.sampleRate, kind: pair.reference.kind, step: step)
            }
            guard !stopped else { throw .cancelled }
            found[index].lag =
                cells.allSatisfy { $0 == .noSpeech }
                ? nil : BleedLag.pairLag(cells, sampleRate: session.sampleRate, kind: pair.reference.kind)
            if case .lag(let lag)? = found[index].lag {
                anchors[index] = BleedLag.anchor(
                    of: lag, in: cells, frames: pair.span.count, sampleRate: session.sampleRate)
            }
            done += pair.span.count
        }
        try check(found.compactMap(\.lag))
        stepped(.drift)
        var runs: [Run] = []
        for mic in mics {
            var pairs: [Pair] = []
            var sources: [Int: any BleedBlockSource] = [:]
            var resampled: [BleedScratchFile] = []
            for (index, pair) in found.enumerated() where pair.mic == mic.id {
                let outcome: Pair.Outcome
                switch pair.lag {
                case nil: outcome = .noSpeech
                case .noLag?, .deviceLead?: outcome = .noLag
                case .lag(let lag)?:
                    let shift = lag.count - session.sampleRate * 30 / 1000
                    let aligned = BleedTakeSpan(
                        file: reads[pair.reference.id]!, start: pair.start - shift, frames: pair.span.count)
                    let micSpan = BleedTakeSpan(
                        file: reads[mic.id]!, start: pair.span.lowerBound, frames: pair.span.count)
                    let fit = try Self.drift(
                        mic: micSpan, reference: aligned, anchor: anchors[index], sampleRate: session.sampleRate,
                        scratch: scratch
                    ) { pass, frames in step(pass * pair.span.count + frames) }
                    if let fit {
                        outcome = .renders(lag: lag, drift: fit.drift)
                        sources[pairs.count] = fit.file ?? aligned
                        if let file = fit.file { resampled.append(file) }
                    } else {
                        outcome = .noDriftFit
                    }
                }
                pairs.append(Pair(reference: pair.reference.id, span: pair.span, outcome: outcome))
                done += 3 * pair.span.count
            }
            let reference =
                sources.isEmpty
                ? nil
                : try Self.stitch(
                    pairs, sources: sources, frames: reads[mic.id]!.length, scratch: scratch, isCancelled: isCancelled)
            if let code = resampled.lazy.compactMap(\.readFault).first {
                throw .sourceUnreadable(file: scratch.lastPathComponent, errno: code)
            }
            runs.append(Run(mic: mic.id, pairs: pairs, reference: reference))
        }
        if let file = reads.values.first(where: { $0.readFault }) {
            throw .sourceUnreadable(file: file.path, errno: EIO)
        }
        if let refusal = Self.refusal(runs.flatMap { $0.pairs.map(\.outcome) }) { throw .debleed(refusal) }
        return runs
    }

    /// Refuses the first file that a debleed level of `debleed` on `clips` reads and that is not on this
    /// Mac (decision 0087 D12): the file of each clip, its take file, and each reference take file that
    /// `others` keeps, as `align` opens them. A read of such a file waits for its download, and no
    /// cancel ends that wait, so the caller checks before the first read of audio. The check itself
    /// reads the take anchors, small files that the app reads at each open.
    static func checkDownloaded(
        _ clips: [ClipID], _ debleed: Debleed, of session: Session, in package: URL, isDownloaded: (URL) -> Bool
    ) throws(ClipRenderError) {
        let map = TakeMap.of(session, anchors: TakeAnchors.result(package)).map
        let placed = clips.compactMap { session.clip($0)?.clip.file }
        let roots = placed.map { session.root(of: $0).file }
        let mics = roots.compactMap { root in map.origins[root].map { (id: root, take: $0.take) } }
        let references = others(stored(debleed, session, map: map).files, than: mics).map(\.id)
        for file in (placed + roots + references).compactMap({ session.files[$0] }) {
            let url = package.appending(path: poolFileName(file, in: package).name)
            guard isDownloaded(url) else { throw .notDownloaded(file: file.path) }
        }
    }

    /// The take file of each ID, refused with its fault when it is not whole. With `channel`, each
    /// read gives that channel, else the mean of the channels.
    static func open(
        _ ids: [FileID], _ session: Session, package: URL, channel: Int? = nil
    ) throws(ClipRenderError) -> [FileID: BleedTakeFile] {
        var reads: [FileID: BleedTakeFile] = [:]
        let clips = package.appending(path: clipsFolderName)
        for id in ids where reads[id] == nil {
            guard let file = session.files[id] else { throw .session(.unknownFile(id)) }
            let opened: OpenedMedia
            do throws(POSIXError) {
                opened = try openMedia(file, in: clips, rate: session.sampleRate)
            } catch {
                throw .sourceUnreadable(file: file.path, errno: error.code.rawValue)
            }
            if let fault = opened.fault { throw .debleed(.media(file: id, fault: fault)) }
            guard let audio = opened.file else { throw .debleed(.media(file: id, fault: .unreadable)) }
            reads[id] = BleedTakeFile(audio, path: file.path, length: file.length.count, channel: channel)
        }
        return reads
    }

    /// `body`, with a thrown POSIX error as a read fault of `file`.
    private static func mapped<T>(of file: BleedTakeFile, _ body: () throws(POSIXError) -> T) throws(ClipRenderError)
        -> T
    {
        do throws(POSIXError) { return try body() } catch {
            throw .sourceUnreadable(file: file.path, errno: error.code.rawValue)
        }
    }

    /// The drift loop of a pair (R4) on its aligned reference: the fit, and the reference resampled
    /// at it (nil for a fit of 0). Nil for a drift finding. The resample keeps the reference at
    /// `anchor`, the pair frame where the aligned lag holds, so the lag stays in the filter span
    /// over the whole pair. `step` gets the pass and its frames done before each block, and a
    /// false cancels the loop.
    private static func drift(
        mic: BleedTakeSpan, reference: BleedTakeSpan, anchor: Int, sampleRate: Int, scratch: URL,
        step: (_ pass: Int, _ frames: Int) -> Bool
    ) throws(ClipRenderError) -> (drift: Double, file: BleedScratchFile?)? {
        let parameters = BleedCanceller.Parameters(sampleRate: sampleRate)
        var resampled: [Double: BleedScratchFile] = [:]
        var (pass, stopped) = (0, false)
        let outcome = try BleedDrift.settle(frames: mic.frames, sampleRate: sampleRate) {
            fit throws(ClipRenderError) in
            defer { pass += 1 }
            func check(_ frames: Int) -> Bool {
                stopped = !step(pass, frames)
                return !stopped
            }
            var measured: BleedDrift.Measure?
            do throws(BleedScratchFault) {
                if fit == 0 {
                    measured = try BleedDrift.measure(
                        mic: mic, reference: reference, parameters: parameters, scratch: scratch, step: check)
                } else {
                    // Output frame k reads the reference at anchor + (k - anchor)(1 - fit). The read
                    // goes past the pair end, so a lag that shrinks leaves no silence at the end.
                    let source = BleedTakeSpan(
                        file: reference.file, start: reference.start + Int((Double(anchor) * fit).rounded()),
                        frames: reference.frames + Int((Double(reference.frames) * max(0, -fit)).rounded(.up)) + 1)
                    // The resample reports the start of its pass, so the progress does not go back.
                    let file = try BleedDrift.resample(
                        source, sampleRate: sampleRate, drift: fit, scratch: scratch, step: { _ in check(0) })
                    resampled[fit] = file
                    if !stopped {
                        measured = try BleedDrift.measure(
                            mic: mic, reference: file, parameters: parameters, scratch: scratch, step: check)
                    }
                }
            } catch {
                throw scratchError(error, scratch)
            }
            guard !stopped, let measured else { throw .cancelled }
            return measured
        }
        if let code = resampled.values.lazy.compactMap(\.readFault).first {
            throw .sourceUnreadable(file: scratch.lastPathComponent, errno: code)
        }
        guard case .fit(let fit) = outcome else { return nil }
        return (fit, resampled[fit])
    }

    /// The stitched reference of a mic take file of `frames`: the source of each pair that renders
    /// over its span, and silence elsewhere. Of two pairs that cover one frame, the first one gives it.
    /// `isCancelled` is read before each block, and a true throws `.cancelled`.
    static func stitch(
        _ pairs: [Pair], sources: [Int: any BleedBlockSource], frames: Int, scratch: URL, isCancelled: () -> Bool
    ) throws(ClipRenderError) -> BleedScratchFile {
        let block = 65_536
        var buffer = [Float](repeating: 0, count: block)
        var stopped = false
        func goesOn() -> Bool {
            stopped = stopped || isCancelled()
            return !stopped
        }
        do throws(BleedScratchFault) {
            let file = try BleedScratchFile(in: scratch)
            let silence = [Float](repeating: 0, count: block)
            func silent(to end: Int) throws(BleedScratchFault) {
                while file.frames < end && goesOn() {
                    let count = min(block, end - file.frames)
                    try silence.withUnsafeBufferPointer { silence throws(BleedScratchFault) in
                        try file.append(UnsafeBufferPointer(rebasing: silence[0..<count]))
                    }
                }
            }
            for (index, pair) in pairs.enumerated().sorted(by: {
                $0.element.span.lowerBound < $1.element.span.lowerBound
            }) {
                guard let source = sources[index], pair.span.upperBound > file.frames else { continue }
                try silent(to: pair.span.lowerBound)
                while file.frames < pair.span.upperBound && goesOn() {
                    let first = file.frames - pair.span.lowerBound
                    let count = min(block, pair.span.upperBound - file.frames)
                    try buffer.withUnsafeMutableBufferPointer { buffer throws(BleedScratchFault) in
                        source.read(first..<first + count, into: buffer)
                        try file.append(UnsafeBufferPointer(rebasing: buffer[0..<count]))
                    }
                }
            }
            try silent(to: frames)
            if !stopped { return file }
        } catch {
            throw scratchError(error, scratch)
        }
        throw .cancelled
    }

    static func scratchError(_ fault: BleedScratchFault, _ scratch: URL) -> ClipRenderError {
        switch fault {
        case .openFailed(let code), .writeFailed(let code): .write(file: scratch.lastPathComponent, errno: code)
        case .readFailed(let code): .sourceUnreadable(file: scratch.lastPathComponent, errno: code)
        }
    }
}

/// A take file read as the mean of its channels (decision 0087 D11), or as one channel, for the
/// bleed passes. A frame outside the file reads as 0. A read that fails gives 0s and sets
/// `readFault`, which the owner checks after the passes.
final class BleedTakeFile {
    let path: String
    let length: Int
    private(set) var readFault = false
    private let file: AVAudioFile
    private let buffer: AVAudioPCMBuffer
    private let channel: Int?
    private static let capacity = 65_536

    init(_ file: AVAudioFile, path: String, length: Int, channel: Int? = nil) {
        guard
            let buffer = AVAudioPCMBuffer(
                pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(Self.capacity))
        else { preconditionFailure("the processing format of an open file makes a buffer") }
        (self.file, self.path, self.length, self.buffer, self.channel) = (file, path, length, buffer, channel)
    }

    /// Writes file frames `range` to the start of `target`.
    func read(_ range: Range<Int>, into target: UnsafeMutableBufferPointer<Float>) {
        UnsafeMutableBufferPointer(rebasing: target[0..<range.count]).update(repeating: 0)
        var frame = max(0, range.lowerBound)
        let end = min(length, range.upperBound)
        let channels = channel.map { $0..<$0 + 1 } ?? 0..<Int(file.processingFormat.channelCount)
        var scale = 1 / Float(channels.count)
        // A read can give fewer frames than it asks for; a read of none is a fault.
        while frame < end {
            file.framePosition = AVAudioFramePosition(frame)
            do {
                try file.read(into: buffer, frameCount: AVAudioFrameCount(min(Self.capacity, end - frame)))
            } catch {
                readFault = true
                return
            }
            let count = Int(buffer.frameLength)
            guard count > 0, let data = buffer.floatChannelData else {
                readFault = true
                return
            }
            let out = target.baseAddress! + frame - range.lowerBound
            for channel in channels {
                vDSP_vsma(data[channel], 1, &scale, out, 1, out, 1, vDSP_Length(count))
            }
            frame += count
        }
    }
}

/// `frames` frames of a take file from file frame `start`, which can be under 0 or past the end.
struct BleedTakeSpan: BleedBlockSource {
    let file: BleedTakeFile
    let start: Int
    let frames: Int

    func read(_ range: Range<Int>, into buffer: UnsafeMutableBufferPointer<Float>) {
        file.read(start + range.lowerBound..<start + range.upperBound, into: buffer)
    }
}
