import AppKit
import DirigibleCore
import SwiftUI
import Testing

@testable import DirigibleApp

/// The small texts of the effects popover (criteria C7 and C21 of run ui-polish-release-9).
extension TrackFXPopoverTests {
    /// The low cut field, the top field of the Details, shows a frequency and not its title: the
    /// stored one, else the 80 Hz that the low cut starts with.
    @Test func theLowCutFieldShowsAFrequency() async throws {
        let (model, _) = try await model()
        let host = NSHostingView(rootView: LiveEQDetails(model: model, track: "t1"))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 200), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        func fields() -> [NSTextField] {
            Self.views(host).compactMap { $0 as? NSTextField }
                .sorted { $0.convert($0.bounds, to: host).minY < $1.convert($1.bounds, to: host).minY }
        }
        await until("the fields show") { !fields().isEmpty }
        func lowCut() async -> String? {
            await settle(window)
            return fields().first?.stringValue
        }

        let off = await lowCut()
        #expect(off == "80", "no low cut: \(off ?? "no field")")
        model.changeEQ(.highPass(hertz: 120), track: "t1")
        let stored = await lowCut()
        #expect(stored == "120", "a low cut of 120 Hz: \(stored ?? "no field")")
        model.setHighPass(false, track: "t1")
        let removed = await lowCut()
        #expect(removed == "80", "the low cut is off again: \(removed ?? "no field")")
        window.close()
        await model.close()
    }

    /// The threshold has the unit of each other level of the popover.
    @Test func theThresholdIsInDecibels() throws {
        for (language, locale) in [("en", "en_US"), ("es", "es_ES")] {
            let table = try stringsTable(language)
            let value = L10n.gateThreshold(-55, locale: Locale(identifier: locale)) {
                table[$0.rawValue] ?? $0.rawValue
            }
            #expect(value == "-55 dB", "\(language): \(value)")
        }
    }

    /// VoiceOver reads a name out of its section, so the name says its effect.
    @Test func eachVoiceOverNameHasItsEffect() throws {
        let (en, es) = (try stringsTable("en"), try stringsTable("es"))
        let english: (L10n) -> String = { en[$0.rawValue] ?? $0.rawValue }
        let spanish: (L10n) -> String = { es[$0.rawValue] ?? $0.rawValue }
        let compressor = ReductionSource.compressor.label
        #expect(english(compressor) == "Compressor reduction" && spanish(compressor) == "Reducción (compresor)")
        #expect(english(.trackEQDetailsLabel) == "EQ details" && spanish(.trackEQDetailsLabel) == "Detalles (EQ)")
    }
}
