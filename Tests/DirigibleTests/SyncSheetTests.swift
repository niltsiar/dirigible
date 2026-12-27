import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// A package for the sync tests of the app, at 48 kHz: track t1 "Host" holds clip "C" (file `c`, 8 s) at
/// 5 s, and track t2 "Guest" holds clip "R" (file `r`, 40 s of stepped noise). The audio of
/// `c` is `r` from 20 s at half gain, so a sync moves C to 20 s. With `unrelated`, `r` is other noise
/// and no sync matches. With `neighbor`, t1 also holds clip "N" (file `r`, 7 s) at 23 s. With `third`,
/// track t3 "Music" holds clip "M" (file `r`, 40 s) at 0 s. Each track routes to channel 1 of `duo`.
/// Each call makes a new package.
@concurrent nonisolated func syncWindowPackage(
    in folder: URL, unrelated: Bool = false, neighbor: Bool = false, third: Bool = false
) async throws -> URL {
    let rate = 48_000
    let url = folder.appending(path: "\(UUID().uuidString)/sync.dirigible")
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Session.create(at: url, sampleRate: rate)
    let reference = steppedNoise(frames: 40 * rate)
    try writeClip("r.wav", unrelated ? steppedNoise(seed: 9, frames: 40 * rate) : reference, in: url)
    try writeClip("c.wav", reference[20 * rate..<28 * rate].map { $0 * 0.5 }, in: url)
    var session = Session(sampleRate: rate)
    try session.addFile(AudioFile(id: "r", path: "r.wav", layout: .mono, length: Frames(40 * rate)))
    try session.addFile(AudioFile(id: "c", path: "c.wav", layout: .mono, length: Frames(8 * rate)))
    for (id, name) in [("t1", "Host"), ("t2", "Guest")] + (third ? [("t3", "Music")] : []) {
        try session.addTrack(TrackID(id), name: name, layout: .mono)
        try session.setRoute(Route.device(uid: "duo", channels: .mono(1)), track: TrackID(id))
    }
    try session.place(
        Clip(id: "C", file: "c", start: Frames(5 * rate), offset: 0, length: Frames(8 * rate)), on: "t1")
    try session.place(Clip(id: "R", file: "r", start: 0, offset: 0, length: Frames(40 * rate)), on: "t2")
    if neighbor {
        try session.place(
            Clip(id: "N", file: "r", start: Frames(23 * rate), offset: 0, length: Frames(7 * rate)), on: "t1")
    }
    if third { try session.place(Clip(id: "M", file: "r", start: 0, offset: 0, length: Frames(40 * rate)), on: "t3") }
    try session.write(to: url)
    return url
}

/// Criteria C13, C19, and C22 of decision 0076: Tools > Sync Clip to Track... on a real session window,
/// on the package of `syncWindowPackage`.
@Suite(.serialized) @MainActor struct SyncSheetTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)
    let hal = CountingHAL()

    init() throws { folder = try TemporaryFolder() }

    /// Opens the package, with `edit` written to it before the open, so no undo entry has it.
    func open(
        edit: (inout Session) throws -> Void = { _ in }
    ) async throws -> (SessionWindow, Studio, TimelineScrollView) {
        let url = try await syncWindowPackage(in: folder.url)
        var session = try Session(contentsOf: url)
        try edit(&session)
        try session.write(to: url)
        let (model, studio, _, view) = try await openLanes(app, url)
        return (model, studio, view)
    }
}
