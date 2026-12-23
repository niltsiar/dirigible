import Foundation
import Testing
import os

@testable import DirigibleAudio
@testable import DirigibleCore

/// A debleed render refuses a take file that iCloud removed from this Mac before it reads one
/// (decision 0087 D12), criterion C5 a to c and f of run 2026-12-23-release-9-hardening.
extension DebleedLevelTests {
    /// The download check of a Mac where the files with the names `evicted` are only in iCloud.
    static func here(without evicted: Set<String>) -> @Sendable (URL) -> Bool {
        { !evicted.contains($0.lastPathComponent) }
    }

    /// The render of `request` on the take 1 mic clip with the files `evicted` not on this Mac, and
    /// the largest count of scratch folders that a call of its closures saw.
    static func evicted(
        _ evicted: Set<String>, _ request: ClipRenderRequest, of session: Session, in package: URL
    ) -> (result: Result<ClipRenderOutcome, ClipRenderError>, folders: Int) {
        let folders = OSAllocatedUnfairLock(initialState: 0)
        let count: @Sendable () -> Void = {
            let now = (try? Self.scratchFolders(package).count) ?? 0
            folders.withLock { $0 = max($0, now) }
        }
        let isHere = here(without: evicted)
        let result = Result { () throws(ClipRenderError) in
            try renderRequest(
                ["take1-1-1"], request: request, of: session, in: package, freeBytes: { .max },
                isDownloaded: { url in
                    count()
                    return isHere(url)
                },
                isCancelled: {
                    count()
                    return false
                })
        }
        return (result, folders.withLock { $0 })
    }

    /// C5 a: only the reference take file is not on this Mac.
    @Test func anEvictedReferenceRefusesBeforeTheScratch() throws {
        let (fixture, package) = try Self.package([(Self.bleed.mic, Self.bleed.reference)])
        let before = try Self.contents(package)

        let (result, folders) = Self.evicted(["take1-2-1.wav"], Self.request(), of: fixture.session, in: package)

        #expect(throws: ClipRenderError.notDownloaded(file: "take1-2-1.wav")) { _ = try result.get() }
        #expect(folders == 0)
        let same = try Self.contents(package) == before
        #expect(same, "the render changed the package")
    }

    /// C5 b: only the mic take file is not on this Mac.
    @Test func anEvictedMicRefusesBeforeTheScratch() throws {
        let (fixture, package) = try Self.package([(Self.bleed.mic, Self.bleed.reference)])
        let before = try Self.contents(package)

        let (result, folders) = Self.evicted(["take1-1-1.wav"], Self.request(), of: fixture.session, in: package)

        #expect(throws: ClipRenderError.notDownloaded(file: "take1-1-1.wav")) { _ = try result.get() }
        #expect(folders == 0)
        let same = try Self.contents(package) == before
        #expect(same, "the render changed the package")
    }

    /// C5 c: a de-clip on a clip with a stored bleed level renders that level again, so it reads the
    /// reference. The refusal comes before the de-clip level, so no de-clip file stays.
    @Test func aDeclipUnderAnEvictedReferenceWritesNoFile() throws {
        var (fixture, package) = try Self.package([(Self.bleed.mic, Self.bleed.reference)])
        try Self.store(["take1-2-1"], on: "take1-1-1", in: &fixture.session)
        let before = try Self.contents(package)

        let (result, folders) = Self.evicted(["take1-2-1.wav"], Self.declip, of: fixture.session, in: package)

        #expect(throws: ClipRenderError.notDownloaded(file: "take1-2-1.wav")) { _ = try result.get() }
        #expect(folders == 0)
        let same = try Self.contents(package) == before
        #expect(same, "the render changed the package")
    }

    /// C5 f: a plan of two bleed entries (two Strengths, two takes) beside the ready analysis of the
    /// first one. The second entry with an evicted reference refuses. The near inputs: the evicted
    /// reference of the ready analysis refuses nothing, and neither does one that no pair of the
    /// entry needs, the reference of another take.
    @Test func onlyTheEntryOfTheReadyAnalysisHasNoCheck() throws {
        let made = try Self.package([(Self.bleed.mic, Self.bleed.reference), (Self.bleed.mic, Self.bleed.reference)])
        let (session, package) = (made.fixture.session, made.package)
        let files: [FileID] = ["take1-2-1", "take2-2-1"]
        let first = try #require(Debleed(reference: "call", decibels: 10, files: files))
        let second = try #require(Debleed(reference: "call", decibels: 14, files: files))
        let entries = [
            (clips: ["take1-1-1"] as [ClipID], request: ClipRenderRequest(Treatment(.debleed(first)))),
            (clips: ["take2-1-1"] as [ClipID], request: ClipRenderRequest(Treatment(.debleed(second)))),
        ]
        func render(_ count: Int, ready: Bool, evicted: String) throws -> ClipRenderOutcome {
            let plan = ClipRenderPlan(
                session: session, lowered: session, levels: [Array(entries[..<count])], unchanged: [],
                asksBleed: true)
            let analysis: DebleedAnalysis? =
                ready
                ? try debleedAnalysis(
                    ["take1-1-1"], first, of: session, in: package, scratch: makeDebleedScratch(in: package),
                    progress: { _ in }, isCancelled: { false }) : nil
            return try renderLevels(
                plan, in: package, freeBytes: { .max }, isDownloaded: Self.here(without: [evicted]),
                analysis: analysis)
        }

        #expect(throws: ClipRenderError.notDownloaded(file: "take2-2-1.wav")) {
            _ = try render(2, ready: true, evicted: "take2-2-1.wav")
        }
        #expect(try Self.scratchFolders(package).isEmpty)
        let reused = try render(2, ready: true, evicted: "take1-2-1.wav")
        #expect(reused.clips.map(\.clip) == ["take1-1-1", "take2-1-1"] && reused.analyses == 1)
        let alone = try render(1, ready: false, evicted: "take2-2-1.wav")
        #expect(alone.clips.map(\.clip) == ["take1-1-1"])
    }
}
