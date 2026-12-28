import AppKit
import DirigibleAudio
import DirigibleCore
import Foundation
import SwiftUI
import Testing

@testable import DirigibleApp

/// The save panel of File > Export Stems... (decision 0078): its message states the scope and
/// counts the tracks that the stems leave out, and its labels name a folder.
@MainActor struct StemPanelTests {
    /// Five tracks, each with a clip of 1200 s, so the session ends at 1200 s.
    func session() throws -> Session {
        var session = Session(sampleRate: 48_000)
        try session.addFile(AudioFile(id: "f", path: "f.wav", layout: .mono, length: 57_600_000))
        for number in 1...5 {
            let id = TrackID("t\(number)")
            try session.addTrack(id, name: id.rawValue, layout: .mono)
            try session.place(
                Clip(id: ClipID("c\(number)"), file: "f", start: 0, offset: 0, length: 57_600_000), on: id)
        }
        return session
    }

    func source(_ session: Session, tracks: Set<TrackID>?, marks: Range<Frames>? = nil) throws -> ExportSource {
        try #require(ExportSource(range: marks ?? .zero..<session.end, tracks: tracks))
    }

    /// The item titles of each pop-up that `view` shows, in order, after a layout that gives each
    /// pop-up its items.
    func popUps(_ view: some View) async -> [[String]] {
        let host = NSHostingView(rootView: view)
        func walk(_ view: NSView) -> [[String]] {
            let own = (view as? NSPopUpButton).map { [$0.itemTitles] } ?? []
            return own + view.subviews.flatMap(walk)
        }
        var found: [[String]] = []
        await until("each pop-up has its items") {
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            found = walk(host)
            return !found.isEmpty && !found.contains([])
        }
        return found
    }

    /// The mix panel and the stem panel list the same bit depths, channels, and sample rates, so a new
    /// case cannot show in one panel only.
    @Test func bothPanelsOfferTheSameFormatPickers() async {
        let sessionRate = 48_000
        let settings = ExportSettings(defaults: nil)
        // MP3, the first format, has no bit depth pop-up.
        settings.format = .wav
        let mix = await popUps(
            ExportAccessory(
                settings: settings, sessionRate: sessionRate, note: nil,
                savePreset: { _, _ in nil },
                name: { "Show" },
                changed: {}))
        let stems = await popUps(StemAccessory(settings: StemSettings(defaults: nil), sessionRate: sessionRate))
        let expected = [
            BitDepth.allCases.map { "\($0.rawValue)" },
            [L10n.panelExportChannelsStereo.text, L10n.panelExportChannelsMono.text],
            [
                sessionRateItemText(sessionRate), L10n.panelExportRate44100.text,
                L10n.panelExportRate48000.text,
            ],
        ]

        for list in expected {
            #expect(mix.contains(list), "the mix panel lacks \(list): \(mix)")
            #expect(stems.contains(list), "the stem panel lacks \(list): \(stems)")
        }
    }
}
