import Foundation
import Testing
import os

@testable import DirigibleAudio

/// The journal of decision 0059: one file for each launch in a temporary folder.
struct DiagnosticLogTests {
    let folder: TemporaryFolder

    init() throws { folder = try TemporaryFolder() }
}

/// A start of `kind` in `folder` at `time` (ISO 8601), with set build facts.
func startLog(
    _ kind: DiagnosticLog.Kind = .app, in folder: URL, at time: String = "2026-10-16T19:20:00Z",
    queue: DispatchQueue = Journal.makeQueue()
) -> DiagnosticLog {
    DiagnosticLog.start(kind, folder: folder, version: "0.4.9", commit: "abc1234", now: date(time), queue: queue)
}

func date(_ iso: String) -> Date { try! Date(iso, strategy: .iso8601) }

/// The journal parts in `folder`, by name.
func journalFiles(in folder: URL) -> [URL] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    return names.filter { $0.hasSuffix(".tsv") }.sorted().map { folder.appending(path: $0) }
}

func journalLines(of file: URL) throws -> [String] {
    String(decoding: try Data(contentsOf: file), as: UTF8.self).split(separator: "\n").map(String.init)
}

/// The `key=value` columns of a split line, after its six fixed columns.
func fieldValues(_ columns: [String]) -> [String: String] {
    Dictionary(
        columns.dropFirst(6).map { column in
            let parts = column.split(separator: "=", maxSplits: 1).map(String.init)
            return (parts[0], parts.count > 1 ? parts[1] : "")
        }, uniquingKeysWith: { $1 })
}
