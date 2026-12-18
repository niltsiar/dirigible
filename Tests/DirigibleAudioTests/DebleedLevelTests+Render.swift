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

    /// C22: a clip whose take has no bleed keeps its take file and counts as skipped; the clip of the
    /// take with bleed gets its debleed level. C13: Restore Original gives the mic clip its take file.
    @Test func noLagClipKeepsItsFile() throws {
        let (fixture, package) = try Self.package([
            (Self.bleed.mic, Self.bleed.reference), (Self.bleed.host, Self.bleed.reference),
        ])

        let outcome = try Self.render(["take1-1-1", "take2-1-1"], of: fixture.session, in: package)

        #expect(outcome.skipped == ["take2-1-1": .noPair])
        #expect(outcome.session.clip("take2-1-1")?.clip.file == "take2-1-1")
        let rendered = try #require(outcome.session.clip("take1-1-1")?.clip.file)
        #expect(outcome.session.files[rendered]?.origin?.treatment.debleed?.files == ["take1-2-1", "take2-2-1"])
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

    /// The longest wait of a thread test for the second direction: the hang bound of the run
    /// (`DIRIGIBLE_WAIT_LIMIT` seconds, else 600). While the pool threads are busy with other
    /// tests, `concurrentPerform` starts its second iteration late, or runs it after the first.
    static let hold = TimeInterval(
        ProcessInfo.processInfo.environment["DIRIGIBLE_WAIT_LIMIT"].flatMap { Int($0) } ?? 600)

    /// C12: a cancel stops both directions within one block: after the first true of `isCancelled`,
    /// each direction makes at most one more block, so the caller closures run at most once more.
    /// The first direction waits in its first check until the second one runs (`hold` at most), and
    /// the cancel comes after both ran.
    @Test func cancelStopsBothDirectionsWithinOneBlock() throws {
        let (fixture, package) = try Self.package([(Self.long.mic, Self.long.reference)])
        // The calls of `isCancelled` in the directions, the threads that made them, its first true,
        // and the calls of both closures after it.
        let state = OSAllocatedUnfairLock(
            initialState: (
                calls: 0, threads: Set<UInt32>(), cancelled: false, checksAfter: 0, reportsAfter: 0
            ))
        let before = try Self.contents(package)

        let result = Self.result(
            fixture.session, in: package,
            progress: { _ in state.withLock { if $0.cancelled { $0.reportsAfter += 1 } } },
            isCancelled: {
                let thread = pthread_mach_thread_np(pthread_self())
                let starts = state.withLock { $0.calls } == 0 && Self.runState(package) == .directions
                let (waits, cancelled) = state.withLock { state in
                    if state.cancelled { state.checksAfter += 1 }
                    guard state.calls > 0 || starts else { return (false, false) }
                    state.calls += 1
                    state.threads.insert(thread)
                    if state.threads.count == 2, state.calls > 200 { state.cancelled = true }
                    return (state.calls == 1, state.cancelled)
                }
                let end = Date.now.addingTimeInterval(Self.hold)
                while waits, state.withLock({ $0.threads.count }) < 2, Date.now < end { usleep(10_000) }
                return cancelled
            })

        let ended = state.withLock { $0 }
        #expect(throws: ClipRenderError.cancelled) { try result.get() }
        #expect(ended.threads.count == 2, "\(ended.threads)")
        #expect(ended.checksAfter <= 1 && ended.reportsAfter <= 1, "\(ended)")
        #expect(try Self.contents(package) == before)
    }

    /// Plan gate 2 item 6: while one direction waits in a slow `isCancelled`, the other direction
    /// keeps making blocks, because no caller closure runs under the lock. The wait ends after 100
    /// checks of the other direction, or after `hold`.
    @Test func slowCancelCheckKeepsOtherDirection() throws {
        let (fixture, package) = try Self.package([(Self.long.mic, Self.long.reference)])
        // The thread that waits, and the checks of the other threads while it waits.
        let state = OSAllocatedUnfairLock(initialState: (calls: 0, waiting: UInt32?.none, others: 0))

        let result = Self.result(fixture.session, in: package) {
            let thread = pthread_mach_thread_np(pthread_self())
            let starts = state.withLock { $0.calls } == 0 && Self.runState(package) == .directions
            let waits = state.withLock { state in
                if let waiting = state.waiting, waiting != thread { state.others += 1 }
                guard state.calls > 0 || starts else { return false }
                state.calls += 1
                guard state.calls == 1 else { return false }
                state.waiting = thread
                return true
            }
            if waits {
                let end = Date.now.addingTimeInterval(Self.hold)
                while state.withLock({ $0.others }) < 100, Date.now < end { usleep(10_000) }
                state.withLock { $0.waiting = nil }
            }
            return false
        }

        let others = state.withLock { $0.others }
        _ = try result.get()
        #expect(others >= 100, "blocks of the other direction during the wait: \(others)")
    }
}
