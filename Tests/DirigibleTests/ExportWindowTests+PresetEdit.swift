import AppKit
import DirigibleCore
import Foundation
import SwiftUI
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The preset sheet of File > Export with Presets... (decision 0080, criteria E16 to E18): "+", "-", Edit...,
/// Save as Preset..., the name line, and the row summaries.
extension ExportWindowTests {
    // MARK: E16

    @Test func plusCopiesTheSelectedPreset() async throws {
        let (model, studio, _, sheet) = try await presetSheet()
        #expect(!model.canCopyPreset, "no selection")
        sheet.selection = Self.podcastRef
        try await english { model.copyPreset() }
        let copy = try preset("Podcast (MP3) copy", BuiltInPreset.podcast.options)
        #expect(studio.session.exportPresets == [copy], "a copy with the options of the built-in")
        #expect(sheet.selection == .session(copy.name))
        try studio.undo()
        #expect(studio.session.exportPresets.isEmpty, "one undo step")
        model.cancelPresets()
        await model.close()
    }

    @Test func minusIsOffForABuiltIn() async throws {
        let (model, studio, _, sheet) = try await presetSheet()
        let show = try preset("Show", BuiltInPreset.master.options)
        try studio.edit(ripple: false) { session throws(SessionError) in try session.setExportPreset(show) }
        #expect(!model.canRemovePreset, "no selection")
        sheet.selection = Self.masterRef
        #expect(!model.canRemovePreset)
        model.removePreset()
        sheet.selection = .session(show.name)
        #expect(model.canRemovePreset)
        model.removePreset()
        #expect(studio.session.exportPresets.isEmpty && sheet.selection == nil)
        try studio.undo()
        #expect(studio.session.exportPresets == [show], "one undo step")
        model.cancelPresets()
        await model.close()
    }

    @Test func editShowsAPaneInTheSameSheet() async throws {
        let (model, studio, window, sheet) = try await presetSheet()
        let show = try preset("Show", BuiltInPreset.master.options)
        try studio.edit(ripple: false) { session throws(SessionError) in try session.setExportPreset(show) }
        await until("the preset sheet shows") { window.attachedSheet != nil }
        sheet.selection = .session(show.name)
        model.editPreset()
        let edit = try #require(sheet.edit)
        #expect(edit.name == "Show" && edit.settings.format == .wav && edit.settings.bits == .bits24)
        let presets = try #require(window.attachedSheet)
        func fields(_ view: NSView?) -> [NSTextField] {
            guard let view else { return [] }
            return ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(fields)
        }
        await until("the name field of the pane or a second sheet shows") {
            presets.attachedSheet != nil
                || fields(presets.contentView).contains { $0.isEditable && $0.stringValue == "Show" }
        }
        #expect(presets.attachedSheet == nil, "one sheet: the pane is inside it")

        edit.name = "Show MP3"
        edit.settings.format = .mp3
        edit.settings.bitRate = .k96
        edit.settings.layout = .mono
        #expect(model.savePresetEdit() == nil)
        let saved = try preset(
            "Show MP3", try PresetOptions(format: .mp3(.k96), layout: .mono, rate: .session, loudness: nil))
        #expect(studio.session.exportPresets == [saved] && sheet.edit == nil)
        #expect(sheet.selection == .session(saved.name))
        try studio.undo()
        #expect(studio.session.exportPresets == [show], "one undo step")

        sheet.selection = .session(show.name)
        model.editPreset()
        try #require(sheet.edit).name = "podcast"
        #expect(model.savePresetEdit() == L10n.message(for: .session(.presetNameTaken("podcast"))))
        #expect(studio.session.exportPresets == [show] && sheet.edit != nil, "a taken name keeps the pane")
        model.cancelPresetEdit()
        #expect(sheet.edit == nil)
        model.cancelPresets()
        await model.close()
    }

    @Test func saveAsPresetStoresThePanelOptions() async throws {
        let (model, studio, _) = try await window()
        let options = ExportOptions(format: .mp3(.k96), layout: .mono, rate: .hz44100, loudness: .speech)
        #expect(model.savePreset(options, name: "Show") == nil)
        let stored = try preset(
            "Show", try PresetOptions(format: .mp3(.k96), layout: .mono, rate: .hz44100, loudness: .speech))
        #expect(studio.session.exportPresets == [stored])
        try studio.undo()
        #expect(studio.session.exportPresets.isEmpty, "one undo step")

        var save: (@MainActor (ExportOptions, String) -> String?)?
        app.chooseExport = { _, _, _, _, _, savePreset, _ in save = savePreset }
        await model.export(.session)
        let panelSave = try #require(save)
        let refusal = panelSave(options, "Show")
        #expect(refusal == nil, "the panel gets the save of the window")
        #expect(studio.session.exportPresets == [stored] && studio.undoName == .savePreset)
        await model.close()
    }

    /// The save panel can set the window of its accessory wider than the accessory asks. An accessory that
    /// sets the width back loops with the panel while its name field shows, and the app freezes. A long
    /// note and a long refusal of Save as Preset wrap in the width of 420.
    @Test func theExportAccessoryKeepsTheWidthOfThePanel() throws {
        let note = String(repeating: "Stummgeschaltete Spuren sind nicht im Export. ", count: 6)
        var saves = 0
        let (host, window) = Self.accessory(note: note) { _, _ in
            saves += 1
            return L10n.errorPresetNameTaken.format(String(repeating: "N", count: 64))
        }
        var heights: [CGFloat] = []
        // Save as Preset..., then Save.
        for _ in 0..<2 {
            window.layoutIfNeeded()
            heights.append(host.fittingSize.height)
            try Self.rowButton(in: host).performClick(nil)
        }
        window.layoutIfNeeded()
        #expect(saves == 1 && host.fittingSize.height > heights[1], "the refusal shows under the name field")
        #expect(host.fittingSize.width == 420)
        let asked = host.fittingSize
        // The window rounds a content size to whole points.
        let wide = NSSize(width: asked.width + 10, height: asked.height.rounded(.up))

        window.setContentSize(wide)
        window.updateConstraintsIfNeeded()
        window.layoutIfNeeded()

        #expect(window.contentRect(forFrameRect: window.frame).size == wide, "the accessory asked for \(asked)")
    }

    /// The Export accessory in a window, with `savePreset` as the save of Save as Preset.
    static func accessory(note: String?, savePreset: @escaping @MainActor (ExportOptions, String) -> String?)
        -> (NSHostingView<ExportAccessory>, NSWindow)
    {
        let host = NSHostingView(
            rootView: ExportAccessory(
                settings: ExportSettings(defaults: nil), sessionRate: 48_000, note: note, savePreset: savePreset,
                name: { "Show" }, changed: {}))
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = host
        return (host, window)
    }

    static func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }

    /// Save as Preset... or Save: the row has one button that is not a pop-up in each state.
    static func rowButton(in host: NSView) throws -> NSButton {
        try #require(views(host).first { $0 is NSButton && !($0 is NSPopUpButton) } as? NSButton)
    }
}
