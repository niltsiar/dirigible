# Second disk copy of a take: how the reference apps do it

Date: 2026-12-05

Feature: F124, "a second copy of each take on a second disk".
Question: does each app record a take to a second disk or folder, and how?

## Rules of this file

- Source rank: vendor manual, vendor help page, vendor PDF, vendor release note.
- "(unconfirmed)" marks a claim from a forum, a magazine, or a third party.
- "no source found" means no vendor source states it. It is not a guess.
- "Inference:" marks my own reading.
- Adobe and Steinberg help pages refused direct download (HTTP 403). For those, the quotes come from search-result excerpts of the vendor page. Each such quote is tagged "(excerpt)".
- No probe, build, or Swift command ran. No file under Sources/ or Tests/ was read.

## Short answer

- Only REAPER has a true second record path in the DAWs. It writes two copies live, per track. The second copy is hidden from the project.
- Zoom F-series (hardware) also writes two copies live. If one card fails, the take continues on the other card. The vendor states this.
- Sound Devices MixPre copies to a USB drive after the take stops. This is not a live second write.
- Hindenburg PRO, Logic Pro, Pro Tools, Adobe Audition, Studio One, Audio Hijack, Boom Recorder, Ardour, Mixbus: no vendor source found for a built-in second copy.
- Cubase and Nuendo: no built-in second copy. Only per-track record folders exist.
- No vendor source states what REAPER does when the secondary disk fails during a take.

## Findings

Finding numbers are stable. Other files may cite them.

### F1. REAPER: option names and where they are set

- Guide text: "REAPER supports simultaneous recording to two separate disk paths. You can configure tracks to record to either path, or both paths at once, and the configuration can be set per-track."
- Project paths: the guide says to choose "File/Project Settings/Audio Settings". The REAPER User Guide v7.86 names this page "Project Settings: Media". It says: "Paths (primary and secondary) to store media files, as a sub-folder of the project folder. If left blank, the project file folder will be used."
- Inference: "Audio Settings" in the old guide and "Media" in the v7.86 guide name the same page. The old guide is one page and has no version number.
- Per-track: "click the recording configuration button on the track control ... select 'Track recording settings (Input Quantize, Format, etc)'. In the track recording settings window, set 'Record to audio path' to 'Primary only', 'Secondary only', or 'Primary + secondary as invisible backup'."
- Scope: paths are per project. The record-to option is per track. The guide says: "Either path can be left blank."
- Primary blank: "the primary recording path will be set to the same directory where the REAPER project file (.RPP) itself was saved."
- Primary path form: absolute (every project records to one folder) or relative (a similar sub-folder under each project).
- Default: no source found for the default value of "Record to audio path". Inference: it is "Primary only", because the secondary path is blank by default. No source confirms this.
- Templates: the guide says to save paths and track settings as a project template or track template. It says to click "save as default project settings" to keep the paths.
- Source: S1, S2.

### F2. REAPER: live, two writes, bandwidth use

- Quote: "The last option, 'invisible backup', causes the track to record simultaneously to both paths." The extract of the PDF I decoded lost part of this sentence. The full sentence comes from a search-tool quote of the same PDF. See S1.
- Quote: "This feature lets you immediately double your disk recording bandwidth, and can provide a fail-safe disk fallback system."
- Inference: "Secondary only" lets the user split tracks over two disks for speed. "Primary + secondary as invisible backup" writes each sample twice. The second mode does not double the bandwidth. It adds a second write load.
- Source: S1.

### F3. REAPER: what the second copy is

- Quote: "The secondary path recording is saved as a backup, but not added to the project." (S1, search-tool quote of the PDF.)
- So the second copy is raw media files only. The project file does not reference them.
- File format of the second copy: no source found. Inference: it uses the track record format, because the guide names no second format.
- Source: S1.

### F4. REAPER: failure behavior

- Secondary full, unplugged, slow, or write error during a take: no source found. The Multiple Disk Recording Paths guide and the User Guide v7.86 do not state it.
- A REAPER blog post (2017) asks the same question. A reader asked if REAPER keeps recording when one drive fails. The author answered: "good question, but I don't know how to confirm that." This is third-party and not vendor. (unconfirmed)
- The guide lists the use case: "Any critical recording, where a single disk failure can cause recording to fail."
- General disk failure option, User Guide v7.86, Audio preferences: "An option to Stop processing audio in the event of disk failure/disk full."
- Inference: this option is not tied to the secondary path in the guide. Its default is not stated in the guide text I read. No source says whether a primary failure falls over to the secondary.
- Pre-record warning: the guide lists "To check for free disk space before recording, and to display the amount of free disk space and/or recording path on the menu bar." The menu bar can show "free disk space", "recording path", "recording volume name". This is one disk path display. No source says it shows the secondary path.
- Source: S1, S2, S3.

### F5. REAPER: recovery from the second copy

- No source found for how to recover from the invisible backup. Inference: the user opens the secondary folder in Finder and imports the files with Insert media. The vendor text does not say this.
- Source: S1, S2.

### F6. REAPER: speed and space advice

- Use cases listed by the guide: rock concert (vibration reduces disk throughput), outdoor location (conditions reduce throughput), very high track count, "Any critical recording".
- No minimum speed or space figure found.
- Source: S1.

### F7. Hindenburg PRO

- No vendor source found for a second record path, a backup record, or a mirrored copy.
- Checked: the Hindenburg PRO guide index page (no entry for backup or second disk), the PRO shortcut list, the knowledge base index, and release notes.
- Related, vendor release note, PRO V2.02 Build 2610 (4 April 2024): "Ensured that session can be recovered if it crashes during recording". It gives no detail on how.
- Related, vendor shortcut list: "Tools / Options / Audio / Temp Folder". The list gives no description of this item. Inference: the temp folder holds working files. No source confirms that it holds in-progress recordings.
- An old Hindenburg Journalist PRO 1.21 user guide (a university handout copy) says the last session is recovered after a program failure. This is a different, older product, hosted by a third party. (unconfirmed)
- Hindenburg support article (UserVoice knowledge base, session structure): a session has a session file and a files folder. Moving only one of them gives a "locate missing audio files" error.
- Source: S4, S5, S6, S7.

### F8. Logic Pro

- No vendor source found for a second record path or a simultaneous backup copy.
- Where the recording goes: Project Settings, Recording, "Audio Recording Path". Quote: "The field displays the path to the folder used to record your project's audio files. As a default, it shows Project to indicate that newly recorded audio files are saved inside your project." "Set button: Allows you to select or create a recording folder outside of the project." "Project button: Resets the recording path back to the project." This is per project, one path.
- Crash recovery: "Logic Pro autosaves your work so that you don't lose important changes if the app quits unexpectedly. Logic Pro shows a dialog when you reopen the project, asking if you want to use the autosaved version. If you choose not to, Logic Pro opens the last manually saved version of the project."
- Save backups: "Each time you save a project using the File > Save menu item ... a version of the current project alternative is saved (up to ten backups per alternative)." These cover the project file, not a second copy of the audio during a take.
- Disk advice: "Save projects with high track counts to a dedicated storage device such as an external USB-C solid-state drive (SSD) instead of saving projects to the Startup Disk of your Mac." Format: APFS or Mac OS Extended (Journaled). Logic shows a Drive I/O meter; a system overload alert "interrupts playback or recording".
- Source: S8, S9, S10.

### F9. Pro Tools

- No second record path in the Pro Tools Reference Guide 2026.4. I searched the full text for dual record, redundant, backup recording, and second drive. I found no feature.
- Per-track drive: "By default, Pro Tools records audio files to the Audio Files folder inside the session folder. If you have multiple hard drives for recording, you can use the Disk Allocation window to specify other hard drive locations to record audio files on a track-by-track basis." Menu: Setup > Disk Allocation. Per session. Only drives marked R (Play and Record) in the Workspace appear. "Hard drives that are full do not appear in the Disk Allocation window." (Reference Guide 2026.4.)
- Failure, vendor text: "Pro Tools remembers disk allocation settings for tracks and does not automatically reassign them if a volume becomes unavailable. If a volume for a session becomes unavailable ... Pro Tools cannot record to tracks allocated to that volume." There is no fail-over. This text covers the state before recording. It does not describe a drive lost during a take.
- Session file backup, not audio: "Enable Session File Auto Backup ... Backups are saved to in the Session File Backups folder in your session folder." (Operation preferences; "Keep n Most Recent Session Backups"; "Backup Every".)
- Disk advice: recording to the system drive "is generally not recommended". The guide suggests marking the system drive Playback only or Transfer only when recording many tracks.
- Magazine workaround (unconfirmed): Sound on Sound (2007) says to duplicate the tracks and set the duplicates to a second drive in Disk Allocation. It says: "You can use Disk Allocation to create a backup 'on the fly' as you are recording, by tracking the same content to two drives simultaneously." The article gives no failure behavior. A user comment in a third-party blog says a failed drive would end the Pro Tools recording. (unconfirmed)
- Source: S11, S12.

### F10. Adobe Audition

- No vendor source found for a second record path.
- Vendor help (excerpt): in Multitrack View, each recorded clip is saved as a WAV file in a sub-folder next to the session: "[session name]_Recorded". Timed Record mode holds the result in the editor and does not save it to disk.
- Vendor help (excerpt): the Media & Disk Cache preferences let the user set a Primary and a Secondary temp folder. These hold cache files, not a copy of the take.
- Vendor help (excerpt): "Save Copies Of Associated Files" copies session and source files. This is a manual archive, not a live second copy.
- No auto-save or auto-recovery preference found in the pages I could read.
- Source: S13.

### F11. Steinberg Cubase and Nuendo

- No built-in second record path found.
- Vendor help: per-track record folder. Select tracks, right-click, "Set Record Folder", then choose or create a folder. Default: "Each project has an Audio folder inside the project folder. By default, this is where recorded audio files are stored." The page does not mention multiple drives.
- Vendor help (excerpt, MIDI record modes): when record folders sit on different drives, the time display refers to the medium with the least free space.
- Forum answer by a Steinberg forum moderator: "In short: No, that's not possible." Workaround: record the same source on two tracks with different Record Folders. Another user suggests a RAID 1 mirror. (unconfirmed)
- Source: S14, S15.

### F12. Studio One

- No vendor source found for a second record path. A search of the PreSonus knowledge base shows only manual copy of Song folders for backup and moving the User Data folder.
- Crash path (vendor): "Startup and Recovery Options" dialog after a crash; auto-save exists. I could not read the page text. (excerpt)
- Forum answers say saved WAV files stay in the Media folder after a crash during recording. (unconfirmed)
- Source: S16.

### F13. Audio Hijack (Rogue Amoeba)

- No second record path as a feature. Multiple Recorder blocks in one session are supported.
- Manual quote: "Using multiple Recorder blocks in a single session is a great way to get synchronized recordings, all with a single click." "If you wish to record the same audio to multiple formats, you can add multiple Recorder blocks to your session."
- Save location: "With just a few clicks, you can adjust the file name and save location". Default: "defaults to saving an MP3 file into an Audio Hijack sub-folder your Mac's Music folder".
- Inference: two Recorder blocks with two save locations give two live copies on two disks. The manual does not say this. It shows two formats, not two disks.
- Failure behavior when a save disk is full or unplugged: no source found.
- Source: S17.

### F14. Zoom F-series (hardware reference): F8n Pro manual

- Where set: Menu, REC, "Rec to SD1" / "Rec to SD2", then pick the file type for each slot. Per slot, global to the device.
- Quote: "Recording the same content to two cards is possible by using the same settings for both card slots. This function can be used to create a backup in case the sound skips on one card, for example."
- Live: two simultaneous writes. Same format on both cards. "When recording to 2 SD cards simultaneously, files will be saved in take folders with the same name on both cards."
- Failure: "If recording should stop on one SD card because, for example, it runs out of space, recording will continue on the other SD card. At such times, do not remove the card that has stopped recording from the slot. Doing so could damage the card or data."
- Also: "When recording on 2 SD cards simultaneously, if recording should stop on one because it runs out of space, recording will continue on the other SD card without interruption."
- Warning method on failure: no source found in the pages I read.
- Extra backup: "In addition to the two SD cards, a computer can also be used for recording backup." (audio interface with rec mode)
- Recovery: each card holds a full, playable take folder. No import step is needed for a hardware card.
- Source: S18.

### F15. Sound Devices MixPre II (hardware reference)

- Not a live second write. It is a copy after the take.
- Where set: no menu to enable it. Insert a formatted USB thumb drive in the USB-A port. Quote: "If a USB thumbdrive is inserted into the USB A port, the MixPre II automatically copies the current project's recorded files to it. The thumbdrive must also be formatted before use."
- Timing: "Stopping a recording will automatically copy the last recorded file to the thumbdrive." The record button flashes red during the copy. "If a new recording is started while auto-copying is still in progress, auto-copying will still continue." Copy status shows on the status bar (a percentage).
- The user may suspend: popup "Suspend USB auto-copy? Copying will resume when record is next pressed." The SD Card and USB Drive menus are unavailable during the copy.
- Spec text: "USB thumbdrive (copy only)". The thumb drive is never a record target.
- Failure behavior of the copy (drive full, removed): no source found.
- Space and speed advice: "most reputable manufacturers' cards (such as SanDisk or Delkin) that meet or exceed class 10 speeds are acceptable"; the vendor "highly recommend[s] only using Sound Devices' approved USB thumbdrives to ensure reliable operation". Media is formatted exFAT.
- Source: S19.

### F16. Boom Recorder (Pokitec)

- No source found for a second record path. The vendor product page lists formats, metadata, timecode, pre-record buffer, and "Long recording can be automatically split". It does not list a mirror or backup path. I did not find a vendor manual.
- A third-party download listing says Boom Recorder Pro can save to multiple storage devices. (unconfirmed)
- Source: S20.

### F17. Ardour and Mixbus

- No source found for a second record path in Ardour or in Harrison Mixbus.
- Ardour manual, Recording section (index and "The Recorder" page): no mention of backup or a second disk. The Disk space readout covers "the current hard drive (i.e. the hard drive where the session is located)".
- An old Ardour 2 manual describes a "soft RAID" path that spreads a session across disks. It spreads data; it does not duplicate it. (unconfirmed for current versions)
- Mixbus: no source found.
- Source: S21.

## Cross-reference table

Rows: app. Columns: the six points. "NSF" means no source found.

| App | 1. Where set, default | 2. Live or after | 3. What the second copy is | 4. Failure behavior | 5. Recovery | 6. Speed and space advice |
|---|---|---|---|---|---|---|
| REAPER | Project Settings, Media: primary and secondary path (per project). Per track: "Record to audio path". Default NSF. | Live, two writes | Raw media files, "not added to the project". Format NSF. | Secondary fail: NSF. Prefs option "Stop processing audio in the event of disk failure/disk full". No fail-over stated. | NSF | Use cases: concert, outdoor, high track count, critical recording. No figures. |
| Hindenburg PRO | NSF | NSF | NSF | Release note: session "can be recovered if it crashes during recording". | NSF | NSF |
| Logic Pro | Project Settings, Recording, Audio Recording Path (one path). No second path. | No second copy | None | Autosave dialog at next open | Use autosaved version | External USB-C SSD for high track counts. Drive I/O meter. |
| Pro Tools | Setup, Disk Allocation (per track, per session). No second path. | No second copy | None | Offline volume: cannot record to its tracks, no reassign | Session Backups folder (project file only) | Avoid system drive. No figures. |
| Audition | No second path | No second copy | None | NSF | NSF | NSF |
| Cubase/Nuendo | Per-track "Set Record Folder". No second path. | No second copy | None | NSF | NSF | Time display uses the disk with least free space |
| Studio One | NSF | NSF | NSF | Startup and Recovery dialog after a crash | Media folder files (unconfirmed) | NSF |
| Audio Hijack | Recorder block save location, per block. Two blocks possible. | Live (Inference) | Same audio, own file, own format | NSF | NSF | NSF |
| Zoom F8n Pro | Menu, REC, Rec to SD1 / SD2. Same settings on both. | Live, two writes | Full take folder, same format and name | Card stops: the other card continues without interruption. Do not remove the failed card. | Read either card | Not found |
| Sound Devices MixPre II | Insert formatted USB drive in USB-A. Automatic. | After stop, copy | Copy of the files, SD is the only record target | Copy failure NSF. User can suspend the copy. | Read the thumb drive | Class 10 SD or better. Approved USB drives. exFAT. |
| Boom Recorder | NSF | NSF | NSF | NSF | NSF | NSF |
| Ardour / Mixbus | NSF | NSF | NSF | NSF | NSF | NSF |

## Best option per point

1. Where set: REAPER sets the path per project and the mode per track. Zoom sets it once per device. Inference: for a podcast recorder, one global setting with a per-session override is simpler than per-track modes.
2. Live or after: live is the only mode that survives a crash during the take. REAPER and Zoom write live. MixPre copies after stop, so a crash mid-take loses the copy. Best: live.
3. What the copy is: REAPER keeps raw files, hidden from the project. Zoom keeps a full take folder with the same name and format. Best: same format and same file name as the primary, in a folder the user can open without the app. This matches both the REAPER backup and the Zoom card.
4. Failure behavior: Zoom is the only vendor that states it: one path stops, the take continues on the other, and the user must not remove the failed card. REAPER states nothing. Best: copy the Zoom rule and add what no vendor documents, a visible warning in the app when either path fails.
5. Recovery: only hardware (Zoom, MixPre) is self-evident: read the card. No DAW documents recovery from its second copy. Best: document the folder and make the import path explicit.
6. Space and speed advice: Apple advises a dedicated external SSD. Sound Devices advises class 10 or better cards. REAPER lists conditions with no figure. Best: show the free space of both disks before the take, as REAPER does for one disk.

## Open questions for the plan

- REAPER: what happens on a secondary write error during a take. No vendor source. A probe on a real REAPER install would answer it. I ran no probe.
- REAPER: default value of "Record to audio path". No source.
- Hindenburg PRO: whether any hidden backup option exists. No source. The vendor support team could confirm.
- Inference: Audio Hijack with two Recorder blocks and two folders gives two live copies. Test before citing.
- Zoom F8n Pro: how the device signals a stopped card on screen. The pages I read do not say.

## Sources

- S1. REAPER, Multiple Disk Recording Paths (guide PDF): https://www.reaper.fm/guides/reaper_recpath_guide.pdf
- S2. REAPER, Up and Running: A REAPER User Guide v7.86 (PDF; sections Project Settings: Media, Recording, Audio preferences): https://www.reaper.fm/userguide/ReaperUserGuide786c.pdf
- S3. REAPER manual index page (lists the guides): https://www.reaper.fm/manual.php
- S3b. Third-party, REAPER blog "automatic recording backup" (unconfirmed): https://reaper.blog/2017/12/automatic-recording-backup
- S4. Hindenburg, PRO V2.02 Build 2610 release notes: https://hindenburg.com/release-notes-hindenburg-pro_version-2/pro-v2_02-build-2610/
- S5. Hindenburg, PRO shortcuts and options list: https://hindenburg.com/academy/shortcuts/shortcuts-hindenburg-2-pro/
- S6. Hindenburg, PRO guides index: https://hindenburg.com/academy/guides/guides-hindenburg-pro/
- S7. Hindenburg, knowledge base (session structure, missing audio files): https://hindenburg.uservoice.com/knowledgebase/articles/680065-missing-audio-files-or-no-sound
- S8. Apple, Logic Pro User Guide, Recording project settings: https://support.apple.com/guide/logicpro/recording-project-settings-lgcpbc10f1ea/mac
- S9. Apple, Save Logic Pro for Mac projects: https://support.apple.com/guide/logicpro/save-projects-lgcpce128e82/mac
- S10. Apple, Avoid system overloads in Logic Pro for Mac: https://support.apple.com/en-us/108295
- S10b. Apple, Use project alternatives and backups: https://support.apple.com/guide/logicpro/use-project-alternatives-and-backups-lgcpa158ef77/mac
- S11. Avid, Pro Tools Reference Guide 2026.4 (PDF): https://resources.avid.com/SupportFiles/PT/Pro_Tools_Reference_Guide_2026.4.pdf
- S12. Sound on Sound, multiple disk drives (third party, unconfirmed): https://www.soundonsound.com/techniques/multiple-disk-drives
- S13. Adobe, Audition help, recording audio and saving (excerpts via search; page returned 403): https://helpx.adobe.com/audition/using/recording-audio.html
- S14. Steinberg, Nuendo help, Setting the Audio Record Folder: https://www.steinberg.help/r/nuendo/15.0/en/cubase_nuendo/topics/recording/recording_audio_setting_the_audio_record_folder_t.html
- S15. Steinberg forum, recording to two drives (forum, unconfirmed): https://forums.steinberg.net/t/how-can-i-record-in-two-different-hard-drives-simultaneously/645595
- S16. PreSonus, Studio One Pro 7 Startup and Recovery Options (excerpt via search): https://support.presonus.com/hc/en-us/articles/30765230983821-Studio-One-Pro-7-Startup-and-Recovery-Options-in-Studio-One
- S17. Rogue Amoeba, Audio Hijack manual (Recorder block): https://rogueamoeba.com/support/manuals/audiohijack?print=true
- S18. Zoom, F8n Pro Operation Manual: https://zoomcorp.com/manuals/f8n_pro-en/
- S19. Sound Devices, MixPre II Series User Guide (v8.00): https://cdn.sounddevices.com/wp-content/uploads/2022/08/MixPre-II-v8.00.pdf
- S20. Pokitec, Boom Recorder product page: https://www.pokitec.com/products/BoomRecorder/
- S21. Ardour manual, Recording: https://manual.ardour.org/recording/ and https://manual.ardour.org/recording/the-recorder/
