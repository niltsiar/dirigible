import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleMCP

/// The sync banner of a take (decision 0061, C13): one row when a revision with an agent moves a
/// take from in sync to broken, with Undo and Show.
@Suite(.serialized) @MainActor struct TakeSyncBannerTests {
    let folder: TemporaryFolder
    let socketFolder: SocketFolder
    let socket: URL
    let app: AppDelegate
    let hal = CountingHAL()
    static let agent = AgentName(title: "Test Agent", clientName: nil)
    static let takeStart: UInt64 = 1_000_000_000_000
    static let second = 48_000

    init() throws {
        folder = try TemporaryFolder()
        socketFolder = try SocketFolder()
        socket = socketFolder.socket
        app = AppDelegate(recordings: nil, agentSocket: socket)
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    /// A take of the tracks of `files` (track ID, clip start in s, clip length in s), recorded at
    /// `playhead` s with latency 0 and the first frame at the take start: file frame 0 is take
    /// frame 0, so a clip at its record place has the shift `playhead`.
    struct Take {
        let number: Int
        let playhead: Int
        let clips: [(track: TrackID, start: Int, offset: Int, length: Int)]
    }

    /// Tracks t1 and t2 on channels 1 and 2 of `duo`, with the clips of `takes`, the capture of each
    /// take file, and the anchor of each take from the real writer. The audio files are missing:
    /// the map reads no audio.
    func package(_ takes: [Take]) throws -> URL {
        let url = folder.url.appending(path: "sync.dirigible")
        try Session.create(at: url, sampleRate: 48_000)
        var session = Session(sampleRate: 48_000)
        for (n, channel) in [(1, 1), (2, 2)] {
            let track = TrackID("t\(n)")
            try session.addTrack(track, name: "T\(n)", layout: .mono)
            try session.setRoute(Route.device(uid: "duo", channels: .mono(channel)), track: track)
        }
        try FileManager.default.createDirectory(at: url.appending(path: "Capture"), withIntermediateDirectories: true)
        for take in takes {
            for (index, clip) in take.clips.enumerated() {
                let arm = clip.track == "t1" ? 1 : 2
                let id = "take\(take.number)-\(arm)-1"
                if session.files[FileID(id)] == nil {
                    try session.addCapture(
                        Capture(
                            id: CaptureID(id), deviceUID: "duo", deviceName: "Duo", hostTimeNanos: Self.takeStart,
                            sampleTime: 0, nominalSampleRate: 48_000, measuredSampleRate: 48_000, latency: 0,
                            resampledFromRate: nil, driftCorrected: true))
                    try session.addFile(
                        AudioFile(
                            id: FileID(id), path: "\(id).wav", layout: .mono, length: Frames(600 * Self.second),
                            capture: CaptureID(id)))
                }
                try session.place(
                    Clip(
                        id: ClipID("\(id)-c\(index)"), file: FileID(id), start: Frames(clip.start * Self.second),
                        offset: Frames(clip.offset * Self.second), length: Frames(clip.length * Self.second)),
                    on: clip.track)
            }
            try TakeAnchor.write(
                Recording(
                    take: take.number, playheadFrame: Frames(take.playhead * Self.second),
                    takeStartHostTimeNanos: Self.takeStart, armedTracks: ["t1", "t2"]),
                in: url)
        }
        try session.write(to: url)
        return url
    }

    /// Take 1 on both tracks from 0 for 60 s: in sync at 0.
    func oneTake() throws -> URL {
        try package([Take(number: 1, playhead: 0, clips: [("t1", 0, 0, 60), ("t2", 0, 0, 60)])])
    }

    func open(_ url: URL) async throws -> (SessionWindow, Studio) {
        let model = await app.open(url)
        let studio = try #require(await model.opened() ? model.studio : nil)
        return (model, studio)
    }

    /// The sync rows of the chrome of `model` now: the same value that the chrome loop writes.
    func rows(_ model: SessionWindow) -> [WindowBanner] {
        ChromeState(model: model).shown.banners.filter { $0.key.hasPrefix("takeSyncBroken") }
    }

    func cut(_ studio: Studio, _ range: Range<Int>, on tracks: [TrackID] = ["t1"], agent: AgentName? = agent)
        throws
    {
        let frames = Frames(range.lowerBound * Self.second)..<Frames(range.upperBound * Self.second)
        try studio.edit(ripple: true, agent: agent) { s throws(SessionError) in
            try s.rippleDelete([frames], on: tracks, naming: [])
        }
    }

    /// The first state: a ripple delete of 1 s at 10 s on t1 only, from the app server, breaks
    /// take 1 from 0:00:10. The chrome loop shows one row with the agent name, and the text names
    /// the take and the break time.
    @Test func anAgentCutFromInSyncShowsOneRow() async throws {
        let url = try oneTake()
        let (model, studio) = try await open(url)
        app.agents.start()
        defer { app.agents.stop() }

        let outcome = await agentCall(
            "clip_ripple_delete", ["package": url.path, "from": [480_000], "to": [528_000], "track": ["t1"]],
            on: socket)

        guard case .reply(.result(let text, false)) = outcome else {
            Issue.record("clip_ripple_delete: \(outcome)")
            return
        }
        #expect(text.contains("Take sync: take 1 in sync"), "\(text)")
        let row = WindowBanner.takeSyncBroken(
            take: 1, from: 480_000, rate: 48_000, agent: "Test Agent", revision: studio.sessionRevision)
        await until("the chrome loop shows the row") { model.shown.banners.contains(row) }
        #expect(model.shown.banners.filter { $0.key.hasPrefix("takeSyncBroken") } == [row])
        #expect(row.kind == .warning && row.announcement == .medium)
        #expect(
            takeSyncBreakText(take: 1, agent: "Test Agent", text: englishText)
                == "Test Agent moved part of take 1 out of sync. Undo the edit to put it back.")
        #expect(
            takeSyncBreakText(take: 1, agent: nil, text: englishText)
                == "An AI agent moved part of take 1 out of sync. Undo the edit to put it back.")
        await model.close()
    }

    /// The row of an agent cut of 10 s to 11 s on t1 in take 1, at the revision of the studio now.
    func row(_ studio: Studio) -> WindowBanner {
        .takeSyncBroken(take: 1, from: 480_000, rate: 48_000, agent: "Test Agent", revision: studio.sessionRevision)
    }

    /// Code gate L3 item 6: Undo of the row undoes the edit that it names or nothing. It is off
    /// after a newer revision and while the studio is busy, where Edit > Undo does nothing.
    @Test func undoOfTheRowUndoesOnlyItsEdit() async throws {
        let (model, studio) = try await open(try oneTake())
        studio.environment = hal.environment
        try cut(studio, 10..<11)
        let agentRevision = studio.sessionRevision
        try studio.edit(ripple: true) { s throws(SessionError) in
            try s.rippleInsert(Frames(Self.second), at: Frames(30 * Self.second), on: ["t1", "t2"], naming: [])
        }
        let newer = studio.sessionRevision

        #expect(!model.canUndoAgentEdit(revision: agentRevision), "a newer revision")
        model.undoAgentEdit(revision: agentRevision)
        #expect(studio.sessionRevision == newer, "no undo ran")

        try cut(studio, 40..<41)
        #expect(model.canUndoAgentEdit(revision: studio.sessionRevision))
        await studio.perform(.seek(.frame(studio.session.end)))
        model.armed = ["t1"]
        await model.record()
        #expect(studio.transport == .recording(take: 2))
        #expect(!model.canUndoAgentEdit(revision: studio.sessionRevision), "during a take")
        await hal.feed(seconds: 1)
        await model.stop()
        await until("the take ends") { studio.transport == .idle && studio.lastTake != nil }
        await model.close()
    }
}
