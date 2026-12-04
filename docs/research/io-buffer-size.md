# Core Audio HAL IO buffer size: scope, restore rules, and what other apps do

Date: 2026-12-04

## Scope

Run 2026-12-04-record-monitor-buffer must cut the delay of the record monitor. This file gives the facts that the plan needs to choose between two designs:

- **A.** Request a smaller IO buffer on the input device (and maybe the output device) while the monitor plays, then restore it.
- **B.** Offer a buffer size setting, as Logic Pro does.

Grades after each finding:

- **(header)**: quote from the macOS 26.2 SDK headers on the development Mac. Keys HAL-H, HALB-H, HALD-H, ASP-H, AUP-H, AUC-H, AVS-H, AVE-H, AVIO-H.
- **(Apple page)**: Apple technical note or support page.
- **(Apple engineer)**: message of an Apple Core Audio engineer on the coreaudio-api mailing list. `lists.apple.com` returned HTTP 403 to `curl` on 2026-12-04. The text was read from the Wayback Machine copy of the same URL.
- **(code)**: open-source code, file and line at a pinned commit. No code is copied.
- **(community)**: user report, not a primary source. Use it as a lead for a probe only.
- **(unconfirmed)**: no primary source answers.

- **(probe)**: a probe of run 2026-12-04-record-monitor-buffer on one Mac (macOS 15.8.3, x86_64, 48 kHz). Section 8 gives the results.

## Summary

| # | Question | Answer | Grade |
|---|---|---|---|
| 1a | Scope, settable, units | Global scope in Apple's sample. Settable. Frames. | Apple page, header |
| 1b | Out of range value | Header gives an inclusive range. The HAL clips without an error (one report). | header, code (Chromium comment) |
| 1c | Per process or per device | Per client process. Two clients can use two sizes at once. | Apple engineer |
| 1d | Two processes ask for different sizes | The HAL mixes both. Each process runs at its own size. | Apple engineer, probe |
| 1e | What another app sees | Its own size, and no listener call. | probe |
| 2 | Release on exit or crash | A new process reads the old size after the holder exits. Crash: not probed. | probe, unconfirmed |
| 3 | AUHAL set and default device change | Set on the unit, global scope. The request does not follow a default device change. | Apple page, header, probe |
| 4 | macOS API | No `AVAudioSession` IO buffer API on macOS. Use the Core Audio property. | header |
| 5 | Apple notes | TN2321 only. TN2091 and the QA do not cover buffer size. | Apple page |
| 6 | Other apps | Logic: menu, no values or restore rule in Apple pages. PortAudio, JUCE, Ardour, RtAudio: set, never restore. | Apple page, code |

## 1. kAudioDevicePropertyBufferFrameSize

### 1.1 Scope, settable, units

- Units. "A UInt32 whose value indicates the number of frames in the IO buffers." (HAL-H, AudioHardware.h lines 945 and 946).
- Range. "An AudioValueRange indicating the minimum and maximum values, inclusive, for kAudioDevicePropertyBufferFrameSize." (HAL-H, lines 947 to 949).
- Settable. "This control is expressed by telling the audio system what I/O buffer size to use via the `kAudioDevicePropertyBufferFrameSize` property that can be set either with the `AudioObjectSetPropertyData` API or with the AUHAL Audio Unit `AudioUnitSetProperty` API." (TN2321, section "The I/O Buffer Size") (Apple page). Settable on a given device can differ: ask `AudioObjectIsPropertySettable` first (JUCE does, see 6.4).
- Scope. The header says only that the AudioDevice class has the scopes global, input, output, and play through (HAL-H, AudioHardware.h lines 900 to 904). It gives no scope for this property. TN2321 Listing 2 reads and sets it with `kAudioObjectPropertyScopeGlobal` and element master (Apple page). Chromium reads it "on a global scope" (code, 6.5). PortAudio and Ardour set it once per scope, input and output (code, 6.1 and 6.3). Inference: global scope is the documented form. The input and output scopes are accepted by the HAL, and the HAL probably maps both to the same value. No probe checked this inference.
- Deprecated byte form. `kAudioDevicePropertyBufferSize` is deprecated. The header says "(kAudioDevicePropertyBufferFrameSize: with multiple AudioStreams and the requirement that all streams' buffers represent the same amount of time, it doesn't make sense to set the buffer size in bytes ...)" (HALD-H, AudioHardwareDeprecated.h lines 549 to 553).

### 1.2 Value out of range

- The header gives only the inclusive range (1.1). It does not say what the HAL does with a value outside it. (unconfirmed in Apple text)
- Chromium comment: "we have found that AudioUnitSetProperty(PropertyBufferFrameSize) does in fact do this limitation internally and report noErr even if the user tries to set an invalid size. As an example, asking for a size of 4410 will on most devices be limited to 4096 without any further notice." (code, audio_manager_mac.cc lines 1143 to 1147). Chromium still clips the value itself before it sets it (lines 1149 to 1164).
- PortAudio sets the value, reads it back, and clips against the range only if the read back differs (code, pa_mac_core_utilities.c lines 636 to 700).
- Rule for the plan (inference from the three above): read the range first, clip the request, set it, read the value back, and treat the read back as the result. Never trust the return code.
- TN2321 shows how to read the range: `kAudioDevicePropertyBufferFrameSizeRange` with global scope (Apple page).

### 1.3 Per process or per device

- Apple engineer, 2013-03-26: "kAudioDevicePropertyBufferFrameSize represents the IO buffer size (in frames) for the client process." and "different clients can have different IO buffer sizes at the same time. For example, Logic might want an IO buffer size of 64 frames whereas iTunes is generally pretty happy with the default size of 512. The mix engine in the HAL handles dealing with the various buffer sizes ..." (Apple engineer, JM-2013).
- Apple engineer, 2005-10-19: "each process is allowed (encouraged even) to use the buffer size that best works for the application. So you can see many processes using several different buffer sizes." A second Apple message of the same thread: "you can have two or more clients simultaneously that are running at different I/O sizes - for eg, one client is doing 64 sample I/Os, the other 512. This is why it isn't propagated to the driver." (Apple engineer, JM-2005. The second quote is by William Stewart, quoted in the message of Jeff Moore.)
- Consequence: a request from Dirigible changes the IO size of the Dirigible client only. It does not change the IO size of another app. This is the strongest primary statement that supports design A.
- Within one process the value is shared by all users of the device. A Chromium engineer writes: "buffer sizes are shared among all active audio units for the same device" (mailing list, 2020-05-14, DC-2020) (community, process level). Chromium keeps its own count of streams per device and does not raise the size above the smallest request of its own streams (code, audio_manager_mac.cc lines 1119 to 1141). Reason in the code comment: "an existing stream can't handle buffer size larger than its requested buffer size".
- A cpal issue (2026-11-17) reports: after a stream with a fixed size on a device, "every later stream on the same device built with BufferSize::Default also runs at n, for the rest of the process. The device's own default size doesn't come back until the process restarts." (community, RustAudio/cpal issue 1427). It supports the process lifetime hold of 2, and the restart reset. Probe P2 confirms the reset after a process exit (section 8).

### 1.4 Two processes ask for different sizes

- The HAL "mix engine" handles the sizes (1.3). The text does not say which size the hardware cycle uses. The idea "the smallest request wins" is not in any Apple source that this research read. (unconfirmed)
- The header of the plug-in API says the nominal IO size in a cycle can differ from the size of the buffers that a client reads: "the actual IO buffers that get read/written might be a different size depending on whether or not any drift compensation is being applied by the Host." (ASP-H, AudioServerPlugIn.h lines 213 to 216). This is not an answer to the question.
- Impact on the plan: the latency of the monitor depends on the size that Dirigible asks for. The size that other apps ask for is not shown to change it in any source. Probe P2: two processes at 128 and 256 run at the same time, each at its own size (section 8).

### 1.5 What another app sees, and listeners

- Another process: the value read by another app is "the IO buffer size for the client process" (1.3). Probe P2: another process keeps its own size and gets no listener call (section 8).
- Listener in the same process: Ed Wynne (employer not stated, community), 2020-05-14: "CoreAudio will correctly keep the IO context properties unchanged until it has notified the client of the change via a property listener. It will also defer calling property listeners until after any outstanding IOProc callbacks have returned." and "CoreAudio does not wait for the callout to return before it updates the IO context properties and resumes calling IOProc callbacks." (community, EW-2020). The same writer says a read after a set can return the old value "(sometimes for many dozens of ms)" because the local process keeps a cache that a notification updates. Rule for the plan: after a set, wait for the property listener, then read. Do not read at once.
- Apple engineer, 2004-12-13, on drivers: "You can assume that they've handled it when their listener returns." and a change to the frame size "usually also implies a change to kAudioDevicePropertyBufferSize too" (Apple engineer, JM-2004). This is about the old plug-in model.
- Safe change while IO runs: Ed Wynne: "It is almost never safe to change the IO context properties whenever any IO context is running." His options: stop all running units before the change, or run the graph at a small fixed size that divides the device size (community, EW-2020 and EW-2020b, 2020-05-15). Apple engineer, 2004-12-09: "changing the IO buffer size involves reallocating the IO buffers" and needs a sync with the IO thread (Apple engineer, JM-2004b). Inference for the plan: set the size before IO starts, or stop IO, set, wait for the listener, start IO.

## 2. Release of the request when the process exits or crashes

- No Apple source answers. (unconfirmed)
- Evidence for a process lifetime hold: 1.3 (per client process, and the cpal report that the size stays "until the process restarts"). Inference: when the client process exits or crashes, the HAL drops the client, so its request ends. A crash then needs no restore code.
- Evidence about IOProc state: none. The header says no word about a request that stays when no IOProc runs. (unconfirmed)
- Related header text, read as a whole, does not change this:
  - `kAudioHardwarePropertyProcessIsMain`: "The main instance of the HAL is the only instance in which plug-ins should save/restore their devices' settings." (HAL-H, AudioHardware.h lines 533 to 535). It is about plug-in settings, not client IO size.
  - `kAudioDevicePropertyHogMode`: a `pid_t` of the process that owns exclusive access. "If the AudioDevice is in a non-mixable mode, the HAL will automatically take hog mode on behalf of the first process to start an IOProc." (HAL-H, lines 932 to 936). Hog mode is a device level, per process lock. It is not part of the buffer size request.
  - `kAudioDevicePropertyIOCycleUsage`: "how much of the client portion of the IO cycle the process will use" (HAL-H, lines 960 to 964). It is per process. It does not set the buffer size.
  - `kAudioDevicePropertyUsesVariableBufferFrameSizes`: sizes vary by a small amount for some hardware (HAL-H, lines 950 to 958). It does not apply to the question.
- Impact on the plan: the safe rule is "restore on every normal exit path, and expect the HAL to drop the request on a crash". Probe P2: a new process reads the old size after the holder exits with no restore. A crash was not probed (section 8).

## 3. AUHAL and the default output unit

- Set on the unit. TN2321 Listing 3: `AudioUnitSetProperty(inAUHAL, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0, ...)`. Range: `AudioUnitGetProperty(... kAudioDevicePropertyBufferFrameSizeRange, kAudioUnitScope_Global, 0 ...)` (Apple page). Chromium does the same on an output audio unit and calls the property "global scope, hence using element 0" (code, audio_manager_mac.cc lines 1091 and 1166).
- The unit property applies to the unit's current device. The current device is `kAudioOutputUnitProperty_CurrentDevice`, scope global, read and write (AUP-H, AudioUnitProperties.h lines 2426 to 2431). TN2091: devices "can only be set to the AUHAL after enabling IO" (Apple page).
- `kAudioUnitSubType_DefaultOutput`: "A specialization of AUHAL that is used to track the user's selection of the default device as set in the Sound Prefs." (AUC-H, AUComponent.h lines 288 to 290). Probe P6: after a default device change, the unit runs at the size of the new device, and the request stays on the old device (section 8). Design rule: listen to the default device property and set the size again on the new device.
- `kAudioUnitProperty_MaximumFramesPerSlice`: "the maximum number of samples it will be asked to produce on any single given call to audio unit render", scope global, UInt32, read and write (AUP-H, AudioUnitProperties.h lines 223 to 230). TN2321: "If an application has set the I/O buffer size to be larger than the default, it is vital that the application also set the value of `kAudioUnitProperty_MaximumFramesPerSlice` for each audio unit instance it is using." Without it, units return `kAudioUnitErr_TooManyFramesToProcess` (Apple page). This applies to a size larger than the default (512). A smaller size, as the monitor needs, is inside the default limit. Inference: no change of `kAudioUnitProperty_MaximumFramesPerSlice` is needed for a size below 512, but a restore to a larger old size needs a check.
- Default size. TN2321: "With OS X 10.9, setting this hint will increase the default I/O buffer size from `512` sample frames to `4096` sample frames." The note names 512 as the default (Apple page). The device may have another value. Read it before the change.

## 4. AVAudioEngine and AVAudioSession on macOS

- `AVAudioSession` is not available on macOS: `setPreferredIOBufferDuration:`, `preferredIOBufferDuration`, and `IOBufferDuration` are `API_UNAVAILABLE(macos)` (AVS-H, AVAudioSession.h lines 296, 297, and 402). The class is `API_UNAVAILABLE(macos)` (line 28). The C `AudioSession.h` route constants are also `API_UNAVAILABLE(macos)` (lines 223 to 233).
- `AVAudioEngine` has no property for the IO buffer size. The engine notification fires only on a change of "channel count or sample rate" of the hardware, not on a buffer size change (AVE-H, AVAudioEngine.h lines 885 to 887). Probe P8b: a buffer size write and a restore by a HALOutput unit in the same process, while an engine plays on the device, post no `AVAudioEngineConfigurationChange` (5 of 5 legs), and `isRunning` stays true. The engine renders at the new size, and the played audio gets 1 or 2 breaks at each write and each restore (probe).
- The I/O node gives the unit: `AVAudioIONode.audioUnit` is "The node's underlying AudioUnit, if any. This is only necessary for certain advanced usages." (AVIO-H, AVAudioIONode.h lines 117 to 123). Use it for `AudioUnitSetProperty(kAudioDevicePropertyBufferFrameSize)`, as in 3. The existing capture research already notes that the engine "can ignore the requested buffer size" (unconfirmed) (docs/research/capture.md, section 1). Chromium and TN2321 set it on the unit or the device and not through AVAudioEngine.
- `presentationLatency` of the I/O node "corresponds to kAudioDevicePropertyLatency and kAudioStreamPropertyLatency" (AVIO-H, lines 108 to 112). Use it to show the latency after a change.

## 5. Apple technical notes and sessions

- TN2321 "Saving Power During Audio I/O" is the only Apple page found that covers the property: set, range query, the one to one relation "For each sample frame the I/O buffer size is increased there is a corresponding increase of one sample frame more latency", and "An application has complete control over the size of the I/O buffer it uses." (Apple page). It says nothing about other processes or restore. Note the power effect: a smaller buffer wakes the CPU more often (TN2321, "The size of the I/O buffer controls the rate at which the audio stack will wake the CPU").
- TN2091 (Device input using the HAL Output Audio Unit): no text about buffer size or `kAudioDevicePropertyBufferFrameSize`. It covers the current device and "Allocate necessary buffers" only (Apple page).
- QA1631: not found by search. (unconfirmed)
- Apple Developer Documentation pages for the constants (`developer.apple.com/documentation/coreaudio/kaudiodevicepropertybufferframesize`) did not load their text in this research. (unconfirmed)
- WWDC session that states the per process rule: none found. (unconfirmed)
- The per process rule comes only from the mailing list messages in 1.3 (Apple engineer).

## 6. Other apps

### 6.1 PortAudio (Audacity backend on macOS)

- `setBestFramesPerBuffer` sets `kAudioDevicePropertyBufferFrameSize` on the device, with the input or output scope, then reads it back, then clips against the range (code, PortAudio/portaudio `src/hostapi/coreaudio/pa_mac_core_utilities.c` lines 636 to 700, commit `4587471`). `OpenAndSetupOneAudioUnit` calls it for input at line 1441 and for output at line 1459 of `pa_mac_core.c`. A comment there says "The callback never calls back if we don't set the FPB".
- The low latency default is 64 frames: `PA_MAC_SMALL_BUFFER_SIZE (64)` (`pa_mac_core.c` line 88), clipped to the device range (line 656).
- It registers a listener on `kAudioDevicePropertyBufferFrameSize` and updates the latency estimate when the value changes (`pa_mac_core.c` lines 1235 and 1236, 1200 to 1203).
- No restore: a search of both files for restore, original, and reset finds no code that puts the old size back. (code, negative result)
- Audacity does not set the property itself. It passes `suggestedLatency` to `Pa_OpenStream` (audacity/audacity `au3/libraries/au3-audio-io/AudioIO.cpp` lines 591 to 599 and 637 to 640, commit `9bac19d`). PortAudio turns the latency into a frame count (`pa_mac_core.c` lines 1712 to 1760, `CalculateOptimalBufferSize`).

### 6.2 JUCE (CoreAudio backend)

- `requestBufferSize` calls `setProperty(kAudioDevicePropertyBufferFrameSize, UInt32)` with the default global scope (code, juce-framework/JUCE `modules/juce_audio_devices/native/juce_CoreAudio_mac.cpp` lines 862 to 866 and 233 to 235, commit `654bdbc`). `setProperty` returns false when the property is not settable (lines 533 to 545).
- It reads the range with `kAudioDevicePropertyBufferFrameSizeRange` and offers each power of two in the range (lines 1965 to 1980). The default is 512, clipped to the range (lines 1987 to 1990).
- No restore: a search finds no code that puts the previous size back. (code, negative result)

### 6.3 Ardour (CoreAudio backend)

- `set_device_buffer_size_id` sets the property twice, once with the input scope and once with the output scope (code, Ardour/ardour `libs/backends/coreaudio/coreaudio_pcmio.cc` lines 693 to 704 (sets at 700 and 702), commit `b38ef9b`). `pcm_start` calls it for the input and output device (lines 776 to 781). It also adds a property listener for the frame size (line 885).
- `pcm_stop` (lines 627 to 660) removes listeners, destroys the aggregate device, and disposes the unit. It does not put the old buffer size back. (code, negative result)

### 6.4 RtAudio

- Reads the range, clips, and sets the property. With `RTAUDIO_MINIMIZE_LATENCY` it uses the minimum of the range (code, thestk/rtaudio `RtAudio.cpp` lines 1676 to 1700, commit `8dff74c`). A comment says "For multiple streams, I'm assuming we only need to make this setting for the master channel." No restore found.

### 6.5 Chromium

- `AudioManagerMac::MaybeChangeBufferSize` reads, decides, clips, and sets (code, `media/audio/mac/audio_manager_mac.cc` lines 1070 to 1175, commit `5b5a91d`). It lowers the size at once, but raises it only when no other stream of its own on the device asked for a smaller size (lines 1119 to 1141). It has no restore to the system default, only this "raise when safe" rule.
- A 2020 crash report in `MaybeChangeBufferSize` led to the advice "stop all running units before making any buffer size change" (community, 1.5).

### 6.6 Logic Pro

- Name and place: "I/O Buffer Size" pop-up menu, Logic Pro > Settings > Audio > Devices (Apple page, support.apple.com/105040).
- Text: "Determines the size of the buffer used by the audio hardware for both input and output. The smaller the buffer size, the less latency you will encounter when monitoring while recording" (Apple page, Logic Pro 10.2.1 help, `lgcpbb81aca5`). The same text is in the 9.1.6 manual. "In Logic Pro, smaller buffer sizes reduce input monitoring latency." "When recording, set the buffer to the lowest setting." "If you encounter system overload alerts, increase the buffer size to the next setting." "Logic Pro shows the resulting latency under the I/O Buffer Size menu." (Apple page, support.apple.com/105040).
- Values and default: no Apple page read lists the values or the default. (unconfirmed) The 2013 Apple engineer message uses 64 as an example of what Logic wants (1.3). It is not a menu list.
- Restore on quit: no Apple page says. (unconfirmed) By 1.3 the setting is per client process.
- Design B (a user setting) is the Logic model: the user picks a value, Logic shows the resulting latency, and Apple tells the user to take the lowest value that does not cause clicks.

### 6.7 Hindenburg PRO

- No buffer size or latency setting found in the public pages that this research read (hindenburg.com preferences, shortcuts, features). The pages list device choice, sample rate, bit depth, and an exclusive mode for Narrator. (unconfirmed for the product manual, which this research did not reach)
- The earlier file `docs/research/record-monitor.md` covers the monitor behavior of Hindenburg PRO.

## 7. Impact on the plan

All lines in this section are inferences from the findings above, not facts.

1. Design A is allowed by the per process rule (1.3). The request changes the size for Dirigible only. A restore is a courtesy to the next use of the device in the same process, not to other apps.
2. Design A needs these rules: read the range and the current size first; clip; set; wait for the listener; read back; use the read back as the real size (1.2, 1.5).
3. Change the size only when no IO of Dirigible runs on that device, or stop IO first (1.5).
4. Restore on stop of the monitor, on device change, and on quit. Treat a crash as a restore by the HAL (2), after the probe confirms it.
5. Several Dirigible users of one device (monitor and recorder) share one value. Keep a count per device, as Chromium does, and never raise the size above the smallest request of a live user (1.3).
6. A device change needs a new set on the new device (3).
7. No open-source recorder in 6.1 to 6.5 restores the size. This is not proof that the HAL needs no restore. It shows only that they ran with the per process model.
8. Design B alone does not remove the need for the rules in 2 to 6 if the setting applies a size to a device.

## 8. Probe results and open questions

The probes of run 2026-12-04-record-monitor-buffer ran on one Mac: macOS 15.8.3, x86_64, 48 kHz, the built-in microphone and speakers, and Loopback Audio. Each answer below is a measurement of that Mac (probe).

- P2, two processes (1.4, 1.5, 2). Process A sets 128 on the built-in microphone and runs an IOProc at 128 frames per call. Process B keeps 512 frames per call, reads 512, and gets no buffer size listener call. A at 128 and a third process at 256 run at the same time, each at its own size. A new process reads 512 after A exits with no restore. A set out of the range returns status 0 and clamps: 4097 reads 4096, and 10 reads 15 (1.2).
- P5, a write while a take writer runs. The sample time of the writer jumps by +768 frames at a write from 512 to 128, and by -768 frames at the restore.
- P6, a default output change (3). A `kAudioUnitSubType_DefaultOutput` unit with a request of 128 on the speakers renders 128 frames, then 512 on Loopback Audio, then 128 again on the speakers. The request does not follow the default output, and it stays on the speakers while the unit plays on another device.
- P8, the tap aggregate of an app. The private aggregate of a process tap runs at its own size (512), and its create, start, stop, and destroy write no size of its main sub-device. A main sub-device at 128 reads 128 at each step and gets no listener call (11 of 11 legs).
- P8b, an `AVAudioEngine` through a write (4). See section 4.

Points still unconfirmed:

- Release of the request on a crash, and with no IOProc (2).
- The value list and the default of the Logic Pro menu, and the Logic restore on quit (6.6).
- Any Hindenburg PRO buffer setting in its manual (6.7).
- The Apple documentation text of the constant, QA1631, and any WWDC session (5).

## Sources

- HAL-H: `CoreAudio.framework/Headers/AudioHardware.h`, macOS 26.2 SDK (`xcrun --show-sdk-path`). Lines 118 to 140, 533 to 535, 900 to 1010.
- HALB-H: `CoreAudio.framework/Headers/AudioHardwareBase.h`, same SDK. Lines 183 to 209 (scopes).
- HALD-H: `CoreAudio.framework/Headers/AudioHardwareDeprecated.h`, same SDK. Lines 549 to 560.
- ASP-H: `CoreAudio.framework/Headers/AudioServerPlugIn.h`, same SDK. Lines 213 to 216.
- AUP-H: `AudioToolbox.framework/Headers/AudioUnitProperties.h`, same SDK. Lines 223 to 230, 2426 to 2433.
- AUC-H: `AudioToolbox.framework/Headers/AUComponent.h`, same SDK. Lines 281 to 300.
- AVS-H: `AVFAudio.framework/Headers/AVAudioSession.h`, same SDK. Lines 28, 296, 297, 402.
- AVE-H: `AVFAudio.framework/Headers/AVAudioEngine.h`, same SDK. Lines 871 to 897.
- AVIO-H: `AVFAudio.framework/Headers/AVAudioIONode.h`, same SDK. Lines 108 to 123.
- TN2321: Apple, Technical Note TN2321, "Saving Power During Audio I/O - The kAudioHardwarePropertyPowerHint Property". https://developer.apple.com/library/archive/technotes/tn2321/_index.html
- TN2091: Apple, Technical Note TN2091, "Device input using the HAL Output Audio Unit". https://developer.apple.com/library/archive/technotes/tn2091/_index.html
- LP-IO: Apple Support, "Manage input monitoring latency in Logic Pro for Mac". https://support.apple.com/105040
- LP-AD: Apple, Logic Pro 10.2.1 help, Devices pane. https://help.apple.com/logicpro/mac/10.2.1/en.lproj/lgcpbb81aca5.html and Logic Pro 9.1.6 manual, https://help.apple.com/logicpro/mac/9.1.6/en/logicpro/usermanual/chapter_44_section_4.html
- JM-2013: Jeff Moore (Core Audio, Apple), "Re: Buffer size change property?", coreaudio-api, 2013-03-26. https://lists.apple.com/archives/coreaudio-api/2013/Mar/msg00152.html (read from `web.archive.org/web/2023/` copy).
- JM-2005: Jeff Moore, "Re: kAudioDevicePropertyBufferSize reported to IOAudioEngine?", 2005-10-19. https://lists.apple.com/archives/coreaudio-api/2005/Oct/msg00178.html (Wayback copy).
- JM-2004: Jeff Moore, "Re: kAudioDevicePropertyBufferFrameSize notification in a driver", 2004-12-13. https://lists.apple.com/archives/coreaudio-api/2004/Dec/msg00104.html (Wayback copy).
- JM-2004b: same thread, 2004-12-09. https://lists.apple.com/archives/coreaudio-api/2004/Dec/msg00083.html (Wayback copy).
- DC-2020: Dale Curtis (Chromium), "Thread safety around setting kAudioDevicePropertyBufferFrameSize?", 2020-05-14. https://lists.apple.com/archives/coreaudio-api/2020/May/msg00004.html (Wayback copy). Community, not Apple.
- EW-2020 and EW-2020b: Ed Wynne, replies in the same thread, 2020-05-14 and 2020-05-15. https://lists.apple.com/archives/coreaudio-api/2020/May/msg00005.html and https://lists.apple.com/archives/coreaudio-api/2020/May/msg00007.html (Wayback copies). Employer not stated. Community, not Apple.
- CPAL-1427: RustAudio/cpal issue 1427, "CoreAudio: BufferSize::Default keeps the buffer size an earlier BufferSize::Fixed stream set", 2026-11-17. https://github.com/RustAudio/cpal/issues/1427 (community).
- PA: PortAudio/portaudio, commit `4587471ea9f6b45e69f96c213f9d9512c2fff3b7`: https://github.com/PortAudio/portaudio/blob/4587471ea9f6b45e69f96c213f9d9512c2fff3b7/src/hostapi/coreaudio/pa_mac_core.c and `.../pa_mac_core_utilities.c`
- JUCE: juce-framework/JUCE, commit `654bdbc7a9db0dae90849b44abe91f339e9f0768`: https://github.com/juce-framework/JUCE/blob/654bdbc7a9db0dae90849b44abe91f339e9f0768/modules/juce_audio_devices/native/juce_CoreAudio_mac.cpp
- ARDOUR: Ardour/ardour, commit `b38ef9be00ffaaf297ea3cb72b84bbfb39d8904c`: https://github.com/Ardour/ardour/blob/b38ef9be00ffaaf297ea3cb72b84bbfb39d8904c/libs/backends/coreaudio/coreaudio_pcmio.cc
- RTAUDIO: thestk/rtaudio, commit `8dff74cc3f4056f1c147aec85fc95272a1792486`: https://github.com/thestk/rtaudio/blob/8dff74cc3f4056f1c147aec85fc95272a1792486/RtAudio.cpp
- CHROMIUM: chromium/chromium, commit `5b5a91d4e0a239b9e3cc7fb8962908da9c9a4cb2`: https://github.com/chromium/chromium/blob/5b5a91d4e0a239b9e3cc7fb8962908da9c9a4cb2/media/audio/mac/audio_manager_mac.cc
- AUDACITY: audacity/audacity, commit `9bac19d1692e1f87771d57cba8aeaef63a78653b`: https://github.com/audacity/audacity/blob/9bac19d1692e1f87771d57cba8aeaef63a78653b/au3/libraries/au3-audio-io/AudioIO.cpp
- HINDENBURG: https://hindenburg.com/data/functions/narrator-preferences-audio-record/ (no text found) and search results of hindenburg.com.
- Local: `docs/research/capture.md`, `docs/research/record-monitor.md`.
