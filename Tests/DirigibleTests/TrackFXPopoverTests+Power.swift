import AppKit
import DirigibleCore
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The power switches of the effects popover (criterion C10 of run ui-polish-release-9).
extension TrackFXPopoverTests {
    /// The EQ switch starts a flat EQ with the Voice preset as one edit and one undo step. A bypassed
    /// EQ keeps its values. Off on a flat EQ and a switch in a take make no edit.
    @Test func thePowerSwitchOfAFlatEQStartsTheVoicePreset() async throws {
        let (model, studio) = try await model()
        let revision = studio.sessionRevision
        model.setEQPower(false, track: "t1")
        #expect(try eq(studio) == .flat && studio.sessionRevision == revision, "off on a flat EQ")
        model.setEQPower(true, track: "t1")
        #expect(try eq(studio) == TrackEQ.Preset.voice.eq && studio.sessionRevision == revision + 1, "one edit")
        try studio.undo()
        #expect(try eq(studio) == .flat, "one undo step")

        let warm = TrackEQ.Preset.warm.eq
        model.applyEQPreset(.warm, track: "t1")
        model.setEQPower(false, track: "t1")
        #expect(try eq(studio) == warm.bypassed(true), "off bypasses")
        model.setEQPower(true, track: "t1")
        #expect(try eq(studio) == warm, "a bypassed EQ keeps its values")

        model.applyEQPreset(.flat, track: "t1")
        studio.transport = .recording(take: 1)
        model.setEQPower(true, track: "t1")
        #expect(try eq(studio) == .flat, "no edit during a take")
        studio.transport = .idle
        await model.close()
    }

    /// A power switch has the size of the `FX` box, on and off, so its symbol has room at the top and at
    /// the bottom.
    @Test(arguments: [true, false]) func aPowerSwitchIsASquareOf18Points(isOn: Bool) {
        let power = Toggle(isOn: .constant(isOn)) { Text(verbatim: "EQ") }.toggleStyle(PowerToggleStyle())
        let size = NSHostingView(rootView: power).fittingSize
        #expect(size == NSSize(width: 18, height: 18), "\(size)")
    }

    /// With no match and no EQ that plays, the curve has no color, as the sliders of a bypassed effect.
    @Test func theCurveIsGrayWhileNothingPlays() throws {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        let curve = EQCurve(track: try #require(session.track("t1")), sampleRate: 48_000)
        func colors(plays: Bool) throws -> [NSColor] {
            let view = EQCurveView(curve: curve, plays: plays)
            let bitmap = NSBitmapImageRep(cgImage: try #require(ImageRenderer(content: view.frame(width: 300)).cgImage))
            // The line of a flat curve, away from the labels and between the lines of 1 kHz and 10 kHz.
            return (200..<230).compactMap { bitmap.colorAt(x: $0, y: 36)?.usingColorSpace(.sRGB) }
        }
        let (on, off) = (try colors(plays: true), try colors(plays: false))
        #expect(on.count == 30 && zip(on, off).allSatisfy { $0 != $1 }, "the line changes its color")
        #expect(off.allSatisfy { $0.saturationComponent < 0.05 }, "\(off.first.debugDescription)")
    }

    /// The main switch is off limits with no effect in use and during a take. It acts from the first
    /// used effect on, also when that effect is bypassed.
    @Test func theMainSwitchNeedsAUsedEffect() async throws {
        let (model, studio) = try await model()
        #expect(!model.canBypassFX("t1"), "a track with no effect")
        #expect(!model.canBypassFX("ghost"), "no track")
        model.applyEQPreset(.voice, track: "t1")
        #expect(model.canBypassFX("t1"), "one used effect")
        model.toggleFXBypass("t1")
        #expect(model.canBypassFX("t1"), "one bypassed effect")
        studio.transport = .recording(take: 1)
        #expect(!model.canBypassFX("t1"), "during a take")
        studio.transport = .idle
        model.applyEQPreset(.flat, track: "t1")
        #expect(!model.canBypassFX("t1"), "Flat removes the effect")
        await model.close()
    }
}
