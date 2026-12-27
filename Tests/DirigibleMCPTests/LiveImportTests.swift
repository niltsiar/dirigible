import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio
@testable import DirigibleMCP

/// `import` on a package that the app has open: it runs through `Studio.importAudio` (decision
/// 0049, C11). The source is the tone of 3 s of `addTone`, beside the package, so the conversion
/// has three blocks.
@MainActor
struct LiveImportTests {
    let package: LivePackage
    let source: URL
    var clips: URL { package.url.appending(path: "Clips") }

    init() throws {
        package = try LivePackage()
        try package.addTone()
        source = package.folder.appending(path: "Voice.wav")
        try FileManager.default.copyItem(at: package.url.appending(path: "Clips/tone.wav"), to: source)
    }

    func arguments(_ extra: [String: any Sendable] = [:]) -> [String: any Sendable] {
        extra.merging(["package": package.path, "file": source.path, "track": "t2"]) { $1 }
    }

    func names() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: clips.path).sorted() }

    /// The reply is the clip ID, the import is one undo step with the agent name, and `no_level`
    /// keeps the gain of the conversion.
    @Test(arguments: [false, true])
    func liveImportIsOneUndoStepOfTheAgent(noLevel: Bool) async throws {
        let studio = try await package.open()
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }

        let outcome = await send(folder.socket, "import", arguments(["no_level": noLevel]))

        #expect(outcome == .reply(.result(text: "Voice", isError: false)), "\(outcome)")
        let gain = try #require(studio.session.clip("Voice")?.clip.gain.dB)
        #expect(noLevel ? gain == 0 : gain > 1, "no_level \(noLevel): gain \(gain)")
        #expect(studio.undoAgent?.name == "Test Agent")
        try studio.undo()
        #expect(studio.session.clip("Voice") == nil && !studio.canUndo, "one undo step removes the clip")
        await studio.settle()
    }

    /// The six shape arguments give the clip in the app too, in one undo step.
    @Test func aLiveImportShapesTheClip() async throws {
        let studio = try await package.open()
        let (server, folder) = try liveServer(studio)
        defer { server.stop() }
        let shape: [String: any Sendable] = [
            "id": "Sting", "offset": 4_800, "length": 24_000, "db": -3, "fade_in": 480, "fade_out": 960,
        ]

        let outcome = await send(folder.socket, "import", arguments(shape))

        #expect(outcome == .reply(.result(text: "Sting", isError: false)), "\(outcome)")
        let clip = try #require(studio.session.clip("Sting")?.clip)
        #expect([clip.offset, clip.length] == [4_800, 24_000] && clip.gain.dB == -3 && clip.file == "Voice")
        #expect(clip.fades == Fades(fadeIn: 480, fadeOut: 960), "\(clip)")
        try studio.undo()
        #expect(studio.session.clip("Sting") == nil && !studio.canUndo, "one undo step removes the clip")
        await studio.settle()
    }
}
