import AVFoundation
import DirigibleCore
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import DirigibleAudio

/// The artwork import and the artwork in the exports (decision 0045, criteria C4, C5, C6).
struct ArtworkTests {
    let package: MixPackage

    init() throws {
        package = try ExportTests.package([ExportTests.tone(frames: 96_000)])
    }

    var artworkNames: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: package.url.appending(path: artworkFolderName).path))
            ?? []).sorted()
    }

    func image(_ width: Int, _ height: Int, _ type: UTType = .jpeg) throws -> URL {
        try Self.image(width, height, type, in: package.folder.url)
    }

    /// Writes a one-color image of `width` x `height` pixels in `type` in `folder`.
    static func image(_ width: Int, _ height: Int, _ type: UTType = .jpeg, in folder: URL) throws -> URL {
        let url = folder.appending(path: "\(width)x\(height).\(type.preferredFilenameExtension ?? "img")")
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(destination))
        return url
    }

    func refusal(_ source: URL) -> ArtworkError? {
        do throws(ArtworkError) {
            _ = try importArtwork(source, into: package.url)
            return nil
        } catch {
            return error
        }
    }

    /// Undo and the backups keep their image: a second import never replaces the first file.
    @Test func aSecondImportGetsANewNameAndKeepsTheFirst() throws {
        let source = try image(300, 300)
        let first = try importArtwork(source, into: package.url)
        let second = try importArtwork(source, into: package.url)
        #expect(first != second && artworkNames == [first.name, second.name].sorted())
    }

    func export(_ episode: Episode, _ format: ExportFormat, to url: URL) async throws(ExportError) {
        var session = package.session
        session.setEpisode(episode)
        let (copy, folder) = (session, package.url)
        _ = try await onUtilityThread { () throws(ExportError) in
            try exportMix(
                copy, source: ExportSource(range: 0..<96_000)!,
                options: ExportOptions(format: format, layout: .stereo, rate: .session), to: url,
                package: { folder })
        }
    }

    @Test func theMP3AndTheM4AHoldTheArtwork() async throws {
        let source = try image(300, 300, .png)
        var episode = Episode()
        episode.artwork = try importArtwork(source, into: package.url)
        let bytes = try Data(contentsOf: source)
        let cases: [(ExportFormat, AVMetadataFormat, String, String)] = [
            (.mp3(.k128), .id3Metadata, "id3/APIC", "mp3"), (.aac(.k128), .iTunesMetadata, "itsk/covr", "m4a"),
        ]
        for (format, metadata, key, suffix) in cases {
            let url = package.folder.url.appending(path: "art.\(suffix)")
            try await export(episode, format, to: url)
            let items = try await AVURLAsset(url: url).loadMetadata(for: metadata)
            let item = items.first { $0.identifier?.rawValue == key }
            #expect(try await item?.load(.dataValue) == bytes, "\(key) holds the image: \(items.map(\.identifier))")
        }
    }
}
