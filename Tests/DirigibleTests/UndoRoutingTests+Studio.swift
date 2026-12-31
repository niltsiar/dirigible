import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import TestSupport
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// An edit that runs in the studio: a job, an import, a render, a paste, or a part of a take.
enum StudioEdit: CaseIterable {
    case paste, insert, replace, fill, insertFromAnotherPackage
    case autoLevel, autoLevelPerTrack, levelOverTime, removeLevelOverTime, duck, matchVoice, findSilences
    case sync, syncWithDrift, splitStereo, reduceNoise, repairSound, reduceBleed
    case importAudio, importSession, artwork
    case take, place, takeMarker, takeChapter
    #if DEBUG
        case transcribe
    #endif

    @MainActor var titles: (undo: String, redo: String) {
        let system = UndoManager()
        let command: L10n
        switch self {
        case .artwork: return (system.undoMenuItemTitle, system.redoMenuItemTitle)
        case .importSession: return (L10n.undoImportSession.text, L10n.redoImportSession.text)
        case .paste: command = .menuEditPaste
        case .insert, .insertFromAnotherPackage: command = .menuEditInsert
        case .replace: command = .menuEditReplace
        case .fill: command = .menuEditFill
        case .autoLevel: command = .menuToolsLevel
        case .autoLevelPerTrack: command = .menuToolsLevelTrack
        case .levelOverTime: command = .menuToolsLevelOverTime
        case .removeLevelOverTime: command = .menuToolsRemoveLevelOverTime
        case .duck: command = .menuToolsDuck
        case .matchVoice: command = .menuTrackMatch
        case .findSilences: command = .menuToolsSilences
        case .sync, .syncWithDrift: command = .menuToolsSyncClip
        case .splitStereo: command = .menuToolsSplitStereo
        case .reduceNoise: command = .menuToolsReduceNoise
        case .repairSound: command = .menuToolsRepairSound
        case .reduceBleed: command = .menuToolsReduceBleed
        case .importAudio: command = .menuFileImport
        case .take: command = .menuRecordStart
        case .place: command = .menuUnplacedPlace
        case .takeMarker: command = .menuMarkersAdd
        case .takeChapter: command = .menuMarkersAddChapter
        #if DEBUG
            case .transcribe: command = .sheetTranscribeStart
        #endif
        }
        return (
            system.undoMenuTitle(forUndoActionName: command.text), system.redoMenuTitle(forUndoActionName: command.text)
        )
    }

    /// Most rows have the tracks t1 and t2 on `duo`, each with a clip c<n> of 3 s of noise.
    func package(in folder: URL) async throws -> URL {
        switch self {
        case .sync, .syncWithDrift: try await syncWindowPackage(in: folder)
        case .splitStereo: try await SplitStereoWindowTests.stereoPackage(in: folder)
        case .reduceBleed: try await Self.bleedPackage(in: folder)
        // A match needs 10 s of voice on each side.
        case .matchVoice: try await timelinePackage(in: folder, tracks: 2, seconds: 20, noise: true)
        default: try await timelinePackage(in: folder, tracks: 2, seconds: 3, noise: true, device: "duo")
        }
    }

    /// Take 1 of 60 s: the clip take1-1-1 of a mic with the bleed of the call, and the call on an app track.
    @concurrent nonisolated private static func bleedPackage(in folder: URL) async throws -> URL {
        let url = folder.appending(path: "bleed.dirigible")
        try Session.create(at: url, sampleRate: BleedFixture.rate)
        let bleed = BleedFixture().excerpt(0..<60)
        let (length, start) = (Frames(bleed.mic.count), UInt64(1_000_000_000_000))
        var session = Session(sampleRate: BleedFixture.rate)
        let sources: [(TrackID, Route, String, [Float])] = [
            ("mic", .device(uid: "usb", channels: .mono(1)), "usb", bleed.mic),
            ("call", .app(bundleID: "us.zoom.xos"), appUID("us.zoom.xos"), bleed.reference),
        ]
        for (index, (track, route, uid, samples)) in sources.enumerated() {
            let id = "take1-\(index + 1)-1"
            try session.addTrack(track, name: track.rawValue, layout: .mono)
            try session.setRoute(route, track: track)
            try session.addCapture(
                Capture(
                    id: CaptureID(id), deviceUID: uid, deviceName: uid, hostTimeNanos: start, sampleTime: 0,
                    nominalSampleRate: 48_000, measuredSampleRate: 48_000, latency: 0))
            try session.addFile(
                AudioFile(id: FileID(id), path: "\(id).wav", layout: .mono, length: length, capture: CaptureID(id)))
            try session.place(
                Clip(id: ClipID(id), file: FileID(id), start: 0, offset: 0, length: length), on: track)
            try writeClip("\(id).wav", samples, in: url)
        }
        try session.write(to: url)
        try FileManager.default.createDirectory(
            at: url.appending(path: captureFolderName), withIntermediateDirectories: true)
        try TakeAnchor.write(
            Recording(take: 1, playheadFrame: 0, takeStartHostTimeNanos: start, armedTracks: ["mic", "call"]), in: url)
        return url
    }
}

extension EditBench {
    /// Starts `edit` as the window does. A job of the window can still run after the return.
    func run(_ edit: StudioEdit, app: AppDelegate) async throws {
        switch edit {
        case .paste: pasteCopy(.paste, on: Selection.range(Marks(tracks: ["t2"])))
        case .insert: pasteCopy(.insert, on: Selection.range(Marks(tracks: ["t2"])))
        case .replace: pasteCopy(.replace, on: Self.range)
        case .fill: pasteCopy(.fill, on: Self.range)
        case .insertFromAnotherPackage:
            let parent = folder.appending(path: "source")
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            let (source, _) = try await timelineModel(
                try await timelinePackage(in: parent, tracks: 1, seconds: 1, audio: true), app: app)
            source.timeline.selection = .range(Marks(inPoint: 0, outPoint: 24_000, tracks: ["t1"]))
            source.run(.copy)
            await source.close()
            run(.insert, on: .range(Marks(tracks: ["t2"])))
        case .autoLevel: run(.autoLevel, on: set("c1"))
        case .autoLevelPerTrack: run(.autoLevelPerTrack, on: set("c1"))
        case .levelOverTime: run(.levelOverTime, on: set("c1"))
        case .removeLevelOverTime:
            model.timeline.selection = set("c1")
            await model.levelOverTime()
            run(.removeLevelOverTime, on: set("c1"))
        case .duck:
            try studio.edit(ripple: false) { s throws(SessionError) in
                try s.setRole(.dialogue, tracks: ["t1"])
                try s.setRole(.music, tracks: ["t2"])
            }
            model.run(.duck)
            await model.duck(try #require(model.duckDraft, "the item opened no sheet"))
        case .matchVoice:
            run(.useAsVoiceReference, on: set("c1"))
            await model.matchVoice(tracks: ["t2"])
        case .findSilences:
            // No track plays for 1.5 s.
            try studio.edit(ripple: false) { s throws(SessionError) in
                try s.clear(48_000..<120_000, on: ["t1", "t2"])
            }
            await model.scanSilences()
            model.applySilences()
        case .sync, .syncWithDrift:
            var draft = try #require(SyncDraft(clip: "C", in: studio.session))
            draft.correctsDrift = edit == .syncWithDrift
            await model.sync(draft)
        case .splitStereo: run(.splitStereo, on: set("s1"))
        case .reduceNoise:
            model.timeline.selection = set("c1")
            try model.reduceNoiseFromSheet()
        case .repairSound:
            run(.repairSound, on: set("c1"))
            var draft = try #require(model.repairDraft, "the item opened no sheet")
            draft.rumble = true
            model.applyRepair(draft)
        case .reduceBleed:
            run(.reduceBleed, on: set("take1-1-1"))
            model.applyDebleed(try #require(model.debleedDraft, "the item opened no sheet"))
        case .importAudio:
            model.startImport([try voiceFile(in: folder, frames: 48_000)], to: ImportTarget(track: nil, start: 0))
        case .importSession:
            let parent = folder.appending(path: "source")
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            model.startSessionImport(
                try await timelinePackage(in: parent, tracks: 1, seconds: 1, audio: true), markers: false)
        case .artwork: model.setArtwork(try image())
        case .take: await take()
        case .place:
            await take()
            model.undo()
            // A place waits while Redo is on.
            model.addTrack()
            await model.place(try #require(studio.unplacedSegments.first), atPlayhead: false)
        // The entry of the take is above the one of the marker.
        case .takeMarker:
            await take { model.run(.addMarker) }
            model.undo()
        case .takeChapter:
            await take { model.run(.addChapter) }
            model.undo()
        #if DEBUG
            case .transcribe: try transcribe()
        #endif
        }
    }

    /// Copies 0.5 s of c1, then pastes it with `command` on `selection`.
    private func pasteCopy(_ command: TimelineCommand, on selection: Selection) {
        run(.copy, on: .range(Marks(inPoint: 0, outPoint: 24_000, tracks: ["t1"])))
        run(command, on: selection)
    }

    /// Records silence on t1, which no level changes. `body` runs while the take records.
    private func take(_ body: () -> Void = {}) async {
        let hal = CountingHAL()
        studio.environment = hal.environment
        model.armed = ["t1"]
        await model.record()
        await hal.feed(seconds: 0.5)
        body()
        let capture = model.url.appending(path: "\(captureFolderName)/take1-1-1.caf")
        await until("the take has its file") { FileManager.default.fileExists(atPath: capture.path) }
        await model.stop()
        await until("the take ends") { studio.transport == .idle }
    }

    private func image() throws -> URL {
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let url = folder.appending(path: "cover.png")
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: url)
        return url
    }

    #if DEBUG
        /// The sheet on t2, started, with a scripted engine.
        private func transcribe() throws {
            let models = folder.appending(path: "Models")
            try FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
            try Data([1]).write(to: models.appending(path: WhisperModel.base.fileName))
            model.transcribe.modelFolder = { models }
            studio.environment.transcribe = TranscribeWindowTests.engine()
            studio.environment.transcribeReason = UUID().uuidString
            studio.environment.modelStore = WhisperModelStore(
                folder: models, load: { _ in AsyncThrowingStream { _ in } })
            studio.environment.checkModel = { model, folder in
                CheckedModel.unchecked(model, at: folder.appending(path: model.fileName))
            }
            run(.transcribe, on: .range(Marks(tracks: ["t2"])))
            var draft = try #require(model.transcribe.draft, "the item opened no sheet")
            draft.language = .code("es")
            model.startTranscribe(draft)
        }
    #endif
}

extension UndoRoutingTests {
    /// The image of the episode has no command, so its entry keeps the plain title.
    @Test(.serialized, arguments: StudioEdit.allCases)
    func eachStudioEditHasItsName(_ edit: StudioEdit) async throws {
        let (model, studio) = try await timelineModel(try await edit.package(in: folder.url), app: app)
        app.reveal = { _ in }
        model.beep = {}
        model.deviceList = DeviceList(read: { [] })
        let bench = EditBench(model: model, studio: studio, folder: folder.url)
        let (revision, titles) = (studio.sessionRevision, edit.titles)

        try await bench.run(edit, app: app)
        await until("the edit makes no undo entry") {
            studio.sessionRevision > revision && model.canEdit && model.importJob == nil && model.transcribe.job == nil
        }

        #expect(bench.title(redo: false) == titles.undo)
        model.undo()
        #expect(bench.title(redo: true) == titles.redo)
        await model.close()
    }
}
