import AVFoundation
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// The segment pairs of a debleed request, their lag and drift fit, and the stitched reference of
/// each mic take file (decision 0087 D4 step 2): C9, C10, and C22 of the bleed-removal run.
extension DebleedRequestTests {
    static let rate = BleedFixture.rate

    /// The bleed is 10 dB under the host: at 20 dB the cell of 60 to 120 s, half of it double
    /// talk, matches no lag on the fixture voices.
    @Test func lagStepAtSegmentChange() throws {
        let rate = Self.rate
        let bleed = BleedFixture(
            bleedDecibels: 10,
            moves: [
                .init(second: 60, milliseconds: 20, decibels: 0), .init(second: 120, milliseconds: -20, decibels: 0),
            ])
        var fixture = try Fixture()
        try fixture.add(take: 1, arm: 1, frames: 180 * rate, uid: "usb", on: "mic")
        var samples: [FileID: [Float]] = ["take1-1-1": bleed.mic]
        for segment in 1...3 {
            try fixture.add(take: 1, arm: 2, segment: segment, frames: 60 * rate, uid: Fixture.tap, on: "call")
            samples[FileID("take1-2-\(segment)")] = Array(
                bleed.reference[(segment - 1) * 60 * rate..<segment * 60 * rate])
        }

        let runs = try fixture.align(package: try fixture.package(samples))

        let run = try #require(runs.first)
        #expect(runs.count == 1 && run.mic == "take1-1-1")
        #expect(run.pairs.map(\.reference) == ["take1-2-1", "take1-2-2", "take1-2-3"])
        #expect(run.pairs.map(\.span) == [0..<60 * rate, 60 * rate..<120 * rate, 120 * rate..<180 * rate])
        var expected = [Float](repeating: 0, count: 180 * rate)
        for (pair, path) in zip(run.pairs, [30.0, 50, 30]) {
            guard case .renders(let lag, let drift) = pair.outcome else {
                Issue.record("\(pair.reference): \(pair.outcome)")
                continue
            }
            let error = Double(lag.count) * 1000 / Double(rate) - path
            #expect(error >= -2 && error <= 25, "\(pair.reference): lag error \(error) ms")
            #expect(drift == 0, "\(pair.reference): drift \(drift)")
            // R7: the pair span holds its reference segment moved by the lag minus the 30 ms pre-span.
            let shift = lag.count - 30 * rate / 1000
            for frame in pair.span where pair.span.contains(frame - shift) {
                expected[frame] = bleed.reference[frame - shift]
            }
        }
        #expect(Self.samples(try #require(run.reference), frames: 180 * rate) == expected)
    }

    /// C10: the reference reads its take files, not the edits of its clips or its track.
    @Test func editedReferenceGivesSameOutput() throws {
        let bleed = BleedFixture().excerpt(0..<60)
        let plain = try Self.stitched(bleed.mic, bleed.reference)
        let edited = try Self.stitched(bleed.mic, bleed.reference) { fixture in
            let call: ClipID = "take1-2-1"
            try fixture.session.setGain(#require(Gain(dB: -12)), clip: call)
            try fixture.session.setFades([call: #require(Fades(fadeIn: 48_000, fadeOut: 96_000))])
            let duck = try #require(Gain(dB: -6))
            try fixture.session.setEnvelopes([call: #require(GainEnvelope([.init(frame: 240_000, gain: duck)]))])
            try fixture.session.setCompressor(["call": TrackCompressor(amount: try .init(70))])
            try fixture.session.move(call, to: "call", start: 4_800)
            try fixture.session.split(call, at: 1_000_000)
            let origin = RenderOrigin(
                source: "take1-2-1", offset: 0, treatment: Treatment(.noise(.standard)), addedGain: .zero)
            try fixture.session.addFile(
                AudioFile(id: "call NR", path: "call NR.wav", layout: .mono, length: 480_000, origin: origin))
            try fixture.session.place(
                Clip(id: "rendered", file: "call NR", start: 5_000_000, offset: 0, length: 480_000), on: "call")
        }
        var changed = bleed.reference
        changed[480_000] += 0.25

        #expect(edited == plain)
        #expect(try Self.stitched(bleed.mic, changed) != plain, "one changed sample of the take file")
    }

    @Test func silentReferenceRefusesWithNoBleed() throws {
        let fixture = try Fixture.call()
        let silence = [Float](repeating: 0, count: Fixture.length)
        let both = try fixture.package(["take1-1-1": silence, "take1-2-1": silence])
        let micOnly = try fixture.package(["take1-1-1": silence])

        #expect(Self.refusal { () throws(ClipRenderError) in try fixture.align(package: both) } == .noBleed)
        #expect(
            Self.refusal { () throws(ClipRenderError) in try fixture.align(package: micOnly) }
                == .media(file: "take1-2-1", fault: .missing))
    }

    /// C22: after a device change, the second mic take file starts at 70 s, after the end of the 60 s
    /// reference take file, so it has no pair.
    @Test func micTakeFileAfterReferenceHasNoPair() throws {
        let rate = Self.rate
        let bleed = BleedFixture().excerpt(0..<60)
        var fixture = try Fixture()
        try fixture.add(take: 1, arm: 1, frames: 60 * rate, uid: "usb", on: "mic")
        try fixture.add(take: 1, arm: 1, segment: 2, frames: 60 * rate, first: 70 * rate, uid: "usb", on: "mic")
        try fixture.add(take: 1, arm: 2, frames: 60 * rate, uid: Fixture.tap, on: "call")
        let package = try fixture.package([
            "take1-1-1": bleed.mic, "take1-1-2": bleed.mic, "take1-2-1": bleed.reference,
        ])
        let clips: [ClipID] = ["take1-1-1", "take1-1-2"]

        let runs = try DebleedReference.resolve(fixture.session, map: fixture.map, clips: clips, track: nil)
            .align(fixture.session, map: fixture.map, clips: clips, package: package, scratch: package)

        #expect(runs.map(\.mic) == ["take1-1-1", "take1-1-2"])
        let (first, second) = (try #require(runs.first), try #require(runs.last))
        #expect(first.pairs.map(\.span) == [0..<60 * rate])
        #expect(second.pairs.isEmpty && second.reference == nil)
        let alone = try Self.stitched(bleed.mic, bleed.reference)
        let same = Self.samples(try #require(first.reference), frames: 60 * rate) == alone
        #expect(same, "the stitched reference of the first mic take file differs from its pair alone")
    }

    @Test(
        arguments: [
            ([.noLag, .noDriftFit], .noDriftFit), ([.noSpeech, .noLag], .noBleed),
            ([.noDriftFit, .renders(lag: 1_440, drift: 0)], nil),
        ] as [([DebleedReference.Pair.Outcome], DebleedRefusal?)])
    func pairOutcomesGiveRefusal(outcomes: [DebleedReference.Pair.Outcome], refusal: DebleedRefusal?) {
        #expect(DebleedReference.refusal(outcomes) == refusal)
    }

    /// A clip that no pair renders is a skip with the cause of its pairs, and a stored level whose analysis
    /// refuses gives its clips the cause of the refusal. No other error is a skip.
    @Test func aSkipKeepsTheCauseOfTheAnalysis() {
        #expect(DebleedReference.skip([.noLag, .noDriftFit]) == .noDriftFit)
        #expect(DebleedReference.skip([.noSpeech, .noLag]) == .noPair)
        #expect(DebleedReference.skip([.noDriftFit, .renders(lag: 1_440, drift: 0)]) == nil)
        #expect(DebleedReference.skip([]) == .noPair, "a clip that meets no pair")
        #expect(DebleedSkip(.debleed(.noDriftFit)) == .noDriftFit && DebleedSkip(.debleed(.noBleed)) == .noPair)
        #expect(DebleedSkip(.debleed(.deviceLead(track: "call"))) == nil && DebleedSkip(.cancelled) == nil)
    }

    /// The stitched reference of a 60 s mic take file and a 60 s reference take file, after `edit`.
    static func stitched(
        _ mic: [Float], _ reference: [Float], edit: (inout Fixture) throws -> Void = { _ in }
    ) throws -> [Float] {
        var fixture = try Fixture()
        try fixture.add(take: 1, arm: 1, frames: mic.count, uid: "usb", on: "mic")
        try fixture.add(take: 1, arm: 2, frames: reference.count, uid: Fixture.tap, on: "call")
        let package = try fixture.package(["take1-1-1": mic, "take1-2-1": reference])
        try edit(&fixture)
        let run = try #require(try fixture.align(package: package).first)
        return samples(try #require(run.reference), frames: mic.count)
    }

    static func samples(_ file: BleedScratchFile, frames: Int) -> [Float] {
        var samples = [Float](repeating: .nan, count: frames)
        samples.withUnsafeMutableBufferPointer { file.read(0..<frames, into: $0) }
        #expect(file.frames == frames && file.readFault == nil)
        return samples
    }
}

extension DebleedRequestTests.Fixture {
    /// A new package whose `Clips/` holds each file of `samples` as a mono 32-bit float WAV.
    func package(_ samples: [FileID: [Float]]) throws -> URL {
        let package = TestTemp.root.appending(path: "debleed-\(UUID().uuidString).dirigible")
        let clips = package.appending(path: clipsFolderName)
        try FileManager.default.createDirectory(at: clips, withIntermediateDirectories: true)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
        ]
        for (id, frames) in samples {
            let path = try #require(session.files[id]?.path)
            let file = try AVAudioFile(forWriting: clips.appending(path: path), settings: settings)
            try file.write(from: try pcmBuffer([frames]))
        }
        return package
    }

    /// Writes the anchor of each take to the capture folder of `package`.
    func writeAnchors(in package: URL) throws {
        try FileManager.default.createDirectory(
            at: package.appending(path: captureFolderName), withIntermediateDirectories: true)
        for case .success(let recording) in anchors.values { try TakeAnchor.write(recording, in: package) }
    }

    /// The segment pairs of the take 1 mic clip, with the package as the scratch folder.
    func align(package: URL) throws(ClipRenderError) -> [DebleedReference.Run] {
        try resolve().align(session, map: map, clips: ["take1-1-1"], package: package, scratch: package)
    }
}
