import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The markers of a Cut in a paste into another package (decision 0042; run right-edits, criteria C15,
/// C23, C24, and C26). P gets chapter "Topic" at 36 000 with a link and an image, and marker "Note" at
/// 48 000. The Cut takes 24 000..<72 000 on every track.
extension PasteAcrossTests {
    static let imageName = "0B3C5B2E-6F1A-4D2B-9E57-1C8F2A9D4E60.png"
    static let imageBytes = Data("the bytes of the image".utf8)

    /// Cuts `range` of P. `bytes` are the image file in P, or nil for no file.
    func cut(_ range: Range<Frames> = 24_000..<72_000, image bytes: Data? = PasteAcrossTests.imageBytes) throws
        -> Clipboard
    {
        let topic = Marker(
            id: "topic", name: "Topic", position: range.lowerBound + 12_000, kind: .chapter,
            url: try WebURL("https://example.com/topic"), image: try ArtworkName(Self.imageName))
        try p.session.setMarker(topic)
        try p.session.setMarker(Marker(id: "note", name: "Note", position: range.lowerBound + 24_000, kind: .marker))
        if let bytes { try writeImage(bytes, in: p) }
        let excerpt = try p.session.cut(range, copying: ["t1", "t2"], on: ["t1", "t2"], naming: ["t1", "t2"])
        return Clipboard(excerpt, package: p.url, origin: PackageID(lockFileOf: p.url))
    }

    func writeImage(_ bytes: Data, in package: MixPackage) throws {
        let folder = package.url.appending(path: artworkFolderName)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try bytes.write(to: folder.appending(path: Self.imageName))
    }

    /// The name and the bytes of each file in `Artwork/`; empty with no folder.
    func images(_ package: MixPackage) -> [String: Data] {
        let folder = package.url.appending(path: artworkFolderName)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return Dictionary(
            uniqueKeysWithValues: names.map {
                ($0, FileManager.default.contents(atPath: folder.appending(path: $0).path) ?? Data())
            })
    }

    func paste(
        _ clipboard: Clipboard, mode: PasteMode, into target: MixPackage? = nil,
        imageIsDownloaded: (URL) -> Bool = { _ in true }
    ) throws(PasteError) -> Session {
        let target = target ?? q
        return try pasteClipboard(
            clipboard, from: p.url, into: target.session, in: target.url, identity: PackageID(lockFileOf: target.url),
            mode: mode, on: .tracks(["u1", "u2"]), freeBytes: { .max }, canClone: { cloneWorks($0, into: $1) },
            progress: { _ in }, isCancelled: { false }, flush: { _ in nil }, imageIsDownloaded: imageIsDownloaded
        ).session
    }

    /// C24. Control: an excerpt with no marker gives no chapter and no image.
    @Test func aCutIntoAnotherPackageBringsTheChapterAndItsImage() throws {
        let clipboard = try cut()

        let session = try paste(clipboard, mode: .over(at: 480_000))

        let markers = session.sortedMarkers
        #expect(markers.map(\.name) == ["Topic", "Note"] && markers.map(\.kind) == [.chapter, .marker])
        #expect(markers.map(\.position) == [492_000, 504_000])
        #expect(markers.first?.url?.text == "https://example.com/topic")
        #expect(markers.first?.image?.name == Self.imageName)
        #expect(images(q) == [Self.imageName: Self.imageBytes], "the image, and no temporary file")
        #expect(markers.allSatisfy { p.session.markers[$0.id] == nil }, "an ID of P does not go to Q")
    }

    /// C23, case 16: two sessions of one template have a chapter with one ID. Control: a paste that
    /// finds a flag by the ID from before the Cut takes "Y".
    @Test func aChapterOfTheTargetWithTheOldIDStays() throws {
        let y = Marker(id: "topic", name: "Y", position: 0, kind: .chapter, url: try WebURL("https://example.com/y"))
        try q.session.setMarker(y)

        let session = try paste(try cut(), mode: .insert(at: 0))

        var moved = y
        moved.position = 48_000
        #expect(session.markers["topic"] == moved, "only the Insert moves it")
        #expect(session.sortedMarkers.map(\.name) == ["Topic", "Note", "Y"])
        #expect(session.sortedMarkers.map(\.position) == [12_000, 24_000, 48_000])
    }

    /// C26. With no track selected, the paste makes new tracks and replaces no audio of Q, so the chapter
    /// over clip Y stays.
    @Test func aPasteOnNewTracksKeepsTheChaptersOfTheTarget() throws {
        try q.session.place(Clip(id: "Y", file: "take1-mic", start: 480_000, offset: 0, length: 48_000), on: "u2")
        let old = Marker(id: "old", name: "Old", position: 500_000, kind: .chapter)
        try q.session.setMarker(old)

        let session = try paste(try cut(), on: .unselected).session

        #expect(session.tracks.count == 4, "two new tracks")
        #expect(session.markers["old"] == old)
        #expect(session.sortedMarkers.map(\.name) == ["Topic", "Old", "Note"])
        #expect(session.sortedMarkers.map(\.position) == [492_000, 500_000, 504_000])
    }

    /// C15: 12 000 frames at 48 kHz are 11 025 at 44.1 kHz.
    @Test func aPasteAtAnotherRateScalesTheChapter() throws {
        let r = try MixPackage(sampleRate: 44_100)
        for track: TrackID in ["u1", "u2"] { try r.session.addTrack(track, name: track.rawValue, layout: .mono) }

        let session = try paste(try cut(), mode: .over(at: 480_000), into: r)

        #expect(session.sortedMarkers.map(\.position) == [491_025, 502_050])
        #expect(images(r) == [Self.imageName: Self.imageBytes])
    }

    /// C24: the chapter and the audio come with no image.
    @Test func aMissingImageGivesTheChapterNoImage() throws {
        let session = try paste(try cut(image: nil), mode: .over(at: 480_000))

        let topic = try #require(session.sortedMarkers.first)
        #expect(topic.name == "Topic" && topic.kind == .chapter && topic.image == nil)
        #expect(session.track("u1")?.clips.contains { $0.start == 480_000 } == true, "the audio comes")
        #expect(images(q).isEmpty)
    }

    /// C24. The refusal comes before the copy of the audio.
    @Test func anImageThatIsNotDownloadedRefusesThePaste() throws {
        let clipboard = try cut()
        #expect(throws: PasteError.notDownloaded(file: Self.imageName)) {
            try paste(
                clipboard, mode: .over(at: 480_000), imageIsDownloaded: { $0.lastPathComponent != Self.imageName })
        }
        #expect(try clipNames(q.url) == ["take1-mic.wav"] && images(q).isEmpty, "no new file")
    }

    /// The name of an image is a UUID, so a file with that name is the same image.
    @Test func anImageThatTheTargetHasIsNotCopied() throws {
        let present = Data("the file of Q".utf8)
        try writeImage(present, in: q)

        let session = try paste(try cut(), mode: .over(at: 480_000))

        #expect(session.sortedMarkers.first?.image?.name == Self.imageName)
        #expect(images(q) == [Self.imageName: present])
    }

    /// A fill has no marker, so it looks at no image.
    @Test func aFillTakesNoMarkerAndNoImage() throws {
        let session = try paste(try cut(), mode: .fill(480_000..<576_000), imageIsDownloaded: { _ in false })

        #expect(session.track("u1")?.clips.contains { $0.start == 528_000 } == true, "the second copy")
        #expect(session.markers.isEmpty && images(q).isEmpty)
    }

    /// C24: a file at the path of `Artwork/` stops the write of the image.
    @Test func anImageThatDoesNotCopyIsAWriteFault() throws {
        let clipboard = try cut()
        try Data().write(to: q.url.appending(path: artworkFolderName))

        #expect(throws: PasteError.write(file: Self.imageName, errno: ENOTDIR)) {
            try paste(clipboard, mode: .over(at: 480_000))
        }
    }

    /// A range with no clip copies no audio file, so only the image step reads the source. Control: with
    /// no check of the identity, the image of the other package comes.
    @Test func anImageOfAnotherPackageAtTheSourcePathRefuses() throws {
        let clipboard = try cut(192_000..<240_000)
        let lock = p.url.appending(path: ".lock")
        try FileManager.default.removeItem(at: lock)
        // It holds the old inode number away.
        FileManager.default.createFile(atPath: p.url.appending(path: "other").path, contents: nil)
        FileManager.default.createFile(atPath: lock.path, contents: nil)

        #expect(throws: PasteError.sourceMissing(file: "Mix.dirigible")) {
            try paste(clipboard, mode: .over(at: 480_000))
        }
        #expect(images(q).isEmpty)
    }
}
