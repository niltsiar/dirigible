# 0024. File-format versioning: one integer version per file, and an older build never changes a newer file

- Status: accepted
- Date: 2026-09-27
- Accepted: 2026-09-27, after plan gates 1 and 2 of the format-versioning run. The gates made a newer anchor a per-segment fault, made a finalize keep a newer anchor and end the take, made an anchor read fault keep the take pending before any WAV, and made the next take number count every take file.
- Changed: 2026-09-27, by code gate 1 of the format-versioning run: P1 freezes the root element, the namespace, and the version attribute of `session.xml`; P8 asks for the lock before a write, not before a read.
- Amended: 2026-10-02. `session.xml` is version 2 when a track has an app route, else 1 (see 0029).
- Amended: 2026-10-14, run `2026-10-13-agent-record-grant` (see 0050). P1: a text file can carry its version in its first line. The formats table has `agent-log.tsv`.
- Amends: 0003 (the sweep after the version check), 0012 (a newer sidecar), 0013 (the take number of a take with no segment), 0017 (a newer cache file), 0021 (a newer anchor and the anchor name in the take number).
- Amended: 2026-10-03, run 11a. `session.xml` is version 3 with a fade (see 0035).
- Amended: 2026-10-04, run 11c-1. `session.xml` is version 4 with a crossfade (see 0036).
- Amended: 2026-10-05, run `2026-10-05-mute-solo`. `session.xml` is version 5 with a muted or soloed track (see 0039).
- Amended: 2026-10-10, run `2026-10-10-episode-metadata`. `session.xml` is version 6 with episode data (see 0045).
- Amended: 2026-10-09, run `2026-10-09-autosave-backups` (see 0043). The formats table has the backup files `Backups/session-<time>.xml`.
- Amended: 2026-10-11, run `2026-10-11-chapters-in-file`. `session.xml` is version 7 when a marker has a URL or an image. A file of version 6 or lower with a marker `url` or `image` is refused.
- Amended: 2026-10-11, run `2026-10-11-track-fader`. The reader clamps a gain outside `Gain.range` to the range end and keeps the session version. It still refuses a gain that is not finite.
- Amended: 2026-10-12, run `2026-10-12-remove-unused-files` (see 0047). Only a clip holds a top-level `Clips/` WAV: a clip of `session.xml`, or of a readable backup, or of the app clipboard. A pool entry with no clip does not hold it. A new holder raises the `session.xml` version or keeps its audio out of `Clips/`. A backup of a newer version stops Remove Unused Files until that backup goes.
- Amended: 2026-10-14, run `2026-10-13-transcript-1` (see 0055). `session.xml` is version 8 when the session has a transcript. A file of version 7 or lower with a `<transcripts>` element is refused.
- Amended: 2026-10-14, run `2026-10-13-transcript-1` (A10, see 0055). `session.xml` version 8 holds a reference per transcript, and the words are in `Transcripts/<UUID>.xml`, format version 1. A change of that format also raises the `session.xml` version.
- Amended: 2026-10-18, run `2026-10-17-agent-pack` (see 0036). `session.xml` is version 9 when a clip has a crossfade at a seamless join. A file of version 8 or lower with one is refused.
- Amended: 2026-10-19, run `2026-10-18-envelope-ducking` (see 0060). `session.xml` is version 10 when a clip has a gain envelope point. A file of version 9 or lower with an `<envelope>` element is refused.
- Amended: 2026-10-22, run `2026-10-18-envelope-ducking` (see 0060). `session.xml` is version 11 when a track has a role. A file of version 10 or lower with a track `role` is refused.
- Amended: 2026-10-27, run `2026-10-14-render-link` (see 0057). `session.xml` is version 12 when a file has an origin.
- Amended: 2026-10-28, run `2026-10-13-render-denoise`, landing 2 (see 0054 and 0057). `session.xml` is version 13 when a file origin holds a hum removal. A file of version 12 or lower with a `<hum>` element is refused.
- Amended: 2026-10-29 (see 0064 D7). `session.xml` is version 14 when a file origin holds a repair effect (declip, rumble, or de-ess).
- Amended: 2026-11-03, run `2026-10-28-pre-roll`. `session.xml` is version 15 while a `<recording>` has `preRoll="true"`, and the take anchor of a pre-roll take is version 2 (`DRGANCH2`, with the record of version 1). A file of version 14 or lower with `preRoll` is refused. An older build so never places a pre-roll take from its start.
- Amended: 2026-11-07, run `2026-10-28-timeline-edits` (see 0073). `session.xml` is version 16 when a track has `follow="true"`. A file of version 15 or lower with a track `follow` is refused.
- Amended: 2026-11-08, run `2026-10-14-leveler` (see 0060). `session.xml` is version 17 when a clip has a ride point: one `<rides>` element after `<files>` holds each distinct ride list once, and each clip names its list with `ride`. From 12 on, the version is the largest version of the present features. A file of version 16 or lower with `<rides>` or `ride` is refused.
- Amended: 2026-11-17, run `2026-10-14-voice-match` (see 0074 D4). `session.xml` is version 18 when a track has a voice match (`<match>`). A file of version 17 or lower with `<match>` is refused.
- Amended: 2026-11-19, run `2026-11-19-waveform-drift` (see 0077 D4). `session.xml` is version 19 when a file has a drift link (`<drift>`). A file of version 18 or lower with `<drift>` is refused.
- Amended: 2026-11-22, run `2026-10-28-presets-templates` (see 0080). `session.xml` is version 20 when the session has an export preset (`<exportPresets>`). A file of version 19 or lower with `<exportPresets>` is refused.
- Amended: 2026-11-22, run `2026-10-28-favorites-bins` (F22). A clip of a bin item holds its `Clips/` WAV, as a track clip: Remove Unused Files, `Session.removeFile`, and a new episode (0079) keep that WAV. `session.xml` is version 21 when the session has a bin (`<bins>`). A file of version 20 or lower with `<bins>` is refused.
- Amended: 2026-11-25, run `2026-11-04-flac-archive` (see 0072). `session.xml` is version 22 only while the session is archived (`archive="flac"`), and the unarchive writes the lowest version that holds the session. A file of version 21 or lower with `archive` is refused. Its clip files are `<stem>.flac`; `<stem>.wav` keeps its meaning (P10). Backups of an archived `session.xml` are never made, so a backup of a newer version (P4) does not stop Remove Unused Files after an unarchive.
- Amended: 2026-12-13, run `2026-12-12-track-eq` (see 0083 D6). `session.xml` is version 23 when a track has an EQ that is not flat (`<eq>`). A file of version 22 or lower with `<eq>` is refused. An archived session with an EQ is version 23 with `archive="flac"`: the version is the largest of the versions of its features (0072 State).
- Amended: 2026-12-15, run `2026-12-14-track-compressor` (see 0084 D6). `session.xml` is version 24 when a track has a compressor that is not off (`<compressor>`). A file of version 23 or lower with `<compressor>` is refused. An archived session with a compressor is version 24 with `archive="flac"`.
- Amended: 2026-12-16, run `2026-12-15-track-pan` (see 0085 D7). `session.xml` is version 25 when a track has a pan that is not 0 (`pan` on `<track>`). A file of version 24 or lower with `pan` is refused. The law of 0085 D2 defines the pan value of version 25, so a change of the law needs a new version.
- Amended: 2026-12-17, run `2026-12-16-live-deess` (see 0086 D7). `session.xml` is version 26 when a track has a de-ess that is not off (`<deess>` in `<track>`). A file of version 25 or lower with a track `<deess>` is refused. The origin `<deess>` of version 14 (0064 D7) is not this element. An archived session with a track de-ess is version 26 with `archive="flac"`.
- Amended: 2026-12-18, run `2026-12-17-bleed-removal` (see 0087 D7). `session.xml` is version 27 when a file origin holds a debleed effect (`<debleed>` in `<origin>`, with its `<file>` children). A file of version 26 or lower with `<debleed>` is refused.
- Amended: 2026-12-20, run `2026-12-20-track-gate` (see 0088 D8). `session.xml` is version 28 when a track has a noise gate that is not off (`<noisegate>` in `<track>`, with `bypassed="true"` only on a bypassed one). A file of version 27 or lower with `<noisegate>` is refused, as is a second `<noisegate>` in a track. The version is 28 only while a track has a noise gate (P6, P7).
- Amended: 2026-12-29, run `2026-12-29-complete-tags` (see 0045). `session.xml` is version 29 when the episode has a composer (`composer` on `<episode>`). A file of version 28 or lower with `composer` is refused.
- Amended: 2026-12-31, run `2026-12-31-record-over-range` (see 0090). `session.xml` is version 30 when the session has a passage (`<passages>`) or a clip with a link to one (`passage` and `at` on `<clip>`). A file of version 29 or lower with `<passages>` or `passage` is refused.
- Amended: 2027-01-01, run `2026-12-31-record-over-range` (see 0003). `session.xml` is version 31 while a `<recording>` has a range (`rangeEnd` and `rangeLength`). A file of version 30 or lower with one of them is refused. So an older build never finalizes a take over a range past its end.
- Amended: 2027-01-01, run `2026-12-31-record-over-range` (see 0021). The take anchor of a take over a range is version 3 (`DRGANCH3`), with the pre-roll mark and the range in its record.

## Context

The user asked on 2026-09-27: "on disk file must be versioned so we can track of different versions and support updates to the format in the future if needed".

Each file format of Dirigible has its own rule today, in its own decision:

- 0003: "The reader refuses a version higher than it knows, with a clear error. Each new element or attribute that carries user data raises the version. An old app that skips an unknown element and saves would delete that data."
- 0012: "The reader refuses the sidecar when the magic, the version, or the header is bad."
- 0017: "The reader refuses a file whose fields do not match the WAV, and a refusal is a miss."
- 0021 writes the take anchor with the sidecar framing and the magic `DRGANCH1`.
- releases.md: "The writer writes the lowest version that holds the data of the session [...] Rollback limit: an older app refuses a session that uses newer data ("unsupported version") and does not change the file."

The audit of the run found these gaps, with probes:

- The CLI edit path and the package open of the app delete a `.session.xml.<UUID>.tmp` file before the version check. So an older build changes a newer package.
- A sidecar with the magic `DRGSIDE2` reads as "missing or damaged". The older build ends the take without that segment and gives the wrong reason.
- An anchor with the magic `DRGANCH2` reads as "no anchor".
- The app shows one message for a damaged session file and a newer session file.

Release 2 run 6 writes `session.xml` version 2. The policy must be in place before that run.

## Decision

**Policy.**

| Rule | Text |
|---|---|
| P1. One version per file | Each file format that Dirigible owns has one integer version. The version is in the file: an XML attribute, the last byte of the magic, or the first line of a text file (a fixed text and a decimal integer). The peak cache keeps its 8-byte magic `DIRPEAKS` and a UInt32 version field. The root element `session` of `session.xml`, its namespace `https://github.com/niltsiar/dirigible/session`, and its `version` attribute never change: the reader checks them before the version, so a change makes a newer file read as damaged. |
| P2. Read older | A reader accepts each version from 1 to its current version. It upgrades an older version in memory. |
| P3. Refuse newer | A reader refuses a version higher than its current version with a named error "made by a newer version of Dirigible (version N)". This error is not the error of a damaged file. The CLI and the app (each language of 0010) say that a newer version of Dirigible made the file. |
| P4. Never change a newer file | An older build never writes, moves, deletes, or repairs a file that it refuses as newer. It also makes no change to a package whose `session.xml` is newer, other than the `.lock` file (P8). A sweep of leftover files runs only after the version check. |
| P5. Caches are the exception | A cache file of a newer version is a miss. An older build can write over it or remove it. A cache format bump also changes the file name, so two builds do not overwrite each other. |
| P6. Write the lowest version | A writer writes the lowest version that holds the data. A file with no new data keeps the old version, so an older build can open it. |
| P7. Bump for each change an older reader would lose | Each new element, attribute, record kind, or field that an older reader would skip, drop, or misread raises the version. |
| P8. Frozen cross-version files | `.lock` (its name, its `flock` protocol, and its empty content) and `recovery-attempt` (its name and its presence) never change. Every version takes the lock before it writes the package, and keeps it until the write ends. A command that only reads can read without the lock, because each save is one atomic rename. |
| P9. Magic parse | A binary magic is a 7-byte prefix and one ASCII digit `1` to `9`, the version. A reader parses the prefix and the digit. Another prefix, a digit `0`, a byte that is not a digit, or a file shorter than 8 bytes is a damaged file, not a newer file. Version 10 needs a new prefix. The peak cache keeps its 8-byte magic `DIRPEAKS` and a UInt32 version field. |
| P10. Unknown package files | An older build ignores a package file that it does not know. It never deletes it. A file name pattern (for example `take<n>-<arm>-<seg>.caf`) never changes its meaning. The next take number counts every `Capture/` and `Clips/` name that matches `take([1-9][0-9]{0,8})` followed by a non-digit or the end, so a newer file keeps its take number. |
| P11. Files with no marker | A UserDefaults key never changes its meaning or its value type. A new meaning gets a new key. `active-recordings.plist` keeps its shape (a plist array of path strings). A newer build that needs more data uses a new file name. |

**The formats today.** This decision changes no byte of a current format.

| File | Version marker | Current | Newer version in an older build |
|---|---|---|---|
| `session.xml` | `version` attribute | From 12 on, the largest of: 31 with a `<recording>` over a range (0003), 30 with a passage or a link to one (`<passages>`, 0090), 29 with an episode composer (`composer`, 0045), 28 with a track noise gate (`<noisegate>`, 0088), 27 with a debleed effect in a file origin (`<debleed>`, 0087), 26 with a track de-ess (`<deess>`, 0086), 25 with a track pan (`pan`, 0085), 24 with a track compressor (`<compressor>`, 0084), 23 with a track EQ (`<eq>`, 0083), 22 with the `archive` attribute (0072), 21 with a bin (`<bins>`, 0081), 20 with an export preset (`<exportPresets>`, 0080), 19 with a drift link (`<drift>`, 0077), 18 with a voice match (`<match>`, 0074), 17 with a ride point (`<rides>`, 0060), 16 with a follow track (0073), 15 with a pre-roll `<recording>`, 14 with a repair effect in a file origin (0064), 13 with a hum removal in a file origin (0054), 12 with a file origin (0057); else 11 with a track role (0060), else 10 with a gain envelope point (0060), else 9 with a crossfade at a seamless join (0036), else 8 with a transcript reference (0055), else 7 with a marker URL or image, else 6 with episode data (0045), else 5 with a muted or soloed track (0039), else 4 with a crossfade (0036), else 3 with a fade (0035), else 2 with an app route (0029), else 1 | Refused (P3). No change to the package (P4). |
| `Capture/<stem>.sidecar` | magic `DRGSIDE` + digit | 1 | A per-segment "newer version" fault, not "missing or damaged". The take ends and the segment stays unplaced; "leave unreadable" does not treat it as unreadable. The sidecar and the CAF are never written, moved, or deleted. The anchor keeps the recorded time, so a newer build places the segment with `capture place`. A placement in the older build is refused. |
| `Capture/take<n>.anchor` | magic `DRGANCH` + digit | 3 for a take over a range, else 2 for a pre-roll take, else 1 | A placement that needs the anchor gives a per-segment "newer version" fault. A placement with a track and a start does not read the anchor. A finalize of that take keeps the anchor bytes, writes no anchor, places the segments from `<recording>`, and ends the take. No newer file keeps a take pending. An anchor that the finalize cannot read (an errno other than ENOENT) keeps the take pending with a read error that names the file, before any WAV is written: the build does not write over a file that it cannot identify (P4). |
| `Backups/session-<time>.xml` | `version` attribute of the copy | The version of the copied `session.xml` | A revert refuses it (P3). A prune never deletes it (P4). A name that does not parse stays (P10). |
| `Transcripts/<UUID>.xml` | `version` attribute | 1 | Only a newer `session.xml` names one, and that file is refused first (P3, P7). The file is never written, moved, or deleted by an older build (P4, P10). |
| Peak cache `*.peaks` | magic `DIRPEAKS` + UInt32 version, and `.v<version>.peaks` at the end of the name from version 2 on | 2 | A miss (P5). |
| `agent-log.tsv` | first line `# Dirigible agent log, version <n>`: that text and a decimal integer | 1 | No line is appended (P4). A first line that does not parse also gets no line. A file of 0 bytes counts as new. |
| `.lock`, `recovery-attempt` | none (frozen, P8) | - | - |
| Package layout, CAF and WAV names | none (P10) | - | - |
| `active-recordings.plist`, UserDefaults keys, toolbar autosave | none (P11; AppKit owns the toolbar format) | - | - |

**Amendments.** 0003, 0012, 0013, 0017, 0021, and the releases.md rule point at this record. 0012 gets one change: a newer sidecar is not a bad sidecar. It gives a per-segment newer-version fault, and the take ends. 0013 and 0021 get one change: the anchor name counts for the next take number, so a take with no segment no longer gives its number to the next take.

## Consequences

- A user who opens a package in an older build gets a clear message, and the package stays as the newer build left it.
- A take that a newer build recorded with a newer sidecar format ends in an older build without those segments. They stay unplaced in `Capture/`, and the newer build places them at their recorded time.
- Each version bump (run 6 first) adds: the reader of the new version, a test that a file without the new data writes the old version (P6), and a test that the previous build refuses the new version. The last test is the one that this run adds for version 2 of each format.
- One digit limits a binary format to 9 versions per prefix.
- A take with no audio uses its number. The next take has the next number.

## Alternatives considered

- **A version number for the whole package** (a `version` file in the package root). Rejected: a sidecar and an anchor are written before any save, by other code, and can change on their own. One number would bump for a change that most files do not have.
- **A newer sidecar as a take-wide refusal** (the take stays pending until a newer build ends it). Rejected by the orchestrator under the user's delegation (2026-09-27): the older build could then never end the take, and recording and edits in that package stay blocked.
- **A migration framework now.** Rejected: no version 2 exists yet. Run 6 adds the first upgrade in memory.
- **A newer anchor as a take-wide refusal at finalize** (the anchor writer throws and the take stays pending). Rejected at plan gate 1: it brings back the block of the take-wide sidecar refusal.
- **Restrict the peak cache prune to known names.** Rejected: the folder is a cache (P5), and a newer build prunes its own files.
