import DirigibleCore
import Foundation

extension Studio {
    /// The test seam of decision 0004: starts a take from device descriptions, with no access or
    /// disk check, no sleep assertion, and no disk watcher. Checks the route of each armed track,
    /// then, after the write in progress, saves `session.xml` with `<recording>` off the main
    /// actor, then starts each device writer on the environment HAL. A throw changes nothing, but
    /// a running export of this studio or of another studio ends before the save.
    func startTake(
        armed: [TrackID], devices: [InputDevice], playhead: Frames? = nil, range: Recording.Range? = nil,
        hostTimeNanos: UInt64
    ) async throws(StudioError) -> [String: DeviceWriter] {
        try checkIdle()
        guard pendingTake == nil else { throw .busy }
        let routes = try checkRoutes(session, armed: armed, devices: devices)
        isStarting = true
        endEffectPreviewForTake()
        let stopped = endPlayForTake()
        await rawSweepsEnded()
        let error = await serialized { () async -> StudioError? in
            defer { isStarting = false }
            await settleBuffers()
            let playhead = await takePlayhead(stopped, playhead)
            // After the route checks and before the save, as `beginRecording` (decision 0019).
            await exportEnd()?()
            do throws(StudioError) {
                begin(
                    try await saveTestTakeStart(
                        session, lock: lock, routes: routes, playhead: playhead, range: range,
                        hostTimeNanos: hostTimeNanos, environment: environment))
            } catch {
                return error
            }
            isStarting = false
            let deadline = ContinuousClock.now + environment.startLimit
            let cut = WaitCut()
            startCut = cut
            await startApps(by: deadline, cut: cut)
            await handOver(by: deadline, cut: cut)
            startCut = nil
            return nil
        }
        if let error { throw error }
        return writers
    }
}
