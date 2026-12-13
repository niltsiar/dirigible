import AppKit
import DirigibleCore
import Foundation
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The EQ section of the effects popover (record 0083 D7, criterion C14 b). The tests call the model
/// methods that the controls call. The on-screen check covers the controls, the detached popover,
/// and VoiceOver.
@Suite(.serialized) @MainActor struct TrackFXPopoverTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        folder = try TemporaryFolder()
    }

    func model() async throws -> (SessionWindow, Studio) {
        try await timelineModel(try await timelinePackage(in: folder.url, tracks: 2, seconds: 1), app: app)
    }

    func eq(_ studio: Studio, _ track: TrackID = "t1") throws -> TrackEQ {
        try #require(studio.session.track(track)).eq
    }

    /// A preset sets its values as one edit and shows as the preset; a bypassed EQ plays again; a
    /// changed value shows no preset; Flat removes the EQ.
    @Test func aPresetSetsItsValuesAsOneStep() async throws {
        let (model, studio) = try await model()
        let revision = studio.sessionRevision

        model.applyEQPreset(.voice, track: "t1")
        let voice = try eq(studio)
        #expect(voice == TrackEQ.Preset.voice.eq && studio.sessionRevision == revision + 1, "one edit")
        #expect(voice.preset == .voice && TrackEQ.flat.preset == .flat)
        model.setEQBypassed(true, track: "t1")
        #expect(try eq(studio).preset == .voice, "the bypass is not a value")
        model.applyEQPreset(.voice, track: "t1")
        #expect(try eq(studio) == TrackEQ.Preset.voice.eq, "a preset plays again")

        let gain = try #require(TrackEQ.Gain(tenths: 25))
        let custom = try eq(studio).setting(gain, of: .mid)
        model.setEQ(custom, track: "t1")
        #expect(try eq(studio).preset == nil, "a changed value is no preset")
        model.applyEQPreset(.flat, track: "t1")
        let track = try #require(studio.session.track("t1"))
        #expect(track.eq == .flat && FXState(track) == .off, "Flat removes the EQ")
        try studio.undo()
        #expect(try eq(studio).mid.gain == gain, "one undo step")
        await model.close()
    }

    /// A slider drag plays each step with no edit; the mouse-up is one edit and ends the preview. A
    /// release at the start value makes no edit.
    @Test func aSliderDragPreviewsAndItsReleaseIsOneStep() async throws {
        let (model, studio) = try await model()
        let revision = studio.sessionRevision
        let steps: [Double] = [1.04, 3.96, 6.0]
        var last = TrackEQ.flat
        for step in steps {
            last = TrackEQ.flat.setting(.slider(step), of: .low)
            model.previewEQ(last, track: "t1")
        }
        let preview = studio.play.eqPreview
        #expect(preview?.track == "t1" && preview?.eq == last, "the drag plays its last step")
        #expect(studio.sessionRevision == revision && studio.session.track("t1")?.eq == .flat, "no edit")
        #expect(last.low.gain.tenths == 60 && TrackEQ.Gain.slider(1.04).tenths == 10)
        #expect(TrackEQ.Gain.slider(-12.4).tenths == -120, "the slider stays in the range")

        #expect(model.commitEQ(last, track: "t1"), "the mouse-up edits")
        #expect(studio.play.eqPreview == nil && studio.sessionRevision == revision + 1, "one edit, no preview")
        #expect(try eq(studio) == last)
        try studio.undo()
        #expect(try eq(studio) == .flat, "one undo step")

        model.previewEQ(TrackEQ.flat.setting(.slider(2), of: .high), track: "t1")
        #expect(!model.commitEQ(.flat, track: "t1"), "a release at the start value")
        #expect(studio.play.eqPreview == nil && studio.sessionRevision == revision + 2, "no edit")
        await model.close()
    }

    /// The low cut comes on at the 80 Hz of the Voice preset, keeps a frequency that it has, and off
    /// removes it.
    @Test func theLowCutTakes80HzAndOffRemovesIt() async throws {
        let (model, studio) = try await model()
        model.setHighPass(true, track: "t1")
        #expect(try eq(studio).highPass?.hertz == 80)
        model.changeEQ(.highPass(hertz: 120), track: "t1")
        let revision = studio.sessionRevision
        model.setHighPass(true, track: "t1")
        let kept = try eq(studio)
        #expect(kept.highPass?.hertz == 120 && studio.sessionRevision == revision, "it keeps 120 Hz")
        model.setHighPass(false, track: "t1")
        #expect(try eq(studio) == .flat, "off removes it")
        await model.close()
    }

    /// Each Details value sets its part. A value outside its range beeps, changes nothing, and names
    /// the part: the edges of each range, the low peak Q limit, and a Q for a shelf.
    @Test func eachDetailSetsItsValueAndARefusalNamesThePart() async throws {
        let (model, studio) = try await model()
        var beeps = 0
        model.beep = { beeps += 1 }
        let refused: [(EQDetail, EQRefusal)] = [
            (.q(.low, hundredths: 70), .band(.low)), (.hertz(.mid, 249), .band(.mid)),
            (.hertz(.high, 16_001), .band(.high)), (.hertz(.low, 59), .band(.low)),
            (.q(.mid, hundredths: 49), .band(.mid)), (.highPass(hertz: 39), .highPass),
        ]
        for (detail, part) in refused {
            #expect(model.changeEQ(detail, track: "t1") == part, "\(detail)")
        }
        #expect(beeps == refused.count && studio.session.track("t1")?.eq == .flat, "no change")

        let accepted: [EQDetail] = [
            .hertz(.mid, 250), .hertz(.high, 16_000), .highPass(hertz: 40), .shape(.low, peak: true),
            .q(.mid, hundredths: 300),
        ]
        for detail in accepted {
            #expect(model.changeEQ(detail, track: "t1") == nil, "\(detail)")
        }
        let set = try eq(studio)
        #expect(set.mid.hertz == 250 && set.high.hertz == 16_000 && set.highPass?.hertz == 40)
        #expect(set.low.shape == .peak(TrackEQ.firstPeakQ) && set.mid.q.hundredths == 300)
        #expect(model.changeEQ(.q(.low, hundredths: 81), track: "t1") == .band(.low), "the low peak Q limit")
        #expect(model.changeEQ(.q(.low, hundredths: 80), track: "t1") == nil)
        model.changeEQ(.shape(.low, peak: false), track: "t1")
        model.changeEQ(.shape(.high, peak: true), track: "t1")
        let shaped = try eq(studio)
        #expect(shaped.low.shape == .shelf && shaped.q(of: .high) == TrackEQ.firstPeakQ)
        #expect(beeps == refused.count + 1)
        await model.close()
    }

    /// The curve is `TrackCurve` at 129 log-spaced points from 20 Hz to 20 kHz, and its mapping puts
    /// 0 dB in the middle and keeps a value past the range at the edge.
    @Test func theCurveIsTheTrackCurveAtItsPoints() throws {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.setEQ(["t1": TrackEQ.Preset.voice.eq])
        let track = try #require(session.track("t1"))
        let curve = EQCurve(track: track, sampleRate: 48_000)

        try #require(curve.hertz.count == 129 && curve.decibels.count == 129)
        let first: Double = curve.hertz[0]
        let middle: Double = curve.hertz[64]
        let last: Double = curve.hertz[128]
        #expect(abs(first - 20) < 1e-9 && abs(last - 20_000) < 1e-6 && abs(middle - 632.455_5) < 1e-3)
        #expect(curve.decibels == TrackCurve.decibels(of: track, at: curve.hertz, sampleRate: 48_000))
        var peak: Double = 0
        for value in curve.decibels { peak = max(peak, abs(value)) }
        #expect(peak > 1, "the Voice preset bends the curve: \(peak) dB")

        let x: [Double] = [EQCurve.x(hertz: 20), EQCurve.x(hertz: 632.455_5), EQCurve.x(hertz: 20_000)]
        #expect(abs(x[0]) < 1e-9 && abs(x[1] - 0.5) < 1e-6 && abs(x[2] - 1) < 1e-9)
        let y: [Double] = [-30, -15, 0, 7.5, 15, 30].map { EQCurve.y(decibels: $0) }
        #expect(y == [0, 0, 0.5, 0.75, 1, 1])
    }

    /// The curve of a session under 40 kHz ends at half its rate, so it draws no mirror image of the
    /// EQ above that frequency.
    @Test func theCurveEndsAtHalfTheSessionRate() throws {
        var session = Session(sampleRate: 22_050)
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.setEQ(["t1": TrackEQ.Preset.voice.eq])
        let curve = EQCurve(track: try #require(session.track("t1")), sampleRate: 22_050)
        let last = try #require(curve.hertz.last)
        #expect(last <= 11_025 && last > 10_000 && curve.decibels.count == curve.hertz.count, "the end: \(last) Hz")
    }

    /// The key monitor of the popover goes when its anchor leaves the window with the popover shown.
    @Test func theKeyMonitorGoesWhenTheAnchorLeavesItsWindow() async throws {
        let (model, _) = try await model()
        let rect = NSRect(x: 0, y: 0, width: 200, height: 100)
        let window = NSWindow(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: false)
        let anchor = FXPopoverAnchorView(model: model, track: "t1", close: {})
        anchor.frame = NSRect(x: 10, y: 10, width: 20, height: 20)
        window.contentView?.addSubview(anchor)
        await until("the popover shows") { anchor.keyMonitor != nil }
        anchor.removeFromSuperview()
        #expect(anchor.keyMonitor == nil, "the anchor left its window")
        await model.close()
    }

    /// A take turns the EQ controls off, and a change during it makes no edit and no preview.
    @Test func theEQControlsAreOffDuringATake() async throws {
        let (model, studio) = try await model()
        #expect(model.canChangeEQ("t1") && !model.canChangeEQ("ghost"))
        studio.transport = .recording(take: 1)
        #expect(!model.canChangeEQ("t1"), "the EQ controls are off during a take")
        let voice = TrackEQ.Preset.voice.eq
        model.previewEQ(voice, track: "t1")
        model.applyEQPreset(.voice, track: "t1")
        #expect(studio.play.eqPreview == nil && studio.session.track("t1")?.eq == .flat, "no edit during a take")
        studio.transport = .idle
        #expect(model.canChangeEQ("t1"))
        await model.close()
    }

    /// Each control has its VoiceOver label and value in English and Spanish: the `FX` button, the
    /// gain sliders, the presets, and the Details fields.
    @Test func eachControlHasItsVoiceOverLabelAndValue() throws {
        let (en, es) = (try stringsTable("en"), try stringsTable("es"))
        let english: (L10n) -> String = { en[$0.rawValue] ?? $0.rawValue }
        let spanish: (L10n) -> String = { es[$0.rawValue] ?? $0.rawValue }
        let low = L10n.eqBand(.low, text: english)
        let lowCut = english(.trackEQHighPass)
        #expect(L10n.eqLabel(.trackEQGainLabel, low, text: english) == "Low gain")
        #expect(L10n.eqLabel(.trackEQFrequencyLabel, lowCut, text: english) == "Low cut frequency")
        #expect(L10n.eqLabel(.trackEQQLabel, L10n.eqBand(.mid, text: english), text: english) == "Mid Q")
        #expect(L10n.eqLabel(.trackEQShapeLabel, L10n.eqBand(.high, text: english), text: english) == "High shape")
        let agudos = L10n.eqBand(.high, text: spanish)
        #expect(L10n.eqLabel(.trackEQGainLabel, agudos, text: spanish) == "Ganancia (Agudos)")

        let gain = try #require(TrackEQ.Gain(tenths: 20))
        let boost = try #require(TrackEQ.Gain(tenths: 35))
        let englishValue = L10n.eqGain(gain, locale: Locale(identifier: "en"), text: english)
        let spanishValue = L10n.eqGain(boost, locale: Locale(identifier: "es"), text: spanish)
        #expect(englishValue == "+2.0 dB" && spanishValue == "+3,5 dB")
        let names = TrackEQ.Preset.allCases.map { L10n.eqPreset($0, text: english) }
        #expect(names == ["Flat", "Voice", "Phone", "Warm"])
        #expect(L10n.eqPreset(.warm, text: spanish) == "Cálido")
        #expect(english(.inspectorEffects) == "Effects" && FXState.on.value(text: english) == "On")
    }

    /// Runs 20 layout passes of the window, each followed by a main-actor turn, so SwiftUI ends a
    /// focus move. A pass is no wall-clock wait.
    func settle(_ window: NSWindow) async {
        for _ in 0..<20 {
            window.contentView?.layoutSubtreeIfNeeded()
            await Task.yield()
        }
    }

    /// Gives `field` the focus as a click does, so SwiftUI sets the focus state before the first key.
    /// All windows of the test process share one SwiftUI field editor, and a field of a parallel
    /// suite can take it during the settle: then `field` takes the focus again.
    func focus(_ field: NSTextField, in panel: NSWindow) async throws -> NSTextView {
        var attempts = 0
        repeat {
            try #require(panel.makeFirstResponder(field))
            await settle(panel)
            attempts += 1
        } while panel.firstResponder !== field.currentEditor() && attempts < 10
        let editor = try #require(field.currentEditor() as? NSTextView, "the field has the focus")
        try #require(panel.firstResponder === editor, "the field has the focus")
        return editor
    }

    static func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }

    /// Esc closes the popover from its own window, and from the window of the `FX` button while the
    /// popover is attached (recheck R4). A field keeps Space and Return; Esc gives the field its old
    /// value back, ends the edit, and keeps the popover open (recheck R5). Then Space plays. As in
    /// the app, the keys of a field in the attached popover come with the window of the button.
    @Test func escClosesThePopoverAndAFieldKeepsItsKeys() throws {
        let rect = NSRect(x: 0, y: 0, width: 300, height: 100)
        let panel = NSPanel(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: false)
        let session = NSWindow(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: false)
        let field = NSTextField(frame: NSRect(x: 10, y: 10, width: 200, height: 24))
        field.stringValue = "120"
        panel.contentView?.addSubview(field)
        var (plays, closes, drops) = (0, 0, 0)
        func takes(_ characters: String, _ code: UInt16, in window: NSWindow, attached: Bool = true) -> Bool {
            let event = key(.keyDown, characters, code: code, in: window)
            let parent: NSWindow? = attached ? session : nil
            let left = FXPopoverAnchorView.panelKey(
                event, in: panel, attachedTo: parent, play: { plays += 1 }, close: { closes += 1 },
                dropDraft: { drops += 1 })
            return left == nil
        }
        try #require(panel.makeFirstResponder(field))
        let editor = try #require(panel.firstResponder as? NSTextView)
        editor.insertText("5000", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        #expect(!takes(" ", 49, in: session) && !takes("\r", 36, in: session), "the field keeps Space and Return")

        #expect(takes("\u{1b}", 53, in: session), "Esc ends the edit")
        #expect(!(panel.firstResponder is NSText) && field.stringValue == "120", "the old value")
        #expect(closes == 0 && drops == 1, "the popover stays open, and the typed value goes")
        #expect(takes(" ", 49, in: panel) && plays == 1, "Space plays")
        #expect(takes("\u{1b}", 53, in: panel) && closes == 1, "Esc closes")
        #expect(takes("\u{1b}", 53, in: session) && closes == 2, "Esc in the window of the button closes")
        #expect(!takes(" ", 49, in: session) && plays == 1, "the window of the button keeps Space")
        #expect(!takes("\u{1b}", 53, in: session, attached: false) && closes == 2, "a detached panel stays")
    }

    /// In a Details field of the real view, Return keeps the value and ends the edit, so the next
    /// Space plays (recheck R6). A refused value beeps once. Esc gives the field its old value back,
    /// ends the edit, and keeps the popover open (recheck R5). As in the app, the keys come with the
    /// window of the `FX` button, and the field editor and SwiftUI act as in the popover window.
    @Test func returnAndEscEndTheEditOfADetailsField() async throws {
        let (model, studio) = try await model()
        var beeps = 0
        model.beep = { beeps += 1 }
        let (panel, lowCut) = try await details(model, field: "80")
        let session = NSWindow(contentRect: panel.frame, styleMask: [.titled], backing: .buffered, defer: false)
        func type(_ text: String) async throws -> NSTextView {
            let editor = try await focus(lowCut, in: panel)
            editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            return editor
        }
        var closes = 0
        func send(_ characters: String, _ code: UInt16) -> NSEvent? {
            let event = key(.keyDown, characters, code: code, in: session)
            return FXPopoverAnchorView.panelKey(
                event, in: panel, attachedTo: session, play: {}, close: { closes += 1 },
                dropDraft: { model.dropDetailsEdit("t1") })
        }

        let typed = try await type("120")
        #expect(send(" ", 49) != nil && send("\r", 36) != nil, "the field gets Space and Return")
        // The Return item of the menu gives the key to the field editor (`forwardTypingKey`).
        typed.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        await settle(panel)
        let kept = try eq(studio).highPass?.hertz
        #expect(kept == 120 && !(panel.firstResponder is NSText), "Return keeps 120 Hz and ends the edit")

        let refused = try await type("10")
        refused.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        await settle(panel)
        let afterRefusal = try eq(studio).highPass?.hertz
        #expect(afterRefusal == 120 && beeps == 1, "a refused value beeps once and changes nothing")
        #expect(!(panel.firstResponder is NSText), "a refused value ends the edit too")

        _ = try await type("150")
        #expect(send("\u{1b}", 53) == nil && closes == 0, "Esc goes to no field and the popover stays")
        await settle(panel)
        let afterEscape = try eq(studio).highPass?.hertz
        #expect(afterEscape == 120 && beeps == 1 && !(panel.firstResponder is NSText), "Esc keeps 120 Hz")
        await model.close()
    }

    /// Tab from a Details field keeps the typed value, as Return does and as a macOS text field does:
    /// the field shows the value and the session has it as one edit. A refused value beeps once, and
    /// the field shows the old value (recheck R6b: Tab from the Mid frequency field to its Q field).
    @Test func tabFromADetailsFieldKeepsTheTypedValue() async throws {
        let (model, studio) = try await model()
        var beeps = 0
        model.beep = { beeps += 1 }
        let (panel, midHertz) = try await details(model, field: "3000")
        // A field of a parallel suite can take the field editor before SwiftUI sees the Tab: run again.
        func typeAndTab(_ text: String) async throws {
            var attempts = 0
            repeat {
                beeps = 0
                let editor = try await focus(midHertz, in: panel)
                editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
                editor.doCommand(by: #selector(NSResponder.insertTab(_:)))
                await settle(panel)
                attempts += 1
            } while !(panel.firstResponder is NSTextView) && attempts < 10
        }
        let revision = studio.sessionRevision

        try await typeAndTab("1500")
        let kept = try eq(studio).hertz(of: .mid)
        #expect(kept == 1500 && studio.sessionRevision == revision + 1 && beeps == 0, "Tab keeps 1500 Hz as one edit")
        #expect(midHertz.stringValue.filter(\.isNumber) == "1500", "the field shows 1500 Hz after Tab")

        try await typeAndTab("100")
        let afterRefusal = try eq(studio).hertz(of: .mid)
        let edits = studio.sessionRevision - revision
        #expect(afterRefusal == 1500 && edits == 1 && beeps == 1, "a refused value beeps once and changes nothing")
        #expect(midHertz.stringValue.filter(\.isNumber) == "1500", "the field shows 1500 Hz again after the refusal")
        await model.close()
    }

    /// The Match Amount readout ends at the trailing edge of the popover content, as the EQ gain
    /// readouts do (recheck R8), so the four readouts make one column.
    @Test func theAmountReadoutEndsInTheColumnOfTheGainReadouts() async throws {
        let (model, studio) = try await model()
        let percent = 75
        let match = try VoiceMatch(
            amount: try #require(.init(percent)), reference: "take", curve: Array(repeating: 2.0, count: 25),
            targetPowers: Array(repeating: 1, count: 25))
        try studio.edit(ripple: false) { session throws(SessionError) in try session.setMatch(["t1": match]) }
        let host = NSHostingView(rootView: TrackFXPopover(model: model, track: "t1"))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 640), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.contentView = host
        func amount() -> MatchAmountView? { Self.views(host).compactMap { $0 as? MatchAmountView }.first }
        await until("the Amount slider shows") { amount() != nil }
        await settle(window)
        let view = try #require(amount())
        let readout = view.readout.convert(view.readout.bounds, to: host)
        // 320 pt of popover width less the 12 pt padding: the trailing edge of the EQ readouts.
        let edge: Double = host.bounds.width - 12
        let right: Double = readout.maxX
        #expect(abs(right - edge) <= 2, "the readout ends at the content edge")
        await model.close()
    }
}
