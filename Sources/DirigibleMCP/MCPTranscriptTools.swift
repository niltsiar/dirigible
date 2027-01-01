import DirigibleCore
import Foundation

private let path = Param<String?>.optional(
    "path", "The absolute path of a Whisper JSON, Podcasting 2.0 JSON, WebVTT, or SRT file. Give path or text.",
    .string)
private let text = Param<String?>.optional(
    "text",
    "The Whisper JSON, Podcasting 2.0 JSON, WebVTT, or SRT text, at most \(TranscriptWork.maximumText) bytes. Give it "
        + "only for a short transcript; else give path.", .string)
private let importTrack = Param.required(
    "track", "The track whose clips carry the words. The words follow the clips of this track.", .string)
private let at = Param.defaulted(
    "at", "The frame of second 0 of the transcript: a timeline frame, or with take a take frame.", .integer(), 0)
private let take = Param<Int?>.optional(
    "take",
    "The take number, 1 or more, when the transcript is of one take. Time 0 is then the record start of that take, "
        + "and the words follow the audio of the take after each edit. Leave it out for a transcript of an export "
        + "of the session.", .integer(minimum: 1))
private let name = Param<String?>.optional(
    "name", "The transcript name. The default is the file name of path, else transcript.", .string)
private let from = Param<Int?>.optional("from", "Only the words that touch this frame on. Give it with to.", .integer())
private let to = Param<Int?>.optional("to", "Only the words before this frame. Give it with from.", .integer())
private let match = Param<String?>.optional(
    "match", "Only the runs of words that say this phrase. Case and punctuation do not count.", .string)
private let wordsTrack = Param<String?>.optional("track", "Only the words over the clips of this track.", .string)
private let limit = Param.defaulted("limit", "The most rows to give, 1 or more.", .integer(), 200)
private let json = Param.defaulted("json", "Give JSON in place of the rows.", .boolean, false)
private let occurrences = Param.required(
    "occurrences", "The word occurrences to cut: the first column of transcript_words. Give all in one call.",
    .strings(minItems: 1))

private let correctOccurrences = Param<[String]?>.optional(
    "occurrences",
    "The word occurrences to correct: the first column of transcript_words. The words are next to each other on one "
        + "track. Give the words of one place in one call. Give occurrences or match.",
    .strings(minItems: 1))
private let correctMatch = Param<String?>.optional(
    "match",
    "Correct each place of these whole words, on all tracks. Case does not count. Accents and marks such as # count. "
        + "Read the places first: transcript_words with match lists the same words or more.", .string)
private let correctText = Param.required(
    "text", "The new text of these words. An empty string removes them.", .string)

private let transcribeTrack = Param<String?>.optional(
    "track", "The track whose clips to transcribe. Leave it out to transcribe all tracks in one call.", .string)
private let transcribeReplace = Param.defaulted(
    "replace",
    "With no track, also transcribe the tracks that have words. The new words replace the old words. Not with track.",
    .boolean, false)
private let language = Param.defaulted(
    "language", "auto, or a whisper language code, for example es. auto detects it from the first 30 s of speech.",
    .string, "auto")
private let model = Param<String?>.optional(
    "model",
    "The model name: base, small-q5_1 (more accurate and slower), or large-v3-turbo-q5_0 (most accurate and "
        + "slowest). The default is small-q5_1 for the language es, and base for each other language and for auto.",
    .string)
private let modelFile = Param<String?>.optional(
    "model_file",
    "The absolute path of a ggml whisper model file, in place of model. Dirigible checks it in a helper process "
        + "first.", .string)
private let transcribeName = Param<String?>.optional(
    "name", "The transcript name, only with track. The default is the track name.", .string)

private let exportOut = Param.required(
    "out",
    "The absolute path of the file, outside each session package: .srt, .vtt, .json, or .txt. It must not exist, "
        + "unless replace.", .string)
private let exportTranscript = Param<Int?>.optional(
    "transcript", "Write only the transcript with this number. Leave it out for all transcripts in one file.",
    .integer(minimum: 1))
private let exportEachWord = Param.defaulted(
    "each_word", "Write one subtitle for each word, or for each cue of an imported file. Not for .txt.", .boolean,
    false)
private let exportSpeakers = Param<Bool?>.optional(
    "speakers",
    "true writes the track name as the speaker of the words, false writes no name. The default is true with no "
        + "transcript and two or more transcripts on the timeline, else false.", .boolean)
private let exportReplace = Param.defaulted("replace", "Replace the file when it exists.", .boolean, false)

/// The transcript tools (decision 0055): `dirigible transcript import`, `words`, `cut`, and `correct`;
/// `export` (decision 0061); and `dirigible transcribe` (decision 0065).
let transcriptTools = [
    Tool(
        "transcript_import",
        "Import a Whisper JSON, Podcasting 2.0 JSON, WebVTT, or SRT transcript of an export of the whole session; the "
            + "track is the track whose clips carry the words. Give the transcript ID and the count of words. A word with "
            + "no clip of the track under it, or with no time, is skipped. A new import replaces the words of an earlier "
            + "one in the same span. With take, the transcript is of the original take, not of an export. The names of the "
            + "speakers in a Podcasting 2.0 JSON file are not kept: to keep them, import the segments of each speaker on "
            + "the track of that speaker.",
        [path, text, importTrack, at, take, name], batch: .alone
    ) { a throws(ToolError) in
        // Each argument is checked before the source, so a bad argument gets its own text.
        let (track, frame, given) = (TrackID(try a[importTrack]), Frames(try a[at]), try a[name])
        let takeNumber = try a[take]
        let file: TranscriptFile
        let source: String
        switch (try a[path], try a[text]) {
        case (.some, .some): throw ToolError("Give path or text, not both.")
        case (nil, nil): throw ToolError("Give path or text.")
        case (let location?, nil):
            guard location.hasPrefix("/") else { throw ToolError("The argument \"path\" must be an absolute path.") }
            (file, source) = (try TranscriptWork.file(at: location), URL(filePath: location).lastPathComponent)
        case (nil, let text?):
            guard text.utf8.count <= TranscriptWork.maximumText else { throw ToolError(TranscriptWork.textTooLong) }
            (file, source) = (try TranscriptWork.file(Data(text.utf8), source: "text"), TranscriptWork.defaultName)
        }
        let title = given ?? source
        if let takeNumber {
            return .takeImport(take: takeNumber) { session, map throws(SessionError) in
                TranscriptWork.importLines(
                    try session.importTranscript(
                        file, name: title, track: track, at: frame, time: .take(takeNumber, map)),
                    kind: file.kind, speakers: file.speakers, take: takeNumber)
            }
        }
        return .edit(ripple: false) { session throws(SessionError) in
            TranscriptWork.importLines(
                try session.importTranscript(file, name: title, track: track, at: frame), kind: file.kind,
                speakers: file.speakers)
        }
    },
    Tool(
        "transcript_words",
        "Give the transcript words over the clips, one row each: occurrence, start, end, track, text. The frames "
            + "are timeline frames. Find a passage with match, or read a range with from and to.",
        [from, to, match, wordsTrack, limit, json], saves: false, batch: .alone
    ) { a throws(ToolError) in
        .words(
            try TranscriptQuery(
                from: try a[from], to: try a[to], match: try a[match], track: try a[wordsTrack], limit: try a[limit],
                json: try a[json]))
    },
    Tool(
        "transcript_cut",
        "Cut the words with these occurrences from all tracks, and close each gap, in one edit. Words next to each "
            + "other cut as one range. The last chapter at a join stays a chapter, and each other one there becomes "
            + "a marker. Give the frames of each cut range. When the cut also removes other words, the last line names "
            + "them: \"Also cut <track> (<count>): <words>\".",
        [occurrences], batch: .alone
    ) { a throws(ToolError) in
        let words = try TranscriptWork.occurrences(try a[occurrences])
        return .edit(ripple: true) { session throws(SessionError) in
            let cut = try TranscriptWork.cut(&session, words)
            return cut.ranges + (cut.also.map { [$0] } ?? [])
        }
    },
    Tool(
        "transcript_correct",
        "Correct the text of transcript words in one edit, as dirigible transcript correct. The times stay, and words "
            + "share their time when their count changes. Give the rows of all words in their place, as "
            + "transcript_words, also the unchanged ones. An empty text removes the words and keeps the audio: the "
            + "text is then \"Removed <n> words.\". After a joined, a split, or an added word, a transcript_cut over "
            + "it can leave the pause beside it. With match, correct a wrong name in all its places: each place keeps "
            + "its marks, and the text is \"Corrected <n> places.\", then a line with the reason for "
            + "each place that stays. Capitals are as typed, but a place with a capital keeps it when match and text "
            + "are in lower case.",
        [correctOccurrences, correctMatch, correctText], batch: .alone
    ) { a throws(ToolError) in
        let (occurrences, match, text) = (try a[correctOccurrences], try a[correctMatch], try a[correctText])
        let correction = try TranscriptWork.correction(occurrences ?? [], match: match, spelling: .tool)
        return .edit(ripple: false) { session throws(SessionError) in
            let result = try TranscriptWork.correct(&session, correction, to: text)
            return result.lines + result.staying
        }
    },
    Tool(
        "transcribe",
        "Transcribe the clips of a track with whisper.cpp on this Mac, as dirigible transcribe, and add the words as "
            + "a transcript, with the lines of transcript_import. With no track, transcribe each track in order: each "
            + "line starts with the track ID, and the last lines name the skipped tracks: muted or not soloed, with no "
            + "clip, or, with no replace, with words. No kept word changes nothing and gives only "
            + "\"Imported 0 words.\" and the skip lines. In the app, a missing model downloads first; on the files, "
            + "the model must be in the model folder. With model_file, the lines of a track end with the SHA-256 of "
            + "the file." + editCancelNote("finished tracks keep their words, and the running track adds none"),
        [transcribeTrack, transcribeReplace, language, model, modelFile, transcribeName], batch: .alone
    ) { a throws(ToolError) in
        let file = try a[modelFile]
        if let file, !file.hasPrefix("/") { throw ToolError("The argument \"model_file\" must be an absolute path.") }
        return .transcribe(
            try TranscribeWork(
                track: try a[transcribeTrack], replace: try a[transcribeReplace], language: try a[language],
                model: try a[model], modelFile: file, name: try a[transcribeName]))
    },
    Tool(
        "transcript_export",
        "Write the transcripts on the timeline now as one file, as dirigible transcript export: the words join into "
            + "subtitles that a person can read, in timeline order. With two or more transcripts, the file has the "
            + "name of each speaker, and it leaves out a track that is muted or not soloed. A transcript with a "
            + "phrase in at least half of its parts, as an SRT file has, keeps each part as one subtitle. A .srt "
            + "out gives SubRip, a .vtt out gives WebVTT, a .json out gives the Podcasting 2.0 transcript (not the JSON "
            + "of transcript_words), and a .txt out gives plain text with paragraphs and no times. For the time of each "
            + "word, use each_word or transcript_words. The text is the warning lines, or OK.",
        [exportOut, exportTranscript, exportEachWord, exportSpeakers, exportReplace], saves: false, batch: .alone
    ) { a throws(ToolError) in
        // Each argument is checked before `out`, so a bad argument gets its own text.
        let (transcript, eachWord, replace) = (try a[exportTranscript], try a[exportEachWord], try a[exportReplace])
        let speakers = try a[exportSpeakers]
        return .transcriptExport(
            try TranscriptExportWork(
                out: try outPath(a, exportOut), transcript: transcript, eachWord: eachWord, speakers: speakers,
                replace: replace))
    },
]
