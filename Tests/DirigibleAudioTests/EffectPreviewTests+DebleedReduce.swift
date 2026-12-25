import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// The run outputs pass of a Preview window (step `reduce`, decision 0087 D12): the folder of the
/// analysis holds the analysis and one run output set at most, and a close waits for the window
/// render (criterion C12 of the bleed-removal run, code gate 1 item 2).
extension EffectPreviewTests {
    /// The names of the files in the scratch folder of `package`.
    static func scratchNames(_ package: URL) throws -> [String] {
        guard let name = try Level.scratchFolders(package).first else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: package.appending(path: name).path)
    }

    /// The run output WAVs and the channel outputs in `names`.
    static func outputSets(_ names: [String]) -> (wavs: Int, channels: Int) {
        (names.count { $0.hasSuffix(".wav") }, names.count { $0.hasSuffix("-out.f32") })
    }

    /// A newer call supersedes a window in its run outputs pass (held after its first block), or
    /// after the pass (held before its window render). The superseded call leaves no output file, and
    /// after the next window at another Strength the folder holds one run output and no channel output.
    @Test(arguments: [false, true]) func supersededWindowLeavesOneOutputSet(afterReduce: Bool) async throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let session = fixture.session
        let gate = Gate()
        defer { gate.open() }
        let preview = EffectPreview(
            package: { package }, output: .offline, rate: Level.rate,
            addedStage: {
                if afterReduce { gate.waitOnce() }
                return TestStage()
            },
            progress: { if !afterReduce && $0.step == .reduce && $0.fraction > 0 { gate.waitOnce() } }, ended: { _ in })
        let window = try Self.window(session, in: package)

        preview.supersede(1)
        let first = Task { try await preview.play(window, of: session, listen: .result, number: 1) }
        await gate.entered()
        preview.supersede(2)
        gate.open()
        let dropped = try await first.value
        let left = Self.outputSets(try Self.scratchNames(package))
        preview.supersede(3)
        let played = try await preview.play(
            Self.window(session, in: package, decibels: 12), of: session, listen: .result, number: 3)
        let names = try Self.scratchNames(package)

        #expect(!dropped && played)
        #expect(left == (0, 0), "\(left)")
        #expect(Self.outputSets(names) == (1, 0), "\(names)")
    }

    /// A close (`removeAnalysis`) while a window runs its run outputs pass returns after the window
    /// render ends, and no scratch folder stays.
    @Test func closeDuringReduceLeavesNoFolder() async throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let session = fixture.session
        let gate = Gate()
        defer { gate.open() }
        let preview = EffectPreview(
            package: { package }, output: .offline, rate: Level.rate,
            progress: { if $0.step == .reduce && $0.fraction > 0 { gate.waitOnce() } }, ended: { _ in })
        let window = try Self.window(session, in: package)

        preview.supersede(1)
        let play = Task { try await preview.play(window, of: session, listen: .result, number: 1) }
        await gate.entered()
        preview.supersede(2)
        let removal = Task { await preview.removeAnalysis(2) }
        try #require(await untilHolds("the close did not start") { await preview.debleed?.key == nil })
        gate.open()
        await removal.value
        let folders = try Level.scratchFolders(package)
        let dropped = try await play.value

        #expect(!dropped && folders.isEmpty, "\(folders)")
    }

    /// Item 11: after the window render of call 1, a close removes the analysis and call 3 of the
    /// same key makes a new one. Call 1 then keeps no run output, so a later window at the same
    /// Strength reads the outputs of call 3, which exist.
    @Test func supersededCallKeepsNoOutputs() async throws {
        let (fixture, package) = try Level.package([(Level.bleed.mic, Level.bleed.reference)])
        let session = fixture.session
        let gate = AsyncGate()
        defer { gate.open() }
        let preview = EffectPreview(
            package: { package }, output: .offline, rate: Level.rate,
            rendered: { if $0 == 1 { await gate.wait() } }, ended: { _ in })
        let window = try Self.window(session, in: package)
        let later = try Self.window(session, in: package, playhead: Frames(20 * Level.rate))

        preview.supersede(1)
        let first = Task { try await preview.play(window, of: session, listen: .result, number: 1) }
        await gate.entered()
        preview.supersede(2)
        await preview.removeAnalysis(2)
        preview.supersede(3)
        let third = try await preview.play(window, of: session, listen: .result, number: 3)
        gate.open()
        let dropped = try await first.value
        preview.supersede(4)
        let fourth: Result<Bool, StudioError>
        do { fourth = .success(try await preview.play(later, of: session, listen: .result, number: 4)) } catch {
            fourth = .failure(error)
        }

        #expect(third && !dropped)
        #expect(fourth == .success(true))
    }
}
