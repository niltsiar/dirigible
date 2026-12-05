# Snap to a time grid and snap of a marker drag (F130)

Date: 2026-12-05

This file answers seven questions for feature F130. It does not repeat `docs/research/snap.md` (snap targets, toggle keys, Command bypass, distance, haptics) or `docs/research/mouse-edits.md` sections 5 and 7. It cites them.

Grades: **P** is a primary source (vendor page, vendor manual, vendor source code, vendor video, app bundle). **S** is a secondary source. **U** is a user post. **O** is our observation of a vendor video frame or of a source file. A sentence that starts with "Inference:" is our reading. "Unconfirmed" means that no source answers.

Method. We read the vendor pages as raw HTML. We measured the grid line spacing on frames of the vendor videos with `ffmpeg` and a pixel scan. We read the Audacity master (commit 8af70f7, 2026-12-04) and the Ardour master as source files. We copied no code. We ran no build, no Swift command, and no app. The Audacity source is GPL. We read it for ideas only.

## 1. Hindenburg PRO 2 and Journalist: View > Grid

What the grid shows.

- The menu has "View > Grid > Enabled" and "View > Grid > Fine Grid". The vendor text is "View a Grid on the Timeline" and "View a Fine Grid on the workspace" [HGP] [HSC] (P). The vendor video text is "Align regions to the timeline accurately with the fine grid" [HV-FG] (P). The video captions say "The Grid Makes Aligning Regions to the Timeline Easier" [HV-G] and "The Fine Grid Makes Aligning Regions to the Timeline Very Precise" [HV-FG] (P).
- Neither command has a key. Both show "View / Grid / ..." as the path for Apple and for Windows [HSC] [HV-FG] (P).
- The grid is a set of faint vertical hairlines across all lanes. The lines pass behind the regions and the playhead. The line is a little darker than the lane color. [HV-G] [HV-FG] [HV-SN] (O, frames at 1280 by 720).
- Fine Grid is grey (not selectable) while Enabled is off. [HV-G] (O, menu frame). Inference: Fine Grid is a modifier of Enabled.
- The grid does not follow the ruler label step with a fixed ratio. Measured on the frames (O):
  - Video [HV-G], Enabled only: ruler labels every 10 s at 42.4 px, so 4.24 px/s. Grid lines every 127 px, so 30 s.
  - Video [HV-FG], Enabled only: ruler labels every 2 s at 45 px, so 22.5 px/s. Grid lines every 22.5 px, so 1 s.
  - Video [HV-FG], after Fine Grid: lines every 11.25 px, so 0.5 s. The fine step is half the plain step at that zoom.
  - Video [HV-SN] (Fine Grid state not shown): ruler labels every 10 s at 33.3 px, so 3.33 px/s. Lines every 16.7 px, so 5 s.
- So the grid step changes with the zoom (1 s, 5 s, and 30 s were seen). The rule that picks the step is unconfirmed. Three data points are not enough, and they are not monotonic.
- The video shows no drag of a region with the grid on. No page says what the grid snaps. The vendor phrase "Align regions to the timeline" is the only statement [HV-FG] (P).

What Hindenburg snaps.

- Region move, region trim, selection, playhead, and marker drag to the grid: unconfirmed. The Pro guide page has no entry for "snap" other than Snap Regions [HGP] (P, page text search on 2026-12-05). The 1.21 Journalist guide has no "snap" text for a drag. Its only "Grid" text is a menu row "Grid View/Grid" [HJ] (P, full text).
- The 54 release notes of the Hindenburg series have no line with "grid" or "snap" [HRN] (P, text search on 2026-12-05).
- Snap Regions is a key command. The vendor video overlay shows "Shift + cmd + arrow" for Apple and "Shift + cmd + arrow" for Windows. The video moves the region to the nearest event, which is the edge of another region. [HV-SN] (P, O). The shortcut page lists "shift + ctrl + right arrow (left arrow)" [HSC] (P). The video answers the open point of `snap.md` section 3: on Mac the keys are Shift-Command-Arrow.
- The shortcut page says "Navigate - Next / Previous Event": "Jump to the next event. This could be the next splice or marker" [HSC] (P). So Hindenburg calls splices and markers "events".

Marker drag in Hindenburg.

- The shortcut page lists markers: set new (Ctrl Enter), rename, delete, goto, and the Markers view "where you can see, rename and move to marker point" [HSC] (P). It lists no marker drag.
- The sentence "You can drag the marker if you need to re-position it in the timeline" stays unconfirmed (see `mouse-edits.md` section 7). No Hindenburg vendor source shows a marker drag, and no source says that a marker drag snaps (unconfirmed).
- The in and out points drag on the ruler [V-drag] (P, in `docs/research/timeline-view.md`). No source says that they snap.

## 2. Logic Pro

Grid values.

- The Snap pop-up has Smart, Bar, Beat, Division, Ticks, Frames, Quarter Frames, Samples, and Off [LSN] (P). "Frames: Edit operations snap to the nearest SMPTE frame." "Samples: Edit operations snap to the nearest sample." [LSN] (P). The list has no seconds value and no millisecond value (P, full list).
- The time ruler case. A project without the musical grid has a primary ruler in time ("minutes and seconds") [LRU2] [LGP] (P). Apple names spoken word as the case for it: "you don't need a musical grid in the primary ruler for non-musical projects (for example, spoken word)" [LGP] (P). The default nudge value of the time setting is "1 frame" [LGP] (P).
- "When Smart Snap is chosen from the Snap pop-up menu, the units shown in the ruler reflect the value set in the Tracks area grid" [LRU2] (P). Smart depends on "the current ruler division value and the zoom level" [LSN] (P).
- Which Snap values a time-ruler project offers, and what Smart gives on a time ruler: unconfirmed. No page lists them.
- The zoom limits. When zoomed far out, "the Snap pop-up menu is temporarily dimmed, and Smart snap is used instead". When zoomed far in, "normal mouse movements move items by larger grid units. To use the chosen Snap value, either zoom out or press and hold Control" [LSN] (P).

Which drags snap.

- "Moving and resizing regions", "Moving the playhead", "Adjusting the cycle region", "Dragging loops to the Tracks area", and "Moving automation points" [LSN] (P).
- Marker move. "In the Marker track: Drag the marker left or right to a new position." "In the ruler when the Marker track is hidden: Command-drag a marker left or right to a new position." "When you move a marker in the Marker track or ruler, the increments by which the markers move depend on the Snap pop-up menu setting. Watch the help tag for precise feedback on movements." [LMK] (P). So the marker drag snaps to the grid, and it shows a help tag.
- A marker edge trim in the Marker track uses a Trim pointer [LMK] (P). The snap of that trim: unconfirmed.

Modifiers.

- Control while dragging: the division value sets the grid. At high zoom the grid scales by a factor from the division. Control-Shift: the grid switches to ticks (zoomed out) or to samples (zoomed in). "Using Control-Shift breaks the 1:1 relationship between the pointer and region" [LSN] (P).
- Both modifiers make the grid finer. No Logic page gives a bypass of snap for one drag (see `snap.md` section 2).

Grid lines in the tracks area.

- "You can show the grid in the Tracks area to help you visualize the positions of items in the Tracks area relative to the Snap value." The command is "View > Grid Lines" in the Tracks area menu bar [LSN] (P).
- Tracks View settings have a "Grid Lines" group. "Placement pop-up menu: Choose Foreground to have the vertical grid lines appear on top of regions, or choose Background to have regions cover the grid lines." The group has a color check box, a visibility slider and a black or white box for the horizontal and the vertical lines [LTS] (P).
- Alignment guides. "Alignment guides appear when the edges of a region you are moving align with another region in the timeline ... briefly appear" [LAG] (P). Snap menu > Alignment Guides turns them on or off.

## 3. Final Cut Pro

- Marker drag. "Move a marker within a clip: Drag it left or right. Note: You can only drag a marker within a clip. To move a marker to another clip, see Copy and paste markers." [FMK] (P). Other ways: Control-Comma and Control-Period nudge one frame [FMK] (P). A marker moves to another clip with Cut and Paste at the playhead or the skimmer [FMK] (P).
- Snap of the marker drag: unconfirmed. The snap page lists markers as snap targets, not as the dragged item [FS] (P, in `snap.md`).
- Time grid. No min:sec grid exists. The only grid is the beat grid of music clips. "Beat Detection ... displays a beat grid". "When snapping is turned on, edit points snap to grid lines and markers." The grid has song parts (thick green lines), bars (thin green lines), and beats (dashed green lines). "Depending on how much you zoom in or out in the timeline, Final Cut Pro displays different types of grid lines" [FBT] (P). View > Beat Detection Grid (key 0) shows it. "If snapping is turned off, ... the grid remains visible and can be used as a guide" [FBT] (P). The bundle names the commands "ToggleBeatGrid": "Turn beat detection grid on or off" [FCS2] (P).
- Inference: the grid of Final Cut Pro is visible without being a snap target. Snap and grid are two toggles.

## 4. Audacity (source read for ideas only)

Grid units and modes.

- Units, in `au3/libraries/au3-snapping/details/TimeSnapFunctions.cpp` and `FrameSnapFunctions.cpp` (P): Seconds (x1), Deciseconds (x10), Centiseconds (x100), Milliseconds (x1000), Samples (project rate), Film frames 24 fps, NTSC 29.97 fps, NTSC 30 fps, PAL 25 fps, CDDA 75 fps. `BeatsSnapFunctions.cpp` adds Bar, 1/2 to 1/128, and triplets (P). The default is `bar_1_8` (`SnapUtils.cpp`, `SnapToSetting`) (P).
- The function is `SnapWithMultiplier` in `SnapUtils.cpp`. Nearest uses `std::round(value * multiplier) / multiplier`. Prior uses `std::floor(...)`. (P). `SnapMode` has OFF, NEAREST, and PRIOR (`SnapModeSetting`, `ProjectSnap::SnapTime`) (P). The manual says "Snapping is 'off' by default" [AMS] (P).
- The unit is fixed. It does not change with the zoom. `SnapTime` takes the time and the project only, with no zoom argument (`ProjectSnap.cpp`) (P, O).

Which drags snap (Audacity 3.x code in `au3/src`).

- Clip move: `tracks/ui/TimeShiftHandle.cpp`, `AdjustToSnap` (P). Both clip edges are tested. Only one may snap. The edge nearer to the click wins (`mSnapPreferRightEdge`). The manual says the same: "Dragging a clip will also snap to the chosen snap format. The left edge of the clip snaps if your hand-cursor ... is in the half of the clip-handle drag-bar" [AMS] (P).
- Clip trim: `WaveClipAdjustBorderHandle.cpp`, `SnapManager` built in the constructor (P).
- Selection drag: `SelectHandle.cpp` line 426 (`SnapManager`, with the play region ends as extra points) (P). The manual: "Dragging a selection always snaps both selection edges to the nearest whole second" [AMS] (P).
- Playhead and quick-play on the ruler: `AdornedRulerPanel::HandleSnapping` (P). The indicator is "Yellow snap guideline" at `AdornedRulerPanel.cpp` line 675 (P).
- Label drag. Audacity 3.x: no `SnapManager` use in a label handle (O, `rg` over `au3/src` lists five files, none for labels). Audacity 4 (master `src/projectscene`): label move and label stretch call `applySnapToTime` or `applySnapToItem` (`tracklabelslistmodel.cpp` lines 460 and 500) (P). These are labels in a label track, not ruler flags.

Snap to the grid or to an object (distance).

- Audacity 3.x. Pixel tolerance is 4 (`Snap.h`, `kPixelTolerance`). With a grid on, `SnapManager::CondListAdd` keeps an object point only if it lies exactly on the grid (`ProjectSnap::Get(*mProject).SnapTime(t).time == t`). With no grid, every object point is a candidate. In `SnapManager::Snap`, "Since mSnapPoints only contains points on the grid, we're done" (`Snap.cpp` lines 120 to 130 and 253 to 285) (P). When no object point is near, the time snaps to the grid. Inference: with a grid on, the grid wins. An object edge wins only when it is on a grid line.
- Audacity 4. `TimelineContext::positionToTime` (`timelinecontext.cpp` lines 795 to 812): if snap is on, `applySnapToTime`; else `applySnapToItem` (P). `applySnapToItem` returns early when snap is on. `SNAP_TO_CLIP_TOLERANCE_PX = 4` (line 27). The two modes are exclusive. Without a grid, items still snap within 4 px. Clip move (`trackitemsmovecontroller.cpp` line 273) uses the same split (P).

Grid lines.

- Audacity 3.x: we found no grid line drawing in the track area (O, we read the snap files only; the manual is silent). It draws a yellow guide line at the snapped edge during a clip move (`TrackArt::DrawSnapLines`, `TrackArt.cpp` line 773) [AMT] (P). The manual: "Audacity will snap the left or right boundary of a clip to the nearest edge of a clip in any other track marking it with a yellow vertical line" [AMT] (P). The guide also shows when the clip edge snaps to the time grid (O, `TimeShiftHandle.cpp` lines 577 to 590: `snapLeft` is set when the edge moved, for any snap).
- Audacity 4 draws grid lines. `GridLines::drawGridLines` in `projectscene/view/timeline/gridlines.cpp` draws one line at every ruler tick. Major ticks and minor ticks have two colors. The fallback is translucent white at 0.10 and 0.06 opacity (P). So the line spacing follows the zoom through the ruler ticks. The snap unit does not follow the zoom, so the lines and the unit can differ (Inference).
- A guide line is drawn when a snap lands (`findGuideline`, `timelinecontext.cpp` line 880) (P).

## 5. Reaper, Pro Tools, Audition, Ableton, Premiere

- **Reaper.** Grid lines: Options > Snap/grid > Show grid, Alt-G. "Grid and marker lines can be displayed over, thru, or under media items" [RG p97] (P). The line spacing can be a fraction of a beat, a frame, or a measure; "minimum pixels setting for grid line spacing" thins the lines when zoomed out [RG pp97, 142] (P). Snap distance is in pixels: "snapping to grid will occur only within 5 pixels of any grid line" (example) [RG p142] (P). "The snap behavior of ruler markers and regions will follow cursor snap settings." [RG p142] (P). So a marker drag snaps. The ruler can show min:sec. The grid unit in time (seconds) on a min:sec ruler: unconfirmed in the guide.
- **Pro Tools.** Grid mode: clips "snap to the currently selected Grid value" [PTG pp834, 1179] (P). "Grid boundaries, depending on the Main Time Scale, can be based on frames, bar and beat values, minutes or seconds, or a number of samples." [PTG p1179] (P). Grid lines: "When the Draw Grid in Edit Window option is enabled ... vertical Grid lines appear" and the Grid button shows them [PTG pp835, 1179] (P). A Grid value that follows the zoom: unconfirmed. Marker drag: "Dragging a marker either horizontally or vertically constrains it to the direction you first drag" [PTG p1166] (P) with no word on the grid. The Timeline Selection markers do snap: "If you want the Timeline Selection Markers to snap to the current Grid value, set the Edit mode to Grid" [PTG PDF p852, printed p753] (P). Grid also constrains "Timeline and Edit selections" [PTG p1179] (P). The Clips/Markers Grid value snaps to "clip locations ..., markers, and Edit selections when placed near them" [PTG p835] (P). Bypass: hold Command (Mac) "while dragging a clip" to leave Grid mode for Slip [PTG p1181] (P).
- **Audition.** The editor has "Snap To Ruler (Coarse)": "Snaps only to the major numeric divisions (such as minutes and seconds) in the timeline." "Snap To Ruler (Fine)": "Snaps to subdivisions (such as milliseconds) in the timeline. Zoom in ... to display more accurate subdivisions" [AUS] (P, archived). So the time grid follows the ruler and the zoom. Marker handles can be dragged in the Editor panel [AUM] (P, archived). A snap on that drag is not stated (unconfirmed). Grid lines in the tracks: unconfirmed. The white line at a clip snap is in `snap.md` section 4.
- **Ableton Live.** The Arrangement grid is "either zoom-adaptive or fixed". Ctrl/Cmd 5 switches. The spacing of the grid lines shows "above the time ruler in the lower right corner". Ctrl/Cmd 4 turns snap on or off. "The cursor will snap to grid lines that represent the meter subdivisions of the song tempo." [ABL 6.10] (P). The time ruler shows minutes, seconds, and milliseconds but is only a display [ABL] (P). Inference: the grid is beat-based, and no time grid exists. "Clips snap to the editing grid, as well as ... the edges of other clips, locators and time signature changes." [ABL 6.7] (P). Locators move by "clicking and dragging or by using the arrow keys" [ABL 6.4] (P). A grid snap of the locator drag: unconfirmed.
- **Premiere.** "To move a sequence marker, drag the marker in the Timeline panel or the Program Monitor time ruler." [PRM] (P, archived). Snap of that drag: unconfirmed. Snap of clips: a vertical line shows [PR] (P). A time grid: none found (unconfirmed).

## 6. Order of targets when the grid and an object are both in reach

- **Ardour** (P, `gtk2_ardour/editor.cc` `snap_to_internal`, line 5838). The grid is tested first. Then markers, the playhead, and the region starts and ends. Each candidate goes to `check_best_snap` in `editing_context.cc` line 1769, which keeps the one with the smallest distance. The nearest wins. The user option "When the Grid is enabled, snap to" has three values: Grid, Snap Targets, and Both (`SnapTarget`, `types.h` line 471; `rc_option_editor.cc` line 3657). The default is Grid (`ui_config_vars.inc.h` line 146: `snap-target`, `SnapTargetGrid`). With Grid, the function jumps to the distance check after the grid and ignores objects (`goto check_distance`). With Both, the nearest wins. After the choice, the snap applies only if the best point is within `snap_threshold` pixels, default 25 (`ui_config_vars.inc.h` line 144; the check is at the end of `snap_to_internal`) unless `ensure_snap` is true.
- **Audacity 3.x** (P). With a grid on, the grid wins. An object point counts only when it is on the grid (`Snap.cpp` `CondListAdd`). With the grid off, objects snap within 4 px.
- **Audacity 4** (P). The two are exclusive. Grid on: grid only. Grid off: objects within 4 px.
- **Pro Tools** (P). The grid value "Clips/Markers" is a mode of its own. It is an alternative to a time value. Objects and time values do not mix [PTG p835].
- **Logic** (P). The page does not say which one wins when an alignment guide and the grid are both near. It says only that guides "briefly appear" when a region edge aligns [LAG]. Unconfirmed.
- **Reaper.** The guide does not state the order. It lists separate options for grid, markers, and items, and it says that the ruler marker snap follows the cursor snap settings [RG p141 to p142]. Unconfirmed.
- **Final Cut Pro.** One toggle for all targets, including beat grid lines and markers [FBT]. No order stated.
- **Hindenburg.** Unconfirmed.

## 7. Visual feedback of a grid snap

- **Guide line at the snapped position.** Audacity 3.x yellow line (also for a grid snap) [AMT] (P, O). Audacity 4 guide line from `findGuideline` (P). Audition white line [AUA in `snap.md`] (P). Premiere vertical line [PR] (P). GarageBand yellow guides [GAG in `snap.md`] (P).
- **Grid lines that light or show.** No source says that a grid line lights up on a snap. All grid sources draw the lines all the time while the grid shows: Hindenburg [HV-G], Logic [LSN] [LTS], Reaper [RG], Pro Tools [PTG], Audacity 4 [GL], Final Cut Pro beat grid [FBT].
- **Help tag with the time.** Logic: "Watch the help tag for precise feedback on movements" for a marker drag, and "Watch the help tag for an exact numerical indication" for Control-Shift [LMK] [LSN] (P). Ableton shows the grid spacing as a text in the corner of the Arrangement [ABL] (P). Ardour has a "verbose cursor" in drags (`editing_context.verbose_cursor().hide()` in `editor_drag.cc`) (O). The content of that text: unconfirmed.
- **A snapped cursor.** Ardour draws a "snapped cursor" that "shows where an operation is going to occur" (`editor.cc` line 5391; option `show-snapped-cursor`, default true) (P).
- **Grid look.** Logic: lines in foreground or background of regions, with a user visibility slider [LTS] (P). Audacity 4: translucent white, 0.06 minor and 0.10 major [GL] (P). Hindenburg: hairline darker than the lane [HV-G] (O).
- **Haptics.** No new source. See `snap.md` section 7.

## Inputs for the run

Grid unit choices.

1. **Zoom-adaptive time grid (default).** The grid step follows the ruler step. Audition Coarse and Fine do this [AUS] (P). Ardour min:sec does this: the snap unit is `minsec_ruler_scale`, which `set_minsec_ruler_scale` sets from the zoom (`rulers.cc` line 1306, `editor.cc` line 2567) (P). Ableton does it with its adaptive grid [ABL] (P). Hindenburg draws a grid that changes with the zoom [HV-G] [HV-FG] (O). Inference: Dirigible can use its ruler step list (0.1 s to 3600 s) as the grid step list. One list for the labels and the grid is simple to explain.
2. **Fixed units.** Audacity offers Seconds, Deciseconds, Centiseconds, Milliseconds, Samples, and frames [SU] (P). Logic offers Frames, Quarter Frames, and Samples [LSN] (P). Inference: a fixed-unit menu is a second step. For a podcast, seconds and tenths of a second are the useful units. Frame units fit video only.
3. **Fine Grid.** Hindenburg has one extra toggle with a half step (0.5 s against 1 s at one zoom) [HV-FG] (O). Logic gives a finer grid during the drag with Control [LSN] (P). Inference: a Fine step is half or one tenth of the ruler step. The Hindenburg ratio is two (one data point).

Which drags snap to the grid.

- Clip move and clip trim: Audacity [AMS], Logic, Pro Tools, Reaper (P).
- Range (selection) drag: Audacity, Logic (playhead, cycle), Pro Tools, Audition (P).
- Playhead drag: Logic, Audacity quick-play, Audition (P).
- Marker drag: Logic [LMK] and Reaper [RG p142] (P). Ardour code (`MarkerDrag::motion` calls `adjusted_time(..., true)`, which calls `snap_to_with_modifier`, `editor_drag.cc` lines 450 to 465 and 4562) (P). Audacity 4 label drag (P). Final Cut Pro, Premiere, Audition, Ableton, and Hindenburg: unconfirmed. Inference: the best behavior, by count of sources, is that a marker drag snaps to the grid and shows a help tag with the time.

Target order.

- Inference: use "nearest wins" with a tie to the object. Ardour Both [EC] does nearest. Audacity 3.x lets the grid win unless an object is on a grid line. Audacity 4 and Pro Tools do not mix the two. The user pays a cost with "grid wins": a clip edge 2 pt from a neighbor edge snaps to a grid line 5 pt away. Check this case before the plan fixes the order.
- Inference: the grid line spacing should be at least twice the snap radius (12 pt with the 6 pt radius). Then a grid snap does not capture every drag. Ardour ties the snap to a pixel distance for the grid too (`snap_threshold`). Reaper does the same with a "snap distance" and a minimum pixel spacing of the lines [RG pp97, 142].

Bypass modifier.

- Command held bypasses snap today. Pro Tools uses Command to leave Grid mode while dragging [PTG p1181] (P). Ableton uses Cmd "to bypass grid snapping" [ABL] (P). This agrees with the Dirigible choice. Logic uses Control for finer grid and Control-Shift for the finest [LSN] (P). Inference: keep Command as bypass. Do not add Control for finer grid in F130, because `snap.md` open question 2 lists the conflicts.

Look.

- Inference: show grid lines as hairlines behind the clips, in a toggle "View > Grid" (as in Hindenburg and Logic View > Grid Lines [LSN]). Keep the yellow guide line for the snapped position, as in the current drag snap and in Audacity [AMT]. Add a help tag with the time for a marker drag, as in Logic [LMK].
- Grid and snap are two toggles in Final Cut Pro [FBT] and in Reaper (Alt-G and Alt-S) [RG] (P). In Hindenburg, "Grid" shows and "Fine Grid" refines [HSC] (P). Whether Hindenburg's grid snaps: unconfirmed. Inference: if the plan makes one toggle (snap shows its grid), say so as a deviation from Hindenburg.

Open questions (no source answers).

1. Does the Hindenburg grid snap a drag, and a marker drag? Does Hindenburg allow a marker drag? The probe: a trial of Hindenburg PRO 2 by the run lead (30-day trial) with a region drag at Fine Grid on and off.
2. The rule that sets the Hindenburg grid step from the zoom (three points: 1 s, 5 s, 30 s).
3. Logic Snap values for a time ruler project, and the Smart result on a time ruler.
4. Order of the grid and an alignment guide in Logic. Order of the grid and a marker in Reaper.
5. Marker-drag snap in Final Cut Pro, Premiere, Audition, Ableton, and Pro Tools (memory location marker).

## Sources

- [HGP] (P) Hindenburg PRO guides page, text read on 2026-12-05: https://hindenburg.com/academy/guides/guides-hindenburg-pro/
- [HSC] (P) Hindenburg PRO 2 shortcuts: https://hindenburg.com/academy/shortcuts/shortcuts-hindenburg-2-pro/
- [HV-G] (P, O) Hindenburg video "How to add a grid to the timeline in Hindenburg Pro": https://www.youtube.com/watch?v=2CriZCnzZo8
- [HV-FG] (P, O) Hindenburg video "How to add a fine grid to your timeline in Hindenburg Pro": https://www.youtube.com/watch?v=OHx9PAN4nJc
- [HV-SN] (P, O) Hindenburg video "How to snap a region to the nearest event in Hindenburg Pro": https://www.youtube.com/watch?v=O4pvSwPF5Qo
- [HJ] (P) Hindenburg Journalist 1.21 user guide for OS X (full text): https://www.willyurman.com/teaching/handouts/Hindenburg_Journalist.pdf
- [HRN] (P) Hindenburg release notes, 54 pages read as text on 2026-12-05: https://hindenburg.com/support/release-notes/hindenburg-series/
- [V-drag] (P) in `docs/research/timeline-view.md`: https://hindenburg.com/data/functions/
- [LSN] (P) Logic Pro, snap items to the grid: https://support.apple.com/guide/logicpro/snap-items-to-the-grid-lgcpf7c0f66a/mac
- [LMK] (P) Logic Pro, edit markers: https://support.apple.com/guide/logicpro/edit-markers-lgcp09f1e34f/mac
- [LTS] (P) Logic Pro, Tracks View settings: https://support.apple.com/guide/logicpro/tracks-settings-lgcp8e0207b2/mac
- [LRU2] (P) Logic Pro, position items using the ruler: https://support.apple.com/guide/logicpro/position-items-using-the-ruler-lgcpf7c0ec53/mac
- [LGP] (P) Logic Pro, general project settings: https://support.apple.com/guide/logicpro/general-project-settings-lgcpc2a5a728/mac
- [LAG] (P) Logic Pro, use alignment guides: https://support.apple.com/guide/logicpro/lgcp999b2add/mac
- [FMK] (P) Final Cut Pro, edit and move markers: https://support.apple.com/guide/final-cut-pro/edit-and-move-markers-ver39727e41/mac
- [FBT] (P) Final Cut Pro, edit to the beat: https://support.apple.com/guide/final-cut-pro/edit-to-the-beat-ver65b55a2b7/mac
- [FS] (P) Final Cut Pro, snap to items in the timeline: https://support.apple.com/guide/final-cut-pro/ver9f7888dc3/mac
- [FCS2] (P) Final Cut Pro 12.3 bundle, `Contents/Resources/en.lproj/NSProCommandNames.strings` and `NSProCommandDescriptions.strings`, keys `ToggleBeatGrid` and `DetectBeats` (read with `plutil -p` on 2026-12-05)
- [AMS] (P) Audacity manual, Snapping Toolbar: https://manual.audacityteam.org/man/snapping_toolbar.html
- [AMT] (P) Audacity manual, Time Shift Tool: https://manual.audacityteam.org/man/time_shift_tool.html
- [SU] (P) Audacity source, commit 8af70f7 of 2026-12-04: `au3/libraries/au3-snapping/SnapUtils.cpp`, `Snap.cpp`, `Snap.h`, `ProjectSnap.cpp`, `details/TimeSnapFunctions.cpp`, `details/FrameSnapFunctions.cpp`, `details/BeatsSnapFunctions.cpp`; `au3/src/tracks/ui/TimeShiftHandle.cpp`, `SelectHandle.cpp`; `au3/src/tracks/playabletrack/wavetrack/ui/WaveClipAdjustBorderHandle.cpp`; `au3/src/AdornedRulerPanel.cpp`; `au3/src/TrackArt.cpp`: https://github.com/audacity/audacity/tree/8af70f7b1c41139d00bac6877e1bb17800f3fa7f
- [GL] (P) Audacity 4 source, same commit: `src/projectscene/view/timeline/gridlines.cpp`, `timelinecontext.cpp`, `snaptimeformatter.cpp`; `src/projectscene/view/tracksitemsview/trackitemsmovecontroller.cpp`, `tracklabelslistmodel.cpp`: https://github.com/audacity/audacity/tree/8af70f7b1c41139d00bac6877e1bb17800f3fa7f/src/projectscene
- [RG] (P) REAPER User Guide 7.81, pages 97, 141, 142, 177, 178: https://www.reaper.fm/userguide/ReaperUserGuide781c.pdf
- [PTG] (P) Pro Tools Reference Guide 2025.10, printed pages 753, 834, 835, 1166, 1179, 1181: https://resources.avid.com/SupportFiles/PT/Pro_Tools_Reference_Guide_2025.10.pdf
- [AUS] (P, archived) Adobe Audition, selecting audio: https://web.archive.org/web/2025/https://helpx.adobe.com/audition/desktop/editing-audio-files/selecting-audio.html
- [AUM] (P, archived) Adobe Audition, markers: https://web.archive.org/web/2025/https://helpx.adobe.com/audition/desktop/editing-audio-files/markers.html
- [AUA] (P, archived) Adobe Audition, arrange and edit multitrack clips: https://web.archive.org/web/2025/https://helpx.adobe.com/audition/desktop/mixing-multitrack-sessions/arranging-editing-multitrack-clips.html
- [ABL] (P) Ableton Live manual, Arrangement View, sections 6.4, 6.7, 6.10: https://www.ableton.com/en/manual/arrangement-view/
- [PRM] (P, archived) Adobe Premiere, find, move, and delete markers (updated 2026-04-15): https://web.archive.org/web/2026/https://helpx.adobe.com/premiere/desktop/organize-media/apply-labeling/find-move-and-delete-markers.html
- [PR] (P, archived) Adobe Premiere, snap clips: https://web.archive.org/web/20260415030521/https://helpx.adobe.com/premiere/desktop/edit-projects/change-clip-sequence/snap-clips.html
- [EC] (P) Ardour source (master, read on 2026-12-05): `gtk2_ardour/editor.cc` (`snap_to_internal` line 5838, `snap_to_minsec` line 2567, snapped cursor line 5391), `gtk2_ardour/editing_context.cc` (`snap_to_with_modifier` line 1621, `check_best_snap` line 1769), `gtk2_ardour/editor_drag.cc` (`Drag::adjusted_time` line 450, `MarkerDrag::motion` line 4562), `gtk2_ardour/editor_rulers.cc` (`set_minsec_ruler_scale` line 1306), `gtk2_ardour/ui_config_vars.inc.h` (lines 143 to 151), `gtk2_ardour/rc_option_editor.cc` (line 3657), `libs/ardour/ardour/types.h` (`SnapTarget` line 471, `SnapPref` line 298): https://github.com/Ardour/ardour/tree/master/gtk2_ardour
