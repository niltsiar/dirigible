import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The readout of the Shift-Command roll and slip drags (decision 0020, criterion C28).
@Suite(.serialized) @MainActor struct RollSlipReadoutTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws { folder = try TemporaryFolder() }

    /// The edit name and the signed whole ms at 48 kHz, in the number format of the language.
    /// Controls: a text with the frame count ("Roll 24000") or with no sign ("Roll 500 ms") fails.
    @Test func theReadoutNamesTheEditAndTheOffset() throws {
        let (en, es) = (try stringsTable("en"), try stringsTable("es"))
        func text(_ readout: GestureReadout, _ table: [String: String], _ locale: String) -> String {
            ReadoutLayer.text(readout, rate: 48_000, locale: Locale(identifier: locale)) { table[$0.rawValue] ?? "" }
        }
        #expect(text(.roll(24_000), en, "en") == "Roll +500 ms")
        #expect(text(.slip(-24_000), en, "en") == "Slip -500 ms")
        #expect(text(.roll(0), en, "en") == "Roll 0 ms")
        #expect(text(.roll(24), en, "en") == "Roll +1 ms", "rounded to the nearest ms")
        #expect(text(.roll(-1), en, "en") == "Roll 0 ms", "no -0")
        #expect(text(.roll(24_000), es, "es") == "Punto de edición +500 ms")
        #expect(text(.slip(-24_000), es, "es") == "Contenido -500 ms")
        #expect(text(.roll(59_232_000), en, "en") == "Roll +1,234,000 ms", "the grouping of the language")
        #expect(text(.roll(59_232_000), es, "es") == "Punto de edición +1.234.000 ms")
    }

    /// C41: the stop of a No Overlap drag. Control: a key missing from a table gives "".
    @Test func theReadoutSaysTheClipStopped() throws {
        for (language, text) in [("en", "Stopped at a neighbor clip"), ("es", "Detenido en un clip vecino")] {
            let table = try stringsTable(language)
            let shown = ReadoutLayer.text(.stopped, rate: 48_000, locale: Locale(identifier: language)) {
                table[$0.rawValue] ?? ""
            }
            #expect(shown == text)
        }
    }

    /// C10: the readout of a move or a flag drag is the time of the toolbar, in each language. Control: a text
    /// with the frame count, or with a comma in the ms, fails.
    @Test func thePositionReadoutIsTheToolbarTime() {
        for language in ["en", "es"] {
            func text(_ frames: Int, rate: Int = 48_000) -> String {
                ReadoutLayer.text(.position(Frames(frames)), rate: rate, locale: Locale(identifier: language)) { _ in
                    ""
                }
            }
            #expect(text(96_000) == "0:00:02.000", "\(language)")
            #expect(text(0) == "0:00:00.000", "\(language)")
            #expect(text(48_000 * 3_661 + 24_000) == "1:01:01.500", "\(language)")
            #expect(text(44_100 * 7, rate: 44_100) == "0:00:07.000", "\(language)")
            #expect(text(47) == "0:00:00.000", "the digits are cut, not rounded")
        }
    }

    /// C28: the readout layer shows during a drag of `standaloneLanes` and hides at the mouse-up.
    @Test func theReadoutLeavesWithTheDrag() async throws {
        let (model, studio) = try await timelineModel(
            try await timelinePackage(in: folder.url, tracks: 2, seconds: 20), app: app)
        try studio.edit(ripple: false) { s throws(SessionError) in _ = try s.splitClips(at: [460_800], on: ["t1"]) }
        let (window, view) = standaloneLanes(model, studio)
        func send(_ type: NSEvent.EventType, _ x: Double, _ y: Double) throws {
            let event = try mouse(
                type, NSPoint(x: x, y: y), in: view, flags: type == .leftMouseDown ? [.shift, .command] : [])
            switch type {
            case .leftMouseDown: view.lanes.mouseDown(with: event)
            case .leftMouseDragged: view.lanes.mouseDragged(with: event)
            default: view.lanes.mouseUp(with: event)
            }
        }
        try send(.leftMouseDown, 898, 10)
        try send(.leftMouseDragged, 948, 10)
        #expect(!view.lanes.readout.isHidden)
        #expect((view.lanes.readout.string as? String) == L10n.timelineReadoutRoll.text)
        try send(.leftMouseUp, 948, 10)
        #expect(view.lanes.readout.isHidden)
        try send(.leftMouseDown, 500, 30)
        try send(.leftMouseDragged, 450, 30)
        #expect((view.lanes.readout.string as? String) == L10n.timelineReadoutSlip.text)
        try send(.leftMouseUp, 450, 30)
        #expect(view.lanes.readout.isHidden)
        window.close()
        await model.close()
    }
}
