import AVFoundation
import Foundation
import Testing
import os

@testable import DirigibleAudio
@testable import DirigibleCore

/// The render of a debleed level (decision 0087 D4 to D6, choice 3): the run of each mic take file,
/// the two directions, the scratch folder, and the clips that keep their file (C5, C12, C13, C22).
extension DebleedLevelTests {
    typealias Fixture = DebleedRequestTests.Fixture

    /// 100 s of the fixture: under 60 s of reference speech blocks, so the forward direction runs.
    static let bleed = BleedFixture().excerpt(0..<100)
    /// The whole fixture: both directions run.
    static let long = BleedFixture()

    /// One take for each pair of `takes`: the mic take file on `mic` and the reference take file on
    /// `reference`, in a package with the take anchors. The reference track `call` is an app track,
    /// and any other is a device track. With `right`, the mic track and the take 1 mic are stereo,
    /// with `right` as the second channel.
    static func package(
        _ takes: [(mic: [Float], reference: [Float])], reference: TrackID = "call", right: [Float]? = nil
    ) throws -> (fixture: Fixture, package: URL) {
        let device = reference != "call"
        var fixture = try device ? Fixture(apps: [], devices: [reference]) : Fixture()
        if right != nil {
            try fixture.session.setLayout(.stereo, route: .device(uid: "usb", channels: .stereo(1, 2)), track: "mic")
        }
        var samples: [FileID: [Float]] = [:]
        for (index, take) in takes.enumerated() {
            let mic = try fixture.add(
                take: index + 1, arm: 1, frames: take.mic.count, uid: "usb", on: "mic",
                layout: right == nil ? .mono : .stereo)
            let call = try fixture.add(
                take: index + 1, arm: 2, frames: take.reference.count, uid: device ? "usb2" : Fixture.tap,
                on: reference)
            (samples[FileID(mic.rawValue)], samples[FileID(call.rawValue)]) = (take.mic, take.reference)
        }
        let package = try fixture.package(samples)
        if let right, let left = takes.first?.mic {
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            ]
            let file = try AVAudioFile(
                forWriting: package.appending(path: clipsFolderName).appending(path: "take1-1-1.wav"),
                settings: settings)
            try file.write(from: try pcmBuffer([left, right]))
        }
        try FileManager.default.createDirectory(
            at: package.appending(path: captureFolderName), withIntermediateDirectories: true)
        for case .success(let recording) in fixture.anchors.values { try TakeAnchor.write(recording, in: package) }
        return (fixture, package)
    }

    static func render(
        _ clips: [ClipID], of session: Session, in package: URL,
        progress: @escaping @Sendable (Double) -> Void = { _ in },
        isCancelled: @escaping @Sendable () -> Bool = { false }
    ) throws(ClipRenderError) -> ClipRenderOutcome {
        try renderRequest(
            clips, request: request(), of: session, in: package, freeBytes: { .max }, isDownloaded: { _ in true },
            progress: progress, isCancelled: isCancelled)
    }

    /// `render` of the take 1 mic clip, with its error as a value.
    static func result(
        _ session: Session, in package: URL, progress: @escaping @Sendable (Double) -> Void = { _ in },
        isCancelled: @escaping @Sendable () -> Bool
    ) -> Result<ClipRenderOutcome, ClipRenderError> {
        Result { () throws(ClipRenderError) in
            try render(["take1-1-1"], of: session, in: package, progress: progress, isCancelled: isCancelled)
        }
    }

    /// The frames of channel `channel` of the WAV of `file` in `package`.
    static func samples(of file: FileID, in session: Session, package: URL, channel: Int = 0) throws -> [Float] {
        let path = try #require(session.files[file]?.path)
        let audio = try AVAudioFile(forReading: package.appending(path: clipsFolderName).appending(path: path))
        let buffer = try #require(
            AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length)))
        try audio.read(into: buffer)
        return Array(UnsafeBufferPointer(start: buffer.floatChannelData![channel], count: Int(buffer.frameLength)))
    }

    /// Each file of `package` by its path in the package, with its bytes.
    static func contents(_ package: URL) throws -> [String: Data] {
        var contents: [String: Data] = [:]
        let enumerator = try #require(FileManager.default.enumerator(at: package, includingPropertiesForKeys: nil))
        for case let url as URL in enumerator where !url.hasDirectoryPath {
            contents[url.path.replacingOccurrences(of: package.path, with: "")] = try Data(contentsOf: url)
        }
        return contents
    }

    static func scratchFolders(_ package: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: package.path).filter { $0.hasPrefix(".debleed-") }
    }

    /// C5: with no guest in the mic no pair has a lag, so the request refuses with the no-bleed
    /// refusal, and the package bytes do not change.
    @Test func zeroBleedKeepsMic() throws {
        let (fixture, package) = try Self.package([(Self.bleed.host, Self.bleed.reference)])
        let before = try Self.contents(package)

        #expect(throws: ClipRenderError.debleed(.noBleed)) {
            try Self.render(["take1-1-1"], of: fixture.session, in: package)
        }

        #expect(try Self.contents(package) == before)
    }

    /// C22, code gate 1 item 21: the clips of the take with no bleed keep their clips and count once,
    /// as skipped: one on the take file, one on a stored debleed level of another Strength, and one
    /// on a stored rumble level, which the plan lowers under a new debleed level. The clip of the
    /// take with bleed gets its debleed level. Fail: the stored debleed level is gone, and the rumble
    /// level renders again and counts as rendered too.
    @Test func noLagClipKeepsItsFile() throws {
        let made = try Self.package([
            (Self.bleed.mic, Self.bleed.reference), (Self.bleed.host, Self.bleed.reference),
        ])
        var session = made.fixture.session
        let take = try #require(session.clip("take2-1-1")?.clip)
        let third = Frames(Self.bleed.host.count / 3)
        let stored = try #require(Debleed(reference: "call", decibels: 14, files: ["take1-2-1", "take2-2-1"]))
        for (id, treatment) in [("take2 RB", Treatment(.debleed(stored))), ("take2 RU", Treatment(.rumble(.standard)))]
            as [(FileID, Treatment)]
        {
            let origin = RenderOrigin(source: "take2-1-1", offset: 0, treatment: treatment, addedGain: .zero)
            try session.addFile(
                AudioFile(id: id, path: "\(id.rawValue).wav", layout: .mono, length: take.length, origin: origin))
        }
        try session.removeClips(["take2-1-1"])
        let (two, rest) = (third + third, take.length - third - third)
        try session.place(
            Clip(id: "take2-1-1", file: "take2-1-1", start: take.start, offset: 0, length: third), on: "mic")
        try session.place(
            Clip(id: "b", file: "take2 RB", start: take.start + third, offset: third, length: third), on: "mic")
        try session.place(
            Clip(id: "c", file: "take2 RU", start: take.start + two, offset: two, length: rest), on: "mic")

        let outcome = try Self.render(["take1-1-1", "take2-1-1", "b", "c"], of: session, in: made.package)

        #expect(outcome.skipped == ["take2-1-1": .noPair, "b": .noPair, "c": .noPair])
        for clip in ["take2-1-1", "b", "c"] as [ClipID] {
            #expect(outcome.session.clip(clip)?.clip == session.clip(clip)?.clip, "\(clip)")
        }
        #expect(outcome.clips.map(\.clip) == ["take1-1-1"] && outcome.made.count == 1)
        let rendered = try #require(outcome.session.clip("take1-1-1")?.clip.file)
        #expect(outcome.session.files[rendered]?.origin?.treatment.debleed?.files == ["take1-2-1", "take2-2-1"])
    }

    /// C19, code gate 2 item 4: the mic clips of both takes on a stored level of declip and rumble,
    /// so the declip level under the debleed level renders each clip first. The debleed level skips
    /// the clip of the take with no bleed: it keeps its clip and gets no repair record, so the Repair
    /// banner reports no repair on it. The near input: the rendered clip keeps its record. Fail: the
    /// record of the skipped clip stays.
    @Test func skippedClipHasNoRepairRecord() throws {
        let made = try Self.package([
            (Self.bleed.mic, Self.bleed.reference), (Self.bleed.host, Self.bleed.reference),
        ])
        var session = made.fixture.session
        let both = try #require(Treatment([.declip(.standard), .rumble(.standard)]))
        for take in [1, 2] {
            let (id, file) = (ClipID("take\(take)-1-1"), FileID("take\(take) DR"))
            let clip = try #require(session.clip(id)?.clip)
            let origin = RenderOrigin(source: FileID(id.rawValue), offset: 0, treatment: both, addedGain: .zero)
            try session.addFile(
                AudioFile(id: file, path: "\(file.rawValue).wav", layout: .mono, length: clip.length, origin: origin))
            try session.removeClips([id])
            try session.place(Clip(id: id, file: file, start: clip.start, offset: 0, length: clip.length), on: "mic")
        }

        let outcome = try Self.render(["take1-1-1", "take2-1-1"], of: session, in: made.package)

        #expect(outcome.skipped == ["take2-1-1": .noPair])
        #expect(outcome.session.clip("take2-1-1")?.clip == session.clip("take2-1-1")?.clip)
        #expect(outcome.clips.map(\.clip) == ["take1-1-1"])
        #expect(Set(outcome.repairs.keys) == ["take1-1-1"], "\(outcome.repairs)")
    }

    /// C13: Restore Original Audio after a debleed render gives the clip the mic take file again.
    @Test func restoreOriginalUndoesDebleed() throws {
        let (fixture, package) = try Self.package([(Self.bleed.mic, Self.bleed.reference)])
        var session = try Self.render(["take1-1-1"], of: fixture.session, in: package).session
        let rendered = try #require(session.clip("take1-1-1")?.clip.file)
        let output = try Self.samples(of: rendered, in: session, package: package)

        try session.restoreOriginals(["take1-1-1"])

        #expect(rendered != "take1-1-1" && output != Self.bleed.mic)
        #expect(session.clip("take1-1-1")?.clip == fixture.session.clip("take1-1-1")?.clip)
    }

    /// C22: a 20 s clip reads its span from the run output of its take file, so its samples equal
    /// the same frames of the render of a clip over the whole take file.
    @Test func shortClipReadsPairOutput() throws {
        let (whole, package) = try Self.package([(Self.bleed.mic, Self.bleed.reference)])
        var short = whole
        let (offset, length) = (Frames(40 * Self.rate), Frames(20 * Self.rate))
        try short.session.removeClips(["take1-1-1"])
        try short.session.place(
            Clip(id: "take1-1-1", file: "take1-1-1", start: offset, offset: offset, length: length), on: "mic")

        let long = try Self.render(["take1-1-1"], of: whole.session, in: package).session
        let part = try Self.render(["take1-1-1"], of: short.session, in: package).session

        let longFile = try #require(long.clip("take1-1-1")?.clip.file)
        let partFile = try #require(part.clip("take1-1-1")?.clip.file)
        let (longStart, partStart) = try (
            #require(long.files[longFile]?.origin?.offset.count), #require(part.files[partFile]?.origin?.offset.count)
        )
        let longSamples = try Self.samples(of: longFile, in: long, package: package)
        let partSamples = try Self.samples(of: partFile, in: part, package: package)
        let span = offset.count..<offset.count + length.count
        #expect(
            Array(partSamples[span.lowerBound - partStart..<span.upperBound - partStart])
                == Array(longSamples[span.lowerBound - longStart..<span.upperBound - longStart]))
        #expect(partStart > longStart, "the short clip run starts later in the take file")
    }

    static var rate: Int { BleedFixture.rate }

    /// Plan gate 1 item 22: a non-finite sample of the run output refuses the render through
    /// `RepairSetup.checkFinite`, and no file stays. The NaN is in the mic after the pair, where the
    /// output is the mic.
    @Test func nonFiniteOutputRefuses() throws {
        var mic = Self.bleed.mic
        mic[97 * Self.rate] = .nan
        let (fixture, package) = try Self.package([(mic, Array(Self.bleed.reference[0..<95 * Self.rate]))])
        let before = try Self.contents(package)

        #expect {
            try Self.render(["take1-1-1"], of: fixture.session, in: package)
        } throws: { error in
            guard case ClipRenderError.nonFiniteSample = error else { return false }
            return true
        }

        #expect(try Self.contents(package) == before)
    }

    /// C12: the scratch folder goes at each end of the job: done, throw, and cancel.
    @Test func scratchGoneAfterEachEnd() throws {
        let (fixture, package) = try Self.package([(Self.bleed.mic, Self.bleed.reference)])
        let (silent, silentPackage) = try Self.package([(Self.bleed.host, Self.bleed.reference)])
        let calls = OSAllocatedUnfairLock(initialState: 0)

        _ = try Self.render(["take1-1-1"], of: fixture.session, in: package)
        let done = try Self.scratchFolders(package)
        #expect(throws: ClipRenderError.debleed(.noBleed)) {
            try Self.render(["take1-1-1"], of: silent.session, in: silentPackage)
        }
        #expect(throws: ClipRenderError.cancelled) {
            try Self.render(
                ["take1-1-1"], of: fixture.session, in: package,
                isCancelled: {
                    calls.withLock { calls in
                        calls += 1
                        return calls > 20
                    }
                })
        }

        let thrown = try Self.scratchFolders(silentPackage)
        #expect(done.isEmpty && thrown.isEmpty)
        #expect(try Self.scratchFolders(package).isEmpty)
    }

    /// Polls `condition` every millisecond, up to the hang bound of the run (`DIRIGIBLE_WAIT_LIMIT`
    /// seconds, else 600). True when it holds.
    static func poll(_ condition: () -> Bool) -> Bool {
        let end = Date.now.addingTimeInterval(
            TimeInterval(ProcessInfo.processInfo.environment["DIRIGIBLE_WAIT_LIMIT"].flatMap { Int($0) } ?? 600))
        while !condition() {
            guard Date.now < end else { return false }
            usleep(1_000)
        }
        return true
    }

    /// C12: a cancel stops both directions within one block. The other direction, on a thread of the
    /// test, is in its check when the cancel comes: it makes that one block, and then stops with no
    /// call of a caller closure. A direction that starts after the cancel, as the second iteration
    /// of `concurrentPerform` does on the calling thread when the pool has no free thread, makes no
    /// block.
    @Test func cancelStopsBothDirectionsWithinOneBlock() {
        // The calls of `isCancelled`, its first true, the calls of both closures after it, the end of
        // the cancelling step, and the blocks of the other direction.
        let state = OSAllocatedUnfairLock(
            initialState: (
                calls: 0, cancelled: false, checksAfter: 0, reportsAfter: 0, stepped: false, otherBlocks: Int?.none
            ))
        let report = { @Sendable (_: Int) in state.withLock { if $0.cancelled { $0.reportsAfter += 1 } } }
        let steps = DebleedDirectionSteps(progress: report) {
            let (call, cancelled) = state.withLock { state in
                if state.cancelled { state.checksAfter += 1 }
                state.calls += 1
                return (state.calls, state.cancelled)
            }
            switch call {
            case 1:
                _ = Self.poll { state.withLock { $0.stepped } }
                return false
            case 2:
                state.withLock { $0.cancelled = true }
                return true
            default:
                return cancelled
            }
        }
        Thread {
            var blocks = 0
            while steps.step(1) { blocks += 1 }
            state.withLock { [blocks] in $0.otherBlocks = blocks }
        }.start()

        #expect(Self.poll { state.withLock { $0.calls } == 1 })
        let cancelling = steps.step(1)
        state.withLock { $0.stepped = true }
        let later = steps.step(1)

        #expect(Self.poll { state.withLock { $0.otherBlocks } != nil })
        let ended = state.withLock { $0 }
        #expect(!cancelling && !later && ended.otherBlocks == 1, "\(ended)")
        #expect(ended.checksAfter == 0 && ended.reportsAfter == 0, "\(ended)")
    }

    /// Plan gate 2 item 6: while one direction waits in a slow `isCancelled`, the other direction
    /// keeps making blocks, because no caller closure runs under the lock of the steps. The slow
    /// direction runs on a thread of the test, so the check does not depend on a free pool thread.
    /// The wait ends after 100 checks of the other direction, or at the hang bound.
    @Test func slowCancelCheckKeepsOtherDirection() {
        // The calls of `isCancelled`, and the checks of the other direction when the slow one ends.
        let state = OSAllocatedUnfairLock(initialState: (calls: 0, others: Int?.none))
        let report: @Sendable (Int) -> Void = { _ in }
        let steps = DebleedDirectionSteps(progress: report) {
            let call = state.withLock { state in
                state.calls += 1
                return state.calls
            }
            guard call == 1 else { return false }
            _ = Self.poll { state.withLock { $0.calls } > 100 }
            state.withLock { $0.others = $0.calls - 1 }
            return false
        }
        Thread { _ = steps.step(1) }.start()

        #expect(Self.poll { state.withLock { $0.calls } == 1 })
        let blocks = (0..<100).filter { _ in steps.step(1) }.count

        #expect(Self.poll { state.withLock { $0.others } != nil })
        let others = state.withLock { $0.others }
        #expect(
            blocks == 100 && others == 100,
            "blocks of the other direction during the wait: \(String(describing: others))")
    }
}
