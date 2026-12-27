import Foundation
import Testing

@testable import DirigibleApp

/// Checks the app bundle that `scripts/bundle.sh` builds. `make test-app` builds the bundle
/// and sets `DIRIGIBLE_APP` to its path, so these tests never read a stale bundle.
/// Without the variable they fail: `make test` skips this suite by name instead.
struct AppBundleTests {
    let app: URL

    init() throws {
        let path = try #require(ProcessInfo.processInfo.environment["DIRIGIBLE_APP"], "Run through make test-app")
        app = URL(filePath: path)
    }

    var executable: String { app.appending(path: "Contents/MacOS/Dirigible").path }

    @Test func infoPlistDeclaresSonomaAndMicrophoneUse() throws {
        let plist = try propertyList(at: "Contents/Info.plist")

        #expect(plist["LSMinimumSystemVersion"] as? String == "14.0")
        #expect(plist["CFBundleExecutable"] as? String == "Dirigible")
        #expect(
            plist["CFBundleIdentifier"] as? String == "com.delineas.dirigible",
            "the bundle ID is com.delineas.dirigible")
        let micReason = try #require(plist["NSMicrophoneUsageDescription"] as? String)
        #expect(!micReason.isEmpty)
        let appReason = try #require(plist["NSAudioCaptureUsageDescription"] as? String)
        #expect(!appReason.isEmpty)
    }

    /// A session is a document package (decision 0003): Finder shows it as one file.
    @Test func sessionIsAPackageDocumentWithASpanishName() throws {
        let plist = try propertyList(at: "Contents/Info.plist")

        let types = try #require(plist["UTExportedTypeDeclarations"] as? [[String: Any]])
        #expect(types.count == 1)
        #expect(types[0]["UTTypeIdentifier"] as? String == "com.delineas.dirigible.session")
        #expect(types[0]["UTTypeDescription"] as? String == "Dirigible Session")
        #expect(types[0]["UTTypeConformsTo"] as? [String] == ["com.apple.package", "public.composite-content"])
        let tags = try #require(types[0]["UTTypeTagSpecification"] as? [String: Any])
        #expect(tags["public.filename-extension"] as? [String] == ["dirigible"])

        let documents = try #require(plist["CFBundleDocumentTypes"] as? [[String: Any]])
        #expect(documents.count == 1)
        #expect(documents[0]["CFBundleTypeName"] as? String == "Dirigible Session")
        #expect(documents[0]["CFBundleTypeRole"] as? String == "Editor")
        #expect(documents[0]["LSHandlerRank"] as? String == "Owner")
        #expect(documents[0]["LSTypeIsPackage"] as? Bool == true)
        #expect(documents[0]["LSItemContentTypes"] as? [String] == ["com.delineas.dirigible.session"])

        let spanish = try propertyList(at: "Contents/Resources/es.lproj/InfoPlist.strings")
        #expect(spanish["Dirigible Session"] as? String == "Sesión de Dirigible")
    }

    @Test func binaryRunsOnSonomaOnIntelAndAppleSilicon() throws {
        try expectUniversalForSonoma(executable)
    }

    @Test(.tags(.goodTest)) func bundleSignatureIsValid() throws {
        _ = try run("/usr/bin/codesign", "--verify", "--strict", "--deep", app.path)
    }

    /// The dirigible tool of a DMG user (decision 0011): universal, signed with its own
    /// identifier, with no `@rpath/` library. It runs through a symbolic link with no file next
    /// to it, takes the package lock of an edit, and answers an MCP `initialize`.
    @Test func helperToolIsUniversalSignedAndRuns() throws {
        let helper = app.appending(path: "Contents/Helpers/dirigible").path
        try expectUniversalForSonoma(helper)
        #expect(try run("/usr/bin/codesign", "-dv", helper).contains("Identifier=com.delineas.dirigible.cli"))
        #expect(try !run("/usr/bin/otool", "-L", helper).contains("@rpath/"))

        let folder = TestTemp.root.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder.appending(path: "bin"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let link = folder.appending(path: "bin/dirigible").path
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: helper)
        let session = folder.appending(path: "S.dirigible").path
        _ = try run(link, "--help")
        _ = try run(link, "create", session, "--sample-rate", "48000")
        _ = try run(link, "track", "add", session, "--name", "A", "--layout", "mono")
        _ = try run(link, "info", session)
        let plist = try propertyList(at: "Contents/Info.plist")
        let version = plist["CFBundleShortVersionString"] as? String
        #expect(try run(link, "--version") == version, "the tool has the app version")

        let initialize =
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","#
            + #""capabilities":{},"clientInfo":{"name":"t","version":"1"}}}"#
        let answer = try run(link, "mcp", input: initialize + "\n")
        #expect(answer.contains(#""id":1"#) && answer.contains("serverInfo"), "initialize answer: \(answer)")
    }

    private func expectUniversalForSonoma(_ binary: String) throws {
        #expect(try run("/usr/bin/lipo", "-archs", binary).split(separator: " ").sorted() == ["arm64", "x86_64"])

        let minimums = try run("/usr/bin/vtool", "-show-build", binary)
            .split(separator: "\n").filter { $0.contains("minos") }
            .map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(minimums == ["minos 14.0", "minos 14.0"], "\(binary)")
    }

    /// The agent skill (decision 0051): `skill show` of the helper wrote it before the signature,
    /// and `skill path` of the helper names it.
    @Test(.tags(.goodTest)) func theBundleHasTheSkill() throws {
        let helper = app.appending(path: "Contents/Helpers/dirigible").path
        let skill = app.appending(path: "Contents/Resources/skills/dirigible/SKILL.md")
        let text = try String(contentsOf: skill, encoding: .utf8)
        // run() trims the output, and the skill text ends in one newline.
        #expect(text == (try run(helper, "skill", "show")) + "\n", "SKILL.md differs from skill show")
        #expect(text.hasPrefix("---\nname: dirigible\n"))
        let real = { (url: URL) in url.resolvingSymlinksInPath().standardizedFileURL.path }
        #expect(try run(helper, "skill", "path") == real(skill))
    }

    private func propertyList(at path: String) throws -> [String: Any] {
        let data = try Data(contentsOf: app.appending(path: path))
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }
}

/// Runs a tool and returns its trimmed output. A nonzero exit throws `ToolFailure`. The tool
/// reads `input` on stdin, and then the end of stdin.
func run(_ tool: String, _ arguments: String..., input: String = "") throws -> String {
    let process = Process()
    let output = Pipe()
    let stdin = Pipe()
    process.executableURL = URL(filePath: tool)
    process.arguments = arguments
    process.standardInput = stdin
    process.standardOutput = output
    process.standardError = output
    try process.run()
    if !input.isEmpty {
        // A tool that exits before it reads must fail on its exit status, not kill the test
        // process with SIGPIPE.
        signal(SIGPIPE, SIG_IGN)
        try? stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8))
    }
    try stdin.fileHandleForWriting.close()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    guard process.terminationStatus == 0 else {
        throw ToolFailure(command: ([tool] + arguments).joined(separator: " "), output: text)
    }
    return text
}

struct ToolFailure: Error, CustomStringConvertible {
    let command: String
    let output: String
    var description: String { "\(command) failed: \(output)" }
}
