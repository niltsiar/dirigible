# 0087. Bleed reduction: an offline two-pass echo canceller renders a new file of the mic clip, with a track as the reference

- Status: accepted
- Date: 2026-12-16
- Accepted: 2026-12-17, after the plan gates (2 rounds) of run `2026-12-17-bleed-removal`.
- Feature: F42 (Release 9 bullet 5), R14.
- Amends: 0004 (**Echo (R14)**: the offline bleed reduction is this record), 0002 (Folders: the canceller files in `DSP/`, the render files in `Render/`), 0057 (D3: the stored `Debleed` holds a track ID and the IDs of its reference take files. D4: a debleed request rebuilds its level and each level above; the unchanged rule of a debleed level compares the whole `Debleed`), 0064 (D2: the chain order is declip, debleed, rumble, hum, noise, deess. D6: a debleed level sits directly above the declip level, else it is the lowest level, and a debleed kind never joins a level), 0054 (the debleed level reads a second file, the reference, and `levelRequests` and the space check count the scratch folder. Interface: the debleed preview), 0024 (the session version of `<debleed>`), `docs/provenance.md` (the SpeexDSP notice), 0011 (`clip debleed`), 0041 (the tool `clip_debleed`), 0049 (`clip_debleed` is a long job with progress and Cancel), 0051 (the agent manual names `clip_debleed`), and 0063 (`clip_debleed` reads and writes audio files, so it is not a batch step: "debleed" joins the list of work that a batch cannot hold).

## Context

R14 asks the app to remove the remote guest's audio that leaks into the local microphone track. Release 9 bullet 5 asks for an offline step with the call track as the reference, and F42 accepts the clean file that the guest recorded, after F74 aligns it. This record covers the tracks of one take as the reference: the call track, and a named device track. The guest's file as the reference is later work (Alternatives). The research is `docs/research/bleed-removal.md`.

Facts of the research:

- **Apple.** macOS voice processing runs only while the engine renders to the audio device, not in manual rendering mode (`AVAudioIONode.h`). The voice processing unit takes no file and no reference input. `AUSoundIsolation` (0054) keeps each voice, so it keeps the bleed. No Apple framework removes bleed from a file.
- **Methods.** An echo canceller is a linear adaptive filter from the reference to the mic, a double-talk control, and a residual suppressor. MDF (Soo and Pang 1990), with the learning rate of Valin 2007 in SpeexDSP `mdf.c` (BSD), has no explicit double-talk detector: the learning rate drops in double talk and comes back after it, and a foreground and background filter pair (`TWO_PATH`) adds robustness. The frequency-domain adaptive Kalman filter (Enzner and Vary 2006) adapts the filter and the postfilter together and "does not require additional regularization or control mechanisms". No primary source gives its ERLE in double talk. WebRTC AEC3 (BSD) is a large C++ code base with Abseil. Neural models with a clear license run at 16 kHz only.
- **Reference apps.** Among the apps checked, only iZotope RX De-bleed removes bleed with a reference track: the user selects a part with bleed, clicks Learn, then Process; the tracks must be aligned within a few milliseconds. RX 12 adds a machine-learning mode with no reference and keeps this Classic mode. Hindenburg PRO says that Magic Levels "reduces microphone bleed", and names no reference and no method. Riverside and Zencastr cancel echo live or advise headphones.
- **Measures.** ERLE is valid only where the near end is silent. PESQ and POLQA need a commercial license.

Facts of the code:

- **Clocks.** Finalize fits a line through the host-time checkpoints of each segment (0004, **Finalize at stop**; `RateChoice`). It converts the segment from the fitted rate only when the drift over the segment at the nominal rate is more than 1 ms; else it converts from the nominal rate (rules 1 and 2). When it does not trust the fit, it converts from the header rate and sets `driftCorrected="false"` (rule 3). So a take file keeps up to 1 ms of drift against the host clock over a segment, two take files of one take keep up to 2 ms between them, and a rule 3 file keeps any drift. Each `<capture>` keeps its measured rate, `resampledFromRate`, and `driftCorrected`. The rest between the mic track and the call track is the output latency of the speaker and the sound path of the room: one lag for each segment pair. A device change starts a new segment (0006), and so a new lag.
- **Sync tools.** `syncLag` (0076) finds a lag by a 2 kHz correlation and a fine step at the session rate. Its match rule is for two copies of one signal. A host clip against the call track of another speaker scored 0.018 (0076, Context). `ClipConversion.convert` resamples in one step (0077 D5).
- **Limits of the sync tools.** The coarse step low-passes at 800 Hz (0.4 of the 2 kHz rate). The coarse and the fine search take the largest signed score, so an inverted path peaks on a side lobe. A position whose reference window has under 1e-4 (-40 dB) of the energy of the clip excerpt scores 0.
- **Speech runs.** `speechRuns` (0060) reads the mix of a track after the clip gain, the envelope, and the track gain, and marks the 50 ms windows over -40 dBFS (`DuckShape.defaults`).
- **Take time.** `TakeMap` (0061) gives the take time of each frame of a take file: a file whose capture ID equals its file ID. `Session.root(of:)` gives the source file of a rendered file and its offset.
- **Render path.** `renderRequest` is the one body of a clip render (0054, 0057, 0064). `Effect` cases are the stages of the chain in chain order. A stage reads one input file.

## Decision

**Names.** The user-facing name is "Reduce Bleed". The code name is `debleed` (`Effect.debleed`, `clip debleed`, `clip_debleed`).

**D1. A render, not a live stage.** Reduce Bleed renders a new 24-bit WAV of each run of the selected mic clips through the one render path (0054), as the repair effects of 0064 do. The origin keeps the link, so Restore Original gives back the mic audio (0057 D6). The canceller makes two passes over each run, and its state at a frame depends on each earlier frame, so a live stage cannot give each output frame as a function of the session only (0074 D2).

**D2. The chain place.** The chain order is declip, debleed, rumble, hum, noise, and deess (0064 D2). De-clip must read samples that no filter changed: a high-pass at 80 Hz before de-clip finds 0 of 541 clipped runs (0064 Context), and the canceller subtraction and the suppressor gain change the flat tops in the same way. De-clip changes only the clipped host peaks, so the bleed path that the canceller models is the same after it. A debleed level is alone in its level. It sits directly above the declip level of the chain, or is the lowest level when the chain has no declip level. A debleed request on a clip with other levels adds or rebuilds its level and renders each level above it again with its stored treatment (0057 D4). A declip request on a clip with a debleed level renders the debleed level again on the declip output, from the stored reference take files (D7). The debleed run reads the stitched mic of D4 step 2, so each sample of its input is the sample of the level under debleed of the clip that holds it. A request of a kind after debleed never reads the reference, so a rebuild reads it again only for a request that names debleed or declip.

**D3. The reference.** A track whose capture source is an app (`.app(bundleID:)`, 0029), in the take of the mic clip, is the automatic reference: the process tap records the signal that the call app sends to the speaker. With exactly one app track in the take, the request takes it, and the sheet selects it. A device track is a valid reference when the request names it (`--reference`, the sheet popup). The corpus call session records the call through a virtual device route. The sheet shows a caption for a device track: a co-host mic in the same room carries the host's voice, and the canceller removes it. The CLI prints the same caption on stderr, and `clip_debleed` puts it in its result.

For a device reference, the lag search of D4 step 3 starts at -50 ms. A pair lag under 0 ms on any pair refuses the whole request with the device text, before any write. The host's voice reaches the co-host mic after it reaches the host mic, so its path leads the mic, and a speaker path is causal. Probe (the host 20 dB under the co-host in the reference, the co-host bleed 20 dB under the host): a pair lag of -3.00 ms at a 3 ms path and -12.00 ms at 12 ms. A search from -10 ms finds +12.00 ms at 12 ms, and that render cuts 12 dB of host SI-SDR in host-only spans (50.45 to 38.26 dB). With the host 30 dB under, the pair lag is +3.00 or +12.00 ms, and the render keeps 40.6 dB or more of DT SI-SDR and 47.7 dB of host-only SI-SDR. An app reference searches from -10 ms.

The reference signal is the take files of the reference track, before any treatment: no clip gain, fade, envelope, Level Over Time ride, rendered level, track stage (match, EQ, compressor), pan, mute, or solo. A stereo take file is downmixed to mono. The render maps each frame of the mic run to the reference by take time (0061): the frame of the root take file of the mic clip (`Session.root(of:)`), its take time, and the frame of the reference take file at that take time. So an edit, a move, or a treatment of either track does not change the reference signal of a run. Where no reference take file covers a part of the run, the reference is silence there, and the output equals the input.

The reference take files are the root files of the clips on the reference track in the take of the mic clip. So a segment that `capture place --track` put on another track is not in the reference, and a segment put on the reference track is. The kind of a reference (app or device) comes from the capture of each reference take file: an app tap capture has the tap UID prefix. A track that recorded a device and is now routed to an app is a device reference for that take. A mic root file with no take time (not a take file, or a take anchor that is missing, as before 0021, or that does not read) refuses the request.

The request resolves the reference once, in `renderRequest` under the package lock of the job. With no named track it takes the one app track of the session that the job reads. The outcome holds the resolved `Debleed` that each front end reports. `ClipRenderRequest` has an init from `[EffectRequest]`. The resolve is the first step of `renderRequest`: it gives a request that holds only `.effect(.debleed(Debleed))`, so `checkRoles`, `levelRequests`, the unchanged rule, and `treatment` read only the resolved value. The preview start resolves the request in the same way before it makes the cache key. `clip debleed` and `clip_debleed` refuse clips on two or more tracks with the one-track text of D8.

**D4. Alignment.** The canceller gets the reference with the lag of each segment pair taken out, so its filter covers only the room. Each limit of the sync tools (Context) is a fallback or a refusal:

1. **Speech runs.** The speech runs of the reference signal (D3) mark the frames where the guest talks: the 50 ms windows over -40 dBFS (`DuckShape.defaults`). `speechRuns` reads the track mix, so it is not used. The threshold gives the same result between -50 and -30 dBFS.
2. **The alignment unit.** The unit is the segment pair of the root take files: a capture segment of the mic take file against a capture segment of the reference take file (0006: a device change or a tap rebuild starts a segment with a new latency). The render finds the pairs once for each take-file pair. The speech check, the lag, and the drift fit of every pair of the request run before the first pass of the stitched run, and the drift passes of all pairs finish first. Then the canceller runs once over each mic take file with a pair that renders, against a reference stitched from its pairs: each reference segment moved by the lag of its pair and read at its drift fit, and silence for a pair that does not render. So no filter state switches at a pair edge inside an output file.

   The run input is the stitched mic: the mic take file, with the span of each clip of the request that has a declip level, and its handles, replaced by the samples of its stored declip level file, and the raw take file outside those spans. A handle never replaces the span of another clip: each clip span reads the level under debleed of its own clip. Clips of one take file can have different declip settings, and a declip level file covers only its clip span and its handles, so no one declip of the whole take file holds for each clip. When two clips of the request cover the same take file samples with a different level under debleed (another declip level file, or one against none, as with a pasted copy), the stitched mic cannot hold both. The later clip in timeline order is skipped, keeps its file, and counts in the result. Clips that overlap with the same level under debleed read one span. With a clip that has a declip level, the stitched mic goes to a scratch file (D12).

   Each clip run reads its span from the run output of its mic take file. So the time and the scratch of a render follow the length of those take files: a 1 s clip of a 60 min take file costs the 60 min run. Probe (a lag step of -20 ms and +20 ms at a reference segment change): the stitched run keeps 36.98 dB of ERLE in the 50 ms after a -20 ms step, the same as with no step. After a +20 ms step, where 20 ms of the guest is in no file, it gives 12.17 dB. Two pair runs joined by a hard switch give 0.20 and 6.80 dB, and joined by a crossfade of 10 to 42.7 ms 1.93 to 11.17 dB.
3. **The lag search.** The search covers lags from -10 ms to +1 s for an app reference. A lag under 0 is not physical: the tap records the call before the speaker plays it. A device reference searches from -50 ms (D3). For each 60 s cell of a segment pair (the grid of 0077 D6), the coarse 2 kHz correlation and the fine step measure the lag of the reference against the mic, on the reference speech runs of the cell dilated by 1 s; a cell with no reference speech run gives no point. The mic is the excerpt and the reference is the window, as in 0077, so the energy floor drops only a position where the reference is 40 dB or more under the mic. The search takes the peak of the absolute score: a negative peak is the lag of an inverted path, and the filter learns the sign. A cell that fails the match rule of step 6 gives no point. A pair shorter than a 60 s cell is one cell. Probe on 30 s pairs: 15 of 20 match at 20 dB under the host, 6 of 20 at 30 dB, none with no bleed; the lag errors are -1.04 to +22.33 ms, inside the 30 ms pre-span of D5.
4. **The lag of a pair.** The lag of a segment pair is the lower median of its matched cells. A pair with 10 or more cells with reference speech needs 2 or more matched cells whose lags differ by 20 ms or less, and its lag is the lower median of the matched cells that have such a partner. So one false cell of a long pair gives no lag. Probe: real zero bleed (two takes and one mic against its call moved by 300 s and 900 s) matches 0 of 206 cells. The 600 s conversation sets that give a lag keep it, and b50 (1 matched cell) gives none. The window is 20 ms: the cells of RT60 0.6 s b30 lock on the direct path and on a reflection 16.4 ms later, and a drift of 40 ms over 180 s moves the two matched cells of a 600 s pair 12.0 ms apart. A pair with fewer speech cells keeps the lower median of its matched cells: a 180 s pair with a drift of 10 to 40 ms matches 1 of 3 cells. No line through the cell lags gives the drift: the cell lags have errors up to 1 ms and lock on an early reflection up to 16.6 ms late, so such a line cannot reach the drift precision that the canceller needs.
5. **The drift pass.** A forward pass 1 over the pair keeps a snapshot of the foreground filter every 2 s. A snapshot counts when the reference talks in half of its interval or more. The delay of each snapshot against the middle snapshot is the peak of their GCC-PHAT cross-correlation in 300 Hz to 4 kHz, upsampled by 8. The drift is the median delay slope from each counted snapshot to the first counted snapshot 60 s or more after it; a pair whose counted snapshots cover less than 60 s takes the span from the first to the last. A head move changes only the slopes of the snapshot pairs that span it.

   The bar is a total over the pair, not a rate. The ERLE that a drift left in the reference costs follows its total (0.025 ms: 2.3 dB over 180 s and over 720 s; 0.05 ms: 4.7 and 5.9 dB), not its rate (0.278 ppm: 4.7 dB over 180 s, 11.8 dB over 720 s). A pass settles when it finds 0.025 ms or less. Else its drift adds to the summed fit, and the next pass reads the original reference resampled once at the sum, with the block converter of `ClipConversion` (0077 D5) into a scratch file. No resample reads an earlier resample. At most 3 passes. With no settle, the pair renders with the measured fit of least drift when that drift is 0.05 ms or less. Else the pair does not render, with the drift finding.

   Probe: the drift pass finds a drift left within 0.0013 ms. It finds 1.985 ms for 2 ms and 0 for none, and gives 35.6 dB at 2 ms and 36.0 dB at 10 ms over 180 s (no drift: 36.3 dB). Over 720 s, a 2 ms drift with three head moves settles in 2 passes at a fit of 1.995 ms, and gives 37.27 dB against 37.44 dB with the same moves and no drift pass. The median of all snapshot pair slopes reads 0.317 ms of the moves as drift there and gives 28.84 dB. Spans of 20 and 30 s read 40 ms as 24.6 and 23.2 ms in pass 1. A span of 40 s lets the 2 s louder passage move the fit by 0.035 ms, and 60 s by 0.002 ms. A 2 s reference passage 23 dB louder moves the fit by 0.0053 ms: GCC-PHAT here whitens the filter snapshots, not the audio (compare 0076, Alternatives).
6. **The match rule.** A cell matches at an absolute peak score of 0.08 or more and a ratio of 1.5 or more. The rule has its own value in `BleedLag.swift`, so `MatchScore.isMatch` of 0076 keeps its rule for sync. Probe on a 600 s conversation: 8 of 10 cells at 20 dB under the host, 1 at 50 dB, none with no bleed. Negative controls match no cell: an unrelated speech reference, a far-end echo (the host in the reference 20 dB under the guest, 250 ms late), and a burst that both tracks hold at -20 dB at the same time (0 of 10 each). A music bed that both tracks hold is a shared path: it matches (2 of 10 cells at 0 ms), and the canceller removes the music, which holds no host voice.

**Outcome of a pair.** A pair with no reference speech, no lag, or no drift fit does not render. An intro pair passes its span through sample for sample. A pair after a pair that renders passes through sample for sample from one filter span (M blocks, 298.7 ms at 48 kHz) after its start. Before that, the estimate of the earlier pair runs on with a silent reference and removes its room tail. Probe: 36.22 dB of ERLE in the 50 ms after the edge against 0.00 dB for a hard switch to the mic, and the mic exactly from 282.6 ms on. The clips of a pair that does not render count in the result ("Reduced bleed in 2 clips. 1 clip had no guest speech."). A clip whose pairs all do not render keeps its file and gets no level. The rule is for each clip, not for each run of `clipRuns`: one run can join an intro clip that keeps its file and a talk clip that renders. The request refuses only when no pair renders: with the drift text when a pair has a lag and no drift fit, else with the no-bleed text of D8. A device pair lag under 0 ms is no pair outcome: it refuses the whole request (D3). Each other outcome changes only the runs of its own pair.

**D5. The canceller.** A partitioned-block frequency-domain adaptive filter (MDF) at the session rate: a Swift port with `vDSP_DFT_zrop` (as `WaveformMatch`). The learning rate follows Valin 2007, with the foreground and background pair of `mdf.c` (`TWO_PATH`). The rules of `mdf.c` that the Swift code ports carry the SpeexDSP BSD notice (NOTICE, `docs/provenance.md`).

- **No filter on the output path.** The output is the untouched mic minus the filter output, so where the filter output is 0 the output equals the mic sample for sample (the null test of D9). A DC notch or a pre-emphasis may act on the adaptation path only. SpeexDSP `mdf.c` as a C target fails this: its input DC notch gives -58.4 dB in its notched domain and -7.1 dB against the raw input.
- **Filter span.** 30 ms before the lag and 250 ms after it: M 14 partitions of 1024 frames at 48 kHz. A lag on a reflection 15.3 ms late with a 10 ms pre-span gives 4.3 dB; with 30 ms, 36.4 dB.
- **Block size.** The block N is the power of 2 nearest 1024 x rate / 48 kHz, and M keeps the span: N 1024 and M 13 at 44.1 kHz, N 1024 and M 14 at 48 kHz, N 2048 and M 14 at 96 kHz, N 4096 and M 14 at 192 kHz. Probe (FFT work for each second against 48 kHz): 2.18 x at 96 kHz with N 2048, against 3.58 x with N 1024 and M 27; 4.73 x at 192 kHz with N 4096, against 13.45 x with N 1024; 0.86 x at 44.1 kHz. On the linear set at 96 kHz, N 2048 gives 35.34 dB of ERLE and 42.17 dB of DT SI-SDR (48 kHz: 36.65 and 43.18 dB).
- **Channels.** A mono mic clip gets one canceller. A stereo mic clip gets one canceller for each channel, each with the mono reference of D3.
- **TWO_PATH** stays in each pass (+0.5 to +2.2 dB on the linear sets). It does not recover the gated pass 2 after an echo path change (3.9, 12.1, and 2.6 dB in the 20 s after a new room, a volume step, and a head move).

The passes:

- **Pass 1** runs forward over the run and marks double talk: the frames where the mic power after the filter is over the predicted echo power by a factor of 2 (3 dB, the cap of 0.5 that `mdf.c` puts on its residual-to-error ratio) while the reference talks.
- **Pass 2** starts from the weights of pass 1 after 30 s of reference speech, or after half the reference speech of the run (D4 step 2) when the run has under 60 s of it. It adapts only in the reference speech runs outside the double-talk marks of pass 1, with 200 ms of hold on each side, and writes the output. So the first seconds of a run are clean, and the host's voice in double talk does not move the weights. Probe on a 28 s pair with 21.2 s of reference speech: half gives 22.6 dB ERLE and 39.1 dB DT SI-SDR. The weights at the end of the reference speech, after its double talk, give 16.9 dB. Each 20 s span of a 180 s run output gives 36.0 to 37.2 dB, so a short clip reads its span from the run output of its mic take file.
- **Two directions.** Pass 1 and pass 2 also run on the reversed pair (the reversed mic delayed by the filter span, so the backward filter models the same causal lags). For each block, the output takes the direction with less error energy, summed over a 1 s window of the blocks that not both directions mark as double talk. A window with no such block takes the forward output. A switch fades over one block. The backward direction knows the new path at a change, because it comes from the end: 21.2, 21.4, and 16.9 dB in the 20 s after the three changes. The cost is 5 to 16 dB of double-talk SI-SDR, which stays at 29.3 dB or more.

**D6. The residual suppressor and Strength.** After the filter, a spectral gain for each bin cuts the residual echo: a Wiener gain from the residual echo estimate (the filter output power times a leak factor that pass 1 measures), smoothed over time so it makes no musical noise, applied only in the reference speech runs of D4. The leak factor is the regression of the residual on the filter output, `Pey / Pyy`, with a floor of 0.005 (`MIN_LEAK`, 33 dB) and a cap of 1. The time smoothing is a recursive average with the weight `frame_size / sampling_rate` of the new frame: 0.0213 at 1024 frames and 48 kHz and at 2048 frames and 96 kHz, 0.0232 at 44.1 kHz. That weight and a fast weight of 0.5 differ by under 1.6 dB.

Strength is the largest cut of the suppressor: a whole 0 to 20 dB, standard 10. At 0 the output is the linear filter output only. Outside the reference speech runs the gain is 1.

The suppressor frame is the block N of D5. The synthesis is a 50% Hann overlap-add (hop N/2). At each edge of a reference speech run, the gain moves between 1 and the gain of the run over 4 hops (2N frames, 42.7 ms at 48 kHz). Probe (a 200 Hz and a 1 kHz tone at -20 dBFS through a run edge at the gain floor; the largest change of the Hilbert envelope over 1 ms): rectangular blocks 14.50 and 22.53 dB, a click; the overlap-add with a gain step at one frame 5.71 and 5.47 dB; a fade over 2 hops 3.46 and 3.39 dB; over 4 hops 2.54 dB; over 8 hops 1.71 dB. The bar is 3 dB. A hop whose gain is 1 in both of its frames gives its input samples, not the overlap-add sum, so a span that passes through keeps each sample exactly (the sum differs by up to 1.5 steps of a 24-bit sample).

**D7. Format.** `<debleed track="<track id>" decibels="<0-20>">` with one `<file id="<file id>"/>` child for each reference take file of the render, in take order, as the one child of its `<origin>`. It is stored at the next free session version at the build (0024 P7; version 27 at the time of this record, `debleedSessionVersion`, after `deessSessionVersion` 26). The format follows these rules:

- A reader of an older version refuses the file (0024). `Treatment.fileVersion` gives the debleed version when the treatment holds a debleed kind.
- `Treatment.init?` gives nil for debleed with any other kind, so a debleed level is alone in its treatment (D2) in the type, not only in `levelRequests`. The reader refuses such an `<origin>`.
- The stem suffix of a debleed level is " RB" (`Treatment.suffix`).
- The reader refuses `decibels` outside 0 to 20, a version under the debleed version with the element, and a `<debleed>` with no `<file>` or with a file ID that the pool does not hold (`check(_:of:)`).
- `Debleed.init?` refuses a track ID that is not storable in a session (`isStorableInSession`).
- A track ID that no track holds reads: the ID is the default of the next request only. A new request that names a missing track refuses (D8).
- The reference take files are stored because the level needs them to render again (a declip request under it, D2). `Session.filesInUse` holds them, so Remove Unused Files keeps them after the call clips are deleted, and `removeFile` refuses them with `fileIsSource`.
- The unchanged rule of 0057 compares the whole `Debleed`: the track, the Strength, and the reference take files. So a request with another set of reference take files (a segment placed on the reference track) renders again, and the same request on the same take files renders nothing. An edit never changes a take file.
- The Inspector row reads only the Strength, with no track lookup.

Sketch (DirigibleCore, `Treatment.swift`):

```swift
public struct Debleed: Hashable, Sendable {
    public static let strengths: ClosedRange<Int> = 0...20
    public let reference: TrackID
    public let decibels: Int            // init? refuses a value outside strengths
    public let files: [FileID]          // the reference take files of the render, in take order; not empty
    public init?(reference: TrackID, decibels: Int, files: [FileID])  // nil: a track ID that is not storable
}
// Effect gains `case debleed(Debleed)`, after declip and before rumble in chain order (D2).
// ClipRenderRequest: `EffectRequest.debleed(reference: TrackID?, decibels: Int)`, resolved to a
// `Debleed` in renderRequest under the package lock (D3). `ClipRenderRequest.init(_: [EffectRequest])`
// builds an unresolved request; the resolve gives one that holds only `.effect(.debleed(Debleed))`.
```

**D8. Front ends (0011, CLI parity).** One command, `dirigible clip debleed <package> <clip>... [--reference <track>] [--strength <0-20>]`: with no `--reference`, the reference is the one app track of the take. One tool, `clip_debleed`, with the batch role `.alone` (0063), because it reads and writes audio files; it is a long job with progress and Cancel (0049). A clip on a music or effects track is refused (`Treatment.accepts`).

The app item is Tools > Reduce Bleed..., after Repair Sound and before Restore Original Audio, and the same item in the clip context menu. The sheet "Reduce Bleed for N Clips" is in the pattern of Repair Sound (0064 D8). It has these parts:

- A Reference popup: app tracks first, the one app track preselected, and a caption for a device track.
- A Strength slider from 0 to 20 dB in 1 dB steps, with the default 10 and the help line "A high value can cut your voice when both people talk."
- Preview with Result and Removed Sound (0054).

A static fault (the reference is the track of the clip, the reference has no take file, a file fault, clips on two or more tracks) disables Preview and Reduce Bleed with one grey line. An alignment finding (no speech, no lag, no drift fit, a device reference that holds the host) shows in the sheet after a Preview, or in a banner after a render with no Preview. The texts are:

- No bleed: "No bleed found. The guest is not in this microphone track. Nothing changed."
- Drift: "The two tracks drift apart too much to align. Nothing changed."
- Device: "This track holds your voice, so Reduce Bleed would cut it. Choose the call track."
- Result counts: "Reduced bleed in 2 clips. 1 clip had no guest speech." A clip skipped for an overlap (D4 step 2) has the reason "1 clip overlaps another clip with a different repair."

No text says "failed" or "error". The sheet works on the selected clips of one track. A range takes each whole clip that it touches. Clips that cannot run are skipped and counted. The render closes the sheet and shows the steps and Cancel in the 0049 banner, and the Mac stays awake. The clip Inspector Effects show the read-only row "Reduce Bleed <n> dB"; Restore Original Audio and Undo remove it. The item is disabled during a take, an import, a paste, a split, and a render, and for a clip on an app track (an app track records no room). An archived session, a take that waits for finalize, playback, and a sync or drift job give the item the state of Repair Sound.

- **Preview.** The preview window of 0054 is 10 s with up to 1 s of lead-in, too short for the alignment and pass 1. So the `EffectPreview` actor runs the analysis of D12 once on the whole run, as a long job with progress and Cancel (0049), and every window and the render read its cache.
- **Refusals.** The render refuses before any write, each with its own `ClipRenderError` case:
  - a reference that is the track of the clip;
  - a new request that names a track that is gone;
  - a take with no app track, or with more than one when the request names none;
  - a mic clip whose root file is not a take file (an imported file, a drift-fixed file), or has no take time (D3);
  - a reference track with no take file in the take of the mic clip;
  - clips on two or more tracks;
  - a device reference with a pair lag under 0 ms (D3);
  - no segment pair of the request renders (D4, outcome of a pair), with the drift or the no-bleed text.

  A device track that the request names is no refusal when its pair lags are 0 ms or more. A missing or unreadable file of the mic or of the reference refuses the render with the file ID and the `MediaFault` (`checkMedia`, as 0076 **File faults**); it never reads as silence.
- The UI strings follow 0010 and the UI panel of the build run.

**D9. Test material and measures.** A synthetic mic signal is host + g x (guest convolved with h) + noise, with the host, the guest, and h known.

- Voices: two corpus voices in the probe folders, never in git. The test material in git is speech-shaped noise and tones. The slice that writes the canceller measures each bar on it before the Swift code, and a miss there is a criterion change before code.
- Room h: an image-source response of our own code (reverberation 0.2 to 0.8 s), and one measured response of a real room: a log sweep on the speaker, recorded by the mic, and deconvolved (a manual check of the build run).
- Sets: linear; a soft clip before the room; a change of the echo path in the run (a new room, a volume step, a head move); a lag step up and a lag step down at a segment change; a reference drift of up to 2 ms over a segment (finalize rules 1 and 2) and of 1000 ppm (rule 3); an inverted path; a reference noise floor of -50 dBFS; a zero-bleed control (headphones: no guest in the mic); an edited and treated reference (clip gain, envelope, fades, a rendered level, a track compressor), which must give the same output as the plain reference.
- Spans: guest only, host only, and double talk at -10, 0, and +10 dB host to bleed; bleed at -20, -30, -40, and -50 dB under the host.
- Strength: each set at 0, 10, and 20 dB.
- Measures: ERLE in the guest-only spans; the SI-SDR of the output against the clean host in the host-only spans and in double talk; at Strength 0, a null test in the host-only spans where the reference is digital silence (output equals input); in the zero-bleed control, the output differs from the input by 40 dB or more under the input.
- Speed: the drift passes, the four canceller passes, and the suppressor of a 60 min run at 48 kHz take 0.1 of real time or less, with the machine named in the bench log.

The bars below come from the final design probe, each with margin for the build run:

| Set | Bar |
|---|---|
| Linear, Strength 0 | ERLE 25 dB (probe 36.7), host SI-SDR 35 dB in double talk (43.2) |
| RT60 0.6 s, Strength 10 | ERLE 25 dB and 30 dB (29.3, 32.9) |
| Soft clip | ERLE 12 dB and 10 dB of SI-SDR over the input (14.7; 34.5 against 19.9) |
| After each path change (new room, volume step, head move) | 15 dB in the change span and 18 dB in the next (21.2 and 27.2; 21.4 and 35.6; 16.9 and 20.1) |
| Zero bleed | 40 dB under the input (-59.5) |
| Drift of 2 and 10 ms over 180 s | 30 dB (35.6, 36.0) |
| Real bleed take recorded by the app on a laptop, Strength 10 | guest-only ERLE 10 dB (12.97 and 12.08 at speaker volumes 60 and 40; Strength 0 gives 9.12 and 10.19), and host-only frames within -40 dB of the input |

The limit of the real take is its room path (coherence about 0.9): the linear filter cannot cut more of it. The lag rule matched 4 of 4 cells on each real take (81.67 and 77.58 ms), and a take with no bleed matched 0 of 20 cells.

**D10. Probes and what stays open.** Probe P1 compared the method on the sets of D9, and probe P2 measured the alignment of D4. The two-pass MDF port beats SpeexDSP run twice by 7.6 dB or more. SpeexDSP run twice with no reset equals one run within 0.4 dB. The real bleed take (U3) ran in the build run. The two-pass PBFDKF and ViSQOL did not run. A warm restart of pass 2 at a `TWO_PATH` copy event, and the best fit of the resample after 3 drift passes, are later work.

**D11. Module placement.** DirigibleCore reads no audio (0002). The DSP has no session type, so its tests feed arrays. The render path stays the one body of `renderRequest` (0054). A file stays under 380 lines. The shared sync tools (`Decimator`, `CoarseScores`, `fineShift`, internal in DirigibleAudio) are reused, not copied.

- DirigibleCore holds `Debleed` and `Effect.debleed` (`Treatment.swift`) and the format (`SessionXML+Effects.swift`, `SessionReader+Origin.swift`, `SessionWriter.swift`).
- DirigibleAudio/DSP holds the array-level DSP: `BleedCanceller.swift` (one MDF pass with `TWO_PATH` and the marks), `BleedCanceller+Directions.swift` (two passes in each direction and the block choice), `BleedDrift.swift` (the drift pass), `BleedSuppressor.swift` (D6), and `BleedLag.swift` (the cell match of D4 on the sync tools).
- DirigibleAudio/Render holds the session side: `DebleedReference.swift` (the reference signal by take time, D3, with `TakeMap` and `Session.root(of:)`), `DebleedRender.swift` (the level render, the refusals, the scratch files, progress, Cancel), and the debleed cases of `ClipRenderPlan.swift` (`levelRequests`, the unchanged rule).

Sketch (DirigibleAudio/DSP, the interface that the render calls):

```swift
/// Forward and backward block reads of one span; an array form for tests, a take-file form,
/// a stitched reference form (the reference segments of a mic take file, each moved by the lag of
/// its pair and read at its drift fit, silence for a pair that does not render; D4 step 2),
/// and a scratch-file form. No pass holds a whole signal.
protocol BleedBlockSource { var frames: Int { get }; func read(_ block: Range<Int>, into: UnsafeMutableBufferPointer<Float>) throws(BleedFailure) }
struct BleedCanceller {
    struct Parameters { var blockSize: Int; var partitions: Int; var margin: Float = 2; var hold = 0.2; var warmSeconds = 30.0
                        init(sampleRate: Int) /* N and M of D5 */ }
    /// Pass 1 and pass 2 of one direction. `reference` is aligned (lag moved, drift resampled).
    /// Writes e and y and the block energies and marks of the direction to `scratch`.
    static func pass(mic: any BleedBlockSource, reference: any BleedBlockSource, backward: Bool, parameters: Parameters,
                     scratch: BleedScratchFile, step: (Int) -> Bool /* frames done; false: cancel */) throws(BleedFailure)
}
enum BleedDrift { static func fit(mic: any BleedBlockSource, reference: any BleedBlockSource, partitions: Int, scratch: BleedScratchFolder,
                                  step: (Int) -> Bool) throws(BleedFailure) -> BleedDriftFit /* .settled, .bestFit, .noFit */ }
struct BleedSuppressor { init(decibels: Int, sampleRate: Int); mutating func apply(e: UnsafeBufferPointer<Float>, y: UnsafeBufferPointer<Float>, speech: Bool, into: UnsafeMutableBufferPointer<Float>) }
enum BleedLag { static func pairLag(mic: any BleedBlockSource, reference: any BleedBlockSource, rate: Int, from: Duration) -> Int? /* nil: no matched cell */ }
```

**D12. Threading, scratch, and the preview cache.** The render never runs on the main actor (0054). Cancel acts within one block of work (0049). The output bytes do not depend on the scheduling. Memory stays bounded for a 3 h take.

The render runs in the long job of 0049, as `renderRequest` does today. First, for every segment pair of the request, it runs the speech check, the lag, and then the drift passes (serial: each pass reads the result of the last). Then, for each mic take file with a pair that renders, against its stitched reference (D4 step 2), the forward and the backward directions run as the two iterations of `DispatchQueue.concurrentPerform(iterations: 2)` on the job thread, as `autoLevel` does (`AutoLevel.swift:88`). `renderRequest` is synchronous, so a task group does not fit, and the `progress` and `isCancelled` closures of `renderLevels` are not `Sendable`.

- Each iteration owns its filter state and writes its pass 2 e and y, and its block energies and marks, to its own scratch file. Progress is one combined value of the frames of both iterations.
- One `OSAllocatedUnfairLock` guards only the progress counters and a cancel flag that each iteration reads before each block of N frames (D5). Each direction calls the caller's `progress` and `isCancelled` outside the lock, as `AutoLevel.swift:95-100` does: the report can write to stdout, and the MCP `isCancelled` polls stdin under the `CallControl` lock, which already serializes the callers. So no caller closure runs under the lock, and a slow closure in one direction does not stop the other. A direction that reads the flag set makes no block more and calls no closure, so a cancel stops both directions within one block. When the pool has no free thread, `concurrentPerform` runs the second iteration on the job thread after the first: then the directions run one after the other, and the cancel rule holds the same. `DebleedDirectionSteps` holds the counter, the flag, and the calls, and its tests run the two directions on threads that the test owns, so they do not depend on a free pool thread.
- The block choice and the suppressor then stream both files block by block into the 24-bit output. The block choice reads only the per-block energies and marks, so the bytes do not depend on which direction ends first.
- Each output block passes `RepairSetup.checkFinite`: a non-finite sample refuses the render, and no file stays. A cancel deletes the scratch and the output files.
- An output block over full scale: the write stage runs again from the scratch files at the scale of 0054 (no canceller pass again), and the clips get the dB back as added gain (0057).

The scratch folder is `<package>/.debleed-<UUID>.tmp/` on the volume of the package. The channels of a stereo mic run one after the other. For each mic take file, at the peak, the folder holds the stitched reference (4 bytes per frame), the output of each channel and the run output WAV (4 and 4 bytes per frame and mic channel), and the e and y files of two directions of each channel (16 bytes per frame and mic channel). The analysis keeps e and y of each channel until the folder goes, so the outputs can run again at another Strength with no canceller pass. When a clip of the request in the take file has a declip level, it also holds the stitched mic of the channel in work (D4 step 2; 4 bytes per frame). The job removes the stitched mic of a channel after its directions, and the output of each channel after the run output WAV. The alignment holds less: two resampled references and the fit of each pair (4 bytes per frame each), and the drift snapshots. 60 min at 48 kHz is 172,800,000 frames, so the peak is 4.84 GB for a mono take file and 8.99 GB for a stereo mic, and 5.53 GB and 9.68 GB with the stitched mic. The space check before the first write counts these bytes for each mic take file of the clips of the request, because which pairs render is known only after the alignment, with the output files and the 1 GB of 0054. The job removes the folder at each end (done, throw, cancel), and `removeTemporaryFiles` removes a folder of this name that a crash leaves, under the package lock as for the other temporary files.

**The preview cache (0054 Interface).** The `EffectPreview` actor runs the analysis of the run of a mic take file once (the drift passes, the four canceller passes) as a long job, and keeps its scratch folder, a `<package>/.debleed-<UUID>.tmp/` folder.

- The cache key holds inputs only: the mic take file ID, the reference track, the reference take file IDs in take order, the stored declip level and span of each clip of the request in the take file, and the session rate. The lag, the drift fit, and the finding of each pair are values in the cache entry, so a lookup runs no canceller pass and no cell search.
- The analysis reads the stitched mic of D4 step 2, and each Preview window plays the declip, the debleed, and the later levels, as the render does.
- Each Preview window of that key and the render read the cache. The render then runs only the block choice, the suppressor, and the write. Strength is outside the key, so a Strength change runs only the suppressor.
- The actor keeps one in-flight analysis job per key, stored before its first await; a later call of the same key awaits that job. Only a key change, a sheet close, or the banner Cancel cancels it. A window call that supersedes another does not.
- The render start takes a finished cache from the actor before the sheet closes and before the blocking run stops the preview. From then the render job owns the folder and removes it at each end. A sheet close or a key change removes the cache only when no render took it, so one owner removes each cache folder, and `removeTemporaryFiles` removes one that a crash leaves. The sheet close and the key change return when the folder is gone. A job that fails leaves no cache, so the next Preview runs the analysis again.
- The preview is under the same space check: the analysis job counts the scratch bytes of the render before its first write. A Strength change removes the run outputs of the old Strength before it makes the new ones, so the folder never holds more. A render that takes the cache counts only the output of each channel and the run output WAV (8 bytes per frame and mic channel).
- A Strength change runs the suppressor over the whole run, not only over the window: the suppressor state is recursive, so a window must start from the run start to equal the render. The actor keeps the run outputs of the last Strength for the next window.

## Consequences

- A user reduces bleed after the take with one item, a command, or a tool, and Restore Original undoes it at any later time.
- The render reads the take files of the reference too, so `renderRequest` gets a second reader for the debleed level only. The other stages keep one input.
- The canceller is linear. A reverberation tail past the filter span and the harmonics of a distorted speaker stay as residual. The suppressor cuts them only in part, and a later residual stage owns them. A higher Strength cuts more bleed and more of the host's voice in double talk.
- The reference is an app track, or a device track that the request names. Bleed between two local mics in one room (a co-host) is in scope only as a named device reference, because the device track holds the host's voice (D3). The sheet and the CLI warn, and a device pair lag under 0 ms refuses. A quiet host in the device reference (30 dB under) renders. Hindenburg PRO reduces bleed on selected regions with one click (Magic Levels), with no reference.
- A debleed render reads the take files of the reference, so it does not follow a later move, edit, or treatment of the reference clips. Only a new request renders the clip again.
- Headphones stay the first advice (R14, 0004). Bleed reduction is the repair when a take has bleed.
- Each change of a lower level renders the levels above again, as 0057 D4 does today.
- A render makes a drift pass for each segment pair and four canceller passes over each mic take file with a pair that renders, and holds the pass 2 output of both directions in scratch files until the block choice (D12). Its resident memory is about 1.7 MiB of DSP state at any take file length (two MDF states of 424 KiB, block reads, two drift snapshots, a 1 s window of block energies and marks, suppressor frames, one output block), plus 24 bytes of drift delay and slope for each counted 2 s snapshot (42 KiB at 60 min). Its scratch on disk is in D12: 4.84 GB for a 60 min mono take file, 5.53 GB with a stitched mic, 6.22 and 6.91 GB for a stereo mic.
- A head move reads as a small drift (0.078 ms for a 0.5 ms step) and costs about 5 dB in the 20 s after it. The two directions recover a path change that one of them reaches with a settled filter. With three head moves in one 720 s pair, the 20 s after the second move gives 3.1 to 3.2 dB of ERLE and the next 20 s 7.5 to 7.9 dB, with or without the drift pass, because the path between two changes is new to both directions. This is a limit of the design: repeated head moves leave bleed between the moves.
- The real bleed takes that the app recorded, with their natural moves, give 12 to 13 dB of guest-only ERLE at Strength 10 (D9).
- A signal that the mic and the reference both hold (a shared music bed) is a path, and the render removes it.

## Alternatives considered

- **A live stage.** Rejected: two passes need the whole run, and a filter state from each earlier frame breaks 0074 D2 at a seek.
- **Apple voice processing.** Rejected: it does not run in manual rendering mode and takes no reference file.
- **Vendor SpeexDSP as a C target** (the `CLame` and `CWhisper` precedent). Rejected: run twice with no reset it equals one run within 0.4 dB, its input DC notch fails the null test of D5, and the Swift port beats it by 7.6 dB or more. Its API has no gate for the double-talk marks of pass 1.
- **A device track as the automatic reference.** Rejected: a co-host mic in the same room carries the host's voice, so the canceller would remove the host. A request that names the device track is valid, with the caption and the refusal of D3.
- **The guest's own file as the reference** (F42). Deferred to later work: a call app jitter buffer can time-stretch the call audio against the guest file (unconfirmed), and D4 fits one drift for each segment pair.
- **`DriftFit` and the match rule of 0076 for bleed** (a score of 0.2 and a peak ratio of 3). Rejected: `DriftFit` (0077 D7) needs 5 matched 60 s cells, so a pair under about 5 min has no rate, and it finds a new segment only at a lag step of 50 ms or more. The 0076 rule passes 1 of 10 cells at b20, and no line through the cell lags reaches the drift precision (D4 steps 4 and 6).
- **Debleed first in chain order, and always the bottom level of a chain.** Rejected: a filter before de-clip changes the flat tops. A high-pass at 80 Hz finds 0 of 541 clipped runs (0064 Context), and the canceller subtraction and the suppressor gain change the flat tops in the same way (D2).
- **A filter span of 10 ms before the lag.** Rejected: a lag on a reflection 15.3 ms late gives 4.3 dB, against 36.4 dB with 30 ms (D5).
- **One canceller run for each segment pair, joined at the edge.** Rejected: a hard switch gives 0.20 and 6.80 dB in the 50 ms after the edge, and a crossfade 1.93 to 11.17 dB. The stitched run gives 36.98 dB (D4 step 2).
- **The reference and the Strength as attributes of `<origin>`.** Rejected: `<origin>` holds the source of a render of any kind, and the chain-order children are the treatment (0064 D2). A debleed kind with no child element breaks `Treatment.init?` (one effect for each kind) and the unchanged rule, which compares effects.
- **One `Debleed/` folder in DirigibleAudio with the DSP and the session reads together.** Rejected: the DSP tests would need a session for each case, and 0002 puts DSP that reads no session in `DSP/`.
- **One serial loop with both directions in memory.** Rejected: 4 arrays of a 60 min run at 48 kHz hold about 2.8 GB of RAM, and the serial form doubles the wall time of the directions.
- **Two child tasks of one task group in the 0049 job.** Rejected: the render path is synchronous, and its closures are not `Sendable`.
- **Vendor WebRTC AEC3.** Rejected: C++ with Abseil and a Meson build under `.treatAllWarnings(as: .error)`, tuned for live calls. Its delay estimator is of no use when the delay is known per segment.
- **A neural canceller (DTLN-aec and others).** Deferred: 16 kHz only, and no 48 kHz weights with a clear license.
- **A gate or a cross-gate** (cut the mic while only the guest talks). Not chosen: it leaves the bleed in double talk and under the host's voice, and Level Over Time and the duck of 0060 already do a part of it.
- **No reference (a neural de-bleed of one track, as the RX 12 mode).** Rejected: the app has the call track, a reference gives a measurable result, and RX keeps its reference mode beside the new one.

## Sources

- `docs/research/bleed-removal.md`.
- SpeexDSP `libspeexdsp/mdf.c` (source S1 of the research): the learning rate, the leak factor, and the smoothing of D5 and D6.
- Decisions 0002, 0004, 0006, 0010, 0011, 0024, 0029, 0041, 0049, 0051, 0054, 0057, 0060, 0061, 0063, 0064, 0074, 0076, 0077.
