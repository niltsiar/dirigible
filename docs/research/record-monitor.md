# Record monitor: how Hindenburg PRO, Logic Pro, and GarageBand let the user hear an input

Date: 2026-10-10

Question: how do the reference apps let the user hear the input of a track in the output (input monitoring)? Which control turns it on, is it automatic or manual, what do the apps say about latency, and how do they guard against feedback from speakers? Release 3 run 1 (F02 part, tester items B1.5 and B2.10) uses the answers.

## 1. Hindenburg PRO

- Control: "Right-click on the Arm Rec Button to choose monitor On / Off" [HB-RM]. The control is in a context menu of the arm button, not a separate button. A tester asked for a visible button because of this.
- What it does: "With Record Monitor On you can listen to the incoming signal on a track BEFORE begin recording." [HB-RM]. The page does not say whether the monitor continues during a take (unconfirmed). A tester asked to hear the input while recording.
- Mode: manual, per track. No source shows an automatic mode.
- Track header: the 1.21 guide lists name, volume, pan, record, monitor, mute, solo, and effects [HJ] p. 9.
- Latency: the 1.21 guide warns about latency on a microphone signal [HJ] p. 19. This run did not read the PDF again (the text did not extract). The claim comes from `document-window.md` section 8.
- Feedback guard: no Hindenburg source found (unconfirmed).
- Calls: Hindenburg tells the user to set Record Monitor On for the guest track, because the call app sends its sound to the Hindenburg virtual device and not to the speakers (`process-taps.md` section 5, [HK]). Inference: Dirigible taps the call with `CATapUnmuted` (`mixdown` in `Sources/DirigibleAudio/Capture/AppTap.swift`), so the call app still plays to the output, and an app track needs no monitor.

## 2. Logic Pro for Mac

- Control: "Click the Input Monitoring button (with the "I" icon) in the track header." "Click the Input Monitoring button again to turn off input monitoring for the track." [LP-IM]. The button works on a track that is not record-enabled [LP-SM].
- Modes: Logic has an automatic mode and a manual mode.
  - Automatic: with Software Monitoring on (a Core Audio preference), a record-enabled track with an input plays its input [LP-SM]. "If Auto Input Monitoring is turned on, you will hear the input signal only during the actual recording." "If Auto Input Monitoring is turned off, you will always hear the input signal." [LP-SM].
  - Manual: the I button. With it on, "the Record Enable button and the Auto Input Monitoring feature do not affect software monitoring" [LP-IM].
  - Punch recording: "you should use Auto Input Monitoring rather than the Input Monitoring buttons." [LP-IM].
- Latency: "Input monitoring always involves some latency." "The amount of latency depends on the audio hardware and the driver settings." "In certain configurations, it may be best not to turn on input monitoring, to obtain the best possible timing." [LP-IM]. The 9.1.6 manual tells the user to route the input directly to the headphones in that case [LP-SM]. The 2026 article: "smaller buffer sizes reduce input monitoring latency"; Bluetooth headphones or speakers as the output "also results in latency", so use them "for mixing or listening only" [LP-LAT].
- Feedback guard: no Logic source found (unconfirmed).
- Version note: the quotes of [LP-IM] come from the Logic Pro 10.1 help page, and [LP-SM] from the 9.1.6 manual. The current guide page [LP-IM-NOW] has the same title, but its text did not load. [LP-LAT] is dated 2026-05-27.

## 3. GarageBand for Mac

- Control: "Click the Monitoring button ... in the track header." The Smart Controls inspector has the same button [GB-BR]. "Click the Monitoring button again to turn off input monitoring for the track." [GB-IM].
- Mode: manual, per track. "You can turn on the Monitoring button on an unselected track to hear its input signal whenever you select the track." [GB-BR]. Inference: the monitor of a track that is not selected waits until the user selects it.
- Latency: no GarageBand source found (unconfirmed).
- Feedback: "When monitoring is turned on, your computer can pick up output from your speakers or monitors, causing unwanted feedback." "Using headphones rather than speakers to listen to your projects can help eliminate feedback." [GB-IM]. With the built-in microphone, "monitoring is turned off for all Electric Guitar tracks to avoid unwanted noise." [GB-IM]. The guitar page says to choose Off "to avoid feedback" with a microphone, On with headphones, and Off "If feedback occurs" [GB-GTR].
- Feedback guard: older GarageBand versions have a Monitor menu item "On with Feedback Protection". Apple says it "may give feedback warning messages when there is no feedback occurring", and the fix is to choose "On instead of On with Feedback Protection" [GB-FP] (2023-08-21). Whether the protection turns the monitor off is unconfirmed: only the warning is in a source.

## 4. Summary

| | Hindenburg PRO | Logic Pro | GarageBand |
|---|---|---|---|
| Control | Context menu of the arm button | "I" button in the track header | Monitoring button in the track header |
| Auto or manual | Manual | Both: arm plus Software Monitoring (auto), Auto Input Monitoring for punch-in, and the manual I button | Manual |
| Needs arm | Unconfirmed (the control is on the arm button) | No | No |
| During a take | Unconfirmed | Yes | Yes (inference: the guide says "as you play and record") |
| Latency note | Yes (secondary, not read again) | Yes, with buffer size, Bluetooth, and direct monitoring advice | None found |
| Speaker guard | None found | None found | Text advice; "Feedback Protection" warning in older versions; guitar tracks with the built-in microphone start with the monitor off |

Inferences for Dirigible (not decisions; the plan decides):

- A manual button per track is the common behavior. No reference app makes the monitor depend on the toolbar meter toggle.
- Every app warns about latency or feedback in text only. No source shows an app that blocks the monitor on built-in speakers. A block on the built-in speakers (F43) is our own guard, with no reference behavior. It is safe: the built-in microphone and the built-in speakers of a Mac are close together.

## 5. Open questions (probes, for the lead)

Decision 0044 answers these questions with probes P1 to P9.

- The latency from the built-in microphone, and from a USB microphone, to the headphones: a probe computes it from the input and output time stamps and the device latencies, with no loopback cable.
- The clock drift between a USB input and the built-in output, in ppm, over 30 min. Whether the built-in input and output share one clock domain (`kAudioDevicePropertyClockDomain`).
- Whether an output client (a second `AVAudioEngine` or an output IOProc) follows a change of the default output, and how long the headphone unplug takes to reach the data source listener.

## 6. The record monitor through the channel strip: fader, mute, solo, and plug-ins

Added 2026-11-28. This section answers six questions on the record monitor of a track in Logic Pro for Mac and GarageBand for Mac. It extends sections 1 to 5, [the mute and solo research](mute-solo.md), and [the track fader research](track-fader.md). It does not repeat them.

Grades: **P** is an Apple page that this research read in full. **U** is a user post. "Inference:" marks our reading. "Unconfirmed" means that no source answers. The Apple pages are the current pages of the Logic Pro for Mac guide (13.0 in its version list), read as HTML text. No probe, build, or test ran.

### Summary

| # | Question | Answer | Grade | Keys |
|---|---|---|---|---|
| 1 | Does the fader set the monitor level? | Logic: yes. Apple names a "monitoring level" and says fader changes affect it, not the recording level. | P | [LP-GA], [LP-BR] |
| 2 | Does mute silence the monitor? Does mute stop the recording? | Mute silences the channel strip. The monitor is the channel strip output (Inference). Effect on the recording: unconfirmed. | P and Inference | [LP-MT], [LP-GA] |
| 3 | Does solo of this track change the monitor? | No Apple text. A soloed track plays. Inference: the monitor plays. | Inference | [LP-ST] |
| 4 | Does solo of another track silence the monitor? | Apple: solo mutes all strips not soloed, except solo-safe strips. No record-enabled exemption in any Apple page. | P and unconfirmed | [LP-MS], [GB-ST] |
| 5 | Do plug-ins apply to the monitor? | Yes, in Logic. Low Latency Monitoring mode bypasses slow plug-ins on monitored tracks. | P | [LP-GA], [LP-PL] |
| 6 | Does the fader or mute change the recorded file? | Fader: no (P). Mute: unconfirmed. | P | [LP-GA], [LP-BR] |

### 1. Fader and the monitor level

- Logic has one setting that names the case: "Independent monitoring level for record-enabled channel strips checkbox: Allows the use of an independent monitoring level for record-enabled audio channel strips. This is off by default. After record-enabling a track, you can adjust the fader to the level you like. The original level is restored when you deselect the Record Enable button." [LP-GA] (P).
- The same page: "Adjustments to the fader do not affect the recording level; they only affect the monitoring level." [LP-GA] (P). So the channel strip fader acts on what the user hears while the track is record-enabled.
- The "Before recording" page tells the user to "Check the monitoring level, which controls the playback (or monitoring) level, not the recording level." [LP-BR] (P).
- The meter: "All channel strips feature a segmented level meter that shows the playback or input monitoring level. The input monitoring level is shown when you ready an audio track in preparation for recording." [LP-LV] (P).
- Software monitoring is a signal through the channel strip: "Select this checkbox to hear the incoming audio signal on the track you're recording or monitoring, including the processing of all plug-ins on the corresponding channel strips." [LP-GA] (P).
- Inference: with the checkbox off (the default), the monitor uses the one fader of the channel strip. The checkbox adds a second, temporary fader value for the time of the arm. No page says this in one sentence. The text "independent" and "the original level is restored" imply it.
- Heard at once: no Apple page says so (unconfirmed). Inference: the fader is a live control on the strip, so a change moves the monitor level with no restart. A fader change during playback has no documented fade or delay (see `mute-solo.md` section 8).
- Track header slider: "The level meter in a track's Volume slider shows the output volume for the track as the project plays. You can watch the level meter as you record to the track to see if clipping occurs on the track." [LP-TV] (P). The header slider and the channel strip fader are the same control: "the Mute and Solo buttons are equivalent to those in the header of the corresponding track" [LP-MS] (P) is the only page that says it for the buttons. For the fader, this is an Inference.
- GarageBand: no page links the Volume slider to the monitor (unconfirmed). The slider page says only: "The level meter in a track's Volume slider shows the output volume for the track as the project plays." [GB-TV] (P). The input level is a separate control: "adjust the Record Level slider" [GB-BR] (P). Inference: the GarageBand slider acts on the monitor as in Logic. Not checked.

### 2. Mute and the monitor

- Mute: "You can silence, or mute, a track so that you don't hear it when you play the project." [LP-MT] (P). "When you mute a track using the Mute button, the channel strip to which the track is assigned is muted; all tracks in the project that use the same channel strip are also silenced." [LP-MT] (P).
- "Plug-ins on the muted channel strip are still processed, however, so the system responds very quickly when tracks are muted or unmuted." [LP-MT] (P). So a muted strip keeps its plug-ins in the signal path.
- No Apple page says "mute silences the input monitor" in those words (unconfirmed). Inference: the monitor is the output of the channel strip (section 1, [LP-GA]), so a mute of the strip silences it.
- Mute while recording, effect on the file: no Apple page for Logic or GarageBand says whether a muted record-enabled track still records (unconfirmed). Inference: the take is the input signal. The fader "does not affect the recording level" [LP-GA] (P). A mute is a strip output switch like the fader. Whether the take is silent is not proven. A probe in Logic is the only check.
- A web search for user posts found no post that states it. Two Apple Community threads were not readable (the fetch returned a redirect). The search summaries are not quotes.

### 3. Solo of this track

- "You can solo a track, silencing all tracks that are not also soloed." [LP-ST] (P). "The Solo button turns yellow, and the Mute buttons of all unsoloed tracks flash blue." [LP-ST] (P).
- No page says what solo does to the monitor of the soloed track (unconfirmed). Inference: the soloed strip plays, and the monitor is on that strip, so the monitor plays at the strip fader level.
- Solo gives no gain change. Inference: no page mentions a level change from solo.

### 4. Solo of another track

- Logic: "The Mute buttons of all unsoloed channel strips flash blue, with the exception of external MIDI channel strips, or channel strips in a solo-safe state." [LP-MS] (P). The exceptions in the text are external MIDI strips, solo-safe strips, and strips in the signal flow of the soloed strip. A record-enabled track is not in the list.
- Signal flow: "The Solo button of an unsoloed track flashes yellow to indicate that the track is part of the signal flow of the soloed track, and so it isn't muted." [LP-ST] (P).
- Solo safe: "A red slash appears on the S of the Solo button, indicating that the channel strip is solo-safe. When you solo another channel strip, the channel strip no longer mutes." [LP-MS] (P). Control-click makes a strip solo-safe [LP-MS] (P).
- GarageBand: "You can make tracks solo safe. When you solo another track, the solo safe track no longer mutes." and "Control-click the Solo button in a track header." [GB-ST] (P).
- Conclusion: no Apple page says that a record-enabled track is exempt from solo (unconfirmed). Inference: with no exemption, a record-enabled track that is not soloed gets muted, and its monitor goes silent, unless the user sets solo safe. Two web search summaries (not read in full) point the same way: they suggest solo safe for an armed vocal track. A search summary of a GarageBand book of 2004 says to check that "you haven't muted this track, or soloed another one". Both are grade U and were not read. Treat them as leads.
- Open question: the most common gesture is that a user solos a backing track to hear a part while the guest track is armed. The Apple pages do not tell what the user hears. Dirigible can choose either rule. A rule with no exemption follows the pages literally.

### 5. Plug-ins on the monitored track

- Logic applies the plug-ins: "including the processing of all plug-ins on the corresponding channel strips" [LP-GA] (P). The "Before recording" page: "Enable software monitoring, which allows you to monitor incoming audio through any effects that are inserted into a record-enabled audio track." [LP-BR] (P). Match EQ is a channel strip plug-in, so it applies. This is an Inference: no page names Match EQ.
- Direct monitoring: "If your interface offers direct recording, you should use it and only use software monitoring if you're using effects on a record-enabled channel strip." [LP-BR] (P).
- Latency: "All plug-ins cause timing delays, known as latency, when processing audio. Small delays are not audible; however, the more processor-intensive a plug-in is, the bigger its latency will be." [LP-PL] (P).
- Low Latency Monitoring mode: "When you sing into a microphone or play a MIDI keyboard, you hear your signal delayed when monitoring through a track that contains high-latency plug-ins". Logic "automatically bypasses latency-inducing plug-ins that exceed a specific latency value and turns off any Aux sends on that track." [LP-PL] (P).
- Which tracks: "Low Latency Monitoring mode only affects the focused instrument track and any tracks on which the Input Monitoring or Record Enable buttons are active." [LP-PL] (P).
- Limit: the Limit slider sets "the maximum amount of allowed latency across the entirety of the current track's signal path (up to 30 ms)." [LP-PL] (P). The mode is "inactive when you bounce your project" [LP-PL] (P).
- Warning: "The sound may change when you turn on Low Latency Monitoring mode." [LP-PL] (P).
- Plug-in delay compensation (PDC): it applies to playback. "Logic Pro detects the channel strip with the maximum latency, and delays the other channel strips in real time" [LP-PL] (P). No page says that PDC applies to the monitor (unconfirmed). The monitor path of the armed track is the case that Low Latency Monitoring mode handles.
- The 2026 support article: "Certain plug-ins can contribute to input monitoring latency, particularly dynamics plug-ins with look-ahead functions." and "Low Latency Mode can help minimize the latency these plug-ins produce while recording." [LP-LAT] (P, read through the fetch tool summary, not in full text). Menu path in that article: Record > Low Latency Mode.
- Buffer: "The smaller the buffer size, the less latency you encounter when you monitor while recording using a microphone or a software instrument." [LP-AD] (P).
- GarageBand: no page for plug-ins on the monitored signal, and no page for a latency mode (unconfirmed). The effects page says only how plug-ins chain. No Apple source states that GarageBand effects are audible in the monitor.

### 6. Fader or mute and the recorded file

- Fader: "Adjustments to the fader do not affect the recording level; they only affect the monitoring level." [LP-GA] (P). This holds for the independent-monitoring setting. Inference: the same holds with the setting off. The recording level of an audio track is the input gain. Apple names the "Record Level slider" in GarageBand [GB-BR] (P). Logic names "the monitoring level, which controls the playback (or monitoring) level, not the recording level" [LP-BR] (P).
- Reaper, for comparison: "the recording level cannot be controlled by adjusting the Track's volume fader: that controls only the playback level." [RG p59] (P, from `track-fader.md`).
- Mute: unconfirmed (section 2).

### For Dirigible (inferences, not decisions)

1. Fader: the monitor follows the track fader at once. Logic has the same behavior, with an option for an independent value while armed.
2. Mute: the monitor goes silent. The take does not depend on the fader (P). Whether it depends on the mute is open.
3. Solo of this track: no change.
4. Solo of another track: Apple has no record-enabled exemption. Dirigible must choose. The gesture to decide is "solo a backing track while the guest track is armed".
5. Plug-ins: the monitor passes through the strip plug-ins. Dirigible has no Low Latency Monitoring equivalent in these pages. A plug-in with high latency is a user risk. Logic bypasses such plug-ins above a limit of up to 30 ms.
6. The file: the monitor gain, the mute, and the solo must not change the recorded data.

### Open questions (probes)

- Logic probe: arm a track, mute it, record 5 s, and read the region. Expected: the file has the input signal (Inference).
- Logic probe: arm a track with the monitor on, solo a second track with no solo safe, and listen. Expected: the armed track goes silent (Inference).
- Logic probe: arm a track and move the fader during the take. Does the level change at once, and does the file stay the same?
- GarageBand probe: the same three checks, plus effects in the monitor.

## Sources

- [HB-RM] Hindenburg support, "Record monitor on / off": https://hindenburg.uservoice.com/knowledgebase/articles/1911799-record-monitor-on-off
- [HJ] Hindenburg Journalist 1.21 user guide (Hindenburg Systems), hosted by willyurman.com: https://www.willyurman.com/teaching/handouts/Hindenburg_Journalist.pdf
- [HK] Hindenburg support, "Record internal sound on Mac - Zoom, Skype, etc." (read in `docs/research/process-taps.md` section 5): https://hindenburg.uservoice.com/knowledgebase/articles/1982517-record-internal-sound-on-mac-zoom-skype-etc
- [LP-IM] Logic Pro 10.1 help, "Turn on input monitoring for audio tracks": https://help.apple.com/logicpro/mac/10.1/en.lproj/lgcpbfbefa96.html
- [LP-IM-NOW] Logic Pro for Mac User Guide, "Use input monitoring with tracks": https://support.apple.com/guide/logicpro/lgcpbfbefa96/mac
- [LP-SM] Logic Pro 9.1.6 user manual, "Enabling Software Monitoring for Recording": https://help.apple.com/logicpro/mac/9.1.6/en/logicpro/usermanual/chapter_14_section_5.html
- [LP-LAT] Apple Support 105040, "Manage input monitoring latency in Logic Pro for Mac" (2026-05-27): https://support.apple.com/105040
- [GB-BR] GarageBand for Mac User Guide, "Before recording audio": https://support.apple.com/guide/garageband/gbnd4c2cc43e/mac
- [GB-IM] GarageBand for Mac User Guide, "Use input monitoring": https://support.apple.com/guide/garageband/gbnd4bc15233/mac
- [GB-GTR] GarageBand for Mac User Guide, "Set an input source for guitar": https://support.apple.com/guide/garageband/gbndbbe1df77/mac
- [GB-FP] Apple Support 101810, "GarageBand: Feedback Protection may be very sensitive with some USB mics" (2023-08-21): https://support.apple.com/en-ca/101810
- [LP-GA] Logic Pro for Mac User Guide, "General Audio settings": https://support.apple.com/guide/logicpro/general-audio-settings-lgcp0ed343a9/mac
- [LP-BR] Logic Pro for Mac User Guide, "Before recording audio": https://support.apple.com/guide/logicpro/before-recording-audio-lgcpb19de615/mac
- [LP-LV] Logic Pro for Mac User Guide, "Check channel strip levels": https://support.apple.com/guide/logicpro/check-levels-lgcp8e96d97b/mac
- [LP-MT] Logic Pro for Mac User Guide, "Mute tracks": https://support.apple.com/guide/logicpro/mute-tracks-lgcp08bafdee/mac
- [LP-ST] Logic Pro for Mac User Guide, "Solo tracks": https://support.apple.com/guide/logicpro/solo-tracks-lgcp58240315/mac
- [LP-MS] Logic Pro for Mac User Guide, "Mute and solo channel strips": https://support.apple.com/guide/logicpro/mute-and-solo-channel-strips-lgcpbc21a09d/mac
- [LP-TV] Logic Pro User Guide, "Set track volume levels" (10.7): https://support.apple.com/guide/logicpro/set-track-volume-levels-lgcp86b5c092/10.7/mac/11.0
- [LP-PL] Logic Pro for Mac User Guide, "Work with plug-in latencies": https://support.apple.com/guide/logicpro/work-with-plug-in-latencies-lgcpe11997ba/mac
- [LP-AD] Logic Pro for Mac User Guide, "Audio Devices settings": https://support.apple.com/guide/logicpro/audio-devices-settings-lgcpbb81aca5/mac
- [GB-TV] GarageBand for Mac User Guide, "Set track volume levels": https://support.apple.com/guide/garageband/set-track-volume-levels-gbnd79295c4f/mac
- [GB-ST] GarageBand for Mac User Guide, "Solo tracks": https://support.apple.com/guide/garageband/solo-tracks-gbnd1157ae2a/mac
- [RG p59] Reaper User Guide, as cited in `docs/research/track-fader.md`.
