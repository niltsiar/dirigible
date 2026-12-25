# 0039. Track mute and solo: session flags in version 5, one heard rule, a Player crossfade

- Status: accepted
- Date: 2026-10-05
- Accepted: 2026-10-05, after plan gates 1 and 2 of run `2026-10-05-mute-solo`.
- Amended: 2026-10-10. No playback runs during a take, and M and S stay off during a take. The pre-roll run (F08, Release 6) decides playback, M, and S during a take (see 0044).
- Amended: 2026-10-10. The Monitor button of 0044 goes between the arm button and M. M and S hide first: from 328 pt on one line and 230 pt on two lines. The Monitor button shows from 284 pt and 186 pt.
- Amended: 2026-10-11, run `2026-10-11-track-fader` (F94). A track gain change of a track in both sessions also crossfades during play. Line 2 of a two-line row shows the volume fader from 252 pt, when the row shows no live state and no quiet text. The line 1 gates do not change.
- Amended: 2026-10-22, run `2026-10-18-envelope-ducking` (see 0060). The duck detection ignores the mute and solo flags, as Auto Level does: `MixReader` reads a copy of the session with the flags off.
- Amended: 2026-10-23, run `2026-10-23-read-by-time` (see 0062). `silences` and `nearest_pause` also ignore the mute and solo flags, as the duck: a pause search does not change when the user mutes a voice to listen.
- Amended: 2026-11-03, run `2026-10-28-pre-roll` (see 0070). Record with Pre-roll plays the take mix during its take: the session with the clips of the armed tracks cleared from T. M, S, the fader, and edits stay off during a take. Command-R plays nothing during its take.
- Amended: 2026-11-20, run `2026-10-28-stem-export` (see 0078). The stem export follows the flags: `Session.stemPlan` reads `heardTracks(in:)`, so a muted track, and a track that is not soloed while another is, gets no stem, and a warning counts them.
- Amended: 2026-11-28, run `2026-11-28-record-monitor-fader` (see 0044). M, S, the fader, and Track > Mute Track, Solo Track, Raise, Lower, and Reset Track Volume act while a take records. Each is one `Studio.changeMix` edit, and the record monitor follows it. A take start, a finalize, and a settle refuse them. On a row with a live state (a take or a monitor), the fader shows after the meter from 336 pt (`TrackHeaders.faderLiveWidth`), with no fault state and no quiet text.
- Amended: 2026-12-24, run `2026-12-23-ui-polish-release-9` (F150). **Header** has the gates of the other parts of line 1.
- Amends: 0003 (version 5 adds mute and solo), 0016 (an update during play crossfades a mute or solo change), 0019 (the track filter of `MixReader`), 0024 (the `session.xml` version table).

## Context

The tester asks for M and S buttons in each track header, as in Hindenburg PRO (feedback B2.12 and B2.13). Mute and solo change the mix, so they touch the one render path (`MixReader`) of the Player, the export, and `dirigible render` (0016, 0019). The flags can live in the session (saved, on the undo stack, in the CLI) or in the window, as the Arm set does.

Logic Pro, GarageBand, and Audition leave a muted track out of a bounce, and a Hindenburg solo exports only the soloed track. Hindenburg saves `Muted` per track. The sources are in [the mute and solo research](../research/mute-solo.md). `dirigible export` and `render` read only `session.xml`. So a window state makes the app export and the CLI export of one package differ, on state that a reopen loses.

## Decision

- **Fields.** Each track has `isMuted` and `isSoloed`. `Session.setMuted(_:tracks:)` and `setSoloed(_:tracks:)` set a list of tracks; an unknown track throws and changes nothing.
- **Rule.** A track is heard when it is not muted, and no track is soloed or it is soloed. Mute wins over solo. Solos add. `Session.heardTracks(in:)` is the one owner of the rule: it gives the heard tracks of a track set (nil: all), in session order. `Session.unheardCount(in:)` counts the other tracks of the set for the export notes. `MixReader`, the export media check, the lane dim, and the Player crossfade read them.
- **Mix.** The Player, the loudness meter, the export, the export loudness pass, and `dirigible render` follow the flags. Export Selection renders the selected tracks that are heard. When no track is heard, the file is silent. Auto Level ignores the flags (0031). The media check of an export skips the files of unheard tracks; the check with no source (play, open) stays whole-session.
- **Format.** `session.xml` is version 5 when a track is muted or soloed. The `<track>` element gets `muted="true"` and `soloed="true"` only when true (0024 P6). A reader refuses each attribute in a file of version 4 or lower, and a value that is not `true` or `false`.
- **Edit.** A change is an edit: one undo entry and an autosave. It is refused during a take start, a finalize, and a settle. While a take records, the app makes two kinds of edit: a take marker (0018 **Markers**), and M, S, the fader, and the Track volume items. `Studio.changeMix` records each of these as one undo entry before the take entry, as a take marker does. An agent edit stays refused during a take. The CLI has `dirigible track mute` and `track solo`, with `--off`.
- **Play.** During play, the Player crossfades the old mix to the new mix over the first chunk that it schedules after the heard set of the tracks that are in both sessions changes: a mute or solo change, or the removal of the only soloed track. The ramp is linear, in output order, so a reverse play needs no special case. A track add or remove alone steps at the chunk boundary, as before. The change is heard after at most `Player.depth` chunks. The pending crossfade is in the `Feed`, so a dry restart keeps it, and a seek or a stop drops it. The real-time thread does not change.
- **Header.** M and S toggle buttons after the arm button and the Monitor button: mute on is a fixed systemBlue fill, solo on a systemYellow fill, never the accent color. The VoiceOver label names the track. Each row form shows them only from its measured width (`TrackHeaders.muteSoloWidth`, 328 pt, on one line; `TrackHeaders.muteSoloTwoLineWidth`, 230 pt, on two lines), so the route and the lost-device symbol keep their room. `FX` has no gate: each row shows it at each width. The layout text hides first, under 270 pt on one line and 268 pt on two lines. On one line, the pan dial hides under 221 pt, then the follow glyph under 195 pt. `TrackHeaders+Gates.swift` holds each gate. A mouse click with Option sets all tracks. Track > Mute Track (Shift-M) and Solo Track (Shift-S) act on the tracks of the range selection; no range or a clip set beeps (0038).
- **Notes.** The lanes of unheard tracks get a dim layer, with no lane redraw. The lane of an armed track of a take (`<recording>`) is not dimmed, so its live take does not look dead. The export panel shows one non-modal line when a track of the source is not heard, or a silent-file line. `dirigible export` and `render` print one `Warning: ` line on standard error for the same cases.

## Consequences

- A muted or soloed package does not open in a build of version 4 (0024 P3, as for fades).
- M, S, and the fader act during a take (see **Edit**). The record monitor follows them (0044).
- One extra mix render runs for each change during play. A change is heard up to 0.3 s late, plus the output latency.

## Alternatives considered

- Window state: no format change, and it works during a take. The app export and the CLI export then differ, and a reopen loses the mute.
- Mute saved, solo window state: two homes for one rule, and solo still needs `--track` in the CLI to match an app export.
- A node restart at the heard frame on each change: the change is heard at once, but the stop and the play make a gap.
- A per-track ramp in `MixReader`: it works in the range order of `MixReader`, so a reverse play needs a flipped ramp, and the overlap of the interpolation span runs the ramp twice at a boundary.
