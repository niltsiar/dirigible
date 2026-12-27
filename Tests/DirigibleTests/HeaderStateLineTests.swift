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
}
