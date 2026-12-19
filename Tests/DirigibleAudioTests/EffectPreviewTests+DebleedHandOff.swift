import Foundation
import Testing
import os

@testable import DirigibleAudio
@testable import DirigibleCore

/// One owner of each debleed analysis of a Preview (decision 0087 D12): a render takes a running job,
/// a key change and a render of another key remove the old folder before a space check, and a close
/// during the resolve of a Preview call wins (criteria C12, C14, and C15 of the bleed-removal run).
extension EffectPreviewTests {
    /// The count of scratch folders in `package` at each call, and a large free space.
    static func countingFolders(
        _ package: URL, _ counts: OSAllocatedUnfairLock<[Int]>
    ) -> @Sendable () -> Int64 {
        {
            counts.withLock { $0.append((try? Level.scratchFolders(package).count) ?? -1) }
            return 100_000_000_000
        }
    }

    /// C14, C15: Reduce Bleed while the Preview analysis runs hands the running job to the render: one
    /// analysis in all, and no scratch folder stays.
    @MainActor @Test func renderDuringAnalysisTakesTheJob() async throws {
        let gate = Gate()
        defer { gate.open() }
        let held = try await Self.heldAnalysis(gate)

        let render = Task { try await held.studio.renderClips(["take1-1-1"], request: Level.request()) { _ in } }
        _ = await Self.untilOnMain("the render took nothing") { held.studio.effectPreview.taking != nil }
        _ = await held.studio.effectPreview.taking?.value
        gate.open()
        let report = try await render.value
        _ = try? await held.preview.value
        let analyses = await held.studio.effectPreview.engine?.analyses

        #expect(report.analyses == 0 && analyses == 1 && report.clips.map(\.clip) == ["take1-1-1"])
        #expect(try Level.scratchFolders(held.package).isEmpty)
        await held.studio.settle()
    }

    /// C12, C15: a Preview of another key removes the folder of the old key before the space check of
    /// its analysis, so the check never sees two analyses on the disk.
    @Test func keyChangeRemovesOldFolderBeforeSpaceCheck() async throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let (session, short) = (fixture.session, try Self.short(fixture.session))
        let gate = Gate()
        defer { gate.open() }
        let counts = OSAllocatedUnfairLock<[Int]>(initialState: [])
        let preview = EffectPreview(
            package: { package }, output: .offline, rate: Level.rate, freeBytes: Self.countingFolders(package, counts),
            progress: { _ in gate.waitOnce() }, ended: { _ in })
        let (old, new) = (try Self.window(session, in: package), try Self.window(short, in: package))

        preview.supersede(1)
        let first = Task { try await preview.play(old, of: session, listen: .result, number: 1) }
        await gate.entered()
        let stop = try #require(await preview.debleed?.stop)
        preview.supersede(2)
        let second = Task { try await preview.play(new, of: short, listen: .result, number: 2) }
        await untilHolds("the key change did not stop the old job") {
            stop.withLock { $0 } || counts.withLock { $0.count } > 1
        }
        gate.open()
        let (played, superseded) = (try await second.value, try await first.value)
        let folders = try Level.scratchFolders(package)

        #expect(counts.withLock { $0 } == [0, 0])
        #expect(played && !superseded && folders.count == 1)
    }

    /// C12, C15: a render that gets an analysis of another key removes its folder before the space
    /// check and runs its own analysis. The near input, an analysis of its own key that the render
    /// reuses, is `reusedAnalysisCountsOnlyOutputs`.
    @Test func renderRemovesAnalysisOfOtherKeyFirst() throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let session = fixture.session
        let other = try #require(Self.window(try Self.short(session), in: package).debleed)
        let analysis = try Self.made(other, in: package)
        let counts = OSAllocatedUnfairLock<[Int]>(initialState: [])

        let outcome = try renderRequest(
            ["take1-1-1"], request: Level.request(), of: session, in: package,
            freeBytes: Self.countingFolders(package, counts), isDownloaded: { _ in true }, analysis: analysis)

        #expect(counts.withLock { $0.first } == 0 && outcome.analyses == 1)
        #expect(try Level.scratchFolders(package).isEmpty)
    }

    /// The take 1 mic clip of `session` on a stored level of declip and rumble, so a debleed request
    /// renders a declip level under the debleed level.
    static func onDeclipLevel(_ session: Session) throws -> Session {
        var session = session
        let take = try #require(session.clip("take1-1-1")?.clip)
        let both = try #require(Treatment([.declip(.standard), .rumble(.standard)]))
        let origin = RenderOrigin(source: "take1-1-1", offset: 0, treatment: both, addedGain: .zero)
        try session.addFile(
            AudioFile(id: "mic DR", path: "mic DR.wav", layout: .mono, length: take.length, origin: origin))
        try session.removeClips(["take1-1-1"])
        try session.place(
            Clip(id: "take1-1-1", file: "mic DR", start: take.start, offset: 0, length: take.length), on: "mic")
        return session
    }

    /// C14, code gate 2 item 1: the Preview key of a chain with a declip level under the debleed level
    /// never matches a render key. Reduce Bleed stops that Preview job (held in its space check)
    /// before the job runs its analysis, and the render runs its own analysis: one analysis in all,
    /// and no folder stays. Fail: the render waits for the whole Preview analysis and discards it.
    @MainActor @Test func renderStopsPreviewJobOfDeclipUnderDebleed() async throws {
        let gate = Gate()
        defer { gate.open() }
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let studio = try await Self.studio(try Self.onDeclipLevel(fixture.session), package)
        studio.environment.freeBytes = { _ in
            gate.waitOnce()
            return 100_000_000_000
        }
        let preview = Self.startPreview(studio)
        await gate.entered()
        let slot = try #require(await studio.effectPreview.engine?.debleed)
        try #require(!slot.key.below.isEmpty)

        let render = Task { try await studio.renderClips(["take1-1-1"], request: Level.request()) { _ in } }
        let stopped = await Self.untilOnMain("the render did not stop the Preview job") { slot.stop.withLock { $0 } }
        gate.open()
        let report = try await render.value
        _ = try? await preview.value
        var cancelled = false
        if case .failure(.cancelled) = await slot.job.value { cancelled = true }
        let analyses = await studio.effectPreview.engine?.analyses

        #expect(stopped && cancelled, "the Preview job ran its analysis")
        #expect(report.analyses == 1 && analyses == 1 && report.clips.map(\.clip) == ["take1-1-1"])
        #expect(try Level.scratchFolders(package).isEmpty)
        await studio.settle()
    }

    /// The take 1 mic and two app tracks, `call` and `call2`, that captured the same reference, in a
    /// package with the take anchors.
    static func twoReferences() throws -> (session: Session, package: URL) {
        var fixture = try Level.Fixture(apps: ["call", "call2"])
        try fixture.add(take: 1, arm: 1, frames: Level.bleed.mic.count, uid: "usb", on: "mic")
        try fixture.add(take: 1, arm: 2, frames: Level.bleed.reference.count, uid: Level.Fixture.tap, on: "call")
        try fixture.add(take: 1, arm: 3, frames: Level.bleed.reference.count, uid: Level.Fixture.tap + "2", on: "call2")
        let package = try fixture.package([
            "take1-1-1": Level.bleed.mic, "take1-2-1": Level.bleed.reference, "take1-3-1": Level.bleed.reference,
        ])
        try FileManager.default.createDirectory(
            at: package.appending(path: captureFolderName), withIntermediateDirectories: true)
        for case .success(let recording) in fixture.anchors.values { try TakeAnchor.write(recording, in: package) }
        return (fixture.session, package)
    }

    /// The render of `clips` for `request` in `studio` while `gate` holds the Preview job of `slot`
    /// in its space check. `unwaited`: the render ended before the gate opened. `stopped`: the job
    /// ended cancelled, so it ran no analysis. It opens the gate.
    @MainActor static func renderWhileJobHeld(
        _ studio: Studio, _ gate: Gate, _ slot: DebleedSlot, _ clips: [ClipID], _ request: ClipRenderRequest
    ) async throws -> (report: ClipRenderReport, unwaited: Bool, stopped: Bool) {
        let ended = OSAllocatedUnfairLock(initialState: false)
        let render = Task { () async throws -> ClipRenderReport in
            defer { ended.withLock { $0 = true } }
            return try await studio.renderClips(clips, request: request) { _ in }
        }
        let unwaited = await untilOnMain("the render waited for the held Preview job") { ended.withLock { $0 } }
        gate.open()
        let report = try await render.value
        var stopped = false
        if case .failure(.cancelled) = await slot.job.value { stopped = true }
        return (report, unwaited, stopped)
    }

    /// C14, code gate 2 fix check 2.1 input (a): a Preview with the reference `call`, stopped during
    /// its analysis, then Reduce Bleed with the reference `call2`. The Preview key is no render key,
    /// so the render stops the job (held in its space check) with no wait for it, and runs its own
    /// analysis. Fail: the render waits for the whole Preview analysis and then discards it.
    @MainActor @Test func renderStopsPreviewJobOfOtherReference() async throws {
        let gate = Gate()
        defer { gate.open() }
        let (session, package) = try Self.twoReferences()
        let studio = try await Self.studio(session, package)
        studio.environment.freeBytes = { _ in
            gate.waitOnce()
            return 100_000_000_000
        }
        let preview = Task {
            try await studio.startEffectPreview(
                Level.request("call"), of: "take1-1-1", among: ["take1-1-1"], listen: .result)
        }
        await gate.entered()
        let slot = try #require(await studio.effectPreview.engine?.debleed)
        studio.stopEffectPreview()

        let held = try await Self.renderWhileJobHeld(studio, gate, slot, ["take1-1-1"], Level.request("call2"))
        _ = try? await preview.value
        let analyses = await studio.effectPreview.engine?.analyses

        #expect(held.unwaited && held.stopped, "the render waited for the Preview job, or the job ran its analysis")
        #expect(held.report.analyses == 1 && analyses == 1 && held.report.clips.map(\.clip) == ["take1-1-1"])
        #expect(try Level.scratchFolders(package).isEmpty)
        await studio.settle()
    }

    /// C14, code gate 2 fix check 2.1 input (b): the Preview of clip `a`, which the render plan leaves
    /// unchanged, has a key of `a` alone, which no render uses. Reduce Bleed on `a` and `b` stops that
    /// job (held in its space check) with no wait for it, and analyses `b` itself. Fail: the render
    /// waits for the whole Preview analysis and then discards it.
    @MainActor @Test func renderStopsPreviewJobOfUnchangedClip() async throws {
        let gate = Gate()
        defer { gate.open() }
        let (session, package) = try Self.halves()
        let studio = try await Self.studio(session, package)
        studio.environment.freeBytes = { _ in
            gate.waitOnce()
            return 100_000_000_000
        }
        let preview = Task {
            try await studio.startEffectPreview(Level.request(), of: "a", among: ["a", "b"], listen: .result)
        }
        await gate.entered()
        let slot = try #require(await studio.effectPreview.engine?.debleed)
        try #require(slot.key.clips.map(\.id) == ["a"])

        let held = try await Self.renderWhileJobHeld(studio, gate, slot, ["a", "b"], Level.request())
        _ = try? await preview.value

        #expect(held.unwaited && held.stopped, "the render waited for the Preview job, or the job ran its analysis")
        #expect(held.report.unchanged == ["a"] && held.report.clips.map(\.clip) == ["b"])
        #expect(held.report.analyses == 1)
        #expect(try Level.scratchFolders(package).isEmpty)
        await studio.settle()
    }

    /// C15: a sheet close while a debleed Preview call resolves its request wins. The call throws
    /// nothing, starts no analysis, and leaves no folder.
    @MainActor @Test func closeDuringResolveStartsNoAnalysis() async throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let studio = try await Self.studio(fixture.session, package)
        studio.environment.effectPreviewResolved = { [weak studio] in await studio?.closeEffectPreview() }

        try await studio.startEffectPreview(Level.request(), of: "take1-1-1", among: ["take1-1-1"], listen: .result)
        let analyses = await studio.effectPreview.engine?.analyses ?? 0

        #expect(studio.effectPreviewState == .stopped && analyses == 0)
        #expect(try Level.scratchFolders(package).isEmpty)
        await studio.settle()
    }
}
