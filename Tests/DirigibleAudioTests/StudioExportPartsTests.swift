import DirigibleCore
import Foundation
import Testing

@testable import DirigibleAudio

/// The export of one file for each part as one Studio job (run 2026-10-28-chapter-export-files,
/// criteria C10 and C11): a take, Cancel, and `settle()` stop the whole set.
@MainActor
struct StudioExportPartsTests {
    static let options = ExportOptions(format: .wav(.bits24), layout: .stereo, rate: .session)
    static let range: Range<Frames> = 0..<480_000

    /// The 10 s tone of `ExportStudioFixture` with a chapter at each second: 10 parts of 1 s.
    static func tenParts() async throws -> ExportStudioFixture {
        try await ExportStudioFixture.make { package in
            for second in 0..<10 {
                try package.session.setMarker(
                    Marker(
                        id: MarkerID("c\(second)"), name: "c\(second)", position: Frames(second * 48_000),
                        kind: .chapter))
            }
        }
    }

    static func targets(_ studio: Studio, _ fixture: ExportStudioFixture) -> [URL] {
        exportPartTargets(
            studio.session, range: range, by: .chapters, options: options, folder: fixture.package.folder.url,
            prefix: "Ep"
        ).targets.map(\.url)
    }

    static func startSet(_ studio: Studio, _ fixture: ExportStudioFixture) -> Task<ExportPartsResult, any Error> {
        let folder = fixture.package.folder.url
        return Task {
            try await studio.export(
                ExportSource(range: range)!, by: .chapters, options: options, folder: folder, prefix: "Ep",
                replacing: [:])
        }
    }

    /// The stop of a set that threw `.exportParts(.stopped(_))`; nil after another end.
    static func stop(of export: Task<ExportPartsResult, any Error>) async -> ExportPartsStop? {
        let error = await #expect(throws: StudioError.self) { try await export.value }
        guard case .exportParts(.stopped(let stop))? = error else { return nil }
        return stop
    }

    /// A studio whose export holds its first chunk after part `part` is in the folder until `gate`
    /// opens, so a stop comes in part `part + 1` however long the main actor waits.
    static func openHeld(_ fixture: ExportStudioFixture, _ gate: Gate, afterPart part: Int) async throws -> Studio {
        let studio = try await fixture.open()
        let written = targets(studio, fixture)[part - 1]
        studio.environment.exportChunk = {
            if FileManager.default.fileExists(atPath: written.path) { gate.waitOnce() }
        }
        return studio
    }

    /// C10: the close of the window ends the set.
    @Test func settleEndsTheSet() async throws {
        let fixture = try await Self.tenParts()
        let gate = Gate()
        defer { gate.open() }
        let studio = try await Self.openHeld(fixture, gate, afterPart: 1)
        let export = Self.startSet(studio, fixture)
        await gate.entered()

        let settle = Task { await studio.settle() }
        await until("the settle did not stop the set") { studio.exportStop == .close }
        gate.open()
        await settle.value

        let stop = try #require(await Self.stop(of: export))
        #expect(stop.error == .cancelled)
        #expect(stop.written.count == 1)
        #expect(stop.remaining.count == 9)
        #expect(studio.exportStop == .close)
        #expect(studio.exportProgress == nil)
        #expect(try fixture.package.temporaryFiles() == [])
    }

    /// The 10 s tone with chapters "A" at 0 and "B" at 3 s.
    static func twoParts() async throws -> ExportStudioFixture {
        try await ExportStudioFixture.make { package in
            try package.session.setMarker(Marker(id: MarkerID("a"), name: "A", position: 0, kind: .chapter))
            try package.session.setMarker(Marker(id: MarkerID("b"), name: "B", position: 144_000, kind: .chapter))
        }
    }

    /// C10, H2. Control: the parts of the caller session give part 2 a length of 7 s.
    @Test func aMoveBeforeTheJobGivesThePartsOfTheJobSession() async throws {
        let fixture = try await Self.twoParts()
        let studio = try await fixture.open()
        #expect(Self.targets(studio, fixture).count == 2)
        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.setMarker(Marker(id: MarkerID("b"), name: "B", position: 192_000, kind: .chapter))
        }

        let result = try await Self.startSet(studio, fixture).value

        #expect(result.files.map(\.part.range) == [0..<192_000, 192_000..<480_000])
        #expect(try ExportTests.read(result.files[1].url).length == 288_000)
        withExtendedLifetime(fixture) {}
    }

    /// C10, H2: a rename after the caller listed the targets meets an item that nobody confirmed.
    @Test func aRenameBeforeTheJobRefusesAnUnconfirmedTarget() async throws {
        let fixture = try await Self.twoParts()
        let studio = try await fixture.open()
        let folder = fixture.package.folder.url
        #expect(Self.targets(studio, fixture).map(\.lastPathComponent) == ["Ep-01-A.wav", "Ep-02-B.wav"])
        let unconfirmed = folder.appending(path: "Ep-02-C.wav")
        try Data("old".utf8).write(to: unconfirmed)
        let before = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.setMarker(Marker(id: MarkerID("b"), name: "C", position: 144_000, kind: .chapter))
        }

        await #expect(throws: StudioError.exportParts(.exists([unconfirmed]))) {
            try await Self.startSet(studio, fixture).value
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == before)
        #expect(try Data(contentsOf: unconfirmed) == Data("old".utf8))
    }
}
