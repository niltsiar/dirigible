import ArgumentParser
import DirigibleAudio
import DirigibleCore
import DirigibleMCP
import Foundation

/// The transcript commands (decision 0055). The tools `transcript_import`, `transcript_words`,
/// `transcript_cut`, and `transcript_correct` give the same text: stdout, then stderr.
struct TranscriptCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "transcript",
        abstract: "Import a transcript, read its words, cut or correct words, and export subtitles.",
        subcommands: [Import.self, Words.self, Cut.self, Correct.self, Export.self])

    struct Import: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract:
                "Import a Whisper JSON, Podcasting 2.0 JSON, WebVTT, or SRT transcript of an export of the whole session; "
                + "the track is the track whose clips carry the words. Print the transcript ID and the count of words. "
                + "A word with no clip of the track under it, or with no time, is skipped. A new import "
                + "replaces the words of an earlier one in the same span.",
            discussion:
                "With --take <n>, the transcript is of take n, not of an export: time 0 is the record start of that take, "
                + "and each word lands on the audio of the take where the edits left it. --at is then a take frame. "
                + "Exit 1 when the track has no audio of the take; exit 2 when a take anchor in Capture/ cannot be read."
        )
        @OptionGroup var package: PackageArgument
        @Argument(help: "The transcript file, or - for stdin.") var file: String
        @Option(help: "The track whose clips carry the words.") var track: String
        @Option(
            parsing: .unconditional,
            help: "The timeline frame of second 0 of the transcript, or with --take a take frame.")
        var at = 0
        @Option(help: "The take number, when the transcript is of one take. Time 0 is the record start of the take.")
        var take: Int?
        @Option(help: "The transcript name. The default is the file name, else transcript.") var name: String?

        func validate() throws {
            if let take, take < 1 { throw ValidationError("The take must be 1 or more.") }
        }

        /// A session refusal exits 1; a take anchor that does not read exits 2.
        private func refusedTakeImport(_ error: TakeImportError) -> ExitCode {
            switch error {
            case .session: fail(error.message, code: editRefused)
            case .anchor: fail(error.message, code: packageError)
            }
        }

        func run() throws {
            let transcript: TranscriptFile
            do throws(ToolError) {
                transcript =
                    file == "-"
                    ? try TranscriptWork.file(FileHandle.standardInput.readDataToEndOfFile(), source: "stdin")
                    : try TranscriptWork.file(at: file)
            } catch {
                throw fail(error.message, code: editRefused)
            }
            let title = name ?? (file == "-" ? TranscriptWork.defaultName : URL(filePath: file).lastPathComponent)
            let lines: [String]
            if let take {
                lines = try editPackage(package, ripple: false, touchesClips: false, refused: refusedTakeImport) {
                    session, _ throws(TakeImportError) in
                    try TranscriptWork.inTake(
                        &session, take: take, read: TakeMap.of(session, anchors: TakeAnchors.result(package.url))
                    ) { session, map throws(SessionError) in
                        TranscriptWork.importLines(
                            try session.importTranscript(
                                transcript, name: title, track: TrackID(track), at: Frames(at), time: .take(take, map)),
                            kind: transcript.kind, speakers: transcript.speakers, take: take)
                    }
                }
            } else {
                lines = try editPackage(package, ripple: false, touchesClips: false) { session throws(SessionError) in
                    TranscriptWork.importLines(
                        try session.importTranscript(transcript, name: title, track: TrackID(track), at: Frames(at)),
                        kind: transcript.kind, speakers: transcript.speakers)
                }
            }
            print(lines.prefix(2).joined(separator: "\n"))
            warn(Array(lines.dropFirst(2)))
        }
    }

    struct Words: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract:
                "Print the transcript words over the clips, one row each: occurrence, start, end, track, text, with a "
                + "tab between them. The frames are timeline frames.")
        @OptionGroup var package: PackageArgument
        @Option(parsing: .unconditional, help: "Only the words that touch this frame on. Give it with --to.")
        var from: Int?
        @Option(parsing: .unconditional, help: "Only the words before this frame. Give it with --from.") var to: Int?
        @Option(help: "Only the runs of words that say this phrase. Case and punctuation do not count.")
        var match: String?
        @Option(help: "Only the words over the clips of this track.") var track: String?
        @Option(help: "The most rows to print, 1 or more.") var limit = 200
        @Flag(help: "Print JSON in place of the rows.") var json = false

        func validate() throws { _ = try query() }

        func run() throws {
            let (query, session) = (try query(), try readPackage(package))
            do throws(ToolError) {
                print(try TranscriptWork.wordsText(session, query))
            } catch {
                throw fail(error.message, code: editRefused)
            }
        }

        func query() throws(ValidationError) -> TranscriptQuery {
            do throws(ToolError) {
                return try TranscriptQuery(from: from, to: to, match: match, track: track, limit: limit, json: json)
            } catch {
                throw ValidationError(error.message)
            }
        }
    }

    struct Cut: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract:
                "Cut the words with these occurrences from all tracks, and close each gap, in one edit. Words next to "
                + "each other cut as one range. The last chapter at a join stays a chapter, and each other one there "
                + "becomes a marker. Print the frames of each cut range. When the cut also removes other words, one line "
                + "on stderr names them: Also cut <track> (<count>): <words>.")
        @OptionGroup var package: PackageArgument
        @Argument(help: "The word occurrences: the first column of transcript words.") var occurrences: [String]

        func validate() throws { _ = try parsedOccurrences(occurrences) }

        func run() throws {
            let words = try parsedOccurrences(occurrences)
            let cut = try editPackage(package, ripple: true, touchesClips: false) { session throws(SessionError) in
                try TranscriptWork.cut(&session, words)
            }
            print(cut.ranges.joined(separator: "\n"))
            if let also = cut.also { warn([also]) }
        }
    }

    struct Correct: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract:
                "Correct the text of words that are next to each other on one track, in one edit. The times stay, and "
                + "words share their time when their count changes. Print the rows of all words in their place, as "
                + "transcript words. An empty text removes the words and keeps the audio.",
            discussion:
                "With --match, correct each place of a phrase on all tracks, in one edit. Each place keeps its "
                + "marks. Capitals are as typed, but a place with a capital keeps it when both texts are in lower case. "
                + "Print the count of the corrected places. A place that cannot change stays, and a line on "
                + "stderr gives its occurrences and the reason. Before the call, transcript words --match lists the "
                + "same words or more. Exit 64 when you give occurrences and --match, or neither.")
        @OptionGroup var package: PackageArgument
        @Argument(help: "The word occurrences: the first column of transcript words.") var occurrences: [String] = []
        @Option(
            help:
                "Correct each place of these whole words. Case does not count. Accents and marks such as # count.")
        var match: String?
        @Option(parsing: .unconditional, help: "The new text of the words.") var text: String

        func correction() throws(ValidationError) -> TranscriptWork.Correction {
            do throws(ToolError) {
                return try TranscriptWork.correction(occurrences, match: match, spelling: .cli)
            } catch {
                throw ValidationError(error.message)
            }
        }

        func validate() throws { _ = try correction() }

        func run() throws {
            let correction = try correction()
            let result = try editPackage(package, ripple: false, touchesClips: false, writeUnchanged: false) {
                session throws(SessionError) in
                try TranscriptWork.correct(&session, correction, to: text)
            }
            print(result.lines.joined(separator: "\n"))
            warn(result.staying)
        }
    }

    struct Export: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Write the transcripts as one file of subtitles or plain text on the timeline as it is now.",
            discussion:
                "The words join into subtitles that a person can read, in timeline order, with times in whole "
                + "milliseconds. The extension of --out gives the form: .srt, .vtt, .json (the "
                + "Podcasting 2.0 transcript, not the rows of transcript words --json), or .txt (plain text with "
                + "paragraphs and no times). A transcript with a phrase in at least half of its parts, as an SRT file "
                + "has, keeps each part as one subtitle. --each-word writes one subtitle for each word. A cue that an "
                + "edit cut is clamped to the audio that stays. With two or more transcripts on the timeline and no "
                + "--transcript, the file has all of them, the track names are the speakers, and a track that is "
                + "muted or not soloed is left out with a warning. "
                + "Exit 64 when --out is not .srt, .vtt, .json, or .txt, or is in a "
                + ".dirigible package, or when --each-word has a .txt file. Exit 1 when the session has no "
                + "transcript, no transcript has a word on the timeline, each track with words is muted or not "
                + "soloed, or a transcript of the file did not load. "
                + "Exit 2 when the package cannot be read, --out exists (unless --replace), or the write fails. The "
                + "write is atomic: a failed write leaves the old file.")
        @OptionGroup var package: PackageArgument
        @Option(help: "The output file: .srt, .vtt, .json, or .txt.") var out: String
        @Option(help: "Write only the transcript with this number. The default is all transcripts in one file.")
        var transcript: Int?
        @Flag(help: "Write one subtitle for each word, or for each cue of an imported file.") var eachWord = false
        @Flag(
            inversion: .prefixedNo, exclusivity: .exclusive,
            help:
                "Write the track names as the speakers. The default is on with two or more transcripts on the timeline and no --transcript."
        )
        var speakers: Bool?
        @Flag(help: "Replace the output file when it exists.") var replace = false

        func work() throws(ValidationError) -> TranscriptExportWork {
            do throws(ToolError) {
                return try TranscriptExportWork(
                    out: out, transcript: transcript, eachWord: eachWord, speakers: speakers, replace: replace,
                    spelling: .cli)
            } catch {
                throw ValidationError(error.message)
            }
        }

        func validate() throws { _ = try work() }

        func run() throws {
            let work = try work()
            let session = try readPackage(package)
            let text: String
            let warnings: [String]
            do throws(ToolError) { (text, warnings) = try work.render(session) } catch {
                throw fail(error.message, code: editRefused)
            }
            warn(warnings)
            do throws(ToolError) {
                try work.checkTarget()
                try work.write(text)
            } catch {
                throw fail(error.message, code: packageError)
            }
        }
    }
}

/// The word occurrences of `cut` and `correct`: a bad token is a usage error.
private func parsedOccurrences(_ tokens: [String]) throws(ValidationError) -> [WordOccurrence] {
    do throws(ToolError) { return try TranscriptWork.occurrences(tokens) } catch {
        throw ValidationError(error.message)
    }
}
