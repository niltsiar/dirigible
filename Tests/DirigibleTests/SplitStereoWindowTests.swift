import AppKit
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio
@testable import DirigibleCore

/// Tools > Split Stereo to Mono in the session window (decision 0053).
@Suite(.serialized) @MainActor struct SplitStereoWindowTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    /// The mono tracks t1 and t2 (clips c1 and c2 of 2 s of `f1`, from 0) and the stereo track t3
    /// "Voice" with clip s1 of 2 s of the WAV `st`. The writes run off the main actor.
    @concurrent nonisolated static func stereoPackage(in folder: URL) async throws -> URL {
        let url = try await timelinePackage(in: folder, tracks: 2, seconds: 2, audio: true)
        var session = try Session(contentsOf: url)
        try session.addFile(AudioFile(id: "st", path: "st.wav", layout: .stereo, length: 96_000))
        try session.addTrack("t3", name: "Voice", layout: .stereo)
        try session.place(Clip(id: "s1", file: "st", start: 0, offset: 0, length: 96_000), on: "t3")
        try session.write(to: url)
        let sides = [8.0, 5.0].map { side in (0..<96_000).map { Float(0.1 * sin(Double($0) / side)) } }
        try writeFloatWAV(url.appending(path: "\(clipsFolderName)/st.wav"), sides)
        return url
    }

    func open() async throws -> (SessionWindow, Studio, NSWindow) {
        let (model, studio, window, _) = try await openLanes(app, try await Self.stereoPackage(in: folder.url))
        return (model, studio, window)
    }

    /// Decision 0053: a split that ends before the banner wait shows no banner and is not
    /// announced. A split that runs past the wait shows the banner, and VoiceOver reads its start
    /// and its end.
    @Test func theBannerShowsOnlyAfterTheWait() async throws {
        let (model, studio, _) = try await open()
        var heard: [String] = []
        model.chrome?.announce = { text, _ in heard.append(text) }
        // The banner wait ends only when the test says so, so a loaded suite cannot pass 0.5 s on
        // the wall clock before the asserts.
        let release = EventGate()
        defer { release.open() }
        model.bannerWait = { await release.wait() }
        model.timeline.selection = set("s1")

        model.run(.splitStereo)
        await until("the short split ends") { model.importJob == nil }
        #expect(heard.isEmpty, "a short split shows no banner and is not announced")
        try studio.undo()

        let hold = Gate.afterFirstBlock()
        defer { hold.open() }
        studio.environment.importStep = { hold.waitOnce() }
        model.timeline.selection = set("s1")
        model.run(.splitStereo)
        await until("the split holds") { hold.isHeld }
        #expect(model.importJob?.visible == false && heard.isEmpty, "no banner before the wait ends")
        release.open()
        await until("the banner shows after the wait") { model.importJob?.visible == true }
        #expect(studio.importRun?.kind == .split && heard == [L10n.splitBanner.text])
        hold.open()
        await until("the split ends") { model.importJob == nil }
        #expect(heard == [L10n.splitBanner.text, L10n.splitDone.text] && model.alert == nil, "\(heard)")
        await model.close()
    }
}
