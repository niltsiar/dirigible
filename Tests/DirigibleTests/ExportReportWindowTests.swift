import AppKit
import DirigibleCore
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import DirigibleApp
@testable import DirigibleAudio

extension ExportWindowTests {
    /// A window of 10 s of noise at -36 dB, so an export with a target needs a gain over the 20 dB limit
    /// and shows its report as a warning banner.
    func loudWindow() async throws -> (SessionWindow, Studio, NSWindow) {
        let (model, studio, window) = try await self.window(noise: true)
        try studio.edit(ripple: false) { session throws(SessionError) in
            try session.setGain(Gain(dB: -36)!, clip: "c1")
        }
        return (model, studio, window)
    }

    /// Run 9a criterion 20: a clean export with a target and a gain over the limit shows the report in a
    /// warning banner, not in a modal alert, and VoiceOver reads it. The next export start removes it.
    @Test func aTargetExportShowsTheReportBanner() async throws {
        let (model, studio, _) = try await loudWindow()
        let chrome = try #require(model.chrome)
        var heard: [String] = []
        chrome.announce = { text, _ in heard.append(text) }
        let source = try #require(model.source(of: .session, in: studio))

        await model.run(source, ExportTarget(url: out, options: Self.podcast, confirmed: nil), studio)

        #expect(model.alert == nil, "the report is a modal alert: \(String(describing: model.alert))")
        let report = try #require(model.exportReport?.report)
        #expect(report.exceedsLevelLimit, "the fixture has a usual gain: \(report.gain)")
        await until("the report banner shows") {
            model.shown.banners.contains(.exportReport(report, file: "mix.wav", url: out))
        }
        #expect(WindowBanner.exportReport(report, file: "mix.wav", url: out).kind == .warning)
        #expect(
            heard.contains(WindowBanner.exportReport(report, file: "mix.wav", url: out).text),
            "no announcement: \(heard)")
        let off = ExportTarget(url: folder.url.appending(path: "off.wav"), options: Self.options, confirmed: nil)
        await model.run(source, off, studio)
        #expect(model.exportReport?.file == "off.wav")
        await until("the report banner goes") { !model.shown.banners.contains { $0.key == "exportReport.mix.wav" } }
        await model.close()
    }
}
