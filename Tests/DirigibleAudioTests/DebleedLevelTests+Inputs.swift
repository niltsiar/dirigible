import AVFoundation
import Accelerate
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// The inputs of a debleed run (decision 0087 choice 3, plan gate 1 item 16, plan gate 2 item 1):
/// the stitched mic with the declip spans, the channels of a stereo mic, the reads of the
/// reference take files, and the device refusal through the request (C12, C22, C23).
extension DebleedLevelTests {
    static let declip = ClipRenderRequest(Treatment(.declip(.standard)))

    /// The 100 s mic with a clipped vowel at 41 to 43 s, where the host speaks alone.
    static let clippedMic: [Float] = {
        var mic = bleed.mic
        let vowel = clippedVowel(level: 0.99, seconds: 2)
        mic.replaceSubrange(41 * rate..<41 * rate + vowel.count, with: vowel)
        return mic
    }()

    static func renderClip(
        _ request: ClipRenderRequest, of session: Session, in package: URL
    ) throws(ClipRenderError) -> ClipRenderOutcome {
        try renderRequest(
            ["take1-1-1"], request: request, of: session, in: package, freeBytes: { .max },
            isDownloaded: { _ in true })
    }

    /// Plan gate 2 item 1: the run input is the take file, with the run span of each clip on a
    /// declip level read from its stored declip file. The near input: with no clip on a declip
    /// level, no stitched mic is made, and the run reads the take file.
    @Test func stitchedMicTakesDeclipSpans() throws {
        var fixture = try Fixture()
        let frames = Self.bleed.mic.count
        try fixture.add(take: 1, arm: 1, frames: frames, uid: "usb", on: "mic")
        try fixture.add(take: 1, arm: 2, frames: frames, uid: Fixture.tap, on: "call")
        let declipped = vDSP.multiply(0.5, Array(Self.bleed.mic[0..<40 * Self.rate]))
        let origin = RenderOrigin(
            source: "take1-1-1", offset: 0, treatment: Treatment(.declip(.standard)), addedGain: .zero)
        try fixture.session.addFile(
            AudioFile(id: "mic DC", path: "mic DC.wav", layout: .mono, length: Frames(40 * Self.rate), origin: origin))
        try fixture.session.removeClips(["take1-1-1"])
        let seconds = { (count: Double) in Frames(Int(count * Double(Self.rate))) }
        try fixture.session.place(Clip(id: "a", file: "mic DC", start: 0, offset: 0, length: seconds(30)), on: "mic")
        try fixture.session.place(
            Clip(id: "b", file: "take1-1-1", start: seconds(60), offset: seconds(60), length: seconds(39.9)), on: "mic")
        let package = try fixture.package([
            "take1-1-1": Self.bleed.mic, "take1-2-1": Self.bleed.reference, "mic DC": declipped,
        ])
        let runs = try fixture.session.clipRuns(of: ["a", "b"])
        let path = { (name: String) in package.appending(path: name).path }

        let stitched = try #require(
            try DebleedReference.stitchedMic(
                "take1-1-1", runs: runs, channel: 0, of: fixture.session, in: package, path: path("mic.f32")))
        let plain = try DebleedReference.stitchedMic(
            "take1-1-1", runs: runs.filter { $0.file == "take1-1-1" }, channel: 0, of: fixture.session, in: package,
            path: path("plain.f32"))

        var input = [Float](repeating: 0, count: frames)
        input.withUnsafeMutableBufferPointer { stitched.read(0..<frames, into: $0) }
        let span = 40 * Self.rate
        #expect(stitched.frames == frames && stitched.readFault == nil)
        #expect(Array(input[0..<span]) == declipped, "the span of clip a reads its declip file")
        #expect(Array(input[span...]) == Array(Self.bleed.mic[span...]), "the rest reads the take file")
        #expect(plain == nil)
    }

    /// A plain clip that starts in the handle span of a clip on a declip level reads the take file
    /// in its own span. The near input: the declip clip span reads its declip file.
    @Test func plainClipBesideDeclipReadsTakeFile() throws {
        var fixture = try Fixture()
        let frames = Self.bleed.mic.count
        try fixture.add(take: 1, arm: 1, frames: frames, uid: "usb", on: "mic")
        try fixture.add(take: 1, arm: 2, frames: frames, uid: Fixture.tap, on: "call")
        let declipped = vDSP.multiply(0.5, Array(Self.bleed.mic[0..<40 * Self.rate]))
        let origin = RenderOrigin(
            source: "take1-1-1", offset: 0, treatment: Treatment(.declip(.standard)), addedGain: .zero)
        try fixture.session.addFile(
            AudioFile(id: "mic DC", path: "mic DC.wav", layout: .mono, length: Frames(40 * Self.rate), origin: origin))
        try fixture.session.removeClips(["take1-1-1"])
        let seconds = { (count: Int) in Frames(count * Self.rate) }
        try fixture.session.place(Clip(id: "a", file: "mic DC", start: 0, offset: 0, length: seconds(30)), on: "mic")
        try fixture.session.place(
            Clip(id: "b", file: "take1-1-1", start: seconds(30), offset: seconds(30), length: seconds(30)), on: "mic")
        let package = try fixture.package([
            "take1-1-1": Self.bleed.mic, "take1-2-1": Self.bleed.reference, "mic DC": declipped,
        ])

        let stitched = try #require(
            try DebleedReference.stitchedMic(
                "take1-1-1", runs: try fixture.session.clipRuns(of: ["a", "b"]), channel: 0, of: fixture.session,
                in: package, path: package.appending(path: "mic.f32").path))

        var input = [Float](repeating: 0, count: frames)
        input.withUnsafeMutableBufferPointer { stitched.read(0..<frames, into: $0) }
        // A count of the frames that differ: a failed compare of two arrays prints every sample.
        let differ = { (span: Range<Int>, expected: [Float]) in zip(input[span], expected[span]).count { $0 != $1 } }
        #expect(differ(30 * Self.rate..<60 * Self.rate, Self.bleed.mic) == 0, "clip b reads the take file")
        #expect(differ(0..<30 * Self.rate, declipped) == 0, "clip a reads its declip file")
    }

    /// A debleeded clip with the clipped vowel, then a declip request on it with the reference clip
    /// gone from its track: the first render and the declip render.
    static func declipOnDebleed() throws -> (first: Session, again: ClipRenderOutcome, package: URL) {
        let (fixture, package) = try Self.package([(Self.clippedMic, Self.bleed.reference)])
        let first = try Self.render(["take1-1-1"], of: fixture.session, in: package).session
        var moved = first
        try moved.removeClips(["take1-2-1"])
        return (first, try Self.renderClip(Self.declip, of: moved, in: package), package)
    }

    /// Item 16: a declip request on a debleeded clip renders the declip level on the take file, so
    /// its repaired-run count equals the count of the same declip render with no debleed level.
    @Test func declipUnderDebleedReadsUnfilteredMic() throws {
        let (alone, alonePackage) = try Self.package([(Self.clippedMic, Self.bleed.reference)])
        let plain = try Self.renderClip(Self.declip, of: alone.session, in: alonePackage)

        let again = try Self.declipOnDebleed().again

        let runs = try #require(plain.repairs["take1-1-1"]).runs
        #expect(runs > 0, "the vowel has clipped runs")
        #expect(again.repairs["take1-1-1"]?.runs == runs)
    }

    /// Item 16: a declip request on a debleeded clip renders the debleed level again on the declip
    /// output, from the stored reference take files: the reference clip is gone from its track. The
    /// near input: the output in the vowel span differs from the debleed output of the take file.
    @Test func declipRequestRendersDebleedOnDeclipOutput() throws {
        let (first, again, package) = try Self.declipOnDebleed()

        let firstFile = try #require(first.clip("take1-1-1")?.clip.file)
        let top = try #require(again.session.clip("take1-1-1")?.clip.file)
        let origin = try #require(again.session.files[top]?.origin)
        let under = try #require(again.session.files[origin.source]?.origin)
        #expect(origin.treatment == first.files[firstFile]?.origin?.treatment)
        #expect(under.treatment == Treatment(.declip(.standard)) && under.source == "take1-1-1")
        let vowel = 41 * Self.rate..<43 * Self.rate
        let (before, after) = (
            try Self.samples(of: firstFile, in: first, package: package),
            try Self.samples(of: top, in: again.session, package: package)
        )
        let (firstStart, topStart) = (
            try #require(first.files[firstFile]?.origin?.offset.count), origin.offset.count + under.offset.count
        )
        #expect(
            Array(after[vowel.lowerBound - topStart..<vowel.upperBound - topStart])
                != Array(before[vowel.lowerBound - firstStart..<vowel.upperBound - firstStart]))
    }

    /// Each channel of a stereo mic gets its own canceller run: the first channel of the render
    /// equals the render of a mono take of that channel. The near input: a canceller over the mean
    /// of the channels gives the first channel another output.
    @Test func stereoMicRunsEachChannel() throws {
        let right = vDSP.multiply(0.5, Self.bleed.mic)
        let (stereo, stereoPackage) = try Self.package([(Self.bleed.mic, Self.bleed.reference)], right: right)
        let (mono, monoPackage) = try Self.package([(Self.bleed.mic, Self.bleed.reference)])

        let both = try Self.render(["take1-1-1"], of: stereo.session, in: stereoPackage).session
        let one = try Self.render(["take1-1-1"], of: mono.session, in: monoPackage).session

        let (bothFile, oneFile) = (
            try #require(both.clip("take1-1-1")?.clip.file), try #require(one.clip("take1-1-1")?.clip.file)
        )
        #expect(both.files[bothFile]?.layout == .stereo)
        let left = try Self.samples(of: bothFile, in: both, package: stereoPackage)
        let second = try Self.samples(of: bothFile, in: both, package: stereoPackage, channel: 1)
        #expect(left == (try Self.samples(of: oneFile, in: one, package: monoPackage)))
        #expect(second != left)
    }

    /// C12: a later kind on a debleeded clip renders on the debleed level and reads no reference
    /// take file: the render passes with the reference take file gone from the package.
    @Test func laterKindRenderReadsNoReference() throws {
        let (fixture, package) = try Self.package([(Self.bleed.mic, Self.bleed.reference)])
        let debleeded = try Self.render(["take1-1-1"], of: fixture.session, in: package).session
        let level = try #require(debleeded.clip("take1-1-1")?.clip.file)
        let reference = package.appending(path: clipsFolderName).appending(path: "take1-2-1.wav")
        try FileManager.default.removeItem(at: reference)

        let outcome = try Self.renderClip(
            ClipRenderRequest(Treatment(.rumble(.standard))), of: debleeded, in: package)

        let top = try #require(outcome.session.clip("take1-1-1")?.clip.file)
        #expect(top != level && outcome.session.files[top]?.origin?.source == level)
    }

    /// C23 through the request: a device reference whose host path leads the mic refuses with the
    /// device finding before any write, and the package bytes do not change.
    @Test func deviceLeadRefusesRequestBeforeAnyWrite() throws {
        typealias Conversation = BleedConversation
        let mic = Conversation.mic(Conversation.path(Conversation.guest, seed: 1, milliseconds: 3, decibels: -42))
        let reference = vDSP.add(
            Conversation.guest, Conversation.path(Conversation.host, seed: 5, milliseconds: 3, decibels: -30))
        let (fixture, package) = try Self.package(
            [(Conversation.cut(mic, 0..<120), Conversation.cut(reference, 0..<120))], reference: "cohost")
        let before = try Self.contents(package)

        #expect(throws: ClipRenderError.debleed(.deviceLead(track: "cohost"))) {
            try Self.renderClip(Self.request("cohost"), of: fixture.session, in: package)
        }

        #expect(try Self.contents(package) == before)
    }

    /// Item 25: a read fault of the stitched reference in the speech check of the directions step
    /// throws `sourceUnreadable`. The fault is a cut of the scratch files to 0 bytes at that step.
    @Test func stitchedReferenceReadFaultThrows() throws {
        let (fixture, package) = try Self.package([(Self.bleed.mic, Self.bleed.reference)])
        let resolved = try Self.request().resolved(["take1-1-1"], in: fixture.session, package: package)
        let debleed = try #require(resolved.treatment.debleed)
        let scratch = try makeDebleedScratch(in: package)
        var cut = 0

        #expect(throws: ClipRenderError.sourceUnreadable(file: scratch.lastPathComponent, errno: EIO)) {
            try debleedAnalysis(
                ["take1-1-1"], debleed, of: fixture.session, in: package, scratch: scratch, progress: { _ in },
                stepped: { step in
                    guard step == .directions else { return }
                    for name in (try? FileManager.default.contentsOfDirectory(atPath: scratch.path)) ?? [] {
                        if truncate(scratch.appending(path: name).path, 0) == 0 { cut += 1 }
                    }
                }, isCancelled: { false })
        }
        #expect(cut >= 1)
    }
}
