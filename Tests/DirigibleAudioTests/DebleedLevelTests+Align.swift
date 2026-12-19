import Accelerate
import Foundation
import Testing
import os

@testable import DirigibleAudio
@testable import DirigibleCore

/// The alignment and the pair edges of a debleed run (decision 0087 D4, choice 3): progress and
/// cancel in each state of the run, and the output at the edges of the segment pairs (C12, C22).
extension DebleedLevelTests {
    /// The states of a debleed run, in order.
    enum RunState: CaseIterable, Sendable {
        case lag, drift, directions, suppressor
    }

    /// The state of the debleed run of `package`, from the files in its scratch folder: none in the
    /// lag search, no file of a channel run in the drift passes, a direction file before the
    /// suppressor, and a channel output in the suppressor. Nil with no scratch folder.
    static func runState(_ package: URL) -> RunState? {
        guard let folder = try? scratchFolders(package).first,
            let names = try? FileManager.default.contentsOfDirectory(atPath: package.appending(path: folder).path)
        else { return nil }
        if names.contains(where: { $0.hasSuffix("-out.f32") }) { return .suppressor }
        if names.contains(where: { $0.contains("-direction-") }) { return .directions }
        return names.isEmpty ? .lag : .drift
    }

    /// Take 1 with the mic take file `mic` and the reference cut at each second of `edges` into the
    /// take files of segments 1, 2, and on, in a package with the take anchors.
    static func segmented(_ mic: [Float], _ reference: [Float], edges: [Int]) throws -> (fixture: Fixture, package: URL)
    {
        var fixture = try Fixture()
        try fixture.add(take: 1, arm: 1, frames: mic.count, uid: "usb", on: "mic")
        var samples: [FileID: [Float]] = ["take1-1-1": mic]
        let bounds = [0] + edges.map { $0 * rate } + [reference.count]
        for segment in 1..<bounds.count {
            let frames = bounds[segment - 1]..<bounds[segment]
            try fixture.add(
                take: 1, arm: 2, segment: segment, frames: frames.count, first: frames.lowerBound, uid: Fixture.tap,
                on: "call")
            samples[FileID("take1-2-\(segment)")] = Array(reference[frames])
        }
        let package = try fixture.package(samples)
        try FileManager.default.createDirectory(
            at: package.appending(path: captureFolderName), withIntermediateDirectories: true)
        for case .success(let recording) in fixture.anchors.values { try TakeAnchor.write(recording, in: package) }
        return (fixture, package)
    }

    /// The cut of `output` under `mic` in `frames`, in dB.
    static func cut(_ output: [Float], _ mic: [Float], _ frames: Range<Int>) -> Double {
        let (input, left) = (vDSP.floatToDouble(Array(mic[frames])), vDSP.floatToDouble(Array(output[frames])))
        return 10 * log10(vDSP.sumOfSquares(input) / vDSP.sumOfSquares(left))
    }

    /// The samples of the file of clip `clip` after a render, by take file frame from `first`.
    static func output(_ clip: ClipID, of session: Session, in package: URL, from first: Int) throws -> ArraySlice<
        Float
    > {
        let file = try #require(session.clip(clip)?.clip.file)
        let offset = try #require(session.files[file]?.origin?.offset.count)
        return try samples(of: file, in: session, package: package)[(first - offset)...]
    }

    /// One step of a 24-bit sample.
    static let step: Float = 1.0 / 8_388_608

    /// C12: the second `isCancelled` in each state of the run cancels it there: no file of the
    /// package changes, no scratch folder stays, and at most one more check runs. A state with one
    /// check, as the check after the alignment, does not cancel.
    @Test(arguments: RunState.allCases)
    func cancelInEachStateLeavesNoFile(state: RunState) throws {
        let (fixture, package) = try Self.package([(Self.bleed.mic, Self.bleed.reference)])
        let before = try Self.contents(package)
        let checks = OSAllocatedUnfairLock(initialState: (inState: 0, cancelled: false, after: 0))

        let result = Self.result(fixture.session, in: package) {
            let now = Self.runState(package)
            return checks.withLock { checks in
                if checks.cancelled { checks.after += 1 }
                if now == state { checks.inState += 1 }
                checks.cancelled = checks.cancelled || checks.inState == 2
                return checks.cancelled
            }
        }

        #expect(throws: ClipRenderError.cancelled) { try result.get() }
        #expect(checks.withLock { $0.after } <= 1)
        #expect(try Self.contents(package) == before)
        #expect(try Self.scratchFolders(package).isEmpty)
    }

    /// The alignment gives progress: values over 0 come in the lag search and the drift passes,
    /// they rise, and they stay under each value of the directions, which end at 1.
    @Test func alignmentReportsProgress() throws {
        let (fixture, package) = try Self.package([(Self.bleed.mic, Self.bleed.reference)])
        let values = OSAllocatedUnfairLock(initialState: (aligning: [Double](), later: [Double]()))

        _ = try Self.result(
            fixture.session, in: package,
            progress: { value in
                let state = Self.runState(package)
                let aligning = state == .lag || state == .drift
                values.withLock { aligning ? $0.aligning.append(value) : $0.later.append(value) }
            },
            isCancelled: { false }
        ).get()

        let (aligning, later) = values.withLock { $0 }
        #expect(aligning.contains { $0 > 0 } && aligning == aligning.sorted(), "\(aligning.prefix(20))")
        #expect((aligning.last ?? 1) <= (later.min() ?? 0) && later.max() == 1)
    }

    /// Code gate 1 item 13: the render reports a value only when the progress rises by 0.1 % or more,
    /// so the app makes about 1000 main-actor tasks at most, not one for each block of the analysis.
    /// The directions report from two threads, so the values under 1 are checked in order of size.
    @Test func progressRisesInSteps() throws {
        let (fixture, package) = try Self.package([(Self.bleed.mic, Self.bleed.reference)])
        let values = OSAllocatedUnfairLock(initialState: [Double]())

        let record: @Sendable (Double) -> Void = { value in values.withLock { $0.append(value) } }
        _ = try Self.render(["take1-1-1"], of: fixture.session, in: package, progress: record)

        let seen = values.withLock { $0 }
        let sorted = seen.filter { $0 < 1 }.sorted()
        #expect(seen.count <= 1_000 && seen.last == 1, "\(seen.count) values")
        #expect(zip(sorted, sorted.dropFirst()).allSatisfy { $1 - $0 >= 0.001 }, "\(sorted.prefix(20))")
    }

    /// C22, plan gate 1 item 22: one canceller runs over the reference segments of the take, so no
    /// filter state switches at a pair edge. After the -20 ms lag step, the cut of the 50 ms after
    /// the edge is within 3 dB of the same take with no step (probe 36.98 against 36.98). After the
    /// +20 ms step, where 20 ms of the guest is in no reference file, it is 6 dB or more: the filter
    /// span still holds the guest before the edge at the old lag (render 7.50 dB; probe 12.17).
    @Test func pairEdgeHasNoSwitch() throws {
        let moves: [BleedFixture.Move] = [
            .init(second: 70, milliseconds: 20, decibels: 0), .init(second: 130, milliseconds: -20, decibels: 0),
        ]
        let cuts = try [BleedFixture(bleedDecibels: 10, moves: moves), BleedFixture(bleedDecibels: 10)].map { take in
            let (fixture, package) = try Self.segmented(take.mic, take.reference, edges: [70, 130])
            let session = try Self.render(["take1-1-1"], of: fixture.session, in: package).session
            let output = Array(try Self.output("take1-1-1", of: session, in: package, from: 0))
            return [70, 130].map { Self.cut(output, take.mic, $0 * Self.rate..<$0 * Self.rate + Self.rate / 20) }
        }

        #expect(cuts[0][0] >= 6, "+20 ms step: \(cuts)")
        #expect(abs(cuts[0][1] - cuts[1][1]) <= 3, "-20 ms step: \(cuts)")
    }

    /// C22, plan gate 1 item 22: the guest stops at the edge, and the pair after it has no lag (the
    /// reference holds another voice). The estimate of the pair before runs on with a silent
    /// reference: the cut of the 50 ms after the edge is 30 dB or more (probe 36.22 dB; a hard switch
    /// to the mic gives 0.00 dB), and from one filter span after the edge the output is the mic.
    @Test func noLagPairAfterRenderedPair() throws {
        let (edge, end) = (70 * Self.rate, 100 * Self.rate)
        var guest = Array(Self.long.reference[0..<end])
        guest.replaceSubrange(edge..., with: repeatElement(0, count: end - edge))
        let bleed = BleedConversation.path(guest, seed: 1, milliseconds: 30, decibels: -42)
        let noise = vDSP.doubleToFloat(vDSP.multiply(1e-4, gauss(stream: 99, count: end)))
        let mic = vDSP.add(Array(Self.long.host[0..<end]), vDSP.add(bleed, noise))
        let other = BleedConversation.level(BleedFixture.voice(seed: 3, count: end - edge), decibels: -20)
        let (fixture, package) = try Self.segmented(
            mic, Array(guest[0..<edge]) + vDSP.doubleToFloat(other), edges: [70])

        let session = try Self.render(["take1-1-1"], of: fixture.session, in: package).session

        let output = Array(try Self.output("take1-1-1", of: session, in: package, from: 0))
        let parameters = BleedCanceller.Parameters(sampleRate: Self.rate)
        let span = edge + parameters.partitions * parameters.blockSize
        #expect(Self.cut(output, mic, edge..<edge + Self.rate / 20) >= 30)
        let differences = (span..<end).map { abs(output[$0] - mic[$0]) }
        let differs = differences.filter { $0 > Self.step }
        #expect(differs.isEmpty, "\(differs.count) frames, largest \(differences.max()! / Self.step) steps")
    }

    /// C22: a 60 s intro with no reference speech before the guest joins passes through. A clip in
    /// the intro keeps its file and counts as skipped, and the output of a clip from the intro into
    /// the talk equals the mic in the intro.
    @Test func introPairPassesThrough() throws {
        let intro = Array(Self.long.host[40 * Self.rate..<100 * Self.rate])
        let mic = intro + Self.bleed.mic
        let reference = [Float](repeating: 0, count: intro.count) + Self.bleed.reference
        var (fixture, package) = try Self.segmented(mic, reference, edges: [60])
        try fixture.session.removeClips(["take1-1-1"])
        let seconds = { (count: Int) in Frames(count * Self.rate) }
        try fixture.session.place(
            Clip(id: "intro", file: "take1-1-1", start: 0, offset: 0, length: seconds(30)), on: "mic")
        try fixture.session.place(
            Clip(id: "talk", file: "take1-1-1", start: seconds(30), offset: seconds(30), length: seconds(130)),
            on: "mic")

        let outcome = try Self.render(["intro", "talk"], of: fixture.session, in: package)

        #expect(outcome.skipped == ["intro": .noPair])
        #expect(outcome.session.clip("intro")?.clip.file == "take1-1-1")
        let output = try Self.output("talk", of: outcome.session, in: package, from: 30 * Self.rate)
        let differences = (30 * Self.rate..<intro.count).map {
            abs(output[output.startIndex + $0 - 30 * Self.rate] - mic[$0])
        }
        let differs = differences.filter { $0 > Self.step }
        #expect(differs.isEmpty, "\(differs.count) frames, largest \(differences.max()! / Self.step) steps")
    }
}
