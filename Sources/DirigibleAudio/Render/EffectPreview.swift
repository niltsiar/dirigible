import AVFoundation
import DirigibleCore
import Foundation
import os

/// Loops the preview of a clip render (decision 0054): one `PreviewLoop`, on the system default output
/// or in offline manual rendering. Only a test pulls the offline engine: with the paced output, the
/// loop plays no frame and opens no device. An actor, so the engine work never runs on the main actor.
/// The old loop plays until a new window is ready. A new sound, and a new window of the same frames of
/// the clip, keep the place in the loop. A window of other frames starts at its first frame.
///
/// Each call has a number from `Studio`; `supersede` sets the newest one with no wait, so a render
/// of an older call ends at its next block, and an older call changes nothing.
actor EffectPreview {
    /// The window that loops, its sounds, the range number of its frames, and the sound that plays.
    private struct Shown {
        let window: PreviewWindow
        let before: LoopSound
        let result: LoopSound
        let removed: LoopSound
        let range: Int
        var listen: Listen

        var sound: LoopSound {
            switch listen {
            case .before: before
            case .result: result
            case .removedSound: removed
            }
        }
    }

    /// The number of the newest call. Each block of a render reads it.
    nonisolated let latest = OSAllocatedUnfairLock(initialState: 0)
    /// The sound that the user chose last. A loop reads it when it starts and in `hear()`.
    nonisolated let listen = OSAllocatedUnfairLock(initialState: Listen.result)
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
    private(set) var graph: PreviewLoop?
    private var observer: Player.Observer?
    /// The render of the last window that started, until it ends. A close and a later debleed window
    /// wait for it.
    var rendering: Task<WindowRender, Never>?
    private var shown: Shown?
    /// The range number of the last window that looped.
    private var range = 0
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

    /// Loops `window` of `session` for the call `number`. The window that loops now goes on; another
    /// window renders off the actor first. False when a newer call came first: then nothing changed. A
    /// package that left its volume throws `.file`, and a render or engine fault `.clipRender`; a fault
    /// stops the loop first. A fault of a call that a newer call superseded gives false, so it never
    /// stops the loop of the newer call.
    func play(_ window: PreviewWindow, of session: Session, number: Int) async throws(StudioError) -> Bool {
        guard isNewest(number) else { return false }
        do throws(StudioError) {
            return try await loop(window, of: session, number: number)
        } catch {
            guard isNewest(number) else { return false }
            halt()
            throw error
        }
    }

    private func loop(_ window: PreviewWindow, of session: Session, number: Int) async throws(StudioError) -> Bool {
        if shown?.window == window {
            hear()
            return true
        }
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
                played.window, of: played.session, in: played.package,
                before: (window: window, session: session, package: url), readFault: readFault,
                isDownloaded: isDownloaded, kept: known, debleeded: debleeded, addedStage: addedStage,
                latest: latest, number: number, progress: progress)
        }
        rendering = render
        let before: [[Float]]
        let audio: PreviewAudio
        let made = await render.value
        // The task keeps its samples, and an ended render needs no wait.
        if rendering == render { rendering = nil }
        await rendered(number)
        switch made {
        case .success(let made):
            before = made.before
            audio = made.audio
            if case .make(let analysis, _) = debleeded, let source = window.debleed {
                keep(made.outputs, source, number: number, analysis: analysis)
            }
        case .failure(.cancelled): return false
        case .failure(let error): throw .clipRender(error)
        }
        windows += 1
        if known == nil, let key = played.window.measure, let measure = audio.measure {
            kept = (key, measure)
            measures += 1
        }
        guard isNewest(number) else { return false }
        do throws(ClipRenderError) { try show(window, before, audio) } catch { throw .clipRender(error) }
        return true
    }

    /// Goes over to the chosen sound of the window that loops. With no loop, it does nothing.
    func hear() {
        let chosen = listen.withLock { $0 }
        guard var shown, shown.listen != chosen else { return }
        shown.listen = chosen
        self.shown = shown
        graph?.play(shown.sound, range: shown.range)
    }

    /// Goes over to the chosen sound of `before` and `audio`, and starts the engine when it does not
    /// run. A fault stops the loop.
    private func show(_ window: PreviewWindow, _ before: [[Float]], _ audio: PreviewAudio) throws(ClipRenderError) {
        guard let graph = makeGraph() else { throw .engine(status: kAudio_MemFullError) }
        if shown?.window.placed != window.placed { range += 1 }
        let shown = Shown(
            window: window, before: LoopSound(before), result: LoopSound(audio.result),
            removed: LoopSound(audio.removed), range: range, listen: listen.withLock { $0 })
        self.shown = shown
        graph.play(shown.sound, range: range)
        dispatchPrecondition(condition: .notOnQueue(.main))
        do {
            if !graph.engine.isRunning { try start(graph.engine) }
        } catch {
            halt()
            throw .engine(status: Int32((error as NSError).code))
        }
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
        graph?.engine.stop()
        graph?.clear()
        shown = nil
    }

    private func makeGraph() -> PreviewLoop? {
        if let graph { return graph }
        guard let made = PreviewLoop(output: output, rate: rate) else { return nil }
        observer = Player.Observer(
            NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: made.engine, queue: nil, using: Self.changed(self)))
        graph = made
        return made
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

/// The `beforeAudio` and the audio of a window render, and the run outputs that it read.
typealias WindowRender = Result<
    (before: [[Float]], audio: PreviewAudio, outputs: [FileID: DebleedOutput]), ClipRenderError
>

/// `renderPreview` on a user-initiated GCD thread, off the actor, as `renderOffMain` runs a clip
/// render on a utility thread, after the run outputs of `debleeded` when it must make them, with
/// the step `reduce` to `progress`. `before` is the window of the call with its session and package,
/// for `beforeAudio`. It ends at the next block when `latest` is no longer `number`.
/// A throw unlinks the run outputs that it made.
@concurrent nonisolated private func renderOffActor(
    _ window: PreviewWindow, of session: Session, in package: URL,
    before: (window: PreviewWindow, session: Session, package: URL), readFault: ReadFault?,
    isDownloaded: @escaping @Sendable (URL) -> Bool, kept: RepairMeasure?, debleeded: DebleedWindow,
    addedStage: (@Sendable () -> any RenderStage)?, latest: OSAllocatedUnfairLock<Int>, number: Int,
    progress: @escaping @Sendable (DebleedProgress) -> Void
) async -> WindowRender {
    await onJobThread(qos: .userInitiated) {
        Result { () throws(ClipRenderError) in
            let isCancelled = { latest.withLock { $0 } != number }
            guard !isCancelled() else { throw ClipRenderError.cancelled }
            let sound = try beforeAudio(
                before.window, of: before.session, in: before.package, isDownloaded: isDownloaded)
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
                return (sound, audio, outputs)
            } catch {
                if case .make = debleeded { for url in Set(outputs.values.map(\.url)) { unlink(url.path) } }
                throw error
            }
        }
    }
}
