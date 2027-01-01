import DirigibleCore
import Foundation
import Testing

@testable import DirigibleApp
@testable import DirigibleAudio

/// The A3 rule of the ui-audit skill for the banners that join several keys: a banner row has at most two
/// sentences and under 100 characters, with one fact in each sentence and a step as the second sentence.
struct BannerValueTests {
    /// The sentences of a text: a full stop, a question mark, an exclamation mark, or a semicolon, then a space.
    private func sentenceCount(_ text: String) -> Int {
        text.split(separator: "\n").map { $0.split(separator: /[.?!;][ ]/).count }.max() ?? 0
    }

    /// The most numbers in one sentence: a count and its measure ("Shortened 2 silences by 3.5 s"). A clock
    /// time is one number.
    private static let numberLimit = 2

    private func rowProblems(_ rows: [(String, String)]) -> [String] {
        rows.flatMap { name, text -> [String] in
            var problems: [String] = []
            if sentenceCount(text) > 2 { problems.append("\(name): \(sentenceCount(text)) sentences: \(text)") }
            for line in text.split(separator: "\n") {
                let sentences = line.split(separator: /[.?!;][ ]/)
                if sentences.count == 2, line.firstMatch(of: /[.?!;][ ]/)?.output.first != "?", !isStep(sentences[1]) {
                    problems.append("\(name): a second sentence that is no step: \(line)")
                }
            }
            if text.count >= 100 { problems.append("\(name): \(text.count) characters: \(text)") }
            if text.firstMatch(of: /[a-z]: [a-z%0-9]/) != nil {
                problems.append("\(name): a fact after a colon: \(text)")
            }
            let numbers = text.split(separator: "\n").flatMap { $0.split(separator: /[.?!;][ ]/) }.map {
                $0.matches(of: /\d+(?::\d+)+|\d+(?:[.,]\d+)?/).count
            }
            if (numbers.max() ?? 0) > Self.numberLimit { problems.append("\(name): several measurements: \(text)") }
            return problems
        }
    }

    /// C1 of run ui-polish-release-10: an alert that names a track gives its name, not its ID.
    @Test(
        arguments: [
            WindowAlert.error(.noRoute("t1")),
            .importChain([.session(.trackInRecording("t1"))], notImported: []),
            .transcribeTracks(
                [.deviceMissing("t1"), .session(.trackInRecording("t1"))],
                TranscribeRequest(
                    tracks: [], replace: [], language: .code("es"), choice: .code("es"), model: .catalog(.base)),
                kept: nil),
        ])
    func anAlertNamesTheTrack(alert: WindowAlert) async throws {
        var draft = Session(sampleRate: 48_000)
        try draft.addTrack("t1", name: "Host", layout: .mono)
        let session = draft

        try await HeaderStateLineTests().withStrings("en") {
            let text = alert.text(session: session)

            #expect(text.contains("Host") && !text.contains("t1"), "\(text)")
        }
    }

    /// C7 of run ui-polish-release-10: a take in sync has no line in the Episode tab.
    @Test func onlyATakeWithAProblemHasALine() {
        let fault = FinalizeError.readFailed(file: "Capture/take3.anchor", errno: EIO)

        let lines = takeSyncLines(
            [1: .inSync(offset: 240_000), 2: .broken(from: 2_976_000, shifts: 4)], faults: [fault], sampleRate: 48_000
        ) { $0.rawValue }

        #expect(lines == ["episode.take.sync.broken", "episode.take.sync.fault"])
    }

    /// The worst case of each builder that joins keys: each row of the banner column and each alert that
    /// builds its text from a prefix and an inner message.
    @Test(.tags(.goodTest)) func eachBannerBuilderGivesTwoSentencesUnder100Characters() async throws {
        try await HeaderStateLineTests().withStrings("en") { try worstCaseRows() }
    }

    private func worstCaseRows() throws {
        let large = LoudnessReport(
            target: LUFS(value: -16), measured: LUFS(value: -41), gain: try #require(Gain(dB: 25)),
            output: LUFS(value: -16), truePeak: -1)
        let url = URL(filePath: "/a.wav")
        let importCheck = L10n.sessionImportCheck(muted: 3, leftOut: 3)
        let cut = SyncMoved(
            lag: 5_904_000, drift: .onePartMatched, headCut: Frames(5_904_000), replaced: ["a.wav"], rate: 48_000,
            outcome: .notCorrected(.noFit(.rateOutOfRange)))
        let causes: [DriftCause] = [
            .clipTooShort, .renderedFile, .takeFile, .transcriptNotLoaded, .noFit(.tooFewPoints),
            .noFit(.twoLines), .noFit(.rateOutOfRange), .composedRateOutOfRange, .underOneMillisecond,
        ]
        var rows: [(String, String)] = [
            ("missingMedia", WindowBanner.missingMedia(["a.wav"]).text),
            ("duckNoSpeech", WindowBanner.duckNoSpeech(threshold: -40, unread: ["a.wav"], press: 1).text),
            ("exportReport", WindowBanner.exportReport(large, file: "a.wav", url: url).text),
            ("archiveSaved", WindowBanner.archiveSaved(net: 123_456_789).text),
            ("syncMoved", WindowBanner.syncMoved(cut, revision: 2, press: 1).text),
            ("syncCut", WindowBanner.syncCut(cut, press: 1).text),
            ("sessionImported", WindowBanner.sessionImported(importCheck, press: 1).text),
            ("saveError", L10n.bannerSaveError.text),
            ("savesNothing", WindowBanner.savesNothing.text),
            ("takePlays", WindowBanner.takePlays(take: 3, tracks: ["Host", "Guest"], lacksWords: true).spoken),
        ]
        let take = TakeResult(
            take: 3, end: .diskLow, gaps: ["t1": .deviceLost, "t2": .writeFailed], droppedFrames: ["t1": 512],
            silent: ["t1": "Zoom"], noSignal: ["t2"], lateStarts: ["t2"], secondCopy: nil)
        rows += take.bannerLines { $0.rawValue }.map { ("takeResult", $0) }
        let range = RangeReport(
            take: 3, track: "t1", end: 48_000, late: 1, oldAudio: 24_000..<48_000,
            noClip: [SegmentName(take: 3, arm: 1, segment: 1)], losesReading: true)
        rows += takeRows(nil, [range], in: Session(sampleRate: 48_000)).map { ("rangeReport", $0) }
        let copyCauses: [SecondCopyCause] = [.notAvailable, .full, .writeFailed(5), .tooSlow, .unfinished]
        for cause in copyCauses {
            rows.append(("secondCopy live \(cause)", SecondCopyState.stopped(cause).bannerLine() ?? ""))
            let after = TakeResult(take: 3, end: .requested, gaps: [:], secondCopy: .incomplete(url, cause))
            rows += after.bannerLines { $0.rawValue }.map { ("secondCopy row \(cause)", $0) }
        }
        let unchanged = SyncMoved(lag: 0, drift: .onePartMatched, headCut: 0, replaced: [], rate: 48_000)
        rows.append(("syncMoved unchanged", WindowBanner.syncMoved(unchanged, revision: 2, press: 1).text))
        for (changed, atLimit, unmeasured) in [(0, 3, 3), (0, 0, 3), (0, 0, 0), (0, 3, 0), (2, 3, 3)] {
            let report = LevelReport(changed: changed, atLimit: atLimit, unmeasured: unmeasured)
            rows.append(("levelReport \(changed) \(atLimit) \(unmeasured)", L10n.message(for: report)))
        }
        for cause in causes {
            let moved = SyncMoved(
                lag: 5_904_000, drift: .onePartMatched, headCut: 0, replaced: [], rate: 48_000,
                outcome: .notCorrected(cause))
            rows.append(("syncMoved \(cause)", WindowBanner.syncMoved(moved, revision: 2, press: 1).text))
        }
        let split = DriftSplit(clipFrame: Frames(89_383_200), pause: 960_000)
        let fix = DriftFix(
            slope: 100e-6, across: 2_880, worstResidual: 19.2, splits: [split], clips: ["C", "C-2"],
            files: ["c drift", "c drift"])
        let fixed = SyncMoved(
            lag: 5_904_000, drift: .spread(2_880), headCut: Frames(5_904_000), replaced: ["a.wav"], rate: 48_000,
            outcome: .corrected(fix))
        rows.append(("syncMoved corrected with a cut", WindowBanner.syncMoved(fixed, revision: 2, press: 1).text))
        rows.append(("syncCut corrected", WindowBanner.syncCut(fixed, press: 1).text))
        let usual = LoudnessReport(
            target: LUFS(value: -16), measured: LUFS(value: -20), gain: try #require(Gain(dB: 4)),
            output: LUFS(value: -16), truePeak: -1)
        rows.append(("exportReport usual", WindowBanner.exportReport(usual, file: "a.wav", url: url).text))
        rows.append(("exported alert", L10n.exportedLoudness(for: large) ?? ""))
        for dropped in [["a.json"], []] {
            let lines = try #require(
                L10n.transcriptImportResult(skipped: 3, untimed: 2, repeated: 1, dropped: dropped, speakers: 12))
            rows += [("transcriptImport", lines.text), ("transcriptImport names", lines.detail ?? "")]
        }
        rows.append(("silenceNote", SilenceNote(shortened: 3, removed: 201_600, rate: 48_000).text()))
        let fault = FinalizeError.readFailed(file: "Capture/take3.anchor", errno: EIO)
        let takes = takeSyncLines(
            [3: .broken(from: 2_976_000, shifts: 4), 2: .inSync(offset: 240_000)], faults: [fault], sampleRate: 48_000)
        rows += takes.map { ("takeSync", $0) }
        let refused = StudioError.sessionImport(.source(.unsupportedVersion(99)), source: "Guest")
        let notDownloaded = StudioError.sessionImport(.paste(.notDownloaded(file: "a.wav")), source: "Guest")
        for (name, error) in [("refused", refused), ("not downloaded", notDownloaded)] {
            let alert = WindowAlert.error(error)
            rows.append(("alert \(name) title", alert.text(session: nil)))
            rows.append(("alert \(name) message", alert.message ?? ""))
        }
        #expect(rowProblems(rows) == [])
        #expect(!L10n.bannerSaveError.text.contains("%"), "the inner message of a save error goes to the detail line")
    }

    /// C12 of run transcript-json: the lost names of two speakers come after each problem of an import.
    @Test(
        arguments: [
            (3, 2, 1, ["a.json"], "a.json didn't load. Check the file and import it again."),
            (3, 2, 1, [], "3 words have no clip."), (0, 2, 1, [], "2 words have no time."),
            (0, 0, 1, [], "1 word is over repeated audio."),
        ] as [(Int, Int, Int, [String], String)])
    func theNamesFollowEachProblem(
        skipped: Int, untimed: Int, repeated: Int, dropped: [String], problem: String
    ) throws {
        let table = try stringsTable("en")

        let lines = L10n.transcriptImportResult(
            skipped: skipped, untimed: untimed, repeated: repeated, dropped: dropped, speakers: 2
        ) { table[$0.rawValue] ?? "" }

        #expect(lines?.text == problem && lines?.detail == "The names of 2 speakers aren't kept.")
    }
}
