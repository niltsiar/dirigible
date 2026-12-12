import DirigibleCore
import Foundation

extension Studio {
    /// Step 6 of the start order, on the main actor with no throw: the history entry, the
    /// results of earlier takes cleared, the writers with their second copy, and the transport;
    /// then each writer attaches on its queue.
    func begin(_ started: StartedTake) {
        logTake(started)
        let span = environment.log.begin(.take, "writers-begin")
        defer { span.end("writers") }
        recordTakeStart(started)
        let report = Self.reporter(to: self, generation: generation)
        // A segment opens in the `Capture/` of the package that the lock holds at that time.
        let lock = lock
        let capture: @Sendable () throws(SessionFileError) -> URL = {
            try lock.package().appending(path: captureFolderName)
        }
        var devices: [InputDevice] = []
        for route in started.routes where !devices.contains(route.device) { devices.append(route.device) }
        let package = secondCopyFolder.map { folder in
            SecondCopyPackage(
                folder: folder, sessionName: started.package.deletingPathExtension().lastPathComponent,
                take: started.take, session: started.session, writers: devices.count,
                fault: environment.secondCopyFault)
        }
        for device in devices {
            let tracks = started.routes.filter { $0.device == device }.map {
                (arm: $0.arm, channels: $0.channels)
            }
            writers[device.uid] = DeviceWriter(
                device: device, tracks: tracks,
                files: TakeFiles(take: started.take, folder: capture, pathCheck: lock.isHeld),
                hal: environment.hal, log: environment.log,
                report: report, silenceLimit: environment.silenceLimit,
                firstRecordLimit: environment.firstRecordLimit, ringSeconds: environment.ringSeconds,
                app: started.routes.first { $0.device == device }?.app, lateStartBase: started.lateStartBase,
                secondCopy: package.map {
                    Self.secondCopySetup(
                        uid: device.uid, package: $0, take: started.take, environment: environment, report: report,
                        writers: secondCopyWriters)
                })
        }
        // The copy of an earlier take stays while it writes or waits (decision 0082).
        secondCopyTakes = secondCopyTakes.filter { !$0.value.ended }
        secondCopyTakes[generation] = package.map { package in
            SecondCopyTake(
                package: package, writers: writers.compactMapValues(\.copy),
                names: writers.mapValues(\.name))
        }
        secondCopyState = package == nil ? nil : .recording
        // Every route's device is in `devices` above, so its writer exists.
        armed = started.routes.map { ($0.track, writers[$0.device.uid]!) }
        liveTracks = Dictionary(
            uniqueKeysWithValues: started.routes.map {
                ($0.track, LiveTrack(state: .recording, droppedFrames: 0, peak: 0))
            })
        recordingSince = .now
        beginLive(started)
        transport = .recording(take: started.take)
        for writer in writers.values where writer.app == nil { writer.start() }  // Apps: `startApps` (A5).
    }
}
