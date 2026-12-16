# 0086. Live de-ess: a finite-memory detector in the track stage, after the EQ, and in the record monitor

- Status: proposed
- Date: 2026-12-16
- Feature: F175 (Release 9 bullet 4). It replaces the render of F100.
- Amends: 0064 (D2: the de-ess is live, after the EQ, and no new de-ess render is made; D5 stays the render stage of a stored level), 0074 (D7: the de-ess moves onto the live stage), 0083 (D3: the chain order), 0084 (D3: the de-ess comes before the compressor and both detectors read the EQ output; D8: the de-ess meter), 0085 (D3: the pan comes after a de-ess stage), 0057 (the one entry of a render request refuses a new de-ess), 0044 (the monitor plays the de-ess), 0024 (the version table: version 26 with a track de-ess), 0002 (Folders: `DSP/DeEssDetector.swift`), 0011 (CLI parity: `track deess`).

## Context

Release 9 asks to move the de-ess from a render to the live track stage, and to measure its latency first. The de-ess of 0064 D5 is a Linkwitz-Riley split at one corner (2,000 to 16,000 Hz, standard 6,000) with peak envelopes of the first high-pass and of the full band. It cuts the high band by (ratio dB + 10) x the largest cut / 10, clamped to 0 and the largest cut (1 to 40 dB, standard 10). It renders a new WAV level of the clip ([research](../research/live-deess.md)).

Four facts of the code and of the reference apps set the frame:

- **Latency.** The de-ess has no lookahead and no Apple unit. A probe gave output from the frame of an impulse at 44.1, 48, and 96 kHz and at corners of 2, 6, and 16 kHz. The group delay of the allpass sum is at most 0.265 ms at 2,000 Hz and 0.087 ms at 6,000 Hz. The detector reaches 90 % of its cut in 1 to 16 frames and releases under 0.1 dB in 61 to 66 ms. So the latency reason of 0057 against a live effect does not apply. FabFilter Pro-DS has no latency with lookahead off (research, finding 17).
- **The render detector cannot start cold.** 0074 D2 says that each output frame is a function of the session only. After a cold start 5,919 frames before a seek (the memory and the grid of the compressor), the one-pole envelopes of the render differ from a run from frame 0 by 3.1e-5 to 6.5e-3. A cold start 300 ms before the seek still leaves 14 to 1,096 frames over 1e-5, and only 1 s gives 0 (two voices, 100 seeks). So the stage needs a detector whose memory is finite (D2).
- **Cost.** The render form costs 4.3 ms for a 1x chunk of 8 stereo tracks, and 12.8 ms with the lead frames. The 1x chunk budget is 10 ms, and the track stage with a match, an EQ, and a compressor already takes 7.23 ms at p95. The push of the record monitor takes 0.823 ms at p99 of 1 ms with a compressor. So the form must be a block form with a short lead, and it must fit in the fused push loop.
- **Place.** The stage already makes the EQ output over the lead frames for the compressor detector, so a de-ess after the EQ adds no EQ history. A de-ess before the EQ needs the EQ length of de-ess output before each piece, and the de-ess needs its own memory before that. The sources disagree on the order with the compressor: Steinberg and one iZotope text put it before the compressor, Waves and another iZotope text after it, and iZotope calls each order correct (research, findings 28 and 29).

## Decision

**D1. Stored value.** `Track.deess: TrackDeEss`, in `DirigibleCore`. A new track has `TrackDeEss.off`.

- The value is off, or a `DeEss` (a whole `hertz` from 2,000 to 16,000 and a whole `decibels` from 1 to 40, the checked init of `Treatment.swift`), and `isBypassed`. A bypassed de-ess keeps its values, and the mix plays the track with no de-ess. `off` is never bypassed. Turning on with no value gives the standard 6,000 Hz and 10 dB.
- One public mutating method, `Session.setDeEss`, as `setCompressor`.
- A corner at or over `cornerLimit(rate:)` of the design rate (0.45 x the rate, the rule of `EQSections` and 0064 D9) makes no de-ess stage: the track plays its chain with no de-ess, and the stored value stays. The Frequency control stops at the smaller of 16,000 Hz and that limit.

**D2. Detector.** One type, `DeEssDetector` in `DSP/`, in the shape of `CompressorDetector` (0084 D2). The track stage and the record monitor run the same code, so the same input gives the same bits.

- Split: the Linkwitz-Riley split of 0064 D5 (two RBJ high-passes and two RBJ low-passes at Q 0.70711), in Double, in the plain biquad form of `ListenEQ` and `MatchCascade`: transposed direct form II, the coefficients copied by value in each design generation, and the state in memory that the caller owns. No `vDSP_biquad` setup exists, so the IO thread allocates and frees no filter object, and a design change during a push reads no freed memory. The coefficients are made in `DeEssDetector+Design.swift`, off the IO thread.
- Levels: the box power (L^2 + R^2) / 2 of the full band (box 10 ms) and of the first high-pass (box 1 ms), as `Int64` fixed point sums. A non-finite sample counts as power 0.
- Gain: on a grid of G = 8 session frames, the ratio in dB with `vvlog10f`, the static cut c = clamp((ratio + 10) x D / 10, 0, D) of 0064 D5, and c = 0 while the full box is under -100 dBFS. The release is e = max(c, a e - d), with tau 40 ms and d = 3 (1 - a) dB, so it reaches 0 exactly. The gain is 10^(-e / 20) with `vvexpf`, a straight line between grid frames. The output is low + g x high for each channel, with one g for both channels.
- Flush: after each push chunk in the monitor, and after each block of at most `ListenEQ.chunkLimit` frames in the track stage, each split state value and each Float detector state value that is not finite or is under 1e-30 in magnitude becomes 0 (the `ListenEQ` flush rule). So a silence tail does no subnormal math, and one NaN sample does not stay in the state. The track stage starts the split and the detector from zero state for each piece.

**D3. Memory.** From the cap of 40 dB, the release reaches 0 in about tau ln(43 / 3) = 2.66 tau (5,113 frames at 48 kHz in Float). The memory M_d is the full box + the first-high-pass box + S + G, where the slack S is the split settle time of the rate: the smallest frame count with the impulse tail sum of the first high-pass at the 2,000 Hz corner (the longest ring) at 2^-53 or less. M_d is 5,331, 5,803, 11,596, 21,297, and 23,184 frames at 44.1, 48, 96, 176.4, and 192 kHz (S is 185, 202, 403, 740, and 805). Each is under the M + G of the compressor at that rate (5,444, 5,919, 11,767, 21,564, and 23,461). `DeEssDetector.memory(sampleRate:)` gives M_d. A cold start M_d frames before a seek gives the bits of a run from frame 0, for the same detector input.

**D4. Stage.** The order is match, gate, EQ, de-ess, compressor, as 0084 D3 with the de-ess added.

- The de-ess detector and the compressor detector both read the EQ output over the lead frames. The compressor gain multiplies the de-essed signal, so the compressor hears the track before the de-ess. The lead of a chain is max(M_d, M + G) on the session grid: M + G with a compressor, M_d without one.
- Each chain with a de-ess takes the post order of the compressed chain (0084 D3, 0085 D3). The clip gain and the fade factor go before the stage. The fade weights, the layer factors, the track gain, the envelope, the duck, and the pan go after it. So the detector input is the same with and without a compressor, and the same in the Player and in the monitor.
- `off` or a bypassed de-ess makes no stage and keeps the bits and the gain order of the base.
- A chain with no stage left (no match kernel, no EQ kernel, no compressor, and no de-ess) is no chain: `TrackStage.update` stores none, so the track plays its plain mix, not silence. This holds for a de-ess corner over the limit alone, and for an EQ whose bands are all at or over 0.45 x the rate.
- Ending rule: an output frame whose de-ess input was exactly 0 for the last K frames is 0, as the EQ pass does for its L frames. K is the smallest frame count with the tail sum of |h| of the low band plus that of the high band at 1e-9 or less. K is 136 frames at 2,000 Hz and 48 kHz and 542 frames at 2,000 Hz and 192 kHz, and it is under the 10 ms box.

**D5. Meter.** `TrackStage.play` returns the largest de-ess cut of the piece frames (not the lead frames) next to the largest compressor reduction. `MixReader`, `CompressionMeter`, the Player reading, and `Studio` carry it as they carry the compressor value (0084 D8): `Studio.deessReductions` gives the Player value in play, else the monitor value. The scale is 0 to 40 dB.

**D6. Record monitor.** The same detector runs after the EQ slots in the fused push loop, beside the compressor detector, on the grid of the entry input count (0044, 0084 D5).

- A de-ess that goes on, off, or bypassed, a corner change, and a rate change are stage changes: the push dips through the dry input over 240 frames at 48 kHz, and the detector restarts from zero state. A cut change keeps the state.
- The detector hears the output of the sections before the wet crossfade and the side gains, as the compressor detector does (0084 D5, 0085 D6).
- Each `ListenMix` entry gets a second meter word: the generation of the entry over the bits of the largest de-ess cut of the last push (the generation rule of 0084 D8).
- The design is made at the device rate, off the IO thread. A corner over the limit of that rate, and a rate over `ListenMix.detectorRateLimit` (192 kHz), play no de-ess. The push calls no design and no libm function.
- The push takes 1 ms or less at p99 with 8 stereo tracks, each with a match, 4 EQ slots, a de-ess, and a compressor, and it allocates nothing. If the measured cost misses that bound, the monitor plays no de-ess, and the Player still does.

**D7. Format.** `<deess hz="6000" decibels="10"/>` in `<track>`, after `<eq>`, else after `<match>`, else after `<route>`, and before `<compressor>`. `bypassed="true"` appears only on a bypassed de-ess. A track with `off` writes no element, so `session.xml` is version 26 (`deessSessionVersion`) only when a track has a de-ess (0024 P6, P7). The reader refuses a track `<deess>` in a file of version 25 or lower, two in one track, a `decibels` or `hz` that is not a whole number in range, and a `bypassed` other than `true` or `false`. Each refusal names the attribute. The origin `<deess>` of 0064 D7 stays readable from version 14, and it is not the track element: the reader reads the direct children of `<track>` only.

**D8. Old sessions and the render path.** A rendered de-ess level stays in its file and plays as it did. The render stage stays for the rebuild of a stored level (0064 D6). No migration runs, and a track de-ess and a rendered level on the same clip both play. No new de-ess render is offered: `clip repair` and the `clip_repair` tool lose their sibilance options, and the Repair Sound sheet loses its de-ess row. One owner refuses a new de-ess render: `renderRequest`, the one entry of a render request (0057), throws a `ClipRenderError` case for a request whose effects hold a `.deess`, before the plan and any read. A stored level enters the plan through the stored request, so its rebuild still runs.

**D9. Front ends.** `dirigible track deess <package> <track>... [--cut <1-40>|off] [--hz <2000-16000>] [--bypass|--no-bypass]`. The tool `track_deess` takes the same values and is a batch step (0063). `info` writes one de-ess line for each track whose de-ess is not off, and `info --json` has `deess`. Split Stereo to Mono gives each mono track the de-ess of its source, and Import Session copies it. In the app, the `FX` popover gets a De-ess section between EQ and Compressor with an Amount slider (1 to 40 dB, default 10 dB), a Reduction meter, and a Details disclosure with the Frequency slider. A drag previews through `Studio.previewDeEss` with no edit, and the release is one undo step. The controls are off during a take.

## Consequences

- A voice with a de-ess plays it at once in playback, export, and the record monitor, with 0 latency. A change of a setting has no render and no wait.
- The compressor still hears each sibilant, because both detectors read the EQ output. A user who wants a de-ess before a compressor that reacts to its output has no control for it. The reason is the lead: in series the two memories add (about 11,600 frames at 48 kHz), which is over the free history of a 1x chunk, so each chunk of a matched track needs a second match block.
- The live de-ess sounds near the render but not equal to it. The release map and the grid replace the one-pole release and the per-frame gain. A probe on two voices checks the cut against the render by a rule that is set before the data (a slice criterion). The offsets are a calibration, not a bug.
- A session of version 26 does not open in an older build, as for each file feature (0024).
- Each chain with a de-ess takes the post order of the compressed chain. A track gain, an envelope, a duck, or a pan does not move the cut.
- The monitor can lose its de-ess if the push bound is missed (D6). The Player de-ess does not depend on it.

## Alternatives considered

- **The render detector with a warm-up before each piece.** Rejected: it needs about 1 s of history for 1e-5, far over the free history of 5,919 frames, so each 1x chunk would read and run a long lead.
- **A de-ess in series before the compressor.** Not taken: the two leads add, so the 1x chunk of a matched track needs a second match block and the 10 ms budget cannot hold. The compressor then hears the de-essed signal, which is the iZotope and Steinberg order. Reverse: series with a second block, and a new bench.
- **A de-ess before the EQ.** Rejected: the EQ needs de-ess output over its own length before each piece, and the de-ess needs its memory before that, more than the 6,071 free frames at 48 kHz.
- **A migration of rendered levels to a track de-ess.** Not taken: a render holds the audio of one clip at one setting, and a track value holds a setting of the track. A convert is a later item.
- **`vDSP_biquad` for the split.** Not taken: its setup object is allocated and freed on a design change, and the push runs it on the IO thread. It replaces only the sections, and in a probe the `Int64` box powers cost more than the sections. The plain form runs both channels in one SIMD2 pair, as `ListenEQ` does, and the box powers four frames at a time after the sections. Reverse: `vDSP_biquad` with an ownership rule here, if the detector bench misses its bound with this form.
- **A Threshold control and a Listen control (Logic, Pro-DS, Nectar).** Not taken: the ratio rule of 0064 D5 has no threshold, and the band level against the full-band level is level independent (research, inference 2). A listen control and attack and release controls are later items.
