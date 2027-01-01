# 0055. Transcripts: words anchored to audio files, stored in a write-once file per transcript

- Status: accepted
- Date: 2026-10-13
- Accepted: 2026-10-14, after plan gates 1 and 2 of run `2026-10-13-transcript-1` and its save bench.
- Changed: 2026-10-14, by the user decision A10 of run `2026-10-13-transcript-1`: the words move from `session.xml` to a write-once file per transcript in `Transcripts/`.
- Amended: 2026-10-23. `TranscriptFile` also reads SRT (see 0061).
- Amends: 0003 (the `<transcripts>` element), 0024 (version 8 and its formats row), 0042 (an excerpt carries the words of its files), 0047 (a removed file takes its words), 0011 (the `transcript` commands), 0041 (three tools), 0051 (the `cut-from-transcript` recipe).
- Amended: 2026-10-27, run `2026-10-14-render-link` (see 0057). The anchor file of a word is the root of the file of the clip. A clip on a rendered file reads the words of its root through the sum of the origin offsets. A transcript with a word of a file that has an origin does not load.
- Amended: 2026-10-31, run `2026-10-28-whisper-in-app` (see 0065). `Session.addTranscript` adds a transcript from file words, with no storage change. It ends in the same internal function as the import.
- Amended: 2026-11-17, run `2026-11-04-boundary-fuzz`. A transcript file with an element depth over 64, or on which the parser pass stops, does not decode (see 0003 Rules).
- Amended: 2026-12-29, run `2026-12-29-speaker-names`. An old word that holds the midpoint of a new word goes too, because a long first or last word stayed after a new transcription. A transcription replaces the old words of the audio that it read (0065 D4), not only those in the span of its words.
- Amended: 2026-12-29, run `2026-12-29-transcribe-all`. The replace rule of a transcription job differs from that of the import (see 0065 D4).
- Amended: 2026-12-30, run `2026-12-30-correct-words`. A correction changes the text of words, with no change of the storage (**Correction**).
- Amended: 2026-12-30, run `2026-12-30-transcript-json`. `TranscriptFile` also reads the JSON transcript of Podcasting 2.0 (**Import**).
- Amended: 2026-12-31, run `2026-12-31-ui-polish-release-10`. The command and the tool name the other words that a cut removes (**The other words of a cut**).
- Amended: 2026-12-31, run `2026-12-31-release-10-hardening`. The WebVTT reader takes files of other programs: more character references, any identifier, and cues with no blank line between them (**WebVTT**). `TranscriptFile` also reads UTF-16 with a byte order mark, and names another encoding (**Import**).
- Amended: 2027-01-01, run `2027-01-01-correct-all-places`. One call corrects a phrase in all its places (**All places**).

## Context

F27 (R7, R10) and a tester request (2026-10-13): an agent edits a podcast with an external transcript. Whisper JSON gives word times in 0.01 s steps; WebVTT gives cues. Final Cut Pro and Premiere attach a transcript to the source media, so the words follow each clip edit. Hindenburg selects whole words and cuts audio from text. Premiere ripples the sequence on a text delete.

The session has five holders that a new datum must fit: the atomic save of `session.xml`, the backups (only `session.xml` bytes, 0043), the undo snapshots of whole `Session` values, the prune of 0047 through `Session.removeFile`, and the paste of 0042, which makes new `AudioFile` records and keeps the rule "a record of one ID never changes in a session". A probe (run folder `probe/xml-size`) measured 27 000 words (3 h): one XML element per word costs about 0.85 s per autosave with the read-back of `checkedData`; one text node per file costs about 0.14 s. The user decided on 2026-10-14 (A10) that the words go in a file of their own: `session.xml` does not hold the audio, so it does not hold the words either.

## Decision

**Model.** A transcript (`TranscriptID`, a number from 1 that the session gives) holds words. A word (`WordID`: the transcript and a number that never changes) has one anchor per audio file: a file frame range and a text. The timeline range of a word is computed: a word shows under each clip, on any track, whose file range (`clip.offset ..< clip.offset + clip.length`, not the crossfade handles) holds the word midpoint. Its timeline range is clamped to that clip. A `WordOccurrence` (the word, the file start frame of its anchor, and the clip; text `<transcript>.<number>.<file start>@<clip id>`) names one place on the timeline; a duplicated clip shows its words twice, as two occurrences. An occurrence is valid until an edit removes it; a stale one (also one whose anchor now starts at another frame, after a replace that gave the transcript number again) is refused, never moved to another word. The file start check guards a replace; it does not guard every reuse of a number (a replace with the same start frames names the same audio).

**Limit.** The words follow only the clips of the files of the import track. A region of an import file that the track uses twice shows the words of its first use, also when other tracks differ there. A clip edit on one other track does not move them; the guide and the agent manual say: edit all tracks together. Anchors under every track of a mix transcript need no format change (the store is per file) and are later work.

**Import.** `TranscriptFile` (DirigibleCore, Foundation only) reads the format from the content (`WEBVTT` after an optional BOM is WebVTT, `{` or `[` after white space is JSON, else SRT), from a file, stdin, or the `text` argument of the tool. The text is UTF-8, or UTF-16 with a byte order mark. Another encoding has an error of its own, also UTF-16 with no mark, and nothing guesses it. It parses Whisper JSON (`segments[].words[]` with `word` and optional `start` and `end`; a segment with no words is one unit; a top-level `words` array) WebVTT (one unit per cue, tags removed), and SRT (one unit per cue, tags removed; see 0061). When at least half of the words of a Whisper JSON start with a space, a word with no space before it is the rest of the word before it in the segment (` 3` and `.5`) and joins it, but never between two characters of a script that writes no spaces.

**WebVTT.** A cue starts at the first line with an arrow (`-->`) in a block, also when a time there does not parse. It starts at a later line of the block, with no blank line before it, only when both times parse. Such a line stays text when it has no fraction and the times of the open cue have one, as "10:00 --> 11:00" in a text. In the block of the `WEBVTT` line, the header, a cue also needs two times. The last line before a later cue leaves the text only by the index rule of SRT (0061). A block is a comment when its first line is `NOTE`, or `NOTE` and then a space or a tab. It is a style or a region when its first line is only `STYLE` or `REGION`. Each other first line is an identifier. A text has each character reference read once: `&amp;`, `&lt;`, `&gt;`, `&quot;`, `&apos;`, `&nbsp;`, `&lrm;`, `&rlm;`, and each number, where 128 to 159 is Windows-1252 as in HTML. Another reference stays as it is.

A JSON file in which a segment has the key `body` is a Podcasting 2.0 transcript (`segments[]` with `speaker`, `startTime`, `endTime`, and `body`; `docs/research/podcasting-2.md`). That key alone chooses the format, and after it a field of a wrong type refuses the file. The `version` and unknown fields are ignored. When at least half of the bodies are phrases (0061, **End**), each segment is a cue. A segment with no `endTime` ends at the next later `startTime` of the file, a word 1.5 s after its start at the latest, and the last one has no length. A segment with no `speaker` has the speaker of the segment before it. When the segments are not cues, each segment is a word: a body of only white space is the space before the next word, and the join rule of Whisper JSON applies, but never over a change of speaker. All segments go on the import track. The names of the speakers are not kept, and with two or more the report of the command and of the tool says so.

`Session.importTranscript(_:name:track:at:)` first drops each unit with no usable time (none, as WhisperX leaves an unaligned word; end before start; negative; not finite; past `Frames.limit`) and counts it; the file is refused only when no usable unit is left. It maps each usable unit: its number is its index among the usable units, from 1; frame = round(seconds x session rate) + at; the clip of `track` under the midpoint gives the file and the file frames; a unit with no clip is skipped and counted, and its number is used up. A unit over file audio that an earlier clip of the import already gave (a duplicated region) adds no anchor and is counted, so each word anchors once and shows under both clips. A text import is at most 256 KiB, below the line limit of the app server; a path and stdin have no cap of their own. A text or stdin import is named `transcript`, or the optional `name`. For each file that it anchors, the import drops the old anchors whose midpoint is inside the span of the new anchors in that file, and each old anchor that holds the midpoint of a new one. So no old word covers a new word, also when a long old word starts before the new span. A transcription job has another rule, because it knows which audio it read (0065 D4): an old word between two ranges read stays when a clip plays it, and with Replace off the job removes no word of a transcript that it did not write. An old cue at the edge of an import of a part goes whole. The import takes its new ID before that drop, so a re-import never gives the ID of a transcript that it empties. Limit: the ID is the largest ID plus 1, and `session.xml` keeps no counter, so an undo of an import, or a `removeFile` that empties the transcript with the largest ID, lets a later import take that ID again. A stale token still cannot name a new word at another place: it also holds the file start frame and the clip ID.

**Cut.** `Session.cutWords(_:)` sorts the shown words of all tracks by start. A run is a sequence of the named words with no other shown word of any track between them, and in one transcript with a next number that is the same or one more (so a word skipped for no clip breaks a run; the occurrences of one word at one timeline start, as after split stereo, count as one step). Limit: the ripple delete merges touching ranges, so a skipped unit splits a cut only when frames separate its neighbours; with no frame between them, no audio of another place is there. Each run is one range from its first start to its largest end. One call of the multi-range `rippleDelete(ranges, on:)` with the list of all tracks cuts all tracks (an empty list changes nothing): one edit, one undo step. The cut gives the merged ranges that it removed. A word with no length stays matchable text; a cut drops its empty range, and words with no audio throw `nothingToCut` and change nothing.

**The other words of a cut.** `Session.wordsLost(in:naming:on:)` gives the words that a cut also removes: each word with its middle in a range, on a track that the cut takes (0073), and not named. These do not count: a named word that also shows under another clip (one file on two tracks), a word with its middle in a named word of its own track (a second transcript), and a word with the text of a named word at the same time (bleed between two microphones). `Session.wordList(_:)` makes the one form of the list: the speakers in the order of the tracks, each with the count before the words. `transcript cut` writes the list as one line on stderr, `Also cut Guest (4): yes and then we; Producer (2): right`, and the ranges stay alone on stdout. The tool gives the line after the ranges.

**Storage.** `session.xml` version 8 has one reference per transcript, after `<episode>`, only when a transcript exists (0024 P6):

```xml
<transcripts>
  <transcript id="1" name="episode.json" file="<UUID>"/>
</transcripts>
```

The words are in `Transcripts/<file>.xml`, format version 1:

```xml
<transcript xmlns="https://github.com/niltsiar/dirigible/transcript" version="1">
  <words file="take1-host">12 288000 308160 Welcome
13 312000 324000 to</words>
</transcript>
```

One `<words>` element per file ID, sorted by file ID, one line per anchor (`number start end text`, split at the first three spaces), in the order of `Anchors`. The anchor list type owns the order: its only init sorts. The text has no line break and no control character (`checkText`).

The file name is the text of a new UUID. The `Transcript` value makes a new one when its words change, and keeps it when an edit assigns the same words, so each change gives a new file, and a file never changes after its first write. A save writes each named file that has no file of 1 byte or more on disk before the atomic replace of `session.xml`: a temporary file in `Transcripts/`, a full flush, a plain rename, and a flush of the folder. The rename does not use `RENAME_EXCL`, which exFAT does not support (0016, 0019): the name is new, and the write runs under the package lock. `session.xml` keeps each transcript, loaded or not, in one store: a transcript whose file did not load has no words. An autosave with no change of the words writes no transcript file. A crash before the replace leaves an orphan file, and the old `session.xml` names only files that are on disk.

**Open.** The open reads and decodes each file. A file ID that is not in the pool is dropped (a prune while the transcript did not load). A transcript whose file is missing, does not parse, has a newer version, or breaks a rule of the import does not load. The session still opens (the missing-media rule of 0003). The reference stays, and each save writes it again. `transcript words` reports each such transcript. `transcript cut` refuses with `transcriptNotLoaded`, which names each transcript that did not load and says to import it again: a hidden word cannot break a run, so a cut could join across the speech of another speaker. An import takes its new ID first, then drops each transcript that is not loaded and reports it, so a new import clears the state. The open builds each loaded transcript with the name of its reference, so an open and a save with no edit keep the file. A load that drops every word of a transcript removes it. A paste never carries a transcript that did not load.

**Other edits.** `removeFile` drops the anchors of its file and a transcript with no anchor left. The next save writes the pruned words to a new file. The old file stays while a holder names it. Remove Unused Files (0047) lists each file in `Transcripts/` that no holder names: `session.xml` on disk, the session in memory, each readable backup, and the undo and redo entries. It takes only `<canonical UUID>.xml` regular files that stay in `Transcripts/`. A missing `Transcripts/` folder gives no item; another read error stops the scan, as for `Clips/`. The clipboard holds the words in memory, not a file name, so it is not a holder. A paste across packages carries the words in the excerpt; the save of the target writes them to a new file in the target package. A paste across packages carries the anchors of each file in the excerpt, re-keyed to the new records and scaled with the rate rule of `Excerpt.resampled`; a paste adds the anchors of each new file that no transcript anchors; each source transcript gets a new `TranscriptID` in the target and keeps its name, so a paste never merges two transcripts. Each edit that makes a new file from an old one copies the anchors of the source span to the new file with the same `WordID`, as it copies `capture`. Split stereo does this. A render has an origin and gets no word: its words stay on the root file (0057).

**Surface (0011, 0041).** `dirigible transcript import <package> <file or -> --track <id> [--at <frame>] [--name <name>]` (`-` reads stdin), `dirigible transcript words <package> [--from <frame> --to <frame>] [--match <text>] [--track <id>] [--limit <n>] [--json]` (one row per word: occurrence, start, end, track, and text, with a tab between them; default limit 200, then a line with the count of the rest), `dirigible transcript cut <package> <occurrence>...`. Tools `transcript_import` (exactly one of `path` and `text`, `text` at most 256 KiB; optional `name`), `transcript_words`, `transcript_cut`, with the same texts.

### Persisted-format refusals

`session.xml`:

| The reader refuses | Error | The type or edit that makes it impossible | Test (edit, save, read) |
|---|---|---|---|
| `<transcripts>` in a file of version 7 or lower | `invalidValue(transcripts, version)` | `fileVersion` returns 8 when a transcript exists, loaded or not | `transcriptsInVersion7AreRefused`, `aTranscriptWritesVersion8` |
| A transcript `id` that is not an integer of 1 or more, or two of one ID (refused by the insert of the reader, once per reference) | `invalidValue` / `duplicateID` | `TranscriptID` has no public init; the session gives max + 1 over its one store, loaded or not | `numbersAndIDsAreChecked` |
| A `file` that is not a canonical UUID text | `invalidValue(transcript, file)` | `TranscriptFileName` is made only from a new `UUID` or from a checked text | `aFileNameWithAPathIsRefused` |

`Transcripts/<file>.xml`: the transcript does not load, the session opens, and the commands report it.

| The file has | Result | The type or edit that makes it impossible | Test |
|---|---|---|---|
| No file, or a read error | not loaded | a save writes each named file before `session.xml`; a 0-byte file at the name is written again | `anEmptyFileAtTheNameIsWrittenAgain` |
| Another root, namespace, or a version above 1 | not loaded | a format change also raises the `session.xml` version (0024 P7) | - |
| A malformed line, a number below 1, end before start, an end past the file length, two `<words>` of one file, two anchors of one number in one file, an empty text, a control character, or no `<words>` | not loaded | the writer makes each line from typed values; the import and the paste checks (`checkWords`) | `malformedLineIsNotLoaded`, `aWordPastTheFileEndIsNotLoaded`, `aWordAtTheFileEndLoads`, `oneWordsElementPerFile` |
| A `<words>` of a file that is not in the pool | the words of that file are dropped; the rest loads | `removeFile` drops the anchors of a loaded transcript | `aTranscriptOfARemovedFileStillLoads` |

The three bump tests of 0024: a version 8 file reads; a session with no transcript writes version 7 or lower; a reader with `newest: 7` refuses version 8 with `unsupportedVersion`.

## Correction

### Context

R7 (F120 part) asks to correct the text of a word or of a selection. The times stay, one correction is one undo step, and each export uses it.

- A word has one anchor for each audio file: a number, a frame range, and a text. The timeline shows it under each clip that plays the middle of its range.
- `Transcripts/<file>.xml` version 1 holds one line for each anchor, `number start end text`. The text can be any text that the session stores, also one with spaces.
- The readable export (0061) takes a unit with two or more words as a phrase, and gives it a subtitle of its own.
- A unit is a word of a transcription, or a cue of a subtitle file.

### Decision

**A correction changes the anchor.** `Session.correctWords(_:to:)` writes the new text in the anchor of the word. No file keeps the old text. `session.xml` stays at its version, and the transcript file stays at version 1. The words change, so the transcript gets a new file name, as with each change of its words. A correction that gives the same text changes nothing.

**One word has one text.** The correction changes each anchor of the word in its transcript, in each file. So the two files of a split stereo clip stay equal. Each clip and each track that plays the word shows the new text.

**The words of one call.** They are next to each other on one track, and they are of one transcript. The words of that transcript on the track, from the first named clip to the last one, decide what is next to what. The words of another transcript between them do not count. A call names 1 to 500 words. Two clips of the same audio show one word two times, so a call that gives this word two texts is refused.

**One place changes.** The new text is split at white space. The words that are equal at the start and at the end of the two texts stay as they are. The rest is one place. In it, a part with no letter and no digit stays with the word before it, or with the word after it at the start:

| Old words in the place | New words in the place | Result |
|---|---|---|
| n | n | Each word gets its new text and keeps its number and its range |
| n | m, not n, 1 or more | The new words share the time of the old ones, by the length of their texts |
| 0 | m | The place takes one more word of the call: the word before it, or the word after it at the start. The new words and that word share its time |
| n | 0 | The words leave the transcript. The audio and the clips stay |

When words share a time:

- **Numbers.** A word of the place that has the text of an old one keeps its number. Each new text gets a new number, from the largest one of the transcript plus 2. After the first new word, one more number stays free at each word that keeps its number. So the numbers of two new words follow each other only when the words are next to each other in one correction, and a cut joins no words of two corrections. An occurrence holds the start of the word in the file. So an occurrence from before the correction names the same word or is refused. Only an Undo or a removal makes an exception (**Limits**).
- **An added word takes time from its neighbour.** The neighbour becomes shorter. When "store" becomes "the store", "store" starts later, and its old occurrence is refused.
- **The shown part.** The shared time is the part that all clips that show an old word of the place have in common. So each of these clips shows each new word. A clip shows a word when it plays the middle of the word.
- **Each file on its own.** The share comes from the anchors of that file, in the frames of that file. The new numbers are the same in each file.
- **Refusals.** The old words of the place must be in one clip. Each file of the transcript must have all of them or none. The new words are at most 500, and each one needs at least one frame. Else the call changes nothing.

**A cue stays one unit.** A unit is a cue when it is a phrase (0061), or when at least half of all units of its transcript are phrases. The lists hold the words inside the units, each with its unit. The changed words of a cue go back into its text, with single spaces, and the cue keeps its number and its range. With another count of words, 1 or more, the place must be inside one cue. A cue with no word left leaves the transcript.

**An empty text removes the words.** Whisper writes words over silence, and a person must be able to take them out of the subtitles with no cut of the audio. A transcript with no word left goes, as with each other edit (`setWords`).

**All places.** `Session.correctAll(_:to:only:)` corrects each place of a phrase, on all tracks and in all transcripts, in one edit. It gives the count of the places that changed, and each place that stays with its reason. `correctionPlaces(of:to:)` gives the same places and changes nothing.

- **A place** is a run of whole words on one track. Case does not count. Accents count. At the edges of a word, only the marks of a sentence do not count: comma, period, colon, semicolon, question and exclamation marks, quotes, brackets, dashes, and an ellipsis, also in their full-width, ideographic, and Arabic forms, and the danda. Each other mark, such as "#" or "&", is a part of the word, and so is one period at its start (".NET"). A phrase with no letter and no digit has no place.
- **A word is in one place only**, from left to right. A word that shows under two clips gives its places at the first clip, because it has one text.
- **`words(matching:)` is looser:** it also ignores accents and all punctuation at the edges. So it lists each word that changes, and it can list more.
- **Each place follows the rules of one correction** (`WordCorrections`). A place that one correction refuses stays, and the other places change. All the numbers of one call are different, and one number stays free before each place, so a cut joins no words of two places.
- **The ID of a place** is its occurrences, its position in them, its text, and its new text. `only` takes a set of IDs. A place that another edit changed, added, or put right of a split has another ID, so it stays. A place in a moved clip keeps its ID.

The new text follows each place:

| Part | Rule | Example |
|---|---|---|
| A place equal to the old phrase, letter by letter | It gets the new phrase as typed | "Cloud," to "Claude": the comma goes |
| Words that are equal at the two ends of the old and the new phrase | They stay as they are in each place | "Con cloud" keeps its "Con" |
| Marks of a sentence at the edges | Each place keeps its own. A mark that only the new phrase has is a part of the name, and a place that has it at that edge gets no second one. All kinds of quotes are one mark | "Yahoo" to "Yahoo!" gives "Yahoo!," |
| A result equal to the old phrase, letter by letter | It becomes the new phrase as typed | "Cloud," to "Cloud.": "cloud," gives "Cloud." |
| An ellipsis before a name that starts with a period | It becomes one character, so the period of the name stays apart | "...net" gives "….NET" |
| Case | As typed. The first letter gets a capital when the place has one, the old phrase has none, and the first new word is all lower case | "La gente" gives "El agente" |
| Only added or only removed words | The rule takes the word beside them too | "Claude Code." to "Claude" keeps the period |
| A place with its present text as the result, or inside the whole new phrase | It is no place | "Claude" to "Claude Code" leaves "Claude Code" |

The same call again changes nothing, with one exception. An old phrase that the new phrase can make again with the words beside it can have new places: "no no" to "no" changes "no no no no" to "no no". A call makes one pass.

**What other actions do with a corrected word.**

| Action | Result |
|---|---|
| Undo, Redo, Revert to a backup | The words of that state come back. Each state names its own transcript file |
| Split, trim, crop, move, cut of a clip | The text stays with the audio. The middle of the word picks the clip, as before |
| Copy to another session, a favorite, a session import | The corrected text goes with the words |
| A use of another reading of a passage (0090) | Its words show with the text that they had. A correction, also of all places, changes only words that show on the timeline |
| Split stereo, a render, a drift fix | The new file gets the corrected text, or reads it from its root file |
| A transcription or an import that replaces the words there | The new words replace the corrected ones, as they replace all old words. Undo brings them back |
| A job over all tracks with Replace off | The job does not remove corrected words, because their transcript is no longer one of the job (`JobTranscripts`) |
| An older build that knows transcripts | It opens the session and shows the corrected text |

**Surface.** `dirigible transcript correct <package> <occurrence>... --text <text>` and the tool `transcript_correct` (`occurrences`, `text`). Both write the rows of all words that show in the place of the call, also the unchanged words at its two ends, in the form of `transcript words`. With no word left, they write `Removed <n> words.` With `--match <words>` (`match` of the tool) in place of the occurrences, the call corrects all places, and writes the count and a line for each place that stays (0011). A call that changes nothing writes the same rows and exits 0. The occurrences of the words outside the place stay valid after it.

**The batch (0063).** The tool is not a step, as `transcript_cut`: with 27 000 words in one transcript, one live batch of 20 calls with another count of words takes 438 ms, over the limit of 250 ms. 0063 has the measurement.

### Limits

- The transcript does not show which words a person corrected, and it does not keep the text of the transcriber. A new transcription does not keep the corrections.
- The times of words that share a time are an estimate from the length of the text. With two errors in one call and another count of words, the equal words between them get estimated times too. A correction of each error on its own keeps them.
- A short clip of the same audio makes the shared time short, because the new words must fit in the part that both clips play. When two clips play no common part of the old words, a changed count is refused. The same count of words moves no time, so it has no such refusal.
- A clip that shows none of the old words can show one of the new ones, when it plays the middle of the new word.
- Each new text gets a new number: a joined word, the parts of a split word, and an added word. `transcript cut` joins a run only over numbers that follow each other. So a cut of a run over such a word can leave the pause beside it, as for a skipped unit. It never cuts more than the named words and the pauses between words that were next to each other in the transcript. The Cut of the app takes the range, and it has no such limit.
- An Undo gives the numbers of its correction free, and so does a removal of the words with the largest numbers. The next correction uses them again. So an occurrence from before the Undo or the removal can name a word of the new correction. It does so only at the same start in the file, in the same clip: the same audio with another text.
- Each save after a correction writes the whole transcript file again: about 0.9 MB for 27 000 words (3 h). The old file stays until Remove Unused Files finds that no state names it.

### Alternatives considered

- **A list of corrections beside the words** (format version 2: first number, last number, new text). It keeps the old text, and a correction can be taken back at any time. `Session.words` can join the two lists for each reader. But each edit that copies, moves, or drops words must also keep the list right: an import, a transcription, a paste, a rate change, a split stereo, and the removal of a file. It raises both versions, so an older build refuses the session. No reference app that we checked documents a return to the text of the transcriber.
- **A second text on each anchor** (`number start end old new`). It has the version cost of the list, and it cannot say that two words became one.
- **One unit with the whole new text for a changed count.** It needs no estimate of a time. But "alot" corrected to "a lot" is then a phrase, so the export gives these two words a subtitle of their own in the middle of a sentence.
- **Corrections in `session.xml`.** The user decided that the words do not go there (0055).
- **A new transcription or a forced alignment of the corrected part.** It gives real times. It needs the model, and it takes seconds for each word that a person fixes.
- **A compare of the two lists with several places.** It keeps the times of equal words between two errors. It needs a list difference and a rule for the border of each place, and the user can correct each error on its own.
- **The old numbers in order for the new words.** `transcript cut` then joins more runs. But an old occurrence of one word can then name another word.
- **A new rule for the runs of `transcript cut`** (two words of one clip join, also when a number between them is missing). It removes the pause limit. But it makes a cut remove more audio, for a gain that only the command and the tool have.

### Reverse triggers

- A user asks to see the corrected words, to take one correction back after the session was closed, or to keep the corrections through a new transcription. Then choose the list of corrections, with format version 2.
- A user reports a wrong cut inside words that share a time. Then align the part again.
- The transcript files of a session pass 10 % of the size of its audio. Then let a save move the transcript files that no state names to the Trash.

## Consequences

- Undo needs no new holder: each value in the history holds its words, and a file that it names stays until Remove Unused Files finds no holder.
- An autosave of a session with a 27 000-word transcript writes only the reference. A change of the words makes a new name, and its first save encodes, checks, and writes about 0.9 MB once. At 3 h, optimized p90 (`TranscriptSaveBenchmark`, budgets 5 ms and 300 ms): the undo compare of an edit 0.009 ms, an autosave 47 ms, the first save after a change of the words 220 ms, and an open 103 ms. A backup grows by one line per transcript.
- A version 7 build refuses a session with a transcript (0024 P3).
- Split stereo shows the words on both new tracks. A word cut on one track ripples all tracks.
- Each parser gives a `TranscriptFile`, so a new file format needs no storage change. whisper.cpp in the app gives file words through `Session.addTranscript` (0065), with no storage change. The speaker of a word is the name of its track (0061). To store another speaker name needs a format change.

## Alternatives considered

- **The words inline in `session.xml` version 8** (the first accepted form of this record, before A10). It costs about 0.17 s per autosave at 3 h, and each backup holds a copy of the words. The user refused it: `session.xml` does not hold the audio, so it does not hold the words.
- **A file name that is the SHA-256 of the bytes.** It gives a damage check, but DirigibleCore imports only Foundation (0002), and the `didSet` would encode and hash about 0.9 MB at each Copy. Limit of the UUID name: a damaged file that still parses loads, as a damaged `session.xml` or WAV does.
- **A JSON file.** A second parser of the same data.
- **A refusal of the session when a transcript file is missing.** It locks the user out of the audio for a file that a new import makes again (the import drops the transcript that did not load).
- **A sidecar per audio file, no version change** (candidate C). An old build opens the session, but an import is not an undo step, a backup does not keep old words, and each open hashes each file to refuse an orphan.
- **One XML element per word.** About 0.85 s per autosave at 3 h.
- **A field of `AudioFile`.** It breaks the record equality of 0042.
- **A word ID that is an index.** A prune or a copy changes it.
