import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleCore

/// The recording of a mic clip is never its own reference (decision 0087 D3): the resolve and the
/// alignment, criterion C1 a to c and g of run 2026-12-23-release-9-hardening.
extension DebleedRequestTests {
    /// C1 a: a clip of the mic take file on the reference track, also a rendered one, adds no
    /// reference file. The near input: the take file of a named co-host track stays.
    @Test func aMovedMicClipIsNoReference() throws {
        var moved = try Fixture.call()
        try moved.putClip(of: "take1-1-1", on: "call")
        var rendered = try Fixture.call()
        let origin = RenderOrigin(
            source: "take1-1-1", offset: 4_800, treatment: Treatment(.noise(.standard)), addedGain: .zero)
        try rendered.session.addFile(
            AudioFile(id: "mic NR", path: "mic NR.wav", layout: .mono, length: 48_000, origin: origin))
        try rendered.putClip(of: "mic NR", on: "call")
        var cohost = try Fixture(devices: ["cohost"])
        try cohost.add(take: 1, arm: 1, uid: "usb", on: "mic")
        try cohost.add(take: 1, arm: 3, uid: "usb2", on: "cohost")

        #expect(try moved.resolve().files.map(\.id) == ["take1-2-1"])
        #expect(try rendered.resolve().files.map(\.id) == ["take1-2-1"])
        #expect(try cohost.resolve("cohost").files.map(\.id) == ["take1-3-1"])
    }

    /// C1 g: a take with a call does not cover for a take that has only its own recording.
    @Test func eachTakeNeedsAReferenceOfItsOwn() throws {
        var fixture = try Fixture()
        try fixture.add(take: 1, arm: 1, uid: "usb", on: "mic")
        try fixture.add(take: 2, arm: 1, uid: "usb", on: "mic")
        try fixture.add(take: 2, arm: 2, uid: Fixture.tap, on: "call")
        try fixture.putClip(of: "take1-1-1", on: "call")

        let refusal = Self.refusal { () throws(ClipRenderError) in
            try DebleedReference.resolve(
                fixture.session, map: fixture.map, clips: ["take2-1-1", "take1-1-1"], track: nil)
        }

        #expect(refusal == .ownRecording(clip: "take1-1-1"))
    }

    /// C1 c: a stored level can name a take file of its own microphone. The alignment makes no pair
    /// with it. A file that no pair needs is not opened: the first segment is not in the package.
    @Test func alignmentSkipsTheOwnRecordingOfAStoredLevel() throws {
        let rate = Self.rate
        let bleed = BleedFixture().excerpt(0..<70)
        let stored = try #require(Debleed(reference: "call", decibels: 10, files: ["take1-1-1", "take1-2-1"]))
        func references(_ fixture: Fixture, of clip: ClipID, in package: URL) throws -> [[FileID]] {
            try DebleedReference.stored(stored, fixture.session, map: fixture.map)
                .align(fixture.session, map: fixture.map, clips: [clip], package: package, scratch: package)
                .map { $0.pairs.map(\.reference) }
        }
        var whole = try Fixture()
        try whole.add(take: 1, arm: 1, frames: 70 * rate, uid: "usb", on: "mic")
        try whole.add(take: 1, arm: 2, frames: 70 * rate, uid: Fixture.tap, on: "call")
        let both = try whole.package(["take1-1-1": bleed.mic, "take1-2-1": bleed.reference])
        var split = try Fixture()
        try split.add(take: 1, arm: 1, frames: 10 * rate, uid: "usb", on: "mic")
        try split.add(take: 1, arm: 1, segment: 2, frames: 60 * rate, first: 10 * rate, uid: "usb", on: "mic")
        try split.add(take: 1, arm: 2, frames: 70 * rate, uid: Fixture.tap, on: "call")
        let noFirst = try split.package([
            "take1-1-2": Array(bleed.mic[(10 * rate)...]), "take1-2-1": bleed.reference,
        ])

        #expect(try references(whole, of: "take1-1-1", in: both) == [["take1-2-1"]])
        #expect(try references(split, of: "take1-1-2", in: noFirst) == [["take1-2-1"]])
    }

    /// C1 c: a call line on the mic track beside the mic clip. The mic clip keeps the call in the list of
    /// files, and the call is no reference of the line: the canceller would remove the voice of the guest.
    @Test func aCallLineBesideTheMicIsNotItsOwnReference() throws {
        let bleed = BleedFixture().excerpt(0..<70)
        let stored = try #require(Debleed(reference: "call", decibels: 10, files: ["take1-2-1"]))
        var fixture = try Fixture()
        try fixture.add(take: 1, arm: 1, frames: 70 * Self.rate, uid: "usb", on: "mic")
        try fixture.add(take: 1, arm: 2, frames: 70 * Self.rate, uid: Fixture.tap, on: "call")
        try fixture.putClip("line", of: "take1-2-1", on: "mic")
        let package = try fixture.package(["take1-1-1": bleed.mic, "take1-2-1": bleed.reference])

        let runs = try DebleedReference.stored(stored, fixture.session, map: fixture.map).align(
            fixture.session, map: fixture.map, clips: ["take1-1-1", "line"], package: package, scratch: package)

        let references = Dictionary(uniqueKeysWithValues: runs.map { ($0.mic, $0.pairs.map(\.reference)) })
        #expect(references == ["take1-1-1": ["take1-2-1"], "take1-2-1": []], "a file is its own reference")
    }
}

extension DebleedRequestTests.Fixture {
    /// Puts the clip `id` of the whole file `file` on `track`, by default after both takes.
    mutating func putClip(
        _ id: ClipID = "moved", of file: FileID, on track: TrackID, start: Frames = 50_000_000
    ) throws {
        guard let length = session.files[file]?.length else { throw SessionError.unknownFile(file) }
        try session.place(Clip(id: id, file: file, start: start, offset: 0, length: length), on: track)
    }
}
