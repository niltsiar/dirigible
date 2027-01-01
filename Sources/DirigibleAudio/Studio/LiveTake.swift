import AVFoundation
import CoreAudio
import DirigibleCore

/// True when this macOS has process taps (14.2 or later, decision 0006). An app route needs it.
public var processTapsAvailable: Bool {
    if #available(macOS 14.2, *) { true } else { false }
}

/// The state of one armed track during a take or a monitor (decision 0015).
public struct LiveTrack: Hashable, Sendable {
    /// `writeFailed` has no cause: a full disk and a volume that goes away give the same status
    /// (decision 0013).
    public enum State: Hashable, Sendable {
        case recording
        case deviceLost
        case writeFailed
        /// The monitor meters the track and writes no file.
        case monitoring
        /// The monitor writer of the device kept its limit of inputs and tries no more attach
        /// until the next monitor start (decision 0015).
        case retryStopped
        /// An app track records silence: the app has no process now (A7).
        case waitingForApp
        /// An app track got only zeros for 5 s while its app plays: the System Audio Recording
        /// access can be missing (A9).
        case noSound
        /// A monitor app tap got `'!hog'` from its grant check and no sound since: macOS does
        /// not allow System Audio Recording (decision 0006).
        case noAccess
        /// The device did not answer its first attach by the start deadline; the other tracks
        /// record, and the first report of its writer replaces this state.
        case notStarted
        /// A device track got only zeros for 5 s, from the start of its writer or from a come back:
        /// the microphone can be muted or not connected (decision 0015).
        case noSignal
    }

    public var state: State
    /// The frames that the device dropped in the take so far (decision 0004).
    public var droppedFrames: Int
    /// The largest absolute sample of the last drain (linear, 0 or more). 0 after `.deviceLost`.
    public var peak: Float
    /// The short-term loudness (3 s) of the track (decision 0033). Nil until 3 s of input, and
    /// after `.deviceLost` or `.retryStopped`.
    public var shortTerm: LUFS? = nil
    /// The source gave a record since its last loss, also a record of zeros. A loss keeps it, and
    /// the first drain after a come back with no record clears it: then the next loss is the same one.
    public var hasInput = false
}

/// Why a take ended.
public enum TakeEnd: Hashable, Sendable {
    case requested
    /// The free space went under the WAV bytes of the take plus 1 GB (decision 0004).
    case diskLow
}

/// The result of a take, set when its writers finish and before its finalize.
public struct TakeResult: Hashable, Sendable {
    /// The cause of the first gap of a track.
    public enum Gap: Hashable, Sendable {
        case deviceLost
        case writeFailed
    }

    public let take: Int
    public let end: TakeEnd
    /// The armed tracks with a gap, each with the cause of its first gap.
    public let gaps: [TrackID: Gap]
    /// The armed tracks whose device dropped frames, each with the count.
    public var droppedFrames: [TrackID: Int]
    /// The armed app tracks that showed the silence warning and got no sound in the take, each
    /// with the app name (A9).
    public var silent: [TrackID: String]
    /// The armed device tracks that showed `.noSignal` and got no sound in the take, and the ones
    /// whose device sent no record.
    public var noSignal: Set<TrackID>
    /// The armed tracks of a pre-roll take whose first frame, less its input latency, came after
    /// H_T + 3 IO buffers of its device (decision 0070, **Late start**). A gap of the track is
    /// in `gaps` too.
    public var lateStarts: Set<TrackID>
    /// The second copy of the take (decision 0082). Nil with no copy folder, and until the copy
    /// wait of the stop ends.
    public var secondCopy: SecondCopyOutcome?
    /// The user stopped a pre-roll take before T. The take changed nothing, so no front end shows its faults.
    public let isCancelled: Bool

    /// `secondCopy` has no default, so each result names it.
    init(
        take: Int, end: TakeEnd, gaps: [TrackID: Gap], droppedFrames: [TrackID: Int] = [:],
        silent: [TrackID: String] = [:], noSignal: Set<TrackID> = [], lateStarts: Set<TrackID> = [],
        secondCopy: SecondCopyOutcome?, isCancelled: Bool = false
    ) {
        self.take = take
        self.end = end
        self.gaps = gaps
        self.droppedFrames = droppedFrames
        self.silent = silent
        self.noSignal = noSignal
        self.lateStarts = lateStarts
        self.secondCopy = secondCopy
        self.isCancelled = isCancelled
    }
}

/// A microphone access that is not granted. The library reads it and never requests it; the
/// front ends request and start again (decision 0013).
public enum MicrophoneAccess: Hashable, Sendable {
    case notDetermined
    case denied
    case restricted
}

/// The free space that a take keeps (decision 0004): a start needs it, and a take stops when
/// the free space goes under it plus the WAV bytes of the take.
package let diskMargin: Int64 = 1_000_000_000

/// An armed track with its arm number (1-based), channels, and device, after the route checks.
/// For an app route, `app` is the bundle ID, `device` has the UID `app:<bundle ID>` and the app
/// name, and `channels` are the mixdown channels of the tap (decision 0030).
struct ArmedRoute: Sendable {
    let track: TrackID
    let arm: Int
    let channels: Route.Channels
    let device: InputDevice
    var app: String? = nil
}

/// A take that `session.xml` holds: the session with `<recording>`, the take, the routes, and
/// the package path of the save (`packageIdentity` form).
struct StartedTake: Sendable {
    let session: Session
    let take: Int
    let routes: [ArmedRoute]
    let package: URL
}

/// Checks the route of each armed track against `devices`. An app route finds its device by the
/// UID `app:<bundle ID>` and takes the mixdown channels of the track layout, so a second track
/// on the same app has a channel in use.
func checkRoutes(_ session: Session, armed: [TrackID], devices: [InputDevice]) throws(StudioError) -> [ArmedRoute] {
    var routes: [ArmedRoute] = []
    var owners: [String: [Int: TrackID]] = [:]
    for (index, id) in armed.enumerated() {
        guard let track = session.track(id) else { throw .session(.unknownTrack(id)) }
        guard let route = track.route else { throw .noRoute(id) }
        let (uid, channels, app): (String, Route.Channels, String?) =
            switch route {
            case .device(let uid, let channels): (uid, channels, nil)
            case .app(let bundleID): (appUID(bundleID), appChannels(track.layout), bundleID)
            }
        guard let device = devices.first(where: { $0.uid == uid }) else { throw .deviceMissing(id) }
        for channel in channels.numbers {
            guard channel <= device.channelCount else { throw .channelOutOfRange(id) }
            if let owner = owners[device.uid, default: [:]][channel] { throw .channelInUse(owner, id) }
            owners[device.uid, default: [:]][channel] = id
        }
        routes.append(ArmedRoute(track: id, arm: index + 1, channels: channels, device: device, app: app))
    }
    return routes
}

/// The file part of the 0004 start order in the package that `lock` holds now: `mkdir
/// Capture/`, then save `session.xml` with `<recording>`. `take` is the number that
/// `SegmentName.nextTake` gave. It resolves the package path once (decision 0014). A throw leaves
/// `session.xml` unchanged. Off the main actor.
func saveTakeStart(
    _ session: Session, take: Int, lock: PackageLock, routes: [ArmedRoute], playhead: Frames, hostTimeNanos: UInt64,
    preRoll: Bool = false, range: Recording.Range? = nil
) throws(StudioError) -> StartedTake {
    dispatchPrecondition(condition: .notOnQueue(.main))
    let package: URL
    do { package = try lock.package() } catch { throw .file(error) }
    var started = session
    do throws(SessionError) {
        try started.setRecording(
            Recording(
                take: take, playheadFrame: playhead, takeStartHostTimeNanos: hostTimeNanos,
                armedTracks: routes.map(\.track), isPreRoll: preRoll, range: range))
    } catch {
        throw .session(error)
    }
    let capture = package.appending(path: captureFolderName)
    guard mkdir(capture.path, 0o755) == 0 || errno == EEXIST else {
        throw .file(.writeFailed(step: captureFolderName, errno: errno))
    }
    // A crash before the save leaves no <recording>, so a stale marker must not skip the
    // recovery of this take.
    unlink(marker(in: package).path)
    // No backup step here: it made the start 43 ms slower (run 14). The finalize save keeps
    // this file (the state before the take, with <recording>) only when a backup is due (0043).
    do { try started.write(under: lock, backups: .none) } catch { throw .file(error) }
    return StartedTake(session: started, take: take, routes: routes, package: packageIdentity(package))
}

/// The save of the test take start (`Studio.startTake`), off the main actor, as `prepareTake`.
@concurrent nonisolated func saveTestTakeStart(
    _ session: Session, lock: PackageLock, routes: [ArmedRoute], playhead: Frames, range: Recording.Range?,
    hostTimeNanos: UInt64, environment: CaptureEnvironment
) async throws(StudioError) -> StartedTake {
    await environment.beforeStartSave(#isolation)
    let take: Int
    do { take = try SegmentName.nextTake(in: lock.package(), session: session) } catch { throw .file(error) }
    return try saveTakeStart(
        session, take: take, lock: lock, routes: routes, playhead: playhead, hostTimeNanos: hostTimeNanos,
        range: range)
}

/// Steps 2 and 3 of the start order of decision 0013: the device lookup and the route checks,
/// then the microphone access. It changes nothing, so a refusal keeps a running export
/// (decision 0019).
nonisolated func checkTake(
    of session: Session, armed: [TrackID], environment: CaptureEnvironment
) throws(StudioError) -> [ArmedRoute] {
    let tracks = armed.compactMap { session.track($0) }
    let hasApp = tracks.contains { if case .app = $0.route { true } else { false } }
    if hasApp, !environment.tapsAvailable { throw .appSourcesUnavailable }
    let check = environment.log.begin(.take, "check-begin")
    var devices: [InputDevice] = []
    for track in tracks {
        switch track.route {
        case .device(let uid, _):
            guard !devices.contains(where: { $0.uid == uid }), let found = environment.hal.lookUp(uid) else { continue }
            devices.append(found.device)
        case .app(let bundleID):
            // The app name and the facts of the output, read only; nil only with no output device.
            guard !devices.contains(where: { $0.uid == appUID(bundleID) }),
                let found = environment.hal.lookUpApp(bundleID, track.layout)
            else { continue }
            devices.append(found.device.named(environment.hal.appName(bundleID)))
        case nil: continue
        }
    }
    check.end("check", ["devices": .number(Int64(devices.count))])
    let routes = try checkRoutes(session, armed: armed, devices: devices)
    // An app-only take needs no microphone access (A13).
    if routes.contains(where: { $0.app == nil }) {
        let read = environment.log.begin(.permission, "microphone-begin")
        let access = environment.microphoneAccess()
        read.end("microphone", ["status": .text(access.map { "\($0)" } ?? "granted")])
        if let access { throw .microphoneAccess(access) }
    }
    return routes
}

/// The device UID of an app source in the capture header and `<capture>` (decision 0029).
func appUID(_ bundleID: String) -> String { "app:\(bundleID)" }

/// The channels of an app route in the tap mixdown: the track layout (decision 0029).
func appChannels(_ layout: ChannelLayout) -> Route.Channels { layout == .mono ? .mono(1) : .stereo(1, 2) }

/// The step of a take start that gives the take start host time: the pre-roll (decision 0070).
/// It returns a `Result`: a typed-throws function type needs the runtime of macOS 15.
typealias TakeAnchorStep = @MainActor @Sendable () async -> Result<UInt64, StudioError>

/// Steps 2 to 5 of the start order of decision 0013, off the main actor: `checkTake`, the take
/// number, the disk check, and the save. Then the list entry, before the attach (decision 0004).
/// `anchor`, the pre-roll step, runs after the disk check and gives the take start host time of the
/// save (decision 0070); with none, it is the time of the save. `endExport` runs after the checks
/// and the take number and before the disk check (decision 0019), so a refused start keeps the
/// export and the disk check sees the space that the export frees. It is nil when no export
/// runs, so the start makes no main-actor turn between its checks and its save. It also returns
/// the free bytes of the disk check.
@concurrent nonisolated func prepareTake(
    of session: Session, lock: PackageLock, armed: [TrackID], playhead: Frames, range: Recording.Range? = nil,
    environment: CaptureEnvironment, recordings: ActiveRecordings?,
    endExport: (@MainActor @Sendable () async -> Void)?, anchor: TakeAnchorStep? = nil
) async throws(StudioError) -> (started: StartedTake, free: Int64) {
    dispatchPrecondition(condition: .notOnQueue(.main))
    await environment.beforeLookUp(#isolation)
    let routes = try checkTake(of: session, armed: armed, environment: environment)
    let take: Int
    do { take = try SegmentName.nextTake(in: lock.package(), session: session) } catch { throw .file(error) }
    if let endExport { await endExport() }
    let disk = environment.log.begin(.disk, "free-begin")
    let free = environment.freeSpace(lock)
    disk.end("free", ["bytes": .number(free)])
    guard free >= diskMargin else { throw .diskLow }
    let heard = try await anchor?().get()
    let save = environment.log.begin(.session, "save-begin")
    await environment.beforeTakeSave()
    let started = try saveTakeStart(
        session, take: take, lock: lock, routes: routes, playhead: playhead,
        hostTimeNanos: heard ?? hostNanosNow(), preRoll: heard != nil, range: range)
    save.end("save", ["take": .number(Int64(started.take))])
    recordings?.set(started.package, active: true)
    return (started, free)
}

/// The free bytes of the volume of the package that `lock` holds, off the main actor. Nil when the
/// volume gives no answer.
@concurrent nonisolated func freeBytes(of lock: PackageLock, _ environment: CaptureEnvironment) async -> Int64? {
    environment.freeBytes(lock)
}

/// The WAV bytes that the finalize of pending take `take` needs (`wavBytes(of:in:sampleRate:)`). It
/// reads the package that `lock` holds now, not `Studio.url`, which follows a move only at the
/// next write (decision 0014). A package that left its volume gives 0.
@concurrent nonisolated func pendingWAVBytes(take: Int, of lock: PackageLock, sampleRate: Int) async -> Int64 {
    dispatchPrecondition(condition: .notOnQueue(.main))
    guard let package = try? lock.package() else { return 0 }
    let segments = ((try? captureSegments(in: package)) ?? []).filter { $0.take == take }
    return wavBytes(of: segments, in: package, sampleRate: sampleRate)
}

/// The WAV bytes that the finalize of `segments` needs: 3 for each 4 CAF bytes, times `sampleRate`,
/// the session rate, over the nominal rate that `RateChoice` gives the finalize (decision 0013). The
/// CAF header counts as audio. A CAF that does not give its size counts 0, and a sidecar that does
/// not read gives the session rate.
func wavBytes(of segments: [SegmentName], in package: URL, sampleRate: Int) -> Int64 {
    let capture = package.appending(path: captureFolderName)
    let bytes = segments.reduce(Int64(0)) { sum, name in
        let size = try? FileManager.default.attributesOfItem(atPath: capture.appending(path: name.cafName).path)[
            .size]
        let caf = (size as? NSNumber)?.int64Value ?? 0
        guard let data = try? readPackageFile("\(captureFolderName)/\(name.sidecarName)", in: package),
            let sidecar = try? Sidecar.decode(data)
        else { return sum + caf }
        // The frame count changes only the source rate, not the nominal rate.
        let rate = RateChoice(header: sidecar.header, checkpoints: sidecar.checkpoints, frames: 0).nominal
        return sum + Int64((Double(caf) * Double(sampleRate) / rate).rounded(.up))
    }
    return bytes * 3 / 4
}
