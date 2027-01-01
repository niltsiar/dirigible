import AVFoundation
import ArgumentParser
import DirigibleAudio
import DirigibleCore
import DirigibleMCP
import Foundation

struct Devices: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "List the input devices.",
        discussion:
            "One line for each device: the UID, the name, the input channels, and the nominal rate, split by tabs.")

    func run() { print(deviceLines(InputDevice.all()), terminator: "") }
}

/// The exit code for a take that stopped early because the disk is almost full (decision 0013).
let diskLowStop: Int32 = 4
/// The exit code for an armed track with a gap or with no clip of the take (decision 0013).
let trackGap: Int32 = 5

struct Record: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Record a take from the routed input devices, and write the ID of each clip.",
        discussion: """
            Exit 1 when the take did not start, 2 when the take stays pending, 3 when captured audio is not on \
            the timeline, 4 when the take stopped early because the disk is almost full, 5 when an armed track \
            has a gap or no clip of the take. Ctrl-C ends the process; `dirigible take finalize` recovers the take.

            To record a sentence again, give its start as --playhead and its end as --until. The session plays \
            3 s before the playhead, so use headphones. The new audio replaces the audio of the armed tracks \
            between the two frames, and no other audio moves. The take stops by itself 2 s after --until; those \
            2 s stay in the file and not on the timeline. The session keeps the old reading: \
            `dirigible reading list` shows it, and `dirigible reading use` brings it back.

            With --second-copy, each take also goes to the package "<session> take <n>" in that folder. After \
            the lines of the take, the command waits until the copy ends, with no time limit; a stderr line \
            before the wait gives the exit code. Ctrl-C ends the wait and changes nothing in the session take. \
            A line "Second copy: <package>" on stderr names it, and a warning says why a copy is not complete. Its \
            faults change no exit code. `dirigible take finalize` recovers the copy package.
            """)
    @OptionGroup var package: PackageArgument
    @Option(parsing: .unconditional, help: "The length of the take in seconds, 86400 (24 h) or less.")
    var seconds: Double?
    @Option(help: "An armed track. Repeat it for each track.") var arm: [String] = []
    @Option(
        parsing: .unconditional,
        help: "The timeline frame of the take start. A take with --until needs it. The default is 0 without --until.")
    var playhead: Int?
    @Option(
        parsing: .unconditional,
        help: ArgumentHelp(
            "Record again from the playhead to this timeline frame, and keep the audio after it.", valueName: "frame"))
    var until: Int?
    @Option(
        parsing: .unconditional,
        help: ArgumentHelp(
            "The seconds of pre-roll, 0 to 10: the session plays from that time before the playhead, and the "
                + "take starts at the playhead. The take length counts from the playhead. The default is "
                + "\(EditRules.rangePreRoll) with --until, and 0 without it."))
    var preRoll: Int?
    @Option(
        help: ArgumentHelp(
            "A folder that gets a second copy of each take, in its own package. Use a folder on another disk.",
            valueName: "folder"))
    var secondCopy: String?

    func validate() throws {
        _ = try timedTake()
        guard !arm.isEmpty else { throw ValidationError("Arm one track or more with --arm.") }
        guard playhead ?? 0 >= 0 else { throw ValidationError("The playhead must be 0 or more.") }
        guard EditRules.preRollSeconds(leadSeconds) != nil else {
            throw ValidationError("The pre-roll must be 0 to 10 s.")
        }
        var isFolder: ObjCBool = false
        if let secondCopy,
            !(FileManager.default.fileExists(atPath: secondCopy, isDirectory: &isFolder) && isFolder.boolValue)
        {
            throw ValidationError("The second copy must be an existing folder.")
        }
    }

    /// The pre-roll of the take in seconds: `--pre-roll`, or its default.
    var leadSeconds: Int { preRoll ?? (until == nil ? 0 : EditRules.rangePreRoll) }

    private func timedTake() throws(ValidationError) -> TimedTake {
        do throws(ToolError) {
            return try EditRules.timedTake(seconds: seconds, until: until, playhead: playhead)
        } catch {
            throw ValidationError(error.message)
        }
    }

    /// It runs the capture code, so it starts its journal at launch (decision 0059).
    func run() async throws {
        let log = DiagnosticLog.start(
            .cli, folder: DiagnosticLog.folder(), version: Dirigible.appVersion, commit: Dirigible.appCommit)
        defer { log.quit() }
        try await recordTake(
            package, armed: arm.map { TrackID($0) }, playhead: Frames(playhead ?? 0), timed: timedTake(),
            preRoll: leadSeconds > 0 ? leadSeconds : nil,
            secondCopy: secondCopy.map { URL(filePath: $0, directoryHint: .isDirectory) },
            log: log)
    }
}

extension CaptureCommand {
    struct Place: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Place one segment that is not on the timeline, and write its clip ID.",
            discussion: """
                The default is the track of its arm at its recorded time, from the take anchor that the end of the \
                take wrote (decision 0021). A segment with no audio between the take playhead and the end of the \
                range of the take becomes a file with no clip: stdout stays empty, and a warning goes to stderr. \
                Exit 1 when the segment is refused, 2 when the package cannot be read or written, is locked, or \
                has a take that is not finalized.
                """)
        @OptionGroup var package: PackageArgument
        @Argument(help: "The segment, for example take3-1-2.", transform: parseSegment) var segment: SegmentName
        @Option(help: "The track. The default is the track of the arm in the take anchor.") var track: String?
        @Option(
            parsing: .unconditional, help: "The timeline frame of the clip start. The default is the recorded time.")
        var at: Int?

        func validate() throws {
            if let at, at < 0 { throw ValidationError("The start must be 0 or more.") }
        }

        func run() async throws {
            let log = DiagnosticLog.start(
                .cli, folder: DiagnosticLog.folder(), version: Dirigible.appVersion, commit: Dirigible.appCommit)
            defer { log.quit() }
            try await placeSegment(
                package, segment, track: track.map { TrackID($0) }, start: at.map { Frames($0) }, log: log)
        }
    }
}

func parseSegment(_ text: String) throws -> SegmentName {
    guard let segment = SegmentName(stem: text) else {
        throw ValidationError("A segment is take<n>-<arm>-<segment>, for example take3-1-2.")
    }
    return segment
}

/// Refuses a pending take before `Studio.open`, whose recovery would finalize it, then opens the
/// package.
@MainActor
private func openStudio(_ package: PackageArgument, log: DiagnosticLog) async throws(ExitCode) -> Studio {
    guard try readPackage(package).recording == nil else {
        throw fail("\(package.path) has a take that is not finalized; open it in Dirigible first.", code: packageError)
    }
    do {
        return try await Studio.open(package.url, log: log)
    } catch {
        throw fail(error.message(package: package.path), code: packageError)
    }
}

/// The command returns after the raw sweep job of the placement (decision 0071), whose faults go
/// to `log`.
@MainActor
private func placeSegment(
    _ package: PackageArgument, _ segment: SegmentName, track: TrackID?, start: Frames?, log: DiagnosticLog
) async throws(ExitCode) {
    let studio = try await openStudio(package, log: log)
    do {
        if let clip = try await studio.place(segment, on: track, at: start) {
            print(clip.rawValue)
        } else {
            warn("no clip: the audio of the segment is before the take playhead, or after the end of the take range")
        }
        let (order, rate) = (studio.session.tracks.map(\.id), studio.session.sampleRate)
        for line in rangeWarnings(studio.rangeReports, order: order, sampleRate: rate) { warn(line) }
    } catch {
        throw fail(error.message(package: package.path), code: refusedCode(error))
    }
    await studio.rawSweep
}

/// Requests the microphone access once when the status is not determined, and starts again
/// (decision 0013).
@MainActor
private func recordTake(
    _ package: PackageArgument, armed: [TrackID], playhead: Frames, timed: TimedTake, preRoll: Int?,
    secondCopy: URL?, log: DiagnosticLog
) async throws(ExitCode) {
    let studio = try await openStudio(package, log: log)
    guard timed.length(from: playhead, sampleRate: studio.session.sampleRate) <= .seconds(RecordRequest.takeLimit)
    else {
        throw fail("The range is too long: a take is 24 h or less.", code: ExitCode.validationFailure.rawValue)
    }
    studio.secondCopyFolder = secondCopy
    let played = playedPreRoll(preRoll, playhead: playhead, rate: studio.session.sampleRate)
    // A shell command records with no sheet: name each app it records (decision 0050, C18).
    for id in armed {
        guard let track = studio.session.track(id), case .app(let bundleID) = track.route else { continue }
        warn("Track \(track.name) records \(bundleID). People in the call get no notice from Dirigible.")
    }
    let watch = Task {
        while !studio.savesNothing {
            guard (try? await Task.sleep(for: .seconds(1))) != nil else { return }
        }
        warn("Nothing is being saved. Connect the session disk.")
    }
    defer { watch.cancel() }
    let result: TakeResult
    do throws(StudioError) {
        do throws(StudioError) {
            result = try await studio.record(armed: armed, playhead: playhead, for: timed, preRoll: played)
        } catch {
            guard error == .microphoneAccess(.notDetermined) else { throw error }
            guard await AVCaptureDevice.requestAccess(for: .audio) else { throw .microphoneAccess(.denied) }
            result = try await studio.record(armed: armed, playhead: playhead, for: timed, preRoll: played)
        }
    } catch {
        guard let take = studio.lastTake else {
            throw fail(error.message(package: package.path), code: refusedCode(error))
        }
        let message = "\(error.message(package: package.path)) The take is still pending."
        await endTake(
            failedTakeLines(message, take: take, armed: armed), code: packageError,
            copyEnded: studio.secondCopyEnded, wait: { await studio.waitForSecondCopies() })
        throw ExitCode(packageError)
    }
    let code = reportTake(studio, take: result.take, armed: armed, result: result)
    await endTake([], code: code, copyEnded: studio.secondCopyEnded, wait: { await studio.waitForSecondCopies() })
    if code != 0 { throw ExitCode(code) }
}

/// The end of `record` (decision 0082): `lines` on stderr, then, while a copy writes, a line that
/// names the exit code, then the wait for the copy, which has no time limit, then the final copy
/// lines. So a kill during the wait loses only the copy lines.
@MainActor
func endTake(
    _ lines: [String], code: Int32, copyEnded: Bool, wait: () async -> SecondCopyOutcome?,
    write: (String) -> Void = { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }
) async {
    for line in lines { write(line) }
    if !copyEnded {
        write(
            "Waiting for the second copy to end, with no time limit. The exit code after the wait is \(code). "
                + "Control-C ends the wait and changes nothing in the session take.")
    }
    let copy = await wait()
    for line in secondCopyLines(copy) { write(line) }
}

/// The stderr lines of a take that the studio could not finalize: one warning for each armed
/// track with a gap, then the error `message`. The second copy lines come after the copy wait
/// (`endTake`); the copy is the good one when the session finalize failed.
func failedTakeLines(_ message: String, take: TakeResult, armed: [TrackID]) -> [String] {
    gapLines(take.gaps, armed: armed).map { "Warning: \($0)" } + ["Error: \(message)"]
}

/// The stderr lines of a take with a second copy: the package path when there is one, then a
/// warning for an incomplete copy. The exit code does not change (decision 0082).
private func secondCopyLines(_ outcome: SecondCopyOutcome?) -> [String] {
    switch outcome {
    case nil: []
    case .complete(let package): ["Second copy: \(package.path)"]
    case .incomplete(let package, let cause):
        (package.map { ["Second copy: \($0.path)"] } ?? [])
            + ["Warning: the second copy is not complete: \(secondCopyCauseText(cause))."]
    }
}

private func secondCopyCauseText(_ cause: SecondCopyCause) -> String {
    switch cause {
    case .notAvailable: "its folder or disk is not there"
    case .full: "its disk is full"
    case .writeFailed(let status): "a write error (status \(status))"
    case .tooSlow: "its disk is too slow, so frames were dropped"
    case .unfinished: "it did not end by the stop deadline"
    }
}

/// Exit 1 for a take start or a placement that the studio refused before it changed the package;
/// else 2.
private func refusedCode(_ error: StudioError) -> Int32 {
    switch error {
    case .noRoute, .deviceMissing, .channelOutOfRange, .channelInUse, .microphoneAccess, .diskLow, .placementSpace,
        .appSourcesUnavailable,
        .session,
        .segment,
        .rippleBlocked, .silencesStale, .outputTermUnavailable, .preRollStopped, .tooLittleVoice, .noTargetTrack,
        .rangeOutsideReference, .syncNoMatch:
        editRefused
    case .busy, .locked, .file, .finalize, .export, .exportYielded, .exportParts, .exportPresets, .exportStems,
        .template,
        .templateYielded, .tags,
        .audioImport, .importYielded, .paste,
        .pasteYielded, .sessionImport, .sessionImportYielded,
        .split, .splitYielded, .clipRender, .clipRenderYielded, .artwork, .unusedFiles, .levelCancelled,
        .duckCancelled, .readYielded, .readClosed, .transcription, .transcriptionYielded, .transcriptionCancelled,
        .duckRead, .rideCancelled, .rideRead, .rideFault, .silencesCancelled, .silencesRead, .silencesFaults,
        .writerDidNotStop, .matchCancelled, .matchRead, .matchFault, .syncFile, .syncRead, .syncCancelled,
        .favoritesLocked, .favoritesDamaged, .favoritesFile, .favoritesCopy, .favoritesYielded, .archive, .archived,
        .loudnessRead:
        packageError
    }
}

/// The end of `record` and `take finalize` (decision 0013): the clip IDs of take `take` on
/// stdout, then one warning line for each unplaced segment, a disk-low stop, each armed track
/// with a gap, each silent armed track, each armed track with a late start, each fact of the range
/// reports, and each armed track with no clip of the take. Returns the lowest code that applies of 3, 4, and 5, else 0.
@MainActor
func reportTake(_ studio: Studio, take: Int?, armed: [TrackID], result: TakeResult?) -> Int32 {
    var codes: [Int32] = []
    let clips = take.map { studio.clipIDs(ofTake: $0) } ?? []
    for id in clips { print(id) }
    for segment in studio.unplacedSegments {
        let newer = newerSidecarVersion(of: segment, in: studio.url).map {
            ": its sidecar was made by a newer version of Dirigible (version \($0))"
        }
        warn("\(captureFolderName)/\(segment.cafName) is not on the timeline\(newer ?? "").")
        codes.append(unplacedAudio)
    }
    if result?.end == .diskLow {
        warn("the take stopped early because the disk is almost full.")
        codes.append(diskLowStop)
    }
    let gaps = result?.gaps ?? [:]
    for line in gapLines(gaps, armed: armed) { warn(line) }
    if !gaps.isEmpty { codes.append(trackGap) }
    // The track has a clip, so a silence line adds no exit code (A9).
    for line in silenceWarnings(result?.silent ?? [:], armed: armed) { warn(line) }
    for line in noSignalWarnings(result?.noSignal ?? [], armed: armed) { warn(line) }
    let reports = studio.rangeReports
    for line in lateStartWarnings(result?.lateStarts(besides: reports) ?? [], armed: armed) { warn(line) }
    for line in rangeWarnings(reports, order: armed, sampleRate: studio.session.sampleRate) { warn(line) }
    if let take {
        for track in armed where !(studio.session.track(track)?.clips.contains { clips.contains($0.id) } ?? false) {
            warn("track \"\(track)\" has no clip from take \(take).")
            codes.append(trackGap)
        }
    }
    return codes.min() ?? 0
}

private func gapLines(_ gaps: [TrackID: TakeResult.Gap], armed: [TrackID]) -> [String] {
    armed.compactMap { track in
        switch gaps[track] {
        case .deviceLost: "track \"\(track)\" lost its device during the take."
        case .writeFailed: "track \"\(track)\" had a write error during the take."
        case nil: nil
        }
    }
}

/// A9: one line for each silent app track, in arm order.
func silenceWarnings(_ silent: [TrackID: String], armed: [TrackID]) -> [String] {
    armed.compactMap { track in
        silent[track].map {
            "track \"\(track)\" got only silence from \($0); check System Audio Recording in Privacy & Security."
        }
    }
}

/// One line for each device track that got no signal in the take, in arm order.
func noSignalWarnings(_ tracks: Set<TrackID>, armed: [TrackID]) -> [String] {
    armed.filter(tracks.contains).map { "track \"\($0)\" got no signal; check the microphone." }
}

/// P17: one line for each armed track with a late start of a pre-roll take, in arm order.
func lateStartWarnings(_ late: Set<TrackID>, armed: [TrackID]) -> [String] {
    armed.filter(late.contains).map {
        "track \"\($0)\" started recording late, so the start of the take is missing from it."
    }
}

private func warn(_ message: String) {
    FileHandle.standardError.write(Data("Warning: \(message)\n".utf8))
}

struct Apps: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "List the running apps that can be a track source.",
        discussion:
            "One line for each regular app with an audio process: the bundle ID, the name, and 1 when the app plays "
            + "sound now (else 0), split by tabs.")

    func run() { print(appLines(RunningApp.all()), terminator: "") }
}
