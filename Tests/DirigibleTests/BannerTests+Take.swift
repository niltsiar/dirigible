import AppKit
import DirigibleCore
import DirigibleTimeline
import Foundation
import Testing
import os

@testable import DirigibleApp
@testable import DirigibleAudio

/// The record-over chip, the transport warnings, and Use headphones (ui-shell A17, A18, B2c).
extension BannerTests {
    /// The row shows only while the take records, and VoiceOver hears it.
    @Test func aTakeThatSavesNothingShowsAWarningRow() async throws {
        let (model, studio, _, chrome) = try await open()
        // No check of the disk watch sets the state during the test.
        studio.environment.diskCheckInterval = .seconds(60)
        var heard: [String] = []
        chrome.announce = { text, _ in heard.append(text) }
        await model.record()
        try #require(studio.transport == .recording(take: 1))
        #expect(!model.shown.banners.contains(.savesNothing))

        studio.savesNothing = true
        await until("no row") { model.shown.banners.contains(.savesNothing) }
        await until("VoiceOver does not hear the row") { heard.contains(L10n.bannerSavesNothing.text) }
        #expect(WindowBanner.savesNothing.kind == .warning)
        await model.stop()
        await until("the row stays after Stop") { !model.shown.banners.contains(.savesNothing) }
        await model.close()
    }

    // MARK: A17, A18

    /// Code gate 1 item 1: the chip is in the header corner of the ruler band, so a mouse-down on
    /// the ruler times goes through the window to the ruler and moves the playhead.
    @Test func aRulerClickUnderTheRecordOverOverlaySeeks() async throws {
        let (model, studio, window, view) = try await chipWindow()
        let geometry = try #require(view.ruler.inputs?.geometry)
        let x = Double(view.shown.minX) + 100
        let target = geometry.frame(at: x)
        try #require(target != studio.playhead)

        // As `NSWindow.sendEvent` does in a key window: the hit view of the frame view gets the
        // events. The test process has no key window, so the window would take the first click.
        let down = try rulerMouse(.leftMouseDown, x, 10, in: view)
        let hit = try #require(window.contentView?.superview?.hitTest(down.locationInWindow))
        hit.mouseDown(with: down)
        hit.mouseUp(with: try rulerMouse(.leftMouseUp, x, 10, in: view))

        await until("the ruler click seeks") { studio.playhead == target }
        await model.close()
    }

    // MARK: B2c, Use headphones

    func headphones(_ model: SessionWindow) -> Bool { model.shown.banners.contains { $0 == .useHeadphones } }

    /// A list with no device and the speaker flag of `speakers`.
    func speakerList(_ speakers: OSAllocatedUnfairLock<Bool>) async -> DeviceList {
        let list = DeviceList(read: { [] }, defaults: { AudioDefaults(speakers: speakers.withLock { $0 }) })
        await until("no device read") { list.reads >= 1 }
        return list
    }

    /// The banner shows for the speakers and an armed app track, and Record stays enabled. Not
    /// armed, or only device tracks: it hides. Each hide comes after a show, so the loop ran.
    @Test func useHeadphonesShowsOnlyForSpeakersAndAnArmedAppTrack() async throws {
        let (model, studio, _, chrome) = try await open(tracks: 2)
        model.deviceList = await speakerList(OSAllocatedUnfairLock(initialState: true))
        let (first, second) = (studio.session.tracks[0].id, studio.session.tracks[1].id)
        let duo = InputDevice.placeholder(uid: "duo", channels: 2)
        // The F43 case: an armed app track next to an armed device track.
        model.setRoute(.mono(2), device: duo, track: second)
        model.setAppRoute("us.zoom.xos", track: first)
        #expect(model.armed.isSuperset(of: [first, second]), "both tracks are armed")
        await until("the banner shows for an armed app track") { headphones(model) }
        let banner = try #require(model.shown.banners.first { $0 == .useHeadphones })
        #expect(banner.kind == .warning && banner.announcement == .high)
        #expect(banner.text == L10n.bannerUseHeadphones.text)
        let record = try #require(chrome.toolbar.items.first { $0.itemIdentifier == ToolbarItemID.record.identifier })
        #expect(((record.view as? NSButton)?.isEnabled ?? record.isEnabled) && model.canRecord, "Record is enabled")

        model.armed.remove(first)
        await until("the banner hides when the app track is not armed") { !headphones(model) }
        model.armed.insert(first)
        await until("the banner shows again") { headphones(model) }
        model.setRoute(.mono(1), device: duo, track: first)
        #expect(model.armed.isSuperset(of: [first, second]), "both device tracks are armed")
        await until("the banner hides with only device tracks") { !headphones(model) }
        await model.close()
    }

    func monitorHeadphones(_ model: SessionWindow) -> Bool {
        model.shown.banners.contains { $0 == .monitorHeadphones }
    }

    /// A10 and A12: Monitor Track on a device track with the speakers shows the monitor banner,
    /// with no app track. Controls in the same test: the speaker flag false hides it, and the
    /// monitor off hides it.
    @Test func aMonitorOnTheSpeakersShowsTheBanner() async throws {
        let (model, studio, _, _) = try await open()
        let speakers = OSAllocatedUnfairLock(initialState: true)
        let list = await speakerList(speakers)
        model.deviceList = list
        let track = studio.session.tracks[0].id
        model.timeline.selection = Selection.none.clickingHeader(
            track, command: false, shift: false, in: studio.session)
        model.toggleListen()
        await until("the monitor banner shows") { monitorHeadphones(model) }
        let banner = try #require(model.shown.banners.first { $0 == .monitorHeadphones })
        #expect(banner.kind == .warning && banner.announcement == .high)
        #expect(banner.text == L10n.bannerMonitorHeadphones.text)
        #expect(!headphones(model), "A12: the F43 banner of the guest does not show")
        #expect(model.listensSelection, "A10: the item keeps its on state")

        speakers.withLock { $0 = false }
        list.changed()
        await until("headphones hide the banner") { !monitorHeadphones(model) }
        speakers.withLock { $0 = true }
        list.changed()
        await until("the banner shows again") { monitorHeadphones(model) }
        model.toggleListen()
        await until("the monitor off hides the banner") { !monitorHeadphones(model) }
        await model.close()
    }

    /// The buttons under `view` that are not pop-up buttons. SwiftUI puts a check box in an
    /// NSButton with no title.
    func checkBoxes(under view: NSView) -> [NSButton] {
        let own = (view as? NSButton).flatMap { $0 is NSPopUpButton ? nil : $0 }
        return (own.map { [$0] } ?? []) + view.subviews.flatMap { checkBoxes(under: $0) }
    }
}

/// The rows of a take result, on the screen and in VoiceOver (run first-episode, C6 and C18).
extension BannerTests {
    @Test func aSilentCallTrackHasARow() throws {
        let silent = TakeResult(take: 2, end: .requested, gaps: [:], silent: ["t2": "Zoom"], secondCopy: nil)
        let lines = try rows(silent, names: ["t2": "Guest"])
        #expect(lines.count == 1)
        #expect(lines.allSatisfy { $0.contains("Guest") && $0.contains("Zoom") }, "\(lines)")
        #expect(try rows(TakeResult(take: 2, end: .requested, gaps: [:], secondCopy: nil)).isEmpty)
    }

    @Test func aMicrophoneWithNoSignalHasARow() throws {
        let dead = TakeResult(take: 2, end: .requested, gaps: [:], noSignal: ["t2"], secondCopy: nil)
        let lines = try rows(dead, names: ["t1": "Host", "t2": "Guest"])
        #expect(lines.count == 1)
        #expect(lines.allSatisfy { $0.contains("Guest") && $0.contains("no signal") }, "\(lines)")
    }

    /// C2 of run ui-polish-release-10: a track with no signal and a silent app track come before a gap,
    /// and a line of the last take makes the row a warning. A recovered take alone stays info.
    @Test func aTrackWithNoSignalComesFirst() throws {
        let take = TakeResult(
            take: 2, end: .requested, gaps: ["t1": .deviceLost], silent: ["t2": "Caller"], noSignal: ["t3"],
            secondCopy: nil)

        let lines = try rows(take, names: ["t1": "Host", "t2": "Guest", "t3": "Remote"])
        let row = TakeBanner.resultRow(lines, recovered: nil)

        try #require(lines.count == 3, "\(lines)")
        #expect(lines[0].contains("Remote") && lines[0].contains("no signal"), "\(lines)")
        #expect(lines[1].contains("Guest") && lines[1].contains("Caller"), "\(lines)")
        #expect(row?.kind == .warning && row?.text == lines.joined(separator: "\n"))
        #expect(TakeBanner.resultRow([], recovered: 1)?.kind == .info)
        #expect(TakeBanner.resultRow([], recovered: nil) == nil)
    }

    /// Each step writes a result, and the list is each announcement of that step: the new rows at
    /// high priority, then the end of a take. Control: a clean take announces only its end.
    @Test func eachLineOfATakeResultIsAnnouncedOnce() async throws {
        let (model, studio, _, chrome) = try await open()
        var heard: [String] = []
        chrome.announce = { text, priority in heard.append("\(priority.rawValue) \(text)") }
        let high = NSAccessibilityPriorityLevel.high.rawValue
        let ended = "\(NSAccessibilityPriorityLevel.medium.rawValue) take.ended"
        func expectHeard(_ expected: [String], after result: TakeResult) async {
            heard = []
            studio.lastTake = result
            await until("take \(result.take) did not announce \(expected)") { heard.count >= expected.count }
            #expect(heard == expected)
        }

        await expectHeard(
            ["\(high) take.ended.disk.low", ended],
            after: TakeResult(take: 1, end: .diskLow, gaps: [:], secondCopy: nil))
        var second = TakeResult(take: 2, end: .requested, gaps: [:], silent: ["t1": "Zoom"], secondCopy: nil)
        await expectHeard(["\(high) take.silent", ended], after: second)
        second.secondCopy = .incomplete(folder.url, .full)
        await expectHeard(["\(high) secondCopy.incomplete secondCopy.step.free"], after: second)
        await expectHeard([ended], after: TakeResult(take: 3, end: .requested, gaps: [:], secondCopy: nil))
        await model.close()
    }

    /// Each warning of a take over a range has one row, with the name of its track, and the old audio of two tracks has
    /// one row. The result also names a track that is not late for its report, and a recovered take has no result.
    @Test(arguments: [true, false]) func aRangeTakeHasARowForEachWarning(recovered: Bool) throws {
        var session = Session(sampleRate: 48_000)
        try session.addTrack("t1", name: "Host", layout: .mono)
        try session.addTrack("t2", name: "Guest", layout: .mono)
        let reports = [
            RangeReport(
                take: 2, track: "t1", end: 48_000, late: 960, speechAfterEnd: "c", oldAudio: 24_000..<48_000),
            RangeReport(
                take: 2, track: "t2", end: 48_000, oldAudio: 24_000..<48_000,
                noClip: [SegmentName(take: 2, arm: 2, segment: 1)], losesReading: true),
        ]
        let result = TakeResult(take: 2, end: .requested, gaps: [:], lateStarts: ["t1", "t2"], secondCopy: nil)
        let table = try stringsTable("en")

        let rows = takeRows(recovered ? nil : result, reports, in: session) { table[$0.rawValue] ?? $0.rawValue }

        #expect(
            rows == [
                "Track \u{201C}Host\u{201D} misses the start of the take.",
                "Track \u{201C}Host\u{201D} has speech after the range. Play the end, and record again if words are cut.",
                "Old audio is left after the take, from 0:00.5 to 0:01. Play it, and delete what you don't want.",
                "Part of take 2 on \u{201C}Guest\u{201D} has no audio in the range. Record the range again.",
                "The old audio of \u{201C}Guest\u{201D} was not kept. Restore it from a backup in File > Revert To.",
            ])
    }

    /// The rows of a take result, with the English values of the table, as the take banner shows them.
    private func rows(_ take: TakeResult, names: [TrackID: String] = [:]) throws -> [String] {
        let table = try stringsTable("en")
        return take.bannerLines(
            name: { names[$0] ?? $0.rawValue }, text: { table[$0.rawValue] ?? $0.rawValue })
    }
}
