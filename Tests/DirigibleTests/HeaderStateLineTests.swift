import AppKit
import DirigibleCore
import Foundation
import ObjectiveC
import SwiftUI
import Testing
import os

@testable import DirigibleApp
@testable import DirigibleAudio

/// Run 2026-10-11-ui-polish-header C3: in a row of 80 pt or more, the no-sound state takes one
/// line, in each language. The test runner has no string table, so the test gives the table of the
/// language to `Bundle.localizedString(forKey:value:table:)` (`withStrings`). The test is
/// slow-gated: `make test-slow` runs it alone (`--no-parallel`).
@Suite(.serialized) @MainActor struct HeaderStateLineTests {
    let folder: TemporaryFolder
    let app = AppDelegate(recordings: nil)

    init() throws {
        NSWindow.allowsAutomaticWindowTabbing = false
        folder = try TemporaryFolder()
    }

    /// Runs `body` with the strings of `language`. A verbatim text of `L10n` takes the table. A
    /// SwiftUI `LocalizedStringKey` does not, in any of these variants: it shows its key. The header
    /// rows draw each text verbatim (decision 0010, **Views**), so the tests draw them with the table.
    /// Only `Bundle.main`, which `L10n` reads, takes the table: each other bundle keeps its own lookup.
    /// Each read on any thread gets the table until `body` ends, because AppKit and SwiftUI draw in
    /// later run-loop passes, outside the task of the test. So a suite that calls this function
    /// runs in a process of its own with `--no-parallel` (scripts/string-swap.suites).
    func withStrings(_ language: String, _ body: () async throws -> Void) async throws {
        try #require(Self.missingLookups.isEmpty, "Bundle has no \(Self.missingLookups)")
        let table = try stringsTable(language)
        let put = Self.swapTable.withLock { held in
            guard held == nil else { return false }
            held = table
            return true
        }
        try #require(put, "a string swap runs already")
        defer { Self.swapTable.withLock { $0 = nil } }
        try await body()
    }

    /// The table of the running `withStrings` call. A lookup on any thread reads it.
    nonisolated static let swapTable = OSAllocatedUnfairLock<[String: String]?>(initialState: nil)

    /// A read of a state text of the row by `Bundle.main`, and whether a swap table served it.
    /// SwiftUI has no readable text for a row with no accessibility client, so the reads tell which
    /// language drew the row.
    struct StateRead: Sendable {
        let key: String
        let swapped: Bool
    }

    nonisolated static let stateKeyPrefix = "track.state."
    nonisolated static let stateReads = OSAllocatedUnfairLock(initialState: [StateRead]())

    /// Asserts that each state text that a row read since `first` (a count of `stateReads`) came
    /// from the swap table, so the measure is the one of the swapped language. With `requiresRead`,
    /// the row must have read one.
    static func expectStateReads(
        since first: Int, requiresRead: Bool, _ label: String, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let reads = stateReads.withLock { Array($0[first...]) }
        #expect(
            reads.allSatisfy { $0.swapped }, "the row read a state text outside the table: \(label): \(reads)",
            sourceLocation: sourceLocation)
        #expect(
            !requiresRead || !reads.isEmpty, "the row read no state text from the table: \(label)",
            sourceLocation: sourceLocation)
    }

    /// Puts the lookups of `mainBundleLookup` into `Bundle` for the life of the process, at the first
    /// read, and gives the lookups that `Bundle` does not have. A put and a restore in each call
    /// change the lookup of each other test that reads a string at that time.
    static let missingLookups: [String] = {
        let lookups = [
            "localizedStringForKey:value:table:", "localizedStringForKey:value:table:localization:",
            "localizedStringForKey:value:table:localizations:", "_localizedStringForKey:value:table:localizations:",
        ]
        return lookups.filter { name in
            let selector = NSSelectorFromString(name)
            guard let method = class_getInstanceMethod(Bundle.self, selector) else { return true }
            let block = mainBundleLookup(selector, old: method_getImplementation(method))
            method_setImplementation(method, imp_implementationWithBlock(block))
            return false
        }
    }()

    /// The block of the lookup `selector`: the value of `swapTable` for `Bundle.main` while a
    /// `withStrings` call runs, and the `old` lookup for each other read. It is nonisolated, because
    /// each thread can look up a string.
    nonisolated static func mainBundleLookup(_ selector: Selector, old imp: IMP) -> Any {
        func swapped(_ bundle: Bundle, _ key: NSString) -> [String: String]? {
            guard bundle === Bundle.main else { return nil }
            let table = swapTable.withLock { $0 }
            let name = key as String
            if name.hasPrefix(stateKeyPrefix) {
                stateReads.withLock { $0.append(StateRead(key: name, swapped: table != nil)) }
            }
            return table
        }
        func text(_ table: [String: String], _ key: NSString, _ value: NSString?) -> NSString {
            table[key as String].map { $0 as NSString } ?? value ?? key
        }
        typealias OldThree = @convention(c) (Bundle, Selector, NSString, NSString?, NSString?) -> NSString?
        typealias Three = @convention(block) (Bundle, NSString, NSString?, NSString?) -> NSString?
        typealias OldFour = @convention(c) (Bundle, Selector, NSString, NSString?, NSString?, AnyObject?) -> NSString?
        typealias Four = @convention(block) (Bundle, NSString, NSString?, NSString?, AnyObject?) -> NSString?
        if NSStringFromSelector(selector).hasSuffix("table:") {
            let oldThree = unsafeBitCast(imp, to: OldThree.self)
            let three: Three = { bundle, key, value, file in
                swapped(bundle, key).map { text($0, key, value) } ?? oldThree(bundle, selector, key, value, file)
            }
            return three
        }
        let oldFour = unsafeBitCast(imp, to: OldFour.self)
        let four: Four = { bundle, key, value, file, languages in
            swapped(bundle, key).map { text($0, key, value) } ?? oldFour(bundle, selector, key, value, file, languages)
        }
        return four
    }

    /// The rows of 0.5 pt of row 1 (the no-sound track) that have orange pixels, from 8 pt to
    /// `width - 8`. The app route arms the track, and the edge of the red arm box has orange
    /// pixels, so the rows of `arm` start right of it.
    func orangeRows(_ host: NSView, _ window: NSWindow, lane: Double, arm: NSRect, width: Double) async throws
        -> [Bool]
    {
        let capture = try await TimelineColorTests.capture(window)
        return try stride(from: 0.0, to: lane, by: 0.5).map { y in
            let left = (arm.minY - 1...arm.maxY + 1).contains(lane + y) ? arm.maxX + 1 : 8
            let rect = host.convert(NSRect(x: left, y: lane + y, width: width - 8 - left, height: 0.5), to: nil)
            return try TimelineRulerTests.pixels(of: rect, capture, window).contains(where: HeaderRowTests.isOrange)
        }
    }

    /// The alignment rect of the lowest button in row 1, in the coordinates of `host`.
    static func lowestButton(_ host: NSView, lane: Double) -> NSRect? {
        func buttons(_ view: NSView) -> [NSButton] {
            ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap(buttons)
        }
        return buttons(host).compactMap { button -> NSRect? in
            guard let superview = button.superview else { return nil }
            let frame = superview.convert(button.alignmentRect(forFrame: button.frame), to: host)
            return frame.midY > lane && frame.midY < 2 * lane ? frame : nil
        }.max { $0.midY < $1.midY }
    }

    /// The bands of orange rows: a gap of 2 pt or more starts a new band. A wrapped text gives one
    /// band per line.
    static func bands(_ rows: [Bool]) -> Int {
        var (bands, gap) = (0, 4)
        for orange in rows {
            if orange, gap >= 4 { bands += 1 }
            gap = orange ? 0 : gap + 1
        }
        return bands
    }

    /// The swap gives the table to `Bundle.main` only. `+[NSRulerView initialize]` reads its unit
    /// names from the AppKit bundle, and a swapped unit name stopped the test process.
    @Test func aStringSwapLeavesOtherBundlesAlone() async throws {
        let appKit = Bundle(for: NSView.self)
        let unit = appKit.localizedString(forKey: "in", value: "", table: "Ruler")
        try #require(!unit.isEmpty, "AppKit has the ruler unit in")
        try await withStrings("de") {
            #expect(appKit.localizedString(forKey: "in", value: "", table: "Ruler") == unit)
            #expect(L10n.alertCancel.text == "Abbrechen")
        }
    }

    /// AppKit and SwiftUI draw a row in a later run-loop pass, outside the task of the test. A read on
    /// a pool thread or in a main-queue block gets the table while the swap runs, and the lookup of
    /// the test runner after it.
    @Test func aStringSwapReachesEachThreadUntilItEnds() async throws {
        let runner = L10n.alertOK.text
        let english = try #require(try stringsTable("en")[L10n.alertOK.rawValue])
        try #require(runner != english, "the test runner has no English table")
        try await withStrings("en") {
            #expect(L10n.alertOK.text == english)
            #expect(await Task.detached { L10n.alertOK.text }.value == english, "a read on a pool thread")
            let mainQueue = await withCheckedContinuation { done in
                DispatchQueue.main.async { done.resume(returning: L10n.alertOK.text) }
            }
            #expect(mainQueue == english, "a read in a main-queue block")
        }
        #expect(L10n.alertOK.text == runner, "a read after the swap")
    }

    /// A second swap while one runs fails, and the table of the first stays until the first ends.
    @Test func aSecondSwapFailsWhileOneRuns() async throws {
        let runner = L10n.alertCancel.text
        try await withStrings("de") {
            await withKnownIssue("a swap runs already") {
                _ = try? await withStrings("en") {}
            }
            #expect(L10n.alertCancel.text == "Abbrechen", "the table of the first swap")
        }
        #expect(L10n.alertCancel.text == runner, "a read after the first swap")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIRIGIBLE_SLOW_TESTS"] == "1"))
    func theStateTakesOneLine() async throws {
        try #require(DisplayState.isOn, "\(DisplayState.off)")
        let (model, studio) = try await timelineModel(
            try await timelinePackage(in: folder.url, tracks: 2, seconds: 1), app: app)
        model.appNames["com.microsoft.teams2"] = "Microsoft Teams"
        model.setAppRoute("com.microsoft.teams2", track: "t2")
        #expect(studio.session.track("t2")?.route == .app(bundleID: "com.microsoft.teams2"))
        studio.liveTracks["t1"] = LiveTrack(state: .recording, droppedFrames: 0, peak: 0.2)
        let header = try HeaderRowTests()
        for (state, text) in [(LiveTrack.State.noSound, L10n.trackStateNoSound), (.noAccess, .trackStateNoAccess)] {
            studio.liveTracks["t2"] = LiveTrack(state: state, droppedFrames: 0, peak: 0)
            for language in AppLanguage.allCases.map(\.rawValue) {
                try await withStrings(language) {
                    #expect(text.format("A").count > 60, "the \(language) table is in use")
                    try await checkLines(model, studio, header, "\(state), \(language)")
                }
            }
        }
        await model.close()
    }

    /// One line of state text and the Privacy button on line 3 of row 1, at each lane and width.
    func checkLines(_ model: SessionWindow, _ studio: Studio, _ header: HeaderRowTests, _ name: String) async throws {
        for lane in [80.0, 100, 200] {
            for width in [180.0, 340] {
                let label = "\(name), \(lane) pt lanes at \(width) pt"
                let firstRead = Self.stateReads.withLock { $0.count }
                let (window, host) = header.rows(model, studio, laneHeight: lane, width: width)
                window.orderFront(nil)
                drawNow(window)
                try await Task.sleep(for: .milliseconds(200))
                let arm = try #require(header.flagBoxes(host, in: host).first { $0.midY > lane })
                let orange = try await orangeRows(host, window, lane: lane, arm: arm, width: width)
                Self.expectStateReads(since: firstRead, requiresRead: true, label)
                #expect(Self.bands(orange) == 1, "one line of state text: \(label)")
                #expect(!orange.suffix(4).contains(true), "no orange in the last 2 pt of the row: \(label)")
                let privacy = try #require(Self.lowestButton(host, lane: lane), "a button on line 3: \(label)")
                // The route menu is the highest route-kind host of row 1; the button is under it.
                let menus = header.controls(host, in: host).filter { $0.kind == "route" }.map(\.frame)
                let row = menus.filter { $0.midY > lane && $0.midY < 2 * lane }
                let route = try #require(row.min { $0.minY < $1.minY }).maxY
                #expect(
                    privacy.minY >= route && privacy.minX >= 8 && privacy.maxX <= width - 8,
                    "the Privacy button is on line 3, inside the row: \(label): \(privacy)")
                window.close()
            }
        }
    }
}
