import CMainStack
import CryptoKit
import Foundation
import Testing

@testable import DirigibleAudio

/// The problem report of decision 0059: C28 to C31, C45, and C48. Each name, device, and file is
/// a fixture of the test, never a value of this Mac.
struct DiagnosticBundleTests {
    static func column(_ row: (DiagnosticCategory, StaticString)) -> String { "\t\(row.0.rawValue)\t\(row.1)\t" }

    /// C29: no file and no entry name holds a name of the user or of the Mac. A device name keeps
    /// its other words, and a short name stays inside a longer word.
    @Test func theBundleHoldsNoUserOrMacName() throws {
        let fixture = try BundleFixture()
        try fixture.writeNamedFiles()

        let bundle = try fixture.collect(devices: [BundleFixture.device(name: "Quinn's AirPods")])

        for value in BundleFixture.privateValues {
            let leaks = bundle.leaks(of: value)
            #expect(leaks.isEmpty, "\(value.text) is in \(leaks)")
        }
        #expect(try bundle.text("devices.tsv").contains("\tUSER's AirPods\t"))
        #expect(try !bundle.text("devices.tsv").contains("FixtureUID-A"), "a raw device UID")
        let journal = try #require(bundle.files(in: "logs").first)
        #expect(try bundle.text("logs/" + journal).contains("word=aqvox"), "the whole-word rule")
        #expect(bundle.entries.contains { $0.hasSuffix("reports/Dirigible_2026-10-16-120000_HOST-NAME.hang") })
    }

    /// A spindump report (`.hang`, `.spin`) holds the stacks of each process of the Mac. The zip
    /// keeps its header and its first process with the binary images, and no name of another one.
    @Test(arguments: ["hang", "spin"]) func aSpindumpReportKeepsOnlyItsFirstProcess(kind: String) throws {
        let fixture = try BundleFixture()
        let report = """
            Date/Time:        2026-10-16 12:00:00.000 +0200
            Report Version:   35

            Process:          Dirigible [101]
            Path:             /Applications/Dirigible.app/Contents/MacOS/Dirigible
              Thread 0x1a  DispatchQueue "com.apple.main-thread"  1000 samples
                1000 main + 10 (Dirigible) [0x100001000]

            Binary Images:
              0x100000000 - 0x1000fffff  Dirigible (0.4.9) <A1B2C3D4> /Applications/Dirigible.app/Contents/MacOS/Dirigible

            Process:          FixtureVideoCall [202]
            Path:             /Applications/FixtureVideoCall.app/Contents/MacOS/FixtureVideoCall
              Thread 0x2b  1000 samples
                1000 start + 1 (FixtureVideoCall) [0x200001000]

            Binary Images:
              0x200000000 - 0x2000fffff  FixtureVideoCall (3.1) <E5F6A7B8> /Applications/FixtureVideoCall.app/x

            """
        try Data(report.utf8).write(to: fixture.reports.appending(path: "Dirigible_2026-10-16-120000_Mac.\(kind)"))

        let bundle = try fixture.collect()

        let copied = try bundle.text("reports/Dirigible_2026-10-16-120000_Mac.\(kind)")
        #expect(copied.hasPrefix("Date/Time:        2026-10-16 12:00:00.000 +0200\nReport Version:   35\n"))
        #expect(copied.contains("main + 10 (Dirigible)") && copied.contains("<A1B2C3D4>"), "the first process stays")
        #expect(!copied.contains("FixtureVideoCall") && !copied.contains("E5F6A7B8"), "no other process")
    }
}
