import Foundation
import Testing
import os

@testable import DirigibleAudio
@testable import DirigibleCore

/// The Preview of a chain with a declip level under the debleed level (code gate 1 item 5): the
/// Preview job renders the declip level into its own scratch folder before the analysis (criteria
/// C12, C14, and C15 of the bleed-removal run).
extension EffectPreviewTests {
    /// The debleeded clip with the clipped vowel at 41 to 43 s, with the reference clip gone from its
    /// track, and the window from 38 s of a declip request on it: the levels are the declip level
    /// and the debleed level on its output.
    static func declipOnDebleed() throws -> (session: Session, window: PreviewWindow, package: URL) {
        let (fixture, package) = try Level.package([(Level.clippedMic, Level.bleed.reference)])
        var session = try Level.render(["take1-1-1"], of: fixture.session, in: package).session
        try session.removeClips(["take1-2-1"])
        let window = try previewWindow(
            of: "take1-1-1", among: ["take1-1-1"], request: Level.declip, playhead: Frames(38 * Level.rate),
            in: session)
        return (session, window, package)
    }

    /// C14, code gate 1 item 5: a declip request on a debleeded clip loops the declip level and the
    /// debleed level on its output, and the loop equals the same span of the render within one
    /// 24-bit step. The job writes its declip file in `Clips/` of its scratch folder, nothing in
    /// the `Clips/` of the package, and a close removes the folder. Fail: the debleed level has no
    /// run output and throws `effectUnavailable`. The near input: the stored debleed level of the
    /// take file, with no declip level under it, differs. That stored file is Before (criterion C1 of
    /// the sound-preview run). Fail: Before comes from the scratch folder of the job.
    @Test func previewPlaysDeclipLevelUnderDebleedLevel() async throws {
        let (session, window, package) = try Self.declipOnDebleed()
        let clips = package.appending(path: clipsFolderName)
        let pool = try FileManager.default.contentsOfDirectory(atPath: clips.path).sorted()
        let preview = Self.preview(package)

        preview.supersede(1)
        #expect(try await preview.play(window, of: session, number: 1))
        let looped = await preview.renderOffline(frames: 10 * Level.rate)[0]
        preview.listen.withLock { $0 = .before }
        await preview.hear()
        let before = await preview.renderOffline(frames: 10 * Level.rate)[0]
        let scratch = try Level.scratchFolders(package).map {
            try FileManager.default.contentsOfDirectory(
                atPath: package.appending(path: $0).appending(path: clipsFolderName).path)
        }
        await preview.removeAnalysis(1)

        #expect(scratch.count == 1 && scratch.first?.count == 1, "no declip file in the scratch folder")
        #expect(try FileManager.default.contentsOfDirectory(atPath: clips.path).sorted() == pool)
        #expect(try Level.scratchFolders(package).isEmpty)
        let outcome = try renderRequest(
            ["take1-1-1"], request: Level.declip, of: session, in: package, freeBytes: { .max },
            isDownloaded: { _ in true })
        let top = try #require(outcome.session.clip("take1-1-1")?.clip.file)
        let origin = try #require(outcome.session.files[top]?.origin)
        let under = try #require(outcome.session.files[origin.source]?.origin)
        // The 10 s of `file` from 38 s of the take file, which is at frame `offset` of the take file.
        func span(_ file: FileID, in session: Session, offset: Int) throws -> [Float] {
            let start = 38 * Level.rate - offset
            return Array(try Level.samples(of: file, in: session, package: package)[start..<start + 10 * Level.rate])
        }
        let expected = try span(top, in: outcome.session, offset: origin.offset.count + under.offset.count)
        let stored = try #require(session.clip("take1-1-1")?.clip.file)
        let plain = try span(stored, in: session, offset: try #require(session.files[stored]?.origin).offset.count)

        #expect(maxError(looped, expected) <= Level.step, "error \(maxError(looped, expected))")
        #expect(maxError(plain, expected) > Level.step, "the declip level changed nothing")
        // The crossfade from Result has 240 frames.
        let error = maxError(Array(before.dropFirst(240)), Array(plain.dropFirst(240)))
        #expect(error <= Level.step, "Before is not the stored file: error \(error)")
    }

    /// C12, code gate 1 item 5: the space check of the Preview job counts the declip file of the run
    /// (3 bytes per frame) and the stitched mic (4) with the scratch of the analysis (28 for each
    /// frame of a mono take file) and the 1 GB margin, and the refused job leaves no folder. The near
    /// input: a debleed request on the same clip has no level under the debleed level and counts 28.
    @Test func previewJobCountsDeclipFileInSpaceCheck() async throws {
        let (session, window, package) = try Self.declipOnDebleed()
        let stored = try #require(session.clip("take1-1-1").flatMap { session.files[$0.clip.file]?.origin })
        let plain = try previewWindow(
            of: "take1-1-1", among: ["take1-1-1"], request: ClipRenderRequest(stored.treatment), playhead: .zero,
            in: session)
        let preview = EffectPreview(
            package: { package }, output: .offline, rate: Level.rate, freeBytes: { 0 }, ended: { _ in })
        let frames = Int64(100 * Level.rate)

        for (index, (window, bytes)) in [(window, 4 + 24 + 4 + 3), (plain, 4 + 24)].enumerated() {
            preview.supersede(index + 1)
            let space = StudioError.clipRender(.space(needed: frames * Int64(bytes) + diskMargin, free: 0))
            await #expect(throws: space, "\(bytes) bytes per frame") {
                try await preview.play(window, of: session, number: index + 1)
            }
        }
        #expect(try Level.scratchFolders(package).isEmpty)
    }

    /// C12, code gate 2 item 3: Repair after a Repair Preview on a debleeded clip removes the
    /// analysis of the Preview before the space check of the render, so the check never counts two
    /// analyses. Fail: the render counts the Preview folder, and the folder stays.
    @MainActor @Test func repairRemovesPreviewAnalysisBeforeSpaceCheck() async throws {
        let (session, _, package) = try Self.declipOnDebleed()
        let studio = try await Self.studio(session, package)
        try await studio.startEffectPreview(Level.declip, of: "take1-1-1", among: ["take1-1-1"], listen: .result)
        let previewFolders = try Level.scratchFolders(package).count
        let counts = OSAllocatedUnfairLock<[Int]>(initialState: [])
        let free = Self.countingFolders(package, counts)
        studio.environment.freeBytes = { _ in free() }
        studio.stopEffectPreview()

        let report = try await studio.renderClips(["take1-1-1"], request: Level.declip) { _ in }

        #expect(previewFolders == 1 && counts.withLock { $0.first } == 0, "\(counts.withLock { $0 })")
        #expect(report.clips.map(\.clip) == ["take1-1-1"] && report.analyses == 1)
        #expect(try Level.scratchFolders(package).isEmpty)
        await studio.settle()
    }

    /// C12, code gate 2 fix check 2.3: a Repair Preview with De-clip on a debleeded clip starts the
    /// bleed analysis, and the next window, Rumble with no De-clip, has no debleed level. Repair then
    /// stops that job with no wait for it: `held` holds the job in its space check, else the job ends
    /// first. No space check counts its folder, and no folder stays. Fail: the job runs on unseen,
    /// and its folder stays after the render.
    @MainActor @Test(arguments: [true, false]) func repairEndsAnalysisOfEarlierWindow(held: Bool) async throws {
        let gate = Gate()
        defer { gate.open() }
        if !held { gate.open() }
        let (session, _, package) = try Self.declipOnDebleed()
        let studio = try await Self.studio(session, package)
        let counts = OSAllocatedUnfairLock<[Int]>(initialState: [])
        let free = Self.countingFolders(package, counts)
        studio.environment.freeBytes = { _ in
            gate.waitOnce()
            return free()
        }
        let preview = Task {
            try await studio.startEffectPreview(Level.declip, of: "take1-1-1", among: ["take1-1-1"], listen: .result)
        }
        if held { await gate.entered() } else { try await preview.value }
        let slot = try #require(await studio.effectPreview.engine?.debleed)
        let rumble = ClipRenderRequest(Treatment(.rumble(.standard)))
        try await studio.startEffectPreview(rumble, of: "take1-1-1", among: ["take1-1-1"], listen: .result)
        studio.stopEffectPreview()

        let render = try await Self.renderWhileJobHeld(studio, gate, slot, ["take1-1-1"], rumble)
        _ = try? await preview.value

        #expect(render.unwaited && render.stopped == held, "the Preview job ran on after the render started")
        #expect(counts.withLock { $0.allSatisfy { $0 == 0 } }, "\(counts.withLock { $0 })")
        #expect(render.report.clips.map(\.clip) == ["take1-1-1"] && render.report.analyses == 0)
        #expect(try Level.scratchFolders(package).isEmpty)
        await studio.settle()
    }
}
