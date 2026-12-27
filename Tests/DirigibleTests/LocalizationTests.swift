import AppKit
import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp

/// Each string table holds every `L10n` key and nothing else, with a value and the format
/// specifiers of English (decision 0010). `AppBundleTests` checks the tables in the built bundle.
struct LocalizationTests {
    @Test func everyTableMatchesTheKeys() throws {
        var tables: [String: [String: String]] = [:]
        for language in AppLanguage.allCases.map(\.rawValue) { tables[language] = try stringsTable(language) }
        #expect(tableProblems(tables, keys: L10n.allCases.map(\.rawValue)) == [])
    }

    /// `HeaderStateLineTests` sets the table that `.text` reads, so a row text drawn with
    /// `Text(x.key)` shows its dotted key there (decision 0010, **Views**). Help and VoiceOver
    /// texts keep `.key`.
    @Test(.tags(.goodTest)) func eachHeaderRowTextReadsTheTable() throws {
        let folder = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../Sources/DirigibleApp/Timeline").standardized
        var keyTexts: [String] = []
        for name in ["TrackHeaders.swift", "TrackHeaderStates.swift", "TrackToggles.swift"] {
            let source = try String(contentsOf: folder.appending(path: name), encoding: .utf8)
            for (index, line) in source.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                for match in line.matches(of: /Text\(\s*[\w.]+\.key\s*\)/)
                where line[..<match.range.lowerBound].firstMatch(of: /\.(help|accessibility\w*)\((\w+:\s*)?$/) == nil {
                    keyTexts.append("\(name) line \(index + 1): \(match.output)")
                }
            }
        }
        #expect(keyTexts == [])
    }
}

private let resourcesFolder = URL(filePath: #filePath).deletingLastPathComponent()
    .appending(path: "../../Support/Resources").standardized

/// The `<file>.strings` table of `language` in `Support/Resources`.
func stringsTable(_ language: String, file: String = "Localizable") throws -> [String: String] {
    let data = try Data(contentsOf: resourcesFolder.appending(path: "\(language).lproj/\(file).strings"))
    return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
}

/// The problems of the tables against the keys, in a stable order: per table (by language code),
/// the missing or empty values, then the extra keys; then the keys whose specifiers or final
/// ellipsis (U+2026) differ from English.
func tableProblems(_ tables: [String: [String: String]], keys: [String]) -> [String] {
    let ordered = tables.sorted { $0.key < $1.key }
    var problems: [String] = []
    for (language, table) in ordered {
        for key in keys where table[key]?.isEmpty != false { problems.append("\(language): no value for \(key)") }
        for key in table.keys.sorted() where !keys.contains(key) {
            problems.append("\(language): key \(key) is not in L10n")
        }
    }
    let english = tables["en"] ?? [:]
    for key in keys {
        for (language, table) in ordered where language != "en" {
            guard let reference = english[key], let value = table[key] else { continue }
            let (a, b) = (specifiers(reference), specifiers(value))
            if a != b { problems.append("\(key): specifiers \(a) in en, \(b) in \(language)") }
            let ellipsis = "\u{2026}"
            if reference.hasSuffix(ellipsis) != value.hasSuffix(ellipsis) {
                problems.append(
                    reference.hasSuffix(ellipsis)
                        ? "\(key): ellipsis in en, none in \(language)"
                        : "\(key): no ellipsis in en, one in \(language)")
            }
        }
    }
    return problems
}

/// The format specifiers of a value in their order, without `%%`. They are sorted only when each
/// one has an index (`%1$@`): a positional reorder is allowed, an unpositioned word-order swap is
/// not, because `String(format:)` reads the arguments in order.
private func specifiers(_ value: String) -> [String] {
    let found = value.replacing("%%", with: "")
        .matches(of: /%(\d+\$)?[-+ 0#]*\d*(\.\d+)?(ll|l)?[@dfsu]/).map { String($0.output.0) }
    return found.allSatisfy { $0.contains("$") } ? found.sorted() : found
}
