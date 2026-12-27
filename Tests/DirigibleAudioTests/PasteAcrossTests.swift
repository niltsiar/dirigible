import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// A paste from another package (decision 0042). P has mono tracks t1 and t2, files take1-mic
/// (192 000 frames, 440 Hz) and take2-mic (96 000 frames, 220 Hz), clips A and B of take1-mic on t1
/// and C of take2-mic on t2. Q has mono tracks u1 and u2 and its own take1-mic (48 000 frames of
/// silence) with clip Z on u2. So the file ID take1-mic names other audio in each package (0004).
struct PasteAcrossTests {
    let p: MixPackage
    let q: MixPackage

    init() throws {
        p = try MixPackage()
        q = try MixPackage()
        try p.addFile("take1-mic", channels: [sine(seconds: 4, rate: 48_000, frequency: 440)])
        try p.addFile("take2-mic", channels: [sine(seconds: 2, rate: 48_000, frequency: 220)])
        try p.addTrack("t1", clip: "A", file: "take1-mic", start: 0, offset: 0, length: 96_000)
        try p.session.place(Clip(id: "B", file: "take1-mic", start: 96_000, offset: 96_000, length: 48_000), on: "t1")
        try p.addTrack("t2", clip: "C", file: "take2-mic", start: 0, offset: 0, length: 96_000)
        try q.addFile("take1-mic", channels: [[Float](repeating: 0, count: 48_000)])
        try q.session.addTrack("u1", name: "u1", layout: .mono)
        try q.addTrack("u2", clip: "Z", file: "take1-mic", start: 0, offset: 0, length: 48_000)
        for package in [p, q] {
            FileManager.default.createFile(atPath: package.url.appending(path: ".lock").path, contents: nil)
        }
    }

    var clipboard: Clipboard {
        get throws {
            Clipboard(
                try p.session.excerpt(of: 0..<192_000, on: ["t1", "t2"]), package: p.url,
                origin: PackageID(lockFileOf: p.url))
        }
    }

    func bytes(_ package: MixPackage, _ name: String) -> Data? {
        FileManager.default.contents(atPath: package.url.appending(path: "\(clipsFolderName)/\(name)").path)
    }

    func paste(
        _ clipboard: Clipboard, on target: PasteTarget = .tracks(["u1", "u2"]), identity: PackageID? = nil,
        free: Int64 = .max, canClone: @escaping (URL, URL) -> Bool = { cloneWorks($0, into: $1) },
        isCancelled: @escaping () -> Bool = { false }
    ) throws(PasteError) -> (session: Session, clips: [ClipID], tracks: [TrackID]) {
        try pasteClipboard(
            clipboard, from: clipboard.package, into: q.session, in: q.url,
            identity: identity ?? PackageID(lockFileOf: q.url), mode: .over(at: 480_000), on: target,
            freeBytes: { free },
            canClone: canClone, isCancelled: isCancelled)
    }

    @Test func aPasteCopiesEachFileOnceUnderANewID() throws {
        let zBefore = bytes(q, "take1-mic.wav")

        let (session, clips, tracks) = try paste(try clipboard)

        #expect(try clipNames(q.url) == ["take1-mic 2.wav", "take1-mic.wav", "take2-mic.wav"], "two copies, no .tmp")
        #expect(bytes(q, "take1-mic 2.wav") == bytes(p, "take1-mic.wav"), "the copy of P's take1-mic")
        #expect(bytes(q, "take2-mic.wav") == bytes(p, "take2-mic.wav"))
        #expect(bytes(q, "take1-mic.wav") == zBefore, "Q's own file does not change")
        #expect(
            session.files["take1-mic 2"]
                == AudioFile(id: "take1-mic 2", path: "take1-mic 2.wav", layout: .mono, length: 192_000))
        #expect(
            session.files["take2-mic"]?.length == 96_000 && session.files["take1-mic"] == q.session.files["take1-mic"])
        #expect(clips == ["A@480000", "B@576000", "C@480000"] && tracks == ["u1", "u2"])
        let a = try #require(session.clip("A@480000")?.clip)
        #expect(a.file == "take1-mic 2" && a.offset == 0 && a.length == 96_000)
        #expect(session.clip("B@576000")?.clip.offset == 96_000 && session.clip("C@480000")?.clip.file == "take2-mic")
        #expect(session.clip("Z")?.clip == q.session.clip("Z")?.clip, "clip Z does not change")
        #expect(!FileManager.default.fileExists(atPath: q.url.appending(path: "session.xml").path))
    }

    /// C10b: a fill of 10 copies of one clip copies its file once, and adds its words once.
    @Test func fillAcrossCopiesOneFile() throws {
        let words = #"{"words":[{"word":"one","start":0.5,"end":0.75}]}"#
        try p.session.importTranscript(TranscriptFile(data: Data(words.utf8)), name: "t", track: "t1", at: 0)
        let clipboard = Clipboard(
            try p.session.excerpt(of: 0..<48_000, on: ["t1"]), package: p.url, origin: PackageID(lockFileOf: p.url))

        let (session, clips, _) = try pasteClipboard(
            clipboard, from: p.url, into: q.session, in: q.url, identity: PackageID(lockFileOf: q.url),
            mode: .fill(480_000..<960_000), on: .tracks(["u1"]), freeBytes: { .max })

        #expect(try clipNames(q.url) == ["take1-mic 2.wav", "take1-mic.wav"], "one copy of the file")
        #expect(clips.count == 10 && clips.allSatisfy { session.clip($0)?.clip.file == "take1-mic 2" })
        #expect(session.transcriptNames.map(\.name) == ["t"], "one transcript, not one for each copy")
        #expect(session.words(on: ["u1"]).count == 10, "each copy shows the word once")
    }

    /// C7a: no check for a clone; the bytes and the margin for a copy, at the exact limit.
    @Test func theSpaceCheckCountsOnlyACopyToAnotherVolume() throws {
        let clipboard = try clipboard
        let bytes = Int64(bytes(p, "take1-mic.wav")!.count + bytes(p, "take2-mic.wav")!.count)
        let needed = bytes + diskMargin

        #expect(throws: PasteError.space(needed: needed, free: needed - 1)) {
            try paste(clipboard, free: needed - 1, canClone: { _, _ in false })
        }
        #expect(try clipNames(q.url) == ["take1-mic.wav"])
        _ = try paste(clipboard, free: 0, canClone: { _, _ in true })
        #expect(try clipNames(q.url).count == 3, "a clone needs no free space")
        let r = try MixPackage()
        try r.session.addTrack("u1", name: "u1", layout: .mono)
        try r.session.addTrack("u2", name: "u2", layout: .mono)
        _ = try pasteClipboard(
            clipboard, from: p.url, into: r.session, in: r.url, identity: nil, mode: .over(at: 0),
            on: .tracks(["u1", "u2"]),
            freeBytes: { needed }, canClone: { _, _ in false })
    }

    /// C12: the header of the copy must match the file record.
    @Test func aSourceThatDiffersFromItsRecordRefuses() throws {
        let clipboard = try clipboard
        _ = try p.truncate("take1-mic", toBytes: 100_000)

        #expect(throws: PasteError.sourceChanged(file: "take1-mic.wav")) { try paste(clipboard) }
        #expect(try clipNames(q.url) == ["take1-mic.wav"], "no .tmp stays")
    }

    /// C21: a source file that is a FIFO refuses the paste, with and without a rate change, and no
    /// open or read of it waits for a writer.
    @Test func aFIFOSourcePoolFileIsRefusedAtOnce() async throws {
        let clipboard = try clipboard
        let fifo = p.url.appending(path: "\(clipsFolderName)/take2-mic.wav")
        try makeFIFO(at: fifo)
        let r = try MixPackage(sampleRate: 44_100)
        for track: TrackID in ["u1", "u2"] { try r.session.addTrack(track, name: track.rawValue, layout: .mono) }

        for (target, label) in [(q, "48 kHz"), (r, "44.1 kHz")] {
            let before = try clipNames(target.url)
            let (session, url) = (target.session, target.url)

            let value = await valueWithNoWriter(of: fifo) { () -> PasteError? in
                do throws(PasteError) {
                    _ = try pasteClipboard(
                        clipboard, from: clipboard.package, into: session, in: url, identity: nil,
                        mode: .over(at: 480_000), on: .tracks(["u1", "u2"]), freeBytes: { .max })
                    return nil
                } catch {
                    return error
                }
            }
            let error = try #require(value, "\(label)")

            #expect(error == .sourceChanged(file: "take2-mic.wav"), "\(label)")
            #expect(try clipNames(target.url) == before, "\(label): no file is copied")
        }
    }

    /// Code gate 1 nit: a link in Clips/ of the source copies as its target, not as a link.
    @Test func aLinkInTheSourceCopiesItsTarget() throws {
        let wav = p.url.appending(path: "\(clipsFolderName)/take2-mic.wav")
        let moved = p.folder.url.appending(path: "outside.wav")
        try FileManager.default.moveItem(at: wav, to: moved)
        try FileManager.default.createSymbolicLink(at: wav, withDestinationURL: moved)

        for (index, clone) in [false, true].enumerated() {
            _ = try paste(try clipboard, canClone: { _, _ in clone })
            let name = index == 0 ? "take2-mic.wav" : "take2-mic 2.wav"
            let copy = q.url.appending(path: "\(clipsFolderName)/\(name)")
            let kind = try FileManager.default.attributesOfItem(atPath: copy.path)[.type] as? FileAttributeType
            #expect(kind == .typeRegular, "\(name) is a file, not a link (clone \(clone))")
            #expect(FileManager.default.contents(atPath: copy.path) == FileManager.default.contents(atPath: moved.path))
        }
    }

    /// Code gate 1 item 2: a record shorter than its WAV (`dirigible file add --length`) pastes; the
    /// read-back needs at least the record length, as `openMedia` does.
    @Test func aRecordShorterThanItsFilePastes() throws {
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "take1-mic", path: "take1-mic.wav", layout: .mono, length: 96_000))
        try session.addTrack("t1", name: "t1", layout: .mono)
        try session.place(Clip(id: "A", file: "take1-mic", start: 0, offset: 0, length: 96_000), on: "t1")
        let clipboard = Clipboard(
            try session.excerpt(of: 0..<96_000, on: ["t1"]), package: p.url, origin: PackageID(lockFileOf: p.url))

        let (pasted, clips, _) = try paste(clipboard, on: .tracks(["u1"]))

        #expect(pasted.files["take1-mic 2"]?.length == 96_000 && pasted.clip(clips[0])?.clip.length == 96_000)
    }
}
