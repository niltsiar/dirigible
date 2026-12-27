import CoreAudio
import DirigibleCore
import Foundation
import Testing
import os

@testable import DirigibleAudio

/// C15 to C19 and C39: the journal lines of a take start and stop, and the begin line of each
/// call that can block (decision 0059). The suite is serialized because its starts and stops
/// wait for writer queues that the tests hold.
@MainActor @Suite(.serialized)
struct TakeLogTests {
    static let zoom = "us.zoom.xos"
    let folder: TemporaryFolder
    let url: URL
    let logs: URL
    let log: DiagnosticLog
    let mic = StartLimitTests.device("mic", "USB Mic")
    let box = StartLimitTests.device("box", "Box")

    /// `t1` (Host) on `mic`, `t2` (Guest) on `box`, and `t4` (Call) on Zoom, all mono.
    init() throws {
        folder = try TemporaryFolder()
        url = folder.url.appending(path: "Show.dirigible")
        logs = folder.url.appending(path: "logs")
        log = startLog(in: logs)
        var session = Session(sampleRate: 48_000)
        for (id, name) in [("t1", "Host"), ("t2", "Guest"), ("t4", "Call")] {
            try session.addTrack(TrackID(id), name: name, layout: .mono)
        }
        try session.setRoute(.device(uid: "mic", channels: .mono(1)), track: "t1")
        try session.setRoute(.device(uid: "box", channels: .mono(1)), track: "t2")
        try session.setRoute(.app(bundleID: Self.zoom), track: "t4")
        try session.write(to: url)
    }

    func studio(_ hal: TestHAL, access: MicrophoneAccess? = nil, free: Int64 = 100_000_000_000) async throws -> Studio {
        let studio = try await Studio.open(url, log: log)
        studio.environment = .test(hal, access: access, free: FreeBytes(free))
        studio.environment.log = log
        return studio
    }

    /// The lines of the journal after each queued line is written.
    nonisolated static func lines(_ log: DiagnosticLog, in logs: URL) -> [String] {
        log.drain()
        return journalFiles(in: logs).flatMap { (try? journalLines(of: $0)) ?? [] }
    }

    func lines() -> [String] { Self.lines(log, in: logs) }

    /// `<category> <event>` of each line, with no `app` line.
    func events(_ lines: [String]) -> [String] {
        lines.map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
            .filter { $0.count >= 6 && !["app", "category"].contains($0[4]) }.map { "\($0[4]) \($0[5])" }
    }

    /// The fields of the first line of `event` (`<category>\t<event>`), or nil.
    func fields(_ lines: [String], _ event: String) -> [String: String]? {
        lines.first { $0.contains("\t\(event)\t") || $0.hasSuffix("\t\(event)") }.map {
            fieldValues($0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init))
        }
    }

    func has(_ lines: [String], _ event: String) -> Bool { fields(lines, event) != nil }

    // MARK: C39

    enum Step: CaseIterable { case playStop, sleepAssertion, microphone, diskFree, sessionSave }
}
