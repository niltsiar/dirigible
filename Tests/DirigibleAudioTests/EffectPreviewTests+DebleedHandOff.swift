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
