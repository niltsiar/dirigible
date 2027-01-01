# 0090. Passages and readings: a range that was recorded again keeps each reading in session.xml

- Status: accepted
- Date: 2026-12-31
- Feature: F07, F91 (R7).
- Amends: 0011 and 0041 (the `reading` commands and tools), 0046 (the live calls), 0004 and 0021 (a take over a range and its placement keep the audio that they replace), 0003 (`<passages>`, and `passage` and `at` on `<clip>`), 0024 (version 30), 0036 (a roll moves a position, a heal needs links that join, and the edge of a recorded range), 0037 (a change of a length, a ripple changes the length of a passage, and a shuffle does not), 0043 (a save that loses a reading keeps a backup), 0053 (a split clip has no link), 0060 (a clip of a reading finds its ride list by value), 0047 and 0071 (a clip of a reading uses its file), 0079 (a new episode has no passage).

## Context

A user records a sentence again over a range of a track. The session must keep the old reading, so that the user can go back to it after the undo history is gone.

An older build skips an element that it does not know, and its next save deletes that element (0024 P7). So the format needs a version of its own before a take can write it.

## Decision

**Words.**

| Word | Meaning |
|---|---|
| Passage | A range of one track that was recorded more than once. `Session.passages` holds the passages in file order |
| Reading | One recording of a passage: a number that counts from 1, a length, and a list of clips |
| Link | The passage of a clip on the timeline, and the position of the clip in it (`Clip.link`) |
| Position | The frame of the passage where the clip starts. It is negative after a trim to the outside |
| Unplaced frames | The frames at each end of the reading that plays that the last swap did not place, because a neighbor covered them (`Passage.unplacedAtStart` and `unplacedAtEnd`) |

**Format.** `<passages>` comes after `<bins>` and before `<recording>`:

```xml
<passages>
  <passage id="take-4-1" layout="mono" playing="2">
    <reading number="1" length="192000"><clip .../></reading>
    <reading number="2" length="192000"><clip .../></reading>
  </passage>
</passages>
```

- `layout` is the layout of the track. `playing` is the number of the reading that plays.
- The list holds each reading, also the one that plays.
- The `start` of a clip in a reading counts from the start of the passage. `length` also holds the silence at the edges.
- A `<clip>` of a track that is a part of the passage has `passage="take-4-1" at="0"`. `at` is the position. One value, `PassageLink`, holds both, so no clip in memory has one without the other.
- A clip of a reading can have the ID of a clip of a track. So it names its list of `<rides>` (0060) by the value of its ride, as a clip of a bin does. The lists of the readings come after those of the bins.
- `<passage>` has `unplacedStart` and `unplacedEnd` with the counts of the unplaced frames. A count of 0 has no attribute, and the reader takes an absent one as 0. A new passage has two counts of 0.
- The present length of a passage is not in the file. The clips on the timeline give it. The `length` of the reading that plays tells only how far the range goes after its last clip.

**Version.** `session.xml` is version 30 (`passageSessionVersion`) with a passage or with a link. A session with neither writes no element and no attribute, and keeps its version (0024 P6). The reader refuses `<passages>` and `passage` in a lower version. When this format is on `main`, each change of it takes a new version number, also when no file has a passage: a tester can have that build.

**Refusals.** `Passage` has one initializer, and it checks the passage against the pool. The reader and each edit that stores a reading call it, so no edit can write a passage that the reader refuses. It refuses:

- A passage ID or a clip ID with a character that the text rule of 0003 refuses.
- A clip that a track with `layout` could not hold, a clip with a link, and two clips of one reading with one ID.
- A reading with no clip, or with a length that is not in 1...2^40. Clips that overlap, that are not in start order, or that end after the reading.
- A crossfade with no partner in the reading: one at an edge of the reading, or one where the clip that touches it does not have the same length of crossfade.
- A reading number that is not in 1...999,999,999, two readings with one number, and a `playing` that names no reading.
- A count of unplaced frames that is not in 0...2^40, and two counts whose sum is not less than the `length` of the reading that plays.

The reader refuses what needs the whole file: a second `<passages>`, two passages with one ID, one of `passage` and `at` alone, an `at` outside ±2^40, and a link to an unknown passage or to one with another layout than the track. A clip of a bin cannot have a link.

**Clip IDs.** `Session.clipIDs` holds the IDs of the clips of the tracks. `takenClipIDs` adds those of the readings, and each edit that makes a clip ID starts from it. So a new clip never gets the ID of a clip that a swap can bring back. The name of a new clip file and the number of a new take avoid these IDs too, because each one becomes a clip ID. A level edit of a clip that is only in a reading throws `.unknownClip`.

**The link in an edit.** The start of a clip minus its position is the frame where its passage starts. So each edit keeps, moves, or drops the link:

| Edit | Link |
|---|---|
| Cut, split, overwrite, trim, and roll that move the start of a clip | The position moves by the same frames |
| Ripple trim of the start | The clip start stays. The position moves with the file offset when the passage has a part on another track. Else the ripple measures it (**A ripple**) |
| Ripple delete, ripple insert, and ripple trim | Each clip of the passage gets its place in it as its position (**A ripple**) |
| Slip, effect, Restore Original, drag, shuffle, nudge, and Close Gaps | The position stays |
| Drift correction | The position moves at each cut, and stays when a piece moves by its lag |
| Heal | It joins two clips with no link, or two clips of one passage when the right position is the left position plus the length of the left clip. The healed clip keeps the left link |
| Copy, Cut to the clipboard, paste, duplicate, fill, a bin item, and an import from another session | The new clip has no link. An excerpt drops it, because a copy is no part of the passage and the other session does not have the passage |
| Split Stereo | The mono clips have no link |

**Files.** The file of a reading can be the only copy of a recording, so a clip of a reading uses its file as a clip of a track does:

- `Session.filesInUse` holds the files of the readings and the files that they come from. So `Session.removeFile` refuses them, and Remove Unused Files (0047) keeps them, also when only an undo entry or a backup has the reading.
- The raw cleanup (0071) reads the capture of a reading as placed. The CAF goes only after its WAV passes the gate.
- A new episode from a template (0079) has no passage, no link, and no file that only a reading uses.

**The range.** `Session.passageRange(_:on:)` gives the place of a passage on one track from its linked clips. It reads no file, so an effect or a drift correction cannot break it.

- The start is the start of the first clip minus its position. The end is the start of the last clip plus the `length` of the reading that plays, minus the position of that clip. So a trim, a slip, and silence at an edge do not change the range.
- A position gives an edge only when the first clip has the lowest position, or the last clip the highest one. Else the parts are in another order, and the clip edge is the range edge.
- The range holds each linked clip. A roll or a trim to the outside makes it longer.
- A neighbor is the clip before the first linked clip or the one after the last. It covers the frames of the range that it holds or that are past it. The frames before frame 0 are covered too. The visible range is the part that is not covered.
- An unplaced frame counts only while no linked clip holds it. At the start, the count is at most the lowest position. At the end, it is at most the `length` of the reading that plays minus the highest end of a clip in the passage. So a clip that a trim makes longer over these frames holds them.
- When the clip edge is the range edge, because the parts are in another order, the unplaced frames at that end come before or after the clip and make the range longer.
- The present length is the length of the full range, with the covered frames. It can differ from the `length` in the list after a drag, a nudge, Close Gaps, a drift correction, or an edge that moved to the outside. So no code can use the one for the other.

`Session.swapRange(of:)` gives the range for a swap of readings. It refuses a passage with no clip, one with parts on two tracks, and one with a foreign clip in the visible range. A neighbor over an end is no reason to refuse. `passageRange` measures the parts on each track also when a swap is refused.

**The swap.** `Session.useReading(_:of:)` plays another reading of a passage in place of the one that plays. A second swap gives the first audio back, also after edits between the two.

1. The list gets the reading that plays, as it is on the timeline now, with the present length as its `length`. Its clips lose the link and a crossfade at an edge of the reading.
2. The clips of the passage leave the track, and the clips of the other reading come in from the start of the full range. Each one gets a link, with its start in the reading as its position.
3. When the lengths differ, the later audio of all tracks moves by the length of the other reading minus the present length. The change is at the end of the visible range (0037), so the markers and the chapters follow the ripple rules.
4. Each edge with a join gets the automatic crossfade (0036).

- **Covered frames.** They stay covered: the other reading loses the same frames at each end. The covered part of the reading that plays is in no clip of the timeline, so the list keeps it from before. When the neighbor goes, a swap and a swap back bring the part back as a clip of its own.
- **Unplaced frames.** The swap stores the covered frames at each end as the new counts of the passage. When the neighbor goes, these frames are silent and no clip has them, so the next swap takes them from the list too. Each frame of a reading is on the timeline or in the list, unless an edit of the user cut it. Only a swap, a ripple, and a take write the counts.
- **Level of a part from the list.** It gets the gain, the envelope, and the ride of the linked clip beside it when both play one file. When an effect gave that clip another file, the part keeps its file and gets the gain without the added gain of the effect (0057). When the two files come from different recordings, it keeps its level. A drift-corrected file counts as another recording.
- **Clip IDs.** A stored clip whose ID a clip of a track has gets a new one, "<id>@<frame>".
- **The edges.** The list has no crossfade at an edge, so a swap back does not bring back a crossfade with another length, or a hard cut. An edge with a fade keeps the fade. The automatic crossfade is shorter, or 0, when the fade at the other edge of one of the two clips leaves less room, so a swap changes no fade.
- **A use of the reading that plays.** The reading comes in as it is now, with its present length, so no audio moves. Its unplaced frames go to the timeline where no neighbor covers them now. A frame that a trim cut stays cut. With no such frame, nothing changes.

**Keep the time.** `useReading(_:of:keepingTime: true)` moves no audio, no marker, and no other passage on any track. So it is the swap for a passage with another voice or a point in its range.

- The other reading starts at the start of the full range, and it plays up to the next clip of the track. A shorter reading leaves silence there.
- The unplaced frames at the start are the covered ones. At the end, they are the frames of the new reading that go past the start of the next clip. The covered frames of the old reading are for another length, so they do not give that count.
- The list gets the reading that plays as in the normal swap, and each edge with a join gets its crossfade.
- The user goes back with the same form. A normal swap moves the later audio by the difference of the two lengths, also when the swap before it kept the time.

`SessionError.readingRefused` gives the reason of a refusal, and a refused swap changes nothing. A swap is refused when:

- The passage does not have the reading.
- `swapRange(of:)` refuses the passage, for parts on two tracks or for a foreign clip inside.
- The other reading has no audio in the frames that are not covered.
- Audio moves, so the swap does not keep the time and the lengths differ, and another voice is in the visible range: a clip of another track, or the visible range of a passage of another track, also where it is silent. The ripple would cut it. A follow track is no other voice (0073). `Session.otherVoice(in:besides:)` is the rule.
- Audio moves, and a point is in the last frames of the visible range. A point is a marker, or the start of a clip on a follow track other than the track of the swap. A shorter reading puts each point of the removed frames on one frame, and the swap back then moves it to the end of the range. So these frames are the removed ones, and the unplaced frames at the end, where the swap before removed its frames. The first one of them counts too.

`Session.removeReading(_:of:)` removes a reading that does not play, and its files stay in the pool. The counts of the unplaced frames stay. When only the reading that plays is left, the passage goes, and its clips stay with no link. But it stays with this one reading while the list has audio of it that no clip plays, because no other place has it.

**Commands.** `dirigible reading list`, `use`, and `remove`, and the tools `reading_list`, `reading_use`, and `reading_remove` are the way back to an old reading (0011, 0041). `ReadingWork` owns their text.

- The help says what a passage and a reading are, because no other text of the program does.
- A use says which reading plays, how far the later audio moved or that none moved, and how much of the reading a clip at each end covers.
- A use is a ripple (0037) only when it moves audio: then a split take refuses it, and a use that moves none runs.
- The refusals for another voice and for a point name `--keep-time` and `keep_time`. A normal swap does not change to the other form on its own, because the two leave another session.
- A removal leaves the file of the reading in the package. Remove Unused Files (0047) lists it when no clip, reading, or backup uses it, and the save of the removal can make a backup that uses it.

**Record over Selection.** `SessionWindow.recordSelection()` starts a fixed take over the selection, with the pre-roll of the app preference. `Selection.recordScope(in:armed:)` gives the range and the tracks. The range of selected clips is the span of those on the tracks that record, so a longer music clip with no input does not make the take longer. The tracks that the user named with a word, a clip, a lane, or a header record, armed or not, and the arm state does not change (0017, `Marks.records`). A track with no input does not record. For words, each track needs one, else an alert names the tracks with none: a take with only one of two persons would surprise the other one. When the user named no track, the armed tracks record, or the only track with an input.

The command saves the typed texts first, then reads the selection and the revision of the session. It compares both again after the microphone prompt. After a change, no take starts, and an alert asks for a second press: a take on another range would replace audio that the user did not select.

When the take lands, a selection of words or of clips becomes the range of the take on the tracks that recorded. So a second press records the same range. That selection cannot stay: its words or its clips are gone, and a range with no words has no pause at its end. Another range stays as it is, and the next press reads the armed tracks again. A take of fixed length moves no audio, so an Undo and a Redo change no selection. A retry in the same window counts as a landing. A take with no clip changes nothing, and a selection that the user made during the take stays.

**A ripple.** A ripple edit (0037) changes the length of a passage, and a neighbor only covers it. So the frames of the ripple leave the reading that plays, or come into it, in the list and on the timeline. The other readings stay whole, and a swap moves the later audio by the difference. `Session.settlePassages` is the rule. It runs one time for each track that a ripple cuts: in the ripple delete, in the ripple insert, and on the own track of a ripple trim.

- A removed frame counts when it is in the visible range. Under a neighbor it counts only when the last swap placed it, because the user never heard an unplaced frame there. The part that only the list has loses each frame that counts, and the counts of the unplaced frames get smaller. The unplaced frames under a neighbor stay in the list next to their clip, and the audio that comes to their place covers them.
- An insert counts when it is between the start and the end of the visible range. An insert at one of the two, or at a covered frame, only moves or covers the passage. The frames that a ripple trim adds to a clip of the passage count at an edge too. An insert inside the unplaced frames adds its silence to them, at the outer end of the range. So the listed audio stays next to its clip.
- A ripple trim can pull a clip out over frames that the list has at that end. The listed parts that go on into the clip in the same root file stay next to its audio, and they lose the frames that the clip plays now. The space that this opens at their outer side is silent, and the counts of the unplaced frames include it. They also include each of these listed parts that no neighbor covers after the trim. The first part that does not go on into the clip, and each part outside it, stay at their distance from that end. Frames that the clip plays over another part of the passage move nothing. The place in the reading decides, and not a search for equal audio, because a reading can have the same audio two times (a loop, a copied word).
- When a frame counts, the list gets the reading that plays as it is after the ripple, with the new length. Each linked clip gets its place as its position. A part that was moved before then keeps the place that it has.
- Several ranges in one ripple delete change the passage one time.
- These passages do not change: one on a follow track that the edit does not name (0073), because no clip of it is cut; one with parts on two tracks; one with no clip left, because it goes at the end of the edit.
- A shuffle is a move that is made of two ripples. So `shuffleClose` and `shuffleDrop` give the passage of the moved clip to `keeping`: its readings, its length in the list, and its positions stay. Each other passage of the two tracks follows the ripples. Between the two ripples, a passage of one clip has no clip, and it stays in the session.
- The finalize of a take of free length gives each passage to `keeping`, because **A take** writes the passages that the range joins. Each other one only moves. A passage that the range joins on a track with no new reading is not in `keeping`.
- A swap gives each passage of the session to `keeping`. The track of the swap moves as one piece, and on the other tracks no clip is cut. So each other passage keeps its length, also one whose silent end is in the range behind a clip.

**A take.** The finalize of a take over a range (0004 **Timing**) keeps the audio that it replaces on each armed track. `Session.storeReading` is the rule. It reads the session before the take and the session with the clips of the take.

- **The range.** It starts as the range that the take replaced: to the end of the take when a take of fixed length stops early. A run is a row of the clips of one passage with no other clip between them. It goes from its first clip to its last one. At the two ends of the passage it goes to the end of the visible range. A run that shares a frame with the range joins, and the range grows to that run. This repeats until no more run joins. A run that only touches the range stays. So a take links no clip and stores no audio outside its range and the runs that it reaches.
- **A far part.** A run of a joined passage that does not join loses its link, and its audio stays on the timeline. The same holds for the unplaced frames at that end: they are in no reading of the passage.
- **The join.** The passage whose first joined clip has the lowest start is the earliest. It keeps its ID and its numbers. To each number of a later passage, add the sum of the highest numbers of the passages before it. The later passages go from the list.
- **The replaced reading.** It is the audio that played in the range before the take. It also has the unplaced frames that no neighbor covers now, from the list and at their places. Two passages can have unplaced frames in one gap: the frames of the earlier one stay. The number of this reading is the one that played in the earliest passage, or 1 with no passage. The number that played in a later passage has no reading, so the list can have a hole.
- **The older readings.** Each one grows to the range with the audio that played before and after the joined runs of its own passage. A reading loses the frames that a neighbor covers at an end of the passage, because the neighbor is in no reading of the passage. At a run with no end of the passage, it loses no frame. With no other audio, it stays whole.
- **The new reading.** It is the audio in the range after the take, longer or shorter by the move of a free take. It plays, and its number is one more than the sum of the highest number of each joined passage, or 2 with none. It has no unplaced frames.
- **The links.** The clips are cut at the two ends of the range. Each clip between them gets the link, with its place in the range as its position. Each other clip of a joined passage loses its link, also on another track.
- **The ID.** A new passage gets "take-<take>-<arm>", or the first free one of "take-<take>-<arm>-2", and so on. So a second finalize of one take gives the same session.
- **Points.** A free take moves the points from the end of its range on, and puts each point of the frames that go on one frame. A swap back moves only the points from the end of the joined range on. So a take has a fixed length when a point is between the two, or in the frames that go. This is the refusal of a swap for a point (`Session.pointToLose(inTakeOver:movedBy:on:)`).
- The old audio under a hole between two segments, and under the silence of a free take, is in the replaced reading. A take over silence makes no passage.
- A passage with parts on two armed tracks goes with the first one. The other track gets a passage of its own.
- A placement at the recorded time of a take over a range (0021) is a take too. So a segment that the finalize left out joins the passage of its take.

**The playhead after a take.** After a take over a range, the playhead goes to the start of the range, so the user can play the new take or record it again. A take with no range puts it at the end of its clips (0016).

**A reading that the session cannot keep.** The take always gets to the timeline. `Passage` can refuse the new reading, for example when its number is too high. Then the finalize joins the take one more time, with no new reading on that track. The clips of the take have no link there. Each passage keeps its older readings and its clips outside the take, and a passage with no clip left goes. The ripple of a free take changes these passages (**A ripple**). When the save throws `.wouldNotReadBack`, the finalize and the placement do the same for each new reading, and save again. Each other fault of the save keeps the take pending, or the segment unplaced. `RangeReport.losesReading` is true for each of these tracks (`Studio.rangeReports`).

A recovery and a command have no Undo. So each save that loses a reading first keeps a backup of the present `session.xml`, due or not (0043, **Lost reading**). Each older reading is then in the session or in that backup. When the backup fails, the save is refused, and the take stays pending.

**A passage with no clip.** No command can put its readings on the timeline, so a passage goes when no clip of a track names it. One Undo brings back the clip and the passage. Cut and Paste of a whole passage removes its readings, because the new clips have no link. `Session.withoutEmptyPassages` is the rule. The file and the session in memory lose the passage together, because each of these applies it:

- The reader, at its end. A file with such a passage opens without it, and the next edit adds no Undo step for it.
- `History.edit` and `History.amend`, after the edit.
- `Session.checkedData()`, so each write of `session.xml`. The read-back must equal the session without the passage.
- The finalize of a take and the placement of a segment, before the write. They return the session that they wrote, and `History.init` does not apply the rule.

## Consequences

- A build whose newest version is 29 refuses a session with a passage, and does not change it (0024 P3 and P4).

## Alternatives considered

- **A `ClipLane` in a reading.** Rejected: the lane sorts its clips, so it cannot refuse a file with clips out of order. `Passage` makes a lane only to check the crossfades (0036).
- **The ID of the passage alone as the link.** Rejected: a slip changes the file offset of a clip and not its place, so the offsets do not give the start of the passage. The position does.
- **A `didSet` on the tracks that removes the passage.** Rejected: a move takes the clip out of a track and puts it in again, so the passage would go between the two steps.
- **The clip edges as the range.** Rejected: after a trim of one frame, a swap would move the later audio by that frame.
- **A ripple as a neighbor.** Rejected: after a ripple trim of one breath at an end, the old reading would lose the same frames for good, because no clip is there to remove.
- **The present length as a field.** Rejected: a drag, a nudge, a trim, and a drift correction change the range on the timeline, so each of them would have to write the field too.
