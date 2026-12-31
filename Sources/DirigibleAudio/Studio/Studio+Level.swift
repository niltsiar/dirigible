import DirigibleCore
import Foundation

extension Studio {
    /// Auto Level and Auto Level per Track (decision 0031): sets the gain of each clip of `clips`
    /// with `autoLevel`, through `runReadJob` on the `.leveling` transport. It returns the report
    /// and the level of each clip on each exit with no throw. A cancel throws `.levelCancelled`.
    @discardableResult
    public func level(
        _ clips: Set<ClipID>, _ mode: LevelMode, agent: AgentName? = nil,
        progress: @escaping @MainActor @Sendable (Double) -> Void = { _ in }
    ) async throws(StudioError) -> (report: LevelReport, levels: [ClipID: ClipLevel]) {
        try checkIdle()
        return try await runReadJob(
            .leveling, name: mode == .eachClip ? .autoLevel : .autoLevelPerTrack, cancelled: .levelCancelled,
            agent: agent, progress: progress,
            read: { session, lock, progress, isCancelled in
                levelClips(clips, mode, of: session, lock: lock, progress: progress, isCancelled: isCancelled)
            },
            apply: { session, read in (read.0, (report: LevelReport(read.1, before: session), levels: read.1)) })
    }

    /// The body of a read job (decisions 0031, 0049, 0060, 0066, and 0076). A running play stops
    /// first, as at a take start. `read` runs on a utility GCD thread,
    /// not on the Swift concurrency pool, on the session of the turn. The read blocks its thread, so
    /// it must not hold a thread of the concurrency pool (decisions 0019 and 0062). While it runs,
    /// `job` holds the transport and every other entry point throws `.busy`; `apply` makes the new
    /// session and the value on the main actor. A change saves `session.xml` and records one undo
    /// entry with `agent` and `name` in the same turn, so a Quit right after it keeps the change. A job that
    /// changes nothing saves nothing and records no entry. `progress` gets the fraction on the main
    /// actor. `cancelReadJob()` or a cancel of the caller sets the job flag, and the read stops at
    /// its next block; the flag is read last before `apply`, so a set flag throws `cancelled` and
    /// saves nothing. A throw changes nothing. The transport is `.idle` after every exit.
    func runReadJob<Read: Sendable, Value>(
        _ job: Transport, name: History.Name?, cancelled: StudioError, agent: AgentName?,
        progress: @escaping @MainActor @Sendable (Double) -> Void,
        read:
            @escaping @Sendable (
                Session, PackageLock, _ progress: @escaping @Sendable (Double) -> Void,
                _ isCancelled: @escaping @Sendable () -> Bool
            ) -> Result<Read, StudioError>,
        apply: (Session, Read) throws(StudioError) -> (Session, Value)
    ) async throws(StudioError) -> Value {
        let stopped = endPlayForTake()
        let flags = ImportFlags()
        (transport, readJobFlags) = (job, flags)
        defer { (transport, readJobFlags) = (.idle, nil) }
        let hop: @Sendable (Double) -> Void = { fraction in Task { @MainActor in progress(fraction) } }
        let result = await withTaskCancellationHandler {
            await serialized { () async -> Result<Value, StudioError> in
                _ = await takePlayhead(stopped, nil)  // The Player stops.
                await environment.beforeFinalize()
                let (turn, held, step) = (session, lock, environment.loudnessBlock)
                let reading = await utilityRead { _ in
                    read(
                        turn, held, hop,
                        {
                            step()
                            return flags.isCancelled
                        })
                }
                let value: Read
                switch reading {
                case .success(let read): value = read
                case .failure(let error): return .failure(error)
                }
                if flags.isCancelled { return .failure(cancelled) }
                let (changed, output): (Session, Value)
                do throws(StudioError) { (changed, output) = try apply(session, value) } catch {
                    return .failure(error)
                }
                guard changed != session else { return .success(output) }
                switch await writeSession(
                    changed, lock: lock, previous: url, recordings: recordings, environment.saveSession)
                {
                case .success(let written):
                    url = written.package
                    backups = written.backups
                    recordLevel(changed, agent: agent, name: name)
                    return .success(output)
                case .failure(let error):
                    return .failure(error)
                }
            }
        } onCancel: {
            flags.cancel(yielding: false)
        }
        return try result.get()
    }

    /// Sets the flag of the running read job (decisions 0049, 0060, 0066, and 0076), with no wait.
    /// Its read ends at its next block, and the job saves nothing.
    public func cancelReadJob() { readJobFlags?.cancel(yielding: false) }
}

/// `autoLevel` off the main actor, in the package that `lock` holds now.
nonisolated private func levelClips(
    _ clips: Set<ClipID>, _ mode: LevelMode, of session: Session, lock: PackageLock,
    progress: @escaping @Sendable (Double) -> Void, isCancelled: @escaping @Sendable () -> Bool
) -> Result<(Session, [ClipID: ClipLevel]), StudioError> {
    dispatchPrecondition(condition: .notOnQueue(.main))
    do throws(SessionFileError) {
        let package = try lock.package()
        return .success(autoLevel(clips, mode, of: session, in: package, progress: progress, isCancelled: isCancelled))
    } catch {
        return .failure(.file(error))
    }
}
