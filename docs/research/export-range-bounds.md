# Export range bounds in reference editors

Date: 2026-11-28

## Scope

Question: how do Hindenburg PRO, Audacity, REAPER, Adobe Audition, and Logic Pro bound the time range of an export or render? What do they do with a range that ends past the end of the project (the last clip)? Do any of them check the disk or the output size before they write?

The Dirigible bug: `render` and `export` accept `to` up to 2^40 frames. A `to` past the session end makes the render write silence for days (8 TiB).

Each claim has a bracket tag. The Sources section defines each tag. The mark "(unconfirmed)" means that no primary source confirmed the claim. The mark "Inference:" means a conclusion that the research drew from a source and did not read in a source. No probe ran. No app ran. Hindenburg, REAPER, Audition, and Logic Pro are not installed or not run.

## Summary

1. Hindenburg PRO: selection range past the last clip is not documented. Export stops at the last clip, or writes silence to the selection end: unconfirmed. No length limit and no disk check are documented.
2. Audacity: clamps. In the Export Audio dialog, the end of a selection is the smaller of the selection end and the end of all tracks [AU-D]. The size of a WAV or AIFF export is checked before the write, with a 4 GiB limit [AU-P]. No free-space check is made before the write [AU-P] [AU-M3].
3. REAPER: a custom range has a free start and end [RP-API]. No source says what is rendered past the project end (unconfirmed). "Entire project" is the project length plus an optional tail [RP-PR].
4. Adobe Audition: "Entire Session" and "Time Selection" exist [AD-S]. The Adobe page was not readable. Behavior past the last clip is unconfirmed.
5. Logic Pro: the Bounce Start and End are editable. Apple advises an end "a little bit past the end of the last region", so an end past the last region is allowed [LG-B].
6. Disk check before write: no editor in this research was confirmed to refuse an export up front for lack of free space. Audacity and Ableton Live refuse on output size (4 GiB and 2047 MB) [AU-P] [AB-S].

## 1. Hindenburg PRO

### Findings

- F1. File > Export (Cmd E) exports the session as one mixed-down file. File > Export Selection (Shift Cmd E) exports the current selection [HP-G] [HP-S]. Source text: "Export the current selection as file." [HP-G]
- F2. Selection means a duration and a set of tracks. The 1.21 guide says: "Select the duration and number of tracks to be exported. Only the selected will be exported. To export a selection on all tracks, use Cmd A" [HJ p85]. The PRO 2.04 release notes say: "Selections made to the workspace will restrict the exported tracks the the selected area on the selected tracks." This sentence is about Export Tracks (one file per track). It is not about Export Selection [HP-RN].
- F3. How a selection is made [HJ p26-27]:
  - Drag the "i" beam in the lower part of a region.
  - Set In and Out with the keys i and o. The keys use the playhead position.
  - Triple-click the blank area between two regions. The In and Out markers then cover the blank area. The guide calls this "Selects blank area".
  - So a selection can hold silence between two regions. This is the only silence case that the guide shows.
- F4. Can a selection extend past the last clip? No Hindenburg source says yes or no (unconfirmed). The playhead can go to any time with Goto Time [HJ p10, p94], so In and Out by key may be possible past the last clip. This was not tested.
- F5. Does the exported file stop at the last clip, or include silence to the selection end? No source says (unconfirmed). The same is true for File > Export: no source says where it ends [EXP].
- F6. Length limit: the PRO guide page lists no length limit for export [HP-G]. The 1.21 guide lists none [HJ p77-85]. Free disk check before the export: no Hindenburg source mentions one (unconfirmed).
- F7. Related local note: `docs/research/export.md` section 1 and section 8 hold the other Hindenburg export facts and the full-disk test [EXP].

### Open check for Hindenburg

Install check: open a session with two clips. Set Out with the key o at a playhead 10 minutes past the last clip. Run Export Selection. Read the length of the file. Hindenburg is not installed on this Mac.

## 2. Audacity

### Findings

- F8. Export Audio dialog, current source, 3.x line (tag Audacity-3.7.9, `src/export/ExportAudioDialog.cpp`, about lines 566 to 589) [AU-D37]. The master branch has the same code in `au3/src/export/ExportAudioDialog.cpp`, about lines 566 to 592 [AU-D]:
  - Range "Entire Project": start is 0. End is the end time of the track list (`TrackList::GetEndTime`).
  - Range "Current Selection": start is the larger of 0 and the selection start. End is the smaller of the track list end time and the selection end.
  - So the end is clamped to the end of the tracks. A selection that ends past the last clip exports up to the last clip and no more.
  - The option "Trim blank space before first clip" moves the start to the first clip start. It does not change the end.
- F9. "Current Selection" is available only if a selected, non-muted wave track exists and the selection is not a point (`ExportUtils::HasSelectedAudio`) [AU-U37]. Otherwise the radio button is disabled and the dialog selects "Entire Project" [AU-D37].
- F10. Message when nothing is left:
  - If every candidate track is muted, the dialog shows "All selected audio is muted." (selection) or "All audio is muted." (project) with the title "Warning" and stops [AU-D].
  - A selection that starts past the end of the tracks gives an end smaller than the start after the clamp. No check for this case was found in the dialog code or in the PCM exporter (unconfirmed). The progress code guards a duration of 0 or less [AU-H37]. What the mixer and the writer do with a negative range was not read (unconfirmed).
- F11. Audacity 4 (branch master, `src/importexport/export/internal/au3/au3exporter.cpp`, about lines 404 to 425) [AU-X]:
  - Entire project: start 0, end is the largest end time of the exported tracks. If the end is 0 or less, the export fails with the message "There is no audio to export".
  - Selected audio: start and end come from the data selection. If no time selection exists, they come from the selected clips. No clamp to the track end was found in this function. A clamp upstream was not checked (unconfirmed).
  - Loop region: start and end come from the loop region. No clamp was found in this function.
- F12. Size limit before the write. The PCM exporter (3.7.9, `modules/import-export/mod-pcm/ExportPCM.cpp`, about lines 596 and 658 to 668) computes the frame count from `(t1 - t0) * rate` [AU-PCM]. For WAV, WAVEX, and AIFF it computes the byte count. If the count is over 4.295e9, it throws an error before any data is written: "You have attempted to Export a WAV or AIFF file which would be greater than 4GB. Audacity cannot do this, the Export was abandoned." The check uses the clamped range of F8. The manual says: "WAV files are limited to a maximum size of 4GB." [AU-M]
- F13. Free disk space: no check before the export was found in the export code [AU-PCM]. A write error becomes the message "Audacity failed to write to a file. Perhaps %s is not writable or the disk is full." [AU-FE]. The manual page for the error lists export among the cases and describes no pre-check [AU-M3]. The manual describes a different check: a warning at startup, or at File > New, if the temporary folder has 100 MB or less free [AU-M3].
- F14. The manual page of the Export Audio dialog does not say what happens to a selection past the end of the tracks [AU-M]. It says that leading blank space "is treated as silence" unless "Trim blank space" is on [AU-M].

## 3. REAPER

### Findings

- F15. Bounds values that the API shows (`RENDER_BOUNDSFLAG`): 0 custom time bounds, 1 entire project, 2 time selection, 3 all project regions, 4 selected media items, 5 selected project regions, 6 all project markers, 7 selected project markers [RP-API].
- F16. For custom bounds, the render start and end are free values: `RENDER_STARTPOS` and `RENDER_ENDPOS` "render start time when RENDER_BOUNDSFLAG=0" [RP-API]. The API text states no upper bound and no clamp to the project end.
- F17. Tail: `RENDER_TAILFLAG` applies the tail setting per bounds type (custom bounds, entire project, time selection, regions and markers, selected items). `RENDER_TAILMS` is "tail length in ms to render" [RP-API]. The tail is thus added after the end of the range, and it can be on or off per bounds type.
- F18. "Entire project" renders from the start of the timeline to the end of the last item plus a tail that the user sets [RP-PR]. This is a third-party guide. No Cockos page was readable. REAPER also has the markers named `=START` and `=END` that set the render range of "Entire project" [RP-BL] [RP-PR].
- F19. Post-render options that cut or pad silence exist in the render settings: "trim starting silence", "trim ending silence", "pad start with silence", "pad end with silence", and "do not render files that are likely silent" [RP-API].
- F20. What does REAPER render for a custom end past the last item? No primary source says (unconfirmed). Inference: it renders silence to the custom end, as the range is free. This was not tested.
- F21. Length limit and disk check: the REAPER guide and the API page list no render length limit and no free-space check (unconfirmed). The user guide PDF (version 7.86) was downloaded but the text could not be read with the tools on this Mac.

## 4. Adobe Audition

### Findings

- F22. File > Export > Multitrack Mixdown has three range choices: Time Selection, Entire Session, Selected Clips [AD-S]. To export a part of a session, the user selects the range with the Time Selection tool first [AD-S]. These facts come from the search result summary of the Adobe help page. The page itself returned HTTP 403 to the fetch tool and to curl, so the text was not read.
- F23. Behavior past the last clip: no source says (unconfirmed). Adobe community threads (user posts, not Adobe statements) report trailing silence in an "Entire Session" export when a small clip fragment or an effect tail sits after the main audio [AD-C]. Inference: "Entire Session" ends at the last clip or the last effect tail, and not at a fixed session length.
- F24. Length limit and disk check for audio export: none found in Adobe pages (unconfirmed). Adobe community posts say that Premiere Pro and Media Encoder show an error before the render if free space is less than the estimated file size [AD-D]. This is a user post and not Adobe documentation.

## 5. Logic Pro

### Findings

- F25. Default range: "when you bounce a project (by choosing File > Bounce > Project), the entire project from start to end is bounced" [LG-R]. The user can change it with Cycle mode (the range matches the locators), with a selection of regions, or with the Start and End values in the Bounce dialog. The dialog opens with the Start and End values equal to the bounce range "or the length of the project, if no regions are selected and Cycle mode is off" [LG-R].
- F26. Apple advises: "To avoid having reverb and other effect tails cut off at the end of the project, set the end position of the bounce a little bit past the end of the last region." [LG-B] So the End value may be past the last region, and the bounce then covers the time past it.
- F27. Tail options: one option adds a second pass of the cycle range. Another option, "extend as far as necessary", gives a bounce file "extended as far as necessary to include any instrument release and effect tail" [LG-B].
- F28. Behavior for an End far past the project end, a length limit, and a free-space check: no Apple page read in this research says (unconfirmed). The pages read were "Bounce a project to an audio file" and "Set the bounce range".

## 6. Disk-space and size checks before a write

- F29. Audacity: refuses by output size for WAV and AIFF (4 GiB), before it writes (F12). It has no free-space check before an export (F13).
- F30. Ableton Live (version 11 and earlier): a help article says that Live "only supports rendering files of less than 2047 MB". Live shows a warning when a large time range is exported [AB-S]. The Ableton help page returned HTTP 403, so this comes from a search result summary and not from a read of the page (unconfirmed in the page text). The Live 12 manual section "Export Audio/Video" states no limit and no free-space check. It says that Render Start and Render Length "cover the entire length of the Set" by default [AB-M].
- F31. Premiere Pro and Media Encoder: user posts report an error before the render if free space is less than the estimated file size [AD-D]. No Adobe documentation was read (unconfirmed).
- F32. Cubase: users report the message "Not enough space available for rendering" in Cubase 8 to 12. No Steinberg staff reply is on the page. Whether the check runs before or during the render is not stated (unconfirmed) [SB-F].
- F33. Pro Tools: Sweetwater articles (a reseller, not Avid) say that Bounce to Disk can fail with "not enough disk space" when Pro Tools pre-allocates, and that an old 2 GB limit made a bounce fail with a far-out break point or a very long session. They advise that the user highlights the range to bounce [PT-S]. These are old versions. No Avid page was read (unconfirmed).
- F34. No source in this research shows an editor that refuses a range because the range is longer than the project. Audacity clamps (F8). Logic Pro, REAPER, and Live allow a free end (F16, F26, F30), with the output size as the only limit.

## 7. Comparison for the Dirigible plan

| App | End past project end | Source |
| --- | --- | --- |
| Audacity (Current Selection) | Clamp to the end of the tracks | F8 |
| Audacity (Entire Project) | End is the end of the tracks | F8 |
| Hindenburg PRO | Unconfirmed | F4, F5 |
| REAPER (custom range) | Free end. Silence is likely (Inference) | F16, F20 |
| Logic Pro | Free end. Apple advises an end past the last region | F26 |
| Audition | Unconfirmed | F23 |
| Ableton Live | Free length. Warning over 2047 MB (Live 11 and earlier) | F30 |

Inference for the plan (not a source claim): the three ways to bound a range are (a) clamp `to` to the session end as Audacity does, (b) accept a free `to` as REAPER and Logic Pro do, with a limit on the output size, or (c) both. Audacity is the only editor in this list with a confirmed clamp to the track end. Audacity also has a size check before the write for WAV and AIFF. A free end in Logic Pro and REAPER is for tails past the last region (F17, F26). A tail case for Dirigible, such as reverb or a limiter, would need an explicit tail option and not an open `to`. The most common gesture for the new feature is "export the whole session": for that gesture, every app uses the end of the last clip, with an optional tail (F8, F18, F25).

## Not confirmed

- Hindenburg: selection past the last clip, export end behavior, length limit, disk check (F4, F5, F6).
- Audacity: behavior when a selection starts past the track end (F10). Audacity 4 clamp upstream (F11).
- REAPER: render of a custom end past the project end (F20). Length limit and disk check (F21). Text of the user guide.
- Audition: past-the-end behavior and limits (F23, F24). The Adobe page was not readable.
- Logic Pro: far-end limit and disk check (F28).
- Ableton Live: warning text read from a search summary only (F30).
- Premiere Pro, Cubase, Pro Tools disk checks: user or reseller posts only (F31, F32, F33).

## Sources

- [AU-D] Audacity master, `au3/src/export/ExportAudioDialog.cpp`, commit cfc1f6a514998159109e844b11486d27e3cdd339: https://github.com/audacity/audacity/blob/cfc1f6a514998159109e844b11486d27e3cdd339/au3/src/export/ExportAudioDialog.cpp
- [AU-D37] Audacity 3.7.9, `src/export/ExportAudioDialog.cpp`: https://github.com/audacity/audacity/blob/Audacity-3.7.9/src/export/ExportAudioDialog.cpp
- [AU-U37] Audacity 3.7.9, `libraries/lib-import-export/ExportUtils.cpp` (`HasSelectedAudio`, `FindExportWaveTracks`): https://github.com/audacity/audacity/blob/Audacity-3.7.9/libraries/lib-import-export/ExportUtils.cpp
- [AU-H37] Audacity 3.7.9, `libraries/lib-import-export/ExportPluginHelpers.cpp` (`EvalExportProgress`): https://github.com/audacity/audacity/blob/Audacity-3.7.9/libraries/lib-import-export/ExportPluginHelpers.cpp
- [AU-PCM] Audacity 3.7.9, `modules/import-export/mod-pcm/ExportPCM.cpp`: https://github.com/audacity/audacity/blob/Audacity-3.7.9/modules/import-export/mod-pcm/ExportPCM.cpp
- [AU-FE] Audacity 3.7.9, `libraries/lib-files/FileException.cpp` (`WriteFailureMessage`): https://github.com/audacity/audacity/blob/Audacity-3.7.9/libraries/lib-files/FileException.cpp
- [AU-X] Audacity master, `src/importexport/export/internal/au3/au3exporter.cpp`, same commit as [AU-D]: https://github.com/audacity/audacity/blob/cfc1f6a514998159109e844b11486d27e3cdd339/src/importexport/export/internal/au3/au3exporter.cpp
- [AU-M] Audacity manual, Export Audio dialog: https://manual.audacityteam.org/man/file_export_dialog.html
- [AU-M3] Audacity manual, "Error: Disk full or not writable": https://manual.audacityteam.org/man/error_disk_full_or_not_writable.html
- [HP-G] Hindenburg PRO guides: https://hindenburg.com/academy/guides/guides-hindenburg-pro/
- [HP-S] Hindenburg PRO 2 shortcuts: https://hindenburg.com/academy/shortcuts/shortcuts-hindenburg-2-pro/
- [HP-RN] Hindenburg PRO 2.04 release notes: https://hindenburg.com/release-notes-hindenburg-pro_version-2/pro-v2_04-build-2632/
- [HJ] Hindenburg Journalist 1.21 user guide (OS X), pages 10, 26, 27, 77, 85, 94: https://www.willyurman.com/teaching/handouts/Hindenburg_Journalist.pdf
- [EXP] Local note `docs/research/export.md`, sections 1 and 8, and the unconfirmed item on the default range of File > Export.
- [RP-API] REAPER ReaScript API, `GetSetProjectInfo` render keys: https://www.reaper.fm/sdk/reascript/reascripthelp.html
- [RP-PR] ProRec, "Rendering Settings" (third party): https://ProRec.com/?p=8344
- [RP-BL] REAPER blog, "Project length limit" (the `=START` and `=END` marker names): https://reaper.blog/2018/01/project-length-limit
- [AD-S] Adobe Audition help, "Save and export audio files" (read through a search result summary; the page returned HTTP 403): https://helpx.adobe.com/audition/desktop/saving-and-exporting/saving-exporting-files1.html
- [AD-C] Adobe Community, "does anyone know why my file export is coming out with 30 seconds of silence at the end" (user posts): https://community.adobe.com/t5/audition-discussions/does-anyone-know-why-my-file-export-is-coming-out-with-30-seconds-of-silence-at-the-end/td-p/12195796
- [AD-D] Adobe Community, "bug necessary disc space not calculated properly" (user posts): https://community.adobe.com/questions-729/bug-necessary-disc-space-not-calculated-properly-1421739
- [LG-R] Apple, "Set the bounce range in Logic Pro for Mac": https://support.apple.com/guide/logicpro/set-the-bounce-range-lgcp190ba9b7/mac
- [LG-B] Apple, "Bounce a project to an audio file in Logic Pro for Mac": https://support.apple.com/guide/logicpro/bounce-a-project-to-an-audio-file-lgcp785a41c3/mac
- [AB-S] Ableton help, "File import/export or recording fails due to 2 GB file size limit" (read through a search result summary; the page returned HTTP 403): https://help.ableton.com/hc/en-us/articles/209768905
- [AB-M] Ableton Live 12 manual, "Managing Files and Sets", section Export Audio/Video: https://www.ableton.com/en/live-manual/12/managing-files-and-sets/
- [SB-F] Steinberg forum, "Not enough disk space available for rendering" (user posts): https://forums.steinberg.net/t/not-enough-disk-space-available-for-rendering/649107
- [PT-S] Sweetwater support, "Not enough disk space drive error attempting bounce to disk" (reseller article): https://www.sweetwater.com/sweetcare/articles/not-enough-disk-space-drive-error-attempting-bounce-disk/
