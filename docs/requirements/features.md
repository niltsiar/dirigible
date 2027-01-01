# Features

This file lists each feature that we found, one row for each ID. It is the one place that holds the state of a feature. A feature never leaves the file: a feature that we do not build keeps its row with the state `Dropped (<reason>)`. The order of the features in each release is in [releases.md](releases.md). The source research is `docs/research/podcast-features.md`. The steering rules are in `docs/workflow/release-cycle.md`.

## States

- `done, Release <n> run <m>`: the feature landed. Several parts join with ` and `, for example `done, Release 2 run 16 and Release 3 run 5`. A part can list runs: `Release 2 runs 11a and 11b-1`. A run ID can have letters in Release 1 to 3; from Release 4 on it is digits only. A note in parentheses can follow. A part that stays open goes after `; Later: `. The state stays done.
- `Release <n>`: the feature waits in the open release n. The Release n section of `releases.md` names the ID.
- `Later`: the feature waits for its own design run. A note in parentheses can follow.
- `Dropped (<reason>)`: we do not build the feature.

## Rules

- Land: the landing run of an ID sets `done, Release <n> run <m>` in its own pull request. The `- Lands:` line of `run.md`, the run file that stays local to the lead (`docs/workflow/release-cycle.md`), names the IDs of the land, or says `none`. `check-governance.sh` refuses the land when an ID of the line keeps its state. A part that stays open goes after `; Later: `.
- Run number: a run that lands an ID takes the lowest open release and the next run number of that release. A feature of a later release that lands early moves to that release, with `(moved from Release <k>)` in its state. `check-governance.sh` refuses a new run number that is not 1 + the highest run number of that release at the base. The order in `releases.md` fixes no version.
- IDs: a new request gets the next free ID. An ID is never used again. The `Feature` and `Req` cells of a row stay as they are. A `Release <n> run <m>` part of a done state stays.
- From: the cell names a reference app, spelled as `docs/provenance.md` spells it, a brief ID such as `brief R12`, or a role with a date such as `user 2026-10-14` or `tester 2026-10-04`. It names no scratch label and no run.
- Role: a source names a role, never a person. It has no name, no handle, and no pronoun for a tester.
- Req: the cell holds the requirement IDs of `brief.md`. A catalog ID keeps the Req of the catalog, also `-`.

| ID | Feature | From | State | Req |
|---|---|---|---|---|
| F01 | Multitrack recording, one track per input, from 2+ devices | Hindenburg PRO, GarageBand, Logic Pro | done, Release 1 run 2 | R3, R4 |
| F02 | Arm, input meter, and record monitor per track | Hindenburg PRO, GarageBand, Logic Pro | done, Release 1 runs 3 and 3b and Release 3 run 1 and Release 7 run 14 (v0.3.4: the record monitor; Release 7 run 14: its small IO buffer); Later: a Show Record Head menu item | R3 |
| F03 | Per-device clock data and track alignment | GarageBand, Logic Pro | done, Release 1 run 2 | R3, R4 |
| F04 | Captured audio survives a crash, unplug, or full disk | Logic Pro | done, Release 1 run 2 | R6 |
| F05 | Record audio from other apps to its own track | Hindenburg PRO | done, Release 2 run 6 | R12 |
| F06 | Call recording preset: local mic and remote app on two tracks | Hindenburg PRO | done, Release 2 run 6 and Release 9 run 8 (run 8: Add Call Tracks turns Input Levels on, so macOS asks before the take; a microphone with only zeros shows No signal; a line after the take names each call track with no sound) | R12 |
| F07 | Punch-in recording | Hindenburg PRO, Logic Pro | done, Release 11 runs 2 and 3 (run 2: record over a range with `dirigible record --until` and `until` of the tool `record`; run 3: Record > Record over Selection, Shift-P; record at the playhead came with run 4a of Release 1) | R7 |
| F08 | Pre-roll, record at the playhead | Hindenburg PRO | done, Release 6 runs 2 and 3 | R7 |
| F09 | Retroactive capture of a take | Logic Pro | Later | - |
| F10 | Transport: play, stop, go to start or end | Hindenburg PRO, GarageBand, Logic Pro | done, Release 1 run 4a and Release 9 run 8 (run 8: Space at the session end plays from the start); Later: Stop when stopped goes to the start, as in Logic | R7 |
| F11 | Select, cut, copy, paste, delete clip | Hindenburg PRO, GarageBand, Logic Pro | done, Release 1 run 4c; Later: progress and cancel for an agent paste with `source` | R7 |
| F12 | Split clip at the playhead or at the selection edges | Hindenburg PRO, GarageBand, Logic Pro | done, Release 1 run 4c | R7 |
| F13 | Move and trim clip | Hindenburg PRO, GarageBand, Logic Pro | done, Release 1 runs 4c and 4d | R7 |
| F14 | Undo and redo | Hindenburg PRO, GarageBand, Logic Pro | done, Release 1 run 1 and Release 10 run 7 (run 7: the Undo and Redo items name the command of most edits) | R7 |
| F15 | Zoom and go to the previous or next clip | Hindenburg PRO | done, Release 1 runs 4a and 4b | R7 |
| F16 | Base keyboard shortcuts: each command has a menu item with a key | Hindenburg PRO | done, Release 1 run 4c | R7 |
| F17 | JKL shuttle | Hindenburg PRO | done, Release 1 run 4a | R7 |
| F18 | Vari-speed playback | Hindenburg PRO | done, Release 3 run 9 (v0.3.9); Later: a typed speed value, as in Hindenburg | R7 |
| F19 | Markers: add, rename, go to | Hindenburg PRO, GarageBand, Logic Pro | done, Release 1 run 4c | R7 |
| F20 | Ripple edit: cut closes the gap, insert pushes later clips | Hindenburg PRO | done, Release 2 run 12 | R7, R10 |
| F21 | Replace, room-tone fill, duplicate | Hindenburg PRO | done, Release 6 run 1 and Release 7 run 11 | R7 |
| F22 | Clipboard with groups (bins) | Hindenburg PRO | done, Release 7 run 6 (bins in the session: the Bins part of the sidebar, Edit > Add to Bin, dirigible bin and the bin MCP tools; a paste near the last track adds tracks, as in Audition); Later: drag to and from a bin | R7, R10 |
| F23 | Favorites: a clipboard shared by all sessions | Hindenburg PRO | done, Release 7 run 7 (one Favorites store for all sessions: the Favorites section of the Bins part of the sidebar, Edit > Add to Favorites, dirigible favorites and the favorites_add tool); Later: favorites_add on a session that the app has open | R10 |
| F24 | Group or link tracks; merge clips | Hindenburg PRO | Later | R7 |
| F25 | Split a stereo clip into two mono clips | Hindenburg PRO | done, Release 4 run 17 | R7 |
| F26 | Silence removal | Logic Pro | done, Release 5 run 4 (Shorten in Tools > Find Silences, `dirigible silence-edit`, and the agent tool `silence_edit`) | R10 |
| F27 | Transcript and text-based editing | Hindenburg PRO | done, Release 5 run 1 and Release 10 run 8 (run 1: the Transcript tab: read, follow, select, and cut by words; the import and the cut by words came in Release 3 run 10, v0.3.10; run 8: paragraphs in a long speech, the color of a found word, and a line with the words of other people that a cut also removes) | R7 |
| F28 | Time stretch | Hindenburg PRO | Later | R7 |
| F30 | Auto level per clip on record and import | Hindenburg PRO | done, Release 2 run 8 | R9 |
| F31 | Clip gain | GarageBand, Logic Pro | done, Release 2 run 11b-1 | R7 |
| F32 | Fade in and fade out | Hindenburg PRO, GarageBand, Logic Pro | done, Release 2 runs 11a and 11b-1 | R7 |
| F33 | Crossfades | Hindenburg PRO, Logic Pro | done, Release 2 runs 11c-1 and 11c-2 | R7 |
| F34 | Ducking music under speech | Hindenburg PRO, Logic Pro | done, Release 4 run 9 (moved from Release 7) | R10 |
| F35 | Noise reduction, one control | Hindenburg PRO | done, Release 4 run 25 (run 19 landed a fixed 12 dB) | R8 |
| F36 | EQ and one-dial compressor per track | Hindenburg PRO, Logic Pro | done, Release 9 runs 1, 2 and 7 (a high-pass and three bands for each track, with the FX button of the track header, `dirigible track eq`, and the tool `track_eq`; run 2: the one-dial compressor, with the Compression slider and the Reduction meter in the FX popover, `dirigible track compressor`, and the tool `track_compressor`; run 7: the FX button on each header, Track > Effects..., one row for each unused effect, and key steps and a reset for each slider) | R7 |
| F37 | Voice Profiler: learned EQ per voice | Hindenburg PRO | done, Release 4 run 31 (voice match to a reference clip or to a range of it); Later: a profile per voice | R10 |
| F38 | Magic Levels: bleed, gain riding, auto duck | Hindenburg PRO | done, Release 4 run 30 (gain riding as Level Over Time; bleed is F42, auto duck is F34) | R10 |
| F39 | Audio Unit plug-ins | Hindenburg PRO, GarageBand, Logic Pro | Later | - |
| F40 | Loudness meter (ITU-R BS.1770, EBU R128) | Hindenburg PRO, Logic Pro | done, Release 2 run 9b | R10 |
| F41 | Mono or stereo per track and for the mix | Hindenburg PRO, GarageBand, Logic Pro | done, Release 1 run 5 | R11, R15 |
| F42 | Remove remote-guest bleed from the local mic track, offline after the recording | Hindenburg PRO | done, Release 9 runs 5 and 7 and Release 9 run 9 (Tools > Reduce Bleed..., `dirigible clip debleed`, and the tool `clip_debleed`; run 7: the sheet says Call track, and the banner says when nothing changed; run 9: Preview also plays Before, and a change of the sound keeps the place in the loop); Later: the reference can be the clean file that the guest recorded, after F74 aligns it | R14 |
| F43 | Headphone check: warn when the output is the built-in speakers during recording | brief R14 | done, Release 2 run 6 | R14 |
| F50 | Export mix to WAV | Hindenburg PRO, GarageBand, Logic Pro | done, Release 1 run 5 | R11 |
| F51 | Export mix to AAC (.m4a) | Hindenburg PRO, GarageBand, Logic Pro | done, Release 1 run 5 | R11 |
| F52 | Export mix to FLAC | Hindenburg PRO | done, Release 1 run 5 | R6, R11 |
| F53 | Export mix to MP3 | Hindenburg PRO, GarageBand, Logic Pro | done, Release 2 run 10 | R11 |
| F54 | Loudness normalization at export | Hindenburg PRO, Logic Pro | done, Release 2 run 9a | R10, R11 |
| F55 | Episode metadata and artwork | Hindenburg PRO, Logic Pro | done, Release 3 run 4 (v0.3.4) | R10 |
| F56 | Chapter markers with title, image, URL | Hindenburg PRO | done, Release 2 run 16 and Release 3 run 5 (v0.3.5) | R10 |
| F57 | Export presets: several targets in one step | Hindenburg PRO, Logic Pro | done, Release 7 run 4 (File > Export with Presets, session presets, dirigible preset and export --preset) | R11 |
| F58 | Upload to podcast hosts | Hindenburg PRO | Later | - |
| F60 | Session XML file and clips folder | GarageBand, Logic Pro | done, Release 1 run 1 | R5, R6 |
| F61 | Import audio files into a track | Hindenburg PRO, GarageBand, Logic Pro | done, Release 2 run 13 | R7 |
| F62 | Autosave and session backups | Logic Pro | done, Release 2 run 14; Later: open a backup as a copy, as in Final Cut Pro | R5 |
| F63 | Session templates | Hindenburg PRO | done, Release 7 run 3 (the Template pop-up of the start window, File > Save as Template, File > Show Templates in Finder, and dirigible create --template) | R10 |
| F64 | User-defined keyboard shortcuts | brief R7 | Later | R7 |
| F65 | UI text in English and Spanish, follows macOS | GarageBand, Logic Pro | done, Release 1 run 3 | R13 |
| F66 | Language preference in the app | brief R13 | done, Release 2 run 15 | R13 |
| F67 | Session interchange (AES31, AAF, FCPXML, Pro Tools) | Hindenburg PRO | Later | R5 |
| F68 | Ripple trim: an edge drag with a modifier ripples the tracks | Final Cut Pro | done, Release 2 run 12 | R7 |
| F69 | Roll and slip trims | Final Cut Pro | done, Release 6 run 6 | R7 |
| F70 | Follow track: in a ripple, its clips move whole and never split | Final Cut Pro | done, Release 6 run 7 | R7 |
| F71 | Connected clips: a clip anchored to a clip on another track | Final Cut Pro | Later | R7 |
| F72 | Track role (dialogue, music, effects) with a color | Final Cut Pro | done, Release 4 run 9 (moved from Release 7) | R10 |
| F73 | Stem export: one file per track or per role, all from the same start | Final Cut Pro | done, Release 7 runs 1 and 2 (the command line, the MCP tool, and File > Export Stems... in the app) | R11 |
| F74 | Sync a clip to another track by its audio waveform | Final Cut Pro | done, Release 6 run 13 and Release 6 run 14 | R7 |
| F75 | Gain envelope per clip; a range gain makes ramps | Final Cut Pro | done, Release 4 runs 7, 8 and 26 (moved from Release 7) | R7 |
| F76 | Session index: a list of clips, markers, and chapters with search | Final Cut Pro | done, Release 6 run 9 and Release 6 run 10 | R7 |
| F77 | Hum removal at 50 or 60 Hz | Final Cut Pro | done, Release 4 run 25 | R8 |
| F78 | Waveform vertical zoom | Final Cut Pro | done, Release 6 run 11 and Release 6 run 12 | R7 |
| F79 | No feature: the catalog skipped this ID | - | Dropped (ID not used) | - |
| F80 | Drag mode: overlap, no overlap, auto crossfade, shuffle | Logic Pro | done, Release 6 run 8 | R7 |
| F81 | Close gaps between the selected clips | Logic Pro | done, Release 6 run 5 | R7 |
| F82 | Snap to clip edges with an alignment guide | GarageBand, Logic Pro | done, Release 3 run 3 (v0.3.4) | R7 |
| F83 | Zoom toggle and zoom history | Logic Pro | done, Release 2 run 2; Later: center the playhead after a zoom, as in Hindenburg Narrator | R1 |
| F84 | Clip inspector with numeric gain and fades | Logic Pro | done, Release 2 run 11b-2 | R7 |
| F85 | Width of the track headers; height of one track | Logic Pro | Later (the height of one track; View > Taller Tracks and Shorter Tracks change the height of all tracks; the header width is done, Release 2 run 1b) | R1 |
| F86 | Help tags that show the key equivalent | Logic Pro | Later (the toolbar items shipped in Release 2 run 1a; the help tags of the track header controls are later) | R1 |
| F87 | Remove unused clip files | GarageBand, Logic Pro | done, Release 3 run 8 (v0.3.8) | R5 |
| F88 | Session alternatives | Logic Pro | Later | R5 |
| F89 | Render a range through an effect | Logic Pro | done, Release 4 run 19 (the clip render; a range cut at the range edges stays Later) | R8, R10 |
| F90 | Lock a track | GarageBand | Later | R7 |
| F91 | Take folders and comps for punch-in | Logic Pro | done, Release 11 run 2 (the session keeps each reading of a passage, and `dirigible reading` and the tools `reading_list`, `reading_use`, and `reading_remove` change the one that plays); Later: take lanes, and a choice of parts from several readings | R7 |
| F92 | Time display format and a large time window | Logic Pro | Later (also: the selection length in the time display, as in Hindenburg, and a click on the time to type a time) | R7 |
| F93 | Customizable toolbar | Logic Pro | done, Release 2 run 1a | R1 |
| F94 | A track volume fader in the track header | Hindenburg PRO | done, Release 3 run 2 (v0.3.4) | R7 |
| F95 | Export one file for each chapter or marker | Adobe Audition, Audacity; user 2026-10-14 | done, Release 5 run 6 (the Files pop-up of File > Export and Export Selection, `dirigible export --split`, and the `split` argument of the agent tool `export`) | R11 |
| F96 | Silence tool with a review list: shorten, mute, or mark each long pause | Adobe Audition, Audacity; user 2026-10-14 | done, Release 5 run 4 (the Silences tab with Shorten, Mute, Mark, and Skip for each row, in one undo step) | R10 |
| F97 | Clip audio type (voice, music, call) that sets the defaults | Adobe Audition; user 2026-10-14 | Later | R10 |
| F98 | Reduce rumble (a high-pass filter) | Adobe Audition; user 2026-10-14 | done, Release 4 run 29 | R8 |
| F99 | Repair clipped peaks (de-clip) | Adobe Audition; user 2026-10-14 | done, Release 4 run 29 | R8 |
| F100 | Soften harsh "s" sounds (de-ess) | soundcraft; user 2026-10-14 | done, Release 4 run 29 (since Release 9 run 4, F175 plays the de-ess live and no new de-ess render is made; the render stays only for a stored de-ess level) | R8 |
| F101 | Fit a music bed to a duration | Adobe Audition; user 2026-10-14 | Later | R7 |
| F102 | Agent tools on files outside the session folder (MCP roots) | soundcraft; user 2026-10-14 | Later | R16 |
| F103 | Match the loudness of files outside a session | Adobe Audition | Later | R9 |
| F104 | Noise gate or expander | Logic Pro, Audacity, soundcraft | done, Release 9 runs 6 and 7 and Release 9 run 9 (a Noise Gate section in the FX popover with Threshold, Range, and Reduction, after the de-ess and with the compressor, in playback, export, and the record monitor; `dirigible track gate` and the tool `track_gate`; run 7: Range has no Details row, and the threshold shows dB; run 9: a bar under Threshold shows the level of the track) | R8 |
| F105 | Click repair | Adobe Audition, Audacity | Later | R8 |
| F106 | Health check of a session and its files | soundcraft | Later | R5 |
| F107 | Markers during a take | Hindenburg PRO; user 2026-10-14 | done, Release 4 run 21 | R7 |
| F108 | A drop of files on an empty session makes one track for each file | Logic Pro; user 2026-10-14 | done, Release 4 run 22 | R7 |
| F109 | A click in an empty lane selects its track | user 2026-10-14 | done, Release 4 run 22 | R7 |
| F110 | Render link: change the amount of a rendered effect later, or restore the original | user 2026-10-14 | done, Release 4 run 23 (Reduce Noise; voice match adds its kind) | R8 |
| F111 | Transcript cut edges at the word edges | Descript, Hindenburg PRO; user 2026-10-14 | done, Release 3 run 10 and Release 5 run 3 (a cut by words lands at the exact word times, as the user chose for now; the measurement is in docs/research/cut-edges.md); Later: the quietest point near the word edge, after tester feedback | R7 |
| F112 | Transcription in the app (whisper.cpp) | Hindenburg PRO; user 2026-10-15 | done, Release 5 runs 2 and 5 (Tools > Transcribe..., `dirigible transcribe`, and the agent tool `transcribe`: whisper.cpp on the CPU, with three models that download on first use; run 5: a model file of the user, checked in a helper process, and a hint when a firewall holds the download) | R7 |
| F113 | More UI languages: Portuguese, German, French, Italian, Dutch | user 2026-10-14 | done, Release 4 run 2 | R13 |
| F114 | An armed app track before a take: a level meter and the permission state | brief R12 | done, Release 4 run 24 | R12 |
| F115 | A taller automatic track height | Hindenburg PRO; tester 2026-10-04 | Dropped (covered by View > Taller Tracks) | R1 |
| F116 | Record (input) gain for each device track | user 2026-10-14 | Later | R3 |
| F117 | The agent log of a session in the app | user 2026-10-14 | Later | R16 |
| F118 | Transcript import of SRT and Podcasting 2.0 JSON | Podcasting 2.0 | done, Release 4 run 11 and Release 10 run 6 (run 11: SRT; run 6: Podcasting 2.0 JSON; the import does not keep the names of the speakers, and the report says so); Later: VTT word time tags | R7 |
| F119 | Transcript speakers: names, and a speaker-to-track map | Descript | done, Release 10 run 3 (File > Export Transcript, `dirigible transcript export`, and the tool `transcript_export`: the transcripts of all tracks in one file, in timeline order, with the track name as the speaker; the names are an option); Later: a speaker-to-track map | R7 |
| F120 | Transcript text corrections, shown cut words, and find | Hindenburg PRO, Descript | done, Release 10 run 5 (find in the Transcript tab, Edit > Correct Words as one undo step with the times kept, `dirigible transcript correct`, and the tool `transcript_correct`); Later: shown cut words | R7 |
| F121 | Transcript export: VTT, SRT, and JSON | Podcasting 2.0, Apple Podcasts, Spotify | done, Release 4 run 11 and Release 10 run 6 (run 11: WebVTT and SRT; run 6: Podcasting 2.0 JSON, with the speaker of each segment) | R10 |
| F122 | Chapters import from chapters.json | Podcasting 2.0 | done, Release 4 run 4 | R10 |
| F123 | Cue point import from recorder files, and the marker number keys | Hindenburg PRO | Later | R7 |
| F124 | A second copy of each take on a second disk | Reaper; tester 2026-10-11 | done, Release 8 runs 2 and 3 (Dirigible > Settings > Second copy sets a folder; each take also goes to a package there, on its own queue, and a fault of that disk stops no take; `dirigible record --second-copy`; Settings shows a folder that is not available, and each fault line and the Quit alert give a next step); Later: a copy off the Mac, a live indicator of the copy, a fill of a session gap from the copy | R6 |
| F125 | Episode metadata in WAV and FLAC, a three-state explicit flag, keywords, and category | Hindenburg PRO | Later | R10 |
| F126 | Fade curves: linear, S-curve, and -3 dB | Final Cut Pro, Logic Pro | Later | R7 |
| F127 | Marquee selection of clips | Logic Pro, Final Cut Pro | done, Release 4 run 27 (moved from Later) | R7 |
| F128 | A short automatic fade at each cut | Hindenburg PRO | Later | R7 |
| F129 | An output device choice for playback | brief R7 | Later | R7 |
| F130 | Snap to a time grid, and snap of a marker drag | Logic Pro, Final Cut Pro; tester 2026-10-04 | done, Release 8 runs 1 and 3 (View > Grid, Shift-G, or the Grid button of the toolbar palette: grid lines in the lanes; a clip edge or a flag snaps to a grid line while Snap is on; a marker or chapter flag drag snaps; Command bypasses snap on the ruler; a clip move, a group move, and a flag drag show the time where they land); Later: Fine Grid | R7 |
| F131 | More export formats and options: AIFF, ALAC, Opus, BWF, 32 kHz, MP3 at 32 and 320 kbit/s | Hindenburg PRO, Logic Pro | Later | R11 |
| F132 | Compact session: FLAC clip files | user 2026-10-05; tester 2026-10-17 | done, Release 7 run 8 (File > Archive Session... and Unarchive Session, dirigible file archive and file unarchive, and the file_archive and file_unarchive tools; an edit, Play, an export, and Record unarchive first); Later: play and export from the FLAC files in place, with a seek table | R6 |
| F133 | Exclusive solo and solo safe | Adobe Audition | Later | R7 |
| F134 | Crossfade shapes: an asymmetric crossfade and a moved pivot | Logic Pro, Hindenburg PRO | Later | R7 |
| F135 | Inspector extras: relative gain, a scrub drag, and a File section | Logic Pro, Final Cut Pro, Hindenburg PRO | Later | R7 |
| F136 | JKL: hold K for fast | Hindenburg PRO | Later | R7 |
| F137 | Move a clip to another track with a key | Hindenburg PRO | Later | R7 |
| F138 | Import extras: paste a Finder file, and promised files from Mail or Music | Hindenburg PRO, Logic Pro | Later | R7 |
| F139 | Double-click and triple-click on a clip or a gap, and a drag of a clip to Finder | Hindenburg PRO | Later | R7 |
| F140 | Recovery extras: salvage a damaged CAF, reveal an unplaced segment, a missing-audio dialog | Reaper, Hindenburg PRO | Later | R6 |
| F141 | Reopen the last session at launch | Logic Pro | Later | R1 |
| F142 | Edit > Insert Silence | Logic Pro | Later | R7 |
| F143 | Keyboard ripple trims (Q and W) | Hindenburg PRO | Later | R7 |
| F144 | Track > Arm Track (Shift-R), and Option-click to arm all tracks | Hindenburg PRO, Pro Tools | Release 11 | R3 |
| F145 | Agent setup for MCP clients other than Claude Code | user 2026-10-12 | Later (Copy Setup Command for Claude Code, Codex, opencode, and any MCP app shipped in Release 3 run 6; other clients are later) | R16 |
| F146 | The take length during a take | Hindenburg PRO | done, Release 10 run 9 (the take banner shows the time of the take since Release 1; run 9 corrects this row) | R1 |
| F147 | Agent tools for peaks, capture place, take finalize, capture add, and file add | brief R16 (decision 0041 parity list) | Later | R16 |
| F148 | A clip mark on a live peak at 0 dBFS during a take | Audacity | Release 11 | R3 |
| F149 | Split a whole stereo track into L and R tracks that replace it | Audacity | Later | R7 |
| F150 | Pan (balance) of a track | Hindenburg PRO, Logic Pro | done, Release 9 runs 3 and 7 (a pan knob in the track header, a constant-power pan for a mono track and a balance for a stereo track, `dirigible track pan`, and the tool `track_pan`; a mono export plays each track at the center; run 7: the knob shows on narrower headers, and at each width in a lane with two lines) | R7 |
| F151 | Import Session: merge the tracks of another Dirigible package into the open session | Hindenburg PRO; user 2026-10-15 | done, Release 7 run 5 (File > Import Session..., dirigible import-session, and the import_session tool); Later: the drift fit of a shared voice (landing 2, after F74 L2) | R7 |
| F152 | The record time and its warning show only under 3 hours | tester 2026-10-15 | done, Release 4 run 1 | R1 |
| F153 | The record-over warning is a chip over the track headers, with a menu to go to the end, show the clip, or turn off record | tester 2026-10-15 | done, Release 4 run 3 | R7 |
| F154 | A join at each cut between two clips, and a neutral playhead with a head on the ruler | tester 2026-10-15 | done, Release 4 run 3 | R7 |
| F155 | A drag on the ruler makes a range, and a click on a clip selects it as a set of clips | tester 2026-10-15 | done, Release 4 run 15 | R7 |
| F156 | A bar with the clip name at the top of each clip | tester 2026-10-15 | done, Release 4 run 16 | R7 |
| F157 | An import shapes its clip in one call: the part of the file, the gain, the fades, and the clip ID | tester 2026-10-16 | done, Release 4 run 4 | R16 |
| F158 | An import of the same audio again reuses the WAV in the session | tester 2026-10-16 | done, Release 4 run 4 | R16 |
| F159 | A compact session read for agents | tester 2026-10-16 | done, Release 4 run 4 | R16 |
| F160 | A text chapter list, one line for each chapter with its time and title | tester 2026-10-16 | done, Release 4 run 4 | R10 |
| F161 | Heal: join touching pieces of one file with no change of sound | tester 2026-10-16, Pro Tools | done, Release 4 run 6 | R7 |
| F162 | Diagnostics: a local journal, a hang watchdog, and Report a Problem | tester 2026-10-15; user 2026-10-16 | done, Release 4 run 5 | R2, R3, R12, R13 |
| F163 | A crossfade at a seamless join with two gains, with the equal-gain curve | tester 2026-10-16, Pro Tools | done, Release 4 run 6 | R7 |
| F164 | Take time map and sync state: map take time to the edited timeline, and tell the agent when an edit breaks the sync with the take | tester 2026-10-16 | done, Release 4 runs 10 and 12 | R7, R16 |
| F165 | Agent reads by time: silences, the nearest pause, and the level and loudness of a range | tester 2026-10-16 | done, Release 4 run 13 | R16, R10 |
| F166 | An export to MP3 or M4A with no episode title warns that the file has no title tag | tester 2026-10-16 | done, Release 4 run 14 and Release 9 run 8 (run 8: the export panel says it before the export) | R11, R13 |
| F167 | Agent transport: play a range, stop, and locate in the running app | tester 2026-10-16 | done, Release 4 run 18 | R16 |
| F168 | Agent batch: many edit calls as one undo step in the app and one save on the files | tester 2026-10-16 | done, Release 4 run 20 | R16 |
| F169 | European Portuguese UI (pt-PT) beside Brazilian Portuguese | user 2026-10-16 | done, Release 4 run 28 | R13 |
| F170 | Remove the raw CAF of a take after its WAV passes the frame, rate, and alignment checks | user 2026-10-17 | done, Release 6 run 4 | R6 |
| F171 | UI texts in the macOS voice, a banner only for a failure or an effect that does not show, and a ui-audit skill with a score | tester 2026-11-24 | done, Release 7 run 9 and Release 10 run 7 (run 7: alerts, banners, and track headers name the track, the file, the app, and the channel) | R13 |
| F172 | Duck Selection: one key (Shift-D) lowers the selected range by the duck depth | Hindenburg PRO | done, Release 7 run 10 | R7 |
| F173 | The record monitor follows the track fader, mute, and solo, also during a take | Logic Pro | done, Release 7 run 12 | R3 |
| F174 | The record monitor plays the voice match of a matched track, also while you drag the Amount slider | Logic Pro | done, Release 7 run 13 | R3 |
| F175 | Live de-ess on the track stage | Hindenburg PRO, Logic Pro | done, Release 9 runs 4 and 7 (a De-ess section in the FX popover with Amount, Frequency, and Reduction, after the EQ and before the compressor, in playback, export, and the record monitor; `dirigible track deess` and the tool `track_deess`; Repair Sound has no de-ess row; run 7: Frequency has no Details row) | R8 |
| F176 | Readable subtitles and a plain-text transcript: the export joins the words into cues and paragraphs | Hindenburg PRO, Descript | done, Release 10 run 1 (File > Export Transcript, `dirigible transcript export`, and the tool `transcript_export`: subtitles of at most 2 lines in SRT and WebVTT, or paragraphs in a .txt file; one subtitle for each word is an option) | R10 |
| F177 | Transcribe all tracks in one job | Hindenburg PRO | done, Release 10 run 4 and Release 10 run 8 (run 4: **All Tracks** in the Transcribe sheet, `dirigible transcribe` with no `--track`, and the tool `transcribe` with no `track`; one undo step for each track; run 8: a banner with the count of tracks that got words) | R7 |
| F178 | Composer and encoder tags, and the episode tags on a finished MP3 | tester 2026-11-02 | done, Release 10 run 2 (a Composer field in the Episode tab; the MP3 and M4A exports write the composer and the encoder; `dirigible episode tag` and the tool `episode_tag`, with a title and a track number for one file) | R10 |
| F179 | A restore point: the user or an agent keeps a state of the session with a name | user 2026-10-18 | Release 11 | R7 |
| F180 | Correct a word in all its places in one undo step | Descript | done, Release 11 run 1 (**Correct All** in the small window of Correct Words, with a list of the places and a box for each one; `dirigible transcript correct --match`, and `match` of the tool `transcript_correct`) | R7 |
