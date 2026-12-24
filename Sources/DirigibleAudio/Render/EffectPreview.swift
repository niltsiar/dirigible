import AVFoundation
import DirigibleCore
import Foundation
import os

/// Loops the preview of a clip render (decision 0054): one `AVAudioEngine` with one
/// `AVAudioPlayerNode`, on the system default output or in offline manual rendering. Only a test
/// pulls the offline engine: with the paced output, the loop plays no frame and opens no device.
/// An actor, so the engine work never runs on the main actor. The node plays the window
/// with `.loops`. When a new window is ready, the node stops and plays it from its first frame in
/// one turn of the actor, so the old loop plays until then and the new loop starts aligned with
/// the window. No completion handler and no render block of this type runs on the audio
/// thread (decision 0013, **Callbacks**).
///
/// Each call has a number from `Studio`; `supersede` sets the newest one with no wait, so a render
/// of an older call ends at its next block, and an older call changes nothing.
actor EffectPreview {
    struct Graph {
        let engine: AVAudioEngine
        let node: AVAudioPlayerNode
        let format: AVAudioFormat
    }

    /// The number of the newest call. Each block of a render reads it.
    nonisolated let latest = OSAllocatedUnfairLock(initialState: 0)
    private let package: @Sendable () throws(SessionFileError) -> URL
    private let output: Player.Output
    private let rate: Int
    private let start: @Sendable (AVAudioEngine) throws -> Void
    private let readFault: ReadFault?
    /// The free bytes of the volume of the package, for the space check of a debleed analysis.
    let freeBytes: @Sendable () -> Int64
    /// The download check of each file that an analysis or a window reads.
    let isDownloaded: @Sendable (URL) -> Bool
    /// Makes the stage that runs after the last level (tests only).
    private let addedStage: (@Sendable () -> any RenderStage)?
    /// Gets the number of a call after its window render, before the preview keeps its run outputs
    /// (tests only).
    private let rendered: @Sendable (Int) async -> Void
    /// Gets the progress of a debleed analysis job and of the run outputs pass of a window, on their thread.
    let progress: @Sendable (DebleedProgress) -> Void
    /// Gets the number of the newest call when a configuration change of the engine stops the loop.
    private let ended: @Sendable (Int) -> Void
    private(set) var graph: Graph?
    private var observer: Player.Observer?
    /// The render of the last window that started, which a close and a later debleed window wait for.
    var rendering: Task<WindowRender, Never>?
    /// The window that the node loops, and its audio.
    private var shown: (window: PreviewWindow, audio: PreviewAudio)?
    /// The last measure of a de-clip with its key. A file never changes under its ID, so the key
    /// holds the values that the measure depends on.
    private var kept: (key: PreviewMeasure, measure: RepairMeasure)?
    /// Tests only: the windows that a render made, and the measures that a render ran.
    private(set) var windows = 0
    private(set) var measures = 0
    /// The debleed analysis of the last key (`EffectPreview+Debleed.swift`), and the number of
    /// analyses that the preview started (tests read it).
    var debleed: DebleedSlot?
    var analyses = 0

    /// Stores values only. The engine is made at the first play.
    init(
        package: @escaping @Sendable () throws(SessionFileError) -> URL, output: Player.Output, rate: Int,
        start: @escaping @Sendable (AVAudioEngine) throws -> Void = { try $0.start() }, readFault: ReadFault? = nil,
        freeBytes: @escaping @Sendable () -> Int64 = { .max },
        isDownloaded: @escaping @Sendable (URL) -> Bool = sourceIsDownloaded,
        addedStage: (@Sendable () -> any RenderStage)? = nil,
        rendered: @escaping @Sendable (Int) async -> Void = { _ in },
        progress: @escaping @Sendable (DebleedProgress) -> Void = { _ in }, ended: @escaping @Sendable (Int) -> Void
    ) {
        self.addedStage = addedStage
        self.rendered = rendered
        self.progress = progress
        self.freeBytes = freeBytes
        self.isDownloaded = isDownloaded
        self.package = package
        self.output = output
        self.rate = rate
        self.start = start
        self.readFault = readFault
        self.ended = ended
    }

    /// Makes `number` the newest call, so each older call ends with no change.
    nonisolated func supersede(_ number: Int) { latest.withLock { $0 = max($0, number) } }

    func isNewest(_ number: Int) -> Bool { latest.withLock { $0 } == number }

    /// Loops `window` of `session` as `listen` for the call `number`. The window that loops now
    /// only changes what loops; another window renders off the actor first. False when a newer
    /// call came first: then nothing changed. A package that left its volume throws `.file`, and a
    /// render or engine fault `.clipRender`; a fault stops the loop first. A fault of a call that a
    /// newer call superseded gives false, so it never stops the loop of the newer call.
    func play(_ window: PreviewWindow, of session: Session, listen: Listen, number: Int) async throws(StudioError)
        -> Bool
    {
        guard isNewest(number) else { return false }
        do throws(StudioError) {
            return try await loop(window, of: session, listen: listen, number: number)
        } catch {
            guard isNewest(number) else { return false }
            halt()
            throw error
        }
    }

    private func loop(_ window: PreviewWindow, of session: Session, listen: Listen, number: Int)
        async throws(StudioError) -> Bool
    {
        var audio = shown.flatMap { $0.window == window ? $0.audio : nil }
        if audio == nil {
            let url: URL
            do throws(SessionFileError) { url = try package() } catch { throw .file(error) }
            var debleeded = DebleedWindow.none
            var played = (window: window, session: session, package: url)
            if let source = window.debleed {
                // The render plan skips the clip, so no job starts.
                if let reason = source.skipped {
                    throw .clipRender(.debleed(.skipped(clip: source.clip, reason: reason)))
                }
                let made: DebleedAnalysis
                switch await analysis(source, in: url) {
                case .success(let analysis): made = analysis
                case .failure(.cancelled): return false
                case .failure(let error):
                    // As in `renderLevels`, a stored level with no pair that renders is a skip.
                    guard !source.asksBleed, let reason = DebleedSkip(error) else { throw .clipRender(error) }
                    throw .clipRender(.debleed(.skipped(clip: source.clip, reason: reason)))
                }
                // The render keeps the file of a skipped clip, so the window has no debleed output.
                if let reason = made.skipped[source.clip] {
                    throw .clipRender(.debleed(.skipped(clip: source.clip, reason: reason)))
                }
                // The render of an older call ends at its next block, so the folder holds one run output set.
                _ = await rendering?.value
                guard isNewest(number) else { return false }
                debleeded = debleedWindow(made, source)
                // The job rendered the levels under the debleed level into its folder.
                if let rendered = made.rendered {
                    do throws(SessionError) {
                        played.window = try window.above(in: rendered, lowered: source.session, clip: source.clip)
                    } catch {
                        throw .clipRender(.session(error))
                    }
                    (played.session, played.package) = (rendered, made.folder)
                }
            }
            let known = kept.flatMap { $0.key == played.window.measure ? $0.measure : nil }
            let (readFault, addedStage, latest, progress) = (readFault, addedStage, latest, progress)
            let isDownloaded = isDownloaded
            let render = Task { @concurrent [debleeded, played] in
                await renderOffActor(
                    played.window, of: played.session, in: played.package, readFault: readFault,
                    isDownloaded: isDownloaded, kept: known, debleeded: debleeded, addedStage: addedStage,
                    latest: latest, number: number, progress: progress)
            }
            rendering = render
            let made = await render.value
            await rendered(number)
            switch made {
            case .success(let made):
                audio = made.audio
                if case .make(let analysis, _) = debleeded, let source = window.debleed {
                    keep(made.outputs, source, number: number, analysis: analysis)
                }
            case .failure(.cancelled): return false
            case .failure(let error): throw .clipRender(error)
            }
            windows += 1
            if known == nil, let key = played.window.measure, let measure = audio?.measure {
                kept = (key, measure)
                measures += 1
            }
        }
        guard isNewest(number), let audio else { return false }
        shown = (window, audio)
        do throws(ClipRenderError) { try schedule(listen == .result ? audio.result : audio.removed) } catch {
            throw .clipRender(error)
        }
        return true
    }

    /// Stops the loop for the call `number`, unless a newer call came first.
    func stop(_ number: Int) {
        guard isNewest(number) else { return }
        halt()
    }

    /// A configuration change of the engine: the loop stops, and `ended` gets the newest number.
    /// The newest number goes up by one at once, so a window render in flight ends at its next
    /// block before `ended` reaches the main actor. The stop number that `Studio` then takes is
    /// that same number.
    func outputChanged() {
        halt()
        ended(
            latest.withLock { number in
                defer { number += 1 }
                return number
            })
    }

    private func halt() {
        graph?.node.stop()
        graph?.engine.stop()
        shown = nil
    }

    private func schedule(_ channels: [[Float]]) throws(ClipRenderError) {
        guard let graph = makeGraph(),
            let buffer = AVAudioPCMBuffer(pcmFormat: graph.format, frameCapacity: AVAudioFrameCount(channels[0].count))
        else { throw .engine(status: kAudio_MemFullError) }
        buffer.frameLength = buffer.frameCapacity
        for (index, channel) in channels.enumerated() {
            channel.withUnsafeBufferPointer {
                buffer.floatChannelData![index].update(from: $0.baseAddress!, count: $0.count)
            }
        }
        dispatchPrecondition(condition: .notOnQueue(.main))
        do {
            if !graph.engine.isRunning { try start(graph.engine) }
        } catch {
            throw .engine(status: Int32((error as NSError).code))
        }
        graph.node.stop()
        graph.node.scheduleBuffer(buffer, at: nil, options: .loops, completionHandler: nil)
        graph.node.play()
    }

    private func makeGraph() -> Graph? {
        if let graph { return graph }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 2) else { return nil }
        let engine = AVAudioEngine()
        let node = AVAudioPlayerNode()
        engine.attach(node)
        // Before the first read of `mainMixerNode`, as the Player.
        if output != .device {
            guard (try? engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)) != nil
            else { return nil }
        }
        engine.connect(node, to: engine.mainMixerNode, format: format)
        observer = Player.Observer(
            NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil, using: Self.changed(self)))
        graph = Graph(engine: engine, node: node, format: format)
        return graph
    }

    /// Made outside the actor: NotificationCenter calls it on an internal queue.
    private nonisolated static func changed(_ preview: EffectPreview) -> @Sendable (Notification) -> Void {
        { [weak preview] _ in
            guard let preview else { return }
            Task { await preview.outputChanged() }
        }
    }

    /// Tests only: pulls `frames` output frames from the offline engine, as two channel arrays.
    func renderOffline(frames: Int) -> [[Float]] {
        var out: [[Float]] = [[], []]
        guard let engine = graph?.engine,
            let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096)
        else { return out }
        var left = frames
        while left > 0 {
            let count = min(left, 4096)
            guard (try? engine.renderOffline(AVAudioFrameCount(count), to: buffer)) == .success else { return out }
            for channel in 0..<2 {
                out[channel] += UnsafeBufferPointer(start: buffer.floatChannelData![channel], count: count)
            }
            left -= count
        }
        return out
    }

    /// Tests only: posts the configuration change of this engine, as the system does.
    func postConfigurationChange() {
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: graph?.engine)
    }
}

/// The run outputs that a window with a debleed level reads: none, outputs that an earlier window
/// made at its Strength, or outputs to make from an analysis first.
enum DebleedWindow: Sendable {
    case none
    case made([FileID: DebleedOutput])
    case make(DebleedAnalysis, decibels: Int)
}

/// The audio of a window render, and the run outputs that it read.
typealias WindowRender = Result<(audio: PreviewAudio, outputs: [FileID: DebleedOutput]), ClipRenderError>

/// `renderPreview` on a user-initiated GCD thread, off the actor, as `renderOffMain` runs a clip
/// render on a utility thread, after the run outputs of `debleeded` when it must make them, with
/// the step `reduce` to `progress`. It ends at the next block when `latest` is no longer `number`.
/// A throw unlinks the run outputs that it made.
@concurrent nonisolated private func renderOffActor(
    _ window: PreviewWindow, of session: Session, in package: URL, readFault: ReadFault?,
    isDownloaded: @escaping @Sendable (URL) -> Bool, kept: RepairMeasure?, debleeded: DebleedWindow,
    addedStage: (@Sendable () -> any RenderStage)?, latest: OSAllocatedUnfairLock<Int>, number: Int,
    progress: @escaping @Sendable (DebleedProgress) -> Void
) async -> WindowRender {
    await onJobThread(qos: .userInitiated) {
        Result { () throws(ClipRenderError) in
            let isCancelled = { latest.withLock { $0 } != number }
            let outputs: [FileID: DebleedOutput]
            switch debleeded {
            case .none: outputs = [:]
            case .made(let made): outputs = made
            case .make(let analysis, let decibels):
                let report = debleedReporter(isStopped: { latest.withLock { $0 } != number }, progress: progress)
                report(.reduce, 0)
                outputs = try analysis.outputs(
                    decibels: decibels, progress: { report(.reduce, $0) }, isCancelled: isCancelled)
            }
            do throws(ClipRenderError) {
                let audio = try renderPreview(
                    window, of: session, in: package, readFault: readFault, isDownloaded: isDownloaded, kept: kept,
                    debleeded: outputs, addedStage: addedStage?(), isCancelled: isCancelled)
                return (audio, outputs)
            } catch {
                if case .make = debleeded { for url in Set(outputs.values.map(\.url)) { unlink(url.path) } }
                throw error
            }
        }
    }
}
