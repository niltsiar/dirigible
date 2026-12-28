# 0088. Track noise gate: a downward expander in the compressor detector, one gain with the compressor, in the track stage and the record monitor

- Status: accepted
- Date: 2026-12-20
- Accepted: 2026-12-20, after the plan gate of run `2026-12-20-track-gate`.
- Feature: F104 (Release 9 bullet 6), R8.
- Uses: 0084 (the detector of D2).
- Amends: 0084 (D2: the noise gate part of the detector; D3: the chain order; D5: the push; D8: the gate meter), 0074 (D7: the live order), 0083 (D3), 0086 (D4: the order), 0085 (D3: the pan after the stage), 0044 (the monitor plays the noise gate and has a third meter word), 0024 (the version table: version 28 with a track noise gate), 0002 (Folders: `DSP/CompressorDetector+Gate.swift`), 0011 (CLI parity: `track gate`).
- Amended: 2026-12-24, run `2026-12-23-ui-polish-release-9` (R7). The Range slider shows in the section, with no Details.
- Amended: 2026-12-28, run `2026-12-28-sound-preview`. D6, D7, and D9: the level that the noise gate compares shows in a bar under the Threshold slider.

## Context

Release 9 bullet 6 asks for a gate or an expander for each track, with the detector of the compressor. The brief asks that the user can apply noise reduction filters (R8). A noise gate cuts the pauses between words, so the room noise of a track drops when the speaker is silent ([research](../research/track-gate.md)).

In this record, "noise gate" is the new effect. The word "gate" in the stage code and in 0074 D2 means the clip-extent gate of the match (`TrackStage.gate`). The two are not the same thing.

Six facts of the code, the probes, and the reference apps set the frame:

- **The base.** Hindenburg PRO has no gate, expander, or silence effect on a track (research, findings 1 to 4). Any gate meets "at least as good". The controls come from Logic Pro, Audacity, and soundcraft. They give a threshold, a range (the reduction), a hold of 50 ms, and a release (findings 5, 14, 18 to 21).
- **Gate or expander (U2).** A hard gate (an infinite ratio) cuts the pauses and also the soft word starts. At -55 dBFS on the probe voices it bit more speech than a ratio of 1:4: 0.79 % against 0.57 % of the active frames of one interview voice, and 1.03 % against 0.26 % of the word onsets of a tester recording. A ratio of 1:2 cut less noise at the same threshold: 7.17 dB against 16.60 dB in the pauses of the first voice.
- **Place (U3).** The track stage already makes the EQ output over the lead frames for both detectors. A detector before the EQ needs gate output over the EQ length before each piece, and the detector memory before that. That is more than the 6,071 free frames at 48 kHz (0084 D3). Each documented chain runs the gate before the compressor and the EQ (research, finding 32). A detector on the EQ output hears the track before the compressor gain, as a gate-first chain does.
- **Memory (U4).** The compressor detector forgets its start after M + G frames (0084 D2), and the lead of a chain is that length. A noise gate with a hold of 50 ms, a release of tau 30 ms, and a range of at most 20 dB needs fewer frames at each rate from 8 to 192 kHz. So the gate adds no lead and no match block.
- **Default and limit (U5).** At a threshold of -55 dBFS and a range of 20 dB, the pauses of two voices get a mean cut of 16.60 and 18.05 dB, and 0.33 % and 0.57 % of their active frames get a cut of 1 dB or more. A threshold of -50 dBFS bites 1.96 % and 3.60 % of them. On a third voice, the second track of an interview, the bite is 23.91 %, but most of it is the bleed of the first voice, which the gate cuts as it should: its own speech bites 0.93 %, and 66.51 % of its bleed frames get a cut. The fourth voice, a tester recording, has a noise floor of -56.0 dBFS and soft speech at -47.7 dBFS (the 10th percentile). That is 8.3 dB. At -55 dBFS the pause cut is 1.56 dB, and at -50 dBFS it is 4.44 dB with 2.99 % of the speech bitten. No threshold cuts this noise and keeps this speech.
- **Cost (U7).** The gate part adds 0.08 to 0.15 ms p95 to a 1x chunk of 8 stereo tracks, and 0.011 to 0.017 ms p99 to a push of 512 frames. The margins of 0084 C6 and 0086 D6 are 0.34 ms and 0.057 ms. The bench of the real code (Intel Core i5-8259U, 8 stereo tracks with the full chain and a noise gate) gives a p95 of 8.34 ms for a 1x chunk (budget 10 ms), 11.83 ms at 2x, 16.32 ms at 4x, and 15.74 ms for a crossfade (budget 25 ms each), and 29.85 ms for a 4x crossfade (budget 35 ms). The push is in D7.

## Decision

**D1. Stored value.** `Track.noiseGate: TrackNoiseGate`, in `DirigibleCore`. A new track has `TrackNoiseGate.off`.

- The value is off, or a `NoiseGate` (a whole `threshold` from -80 to -20 dBFS and a whole `range` from 1 to 20 dB, with a checked init that returns nil for a value out of range), and `isBypassed`. A bypassed noise gate keeps its values, and the mix plays the track with no noise gate. `off` is never bypassed.
- Turning on with no value gives `NoiseGate.standard`: -55 dBFS and 20 dB.
- One public mutating method, `Session.setNoiseGate`, as `setCompressor`.

**D2. Gain computer.** The noise gate is a part of `CompressorDetector`, in `DSP/CompressorDetector+Gate.swift`. It runs on the box sums and on the grid frames of the compressor (0084 D2): the 10 ms box in Int64 fixed point, and G = 8 session frames. The Player and the monitor run the same code, so the same input gives the same bits.

- Target: a downward expander of ratio 1:4. For a box level L in dB and the threshold T, the target cut is r = clamp((T - L) x 3, 0, range). A box sum at or over the threshold sum gives r = 0. A box sum under the floor sum, at T - range / 3, gives r = range. Both cases use no logarithm. `vvlog10f` runs only for a sum between the floor sum and the threshold sum.
- Opening: o = range - r. It goes through a hold, which is the largest o of the grid frames of the last 50 ms (`vDSP_vswmax`), and then through the release map of 0084 D2 with tau 30 ms and d = 3 (1 - a) dB: o = min(max(held, a o - d), range). The cut is e_g = range - o.
- So the gate opens at once (the box is its attack), holds for 50 ms, and closes on the release. From 20 dB it closes in about 61 ms.
- The min of the range is part of the step. The hold ring holds openings of the range that was in force when each value was stored. After a range drop from 20 to 6 dB during speech, the ring still holds 20, and a step with no min gives e_g = 6 - 20 = -14 dB, a 14 dB boost. With the min, e_g is in [0, range] at each grid frame for each sequence of parameters, so the noise gate never raises a gain over the gain of the same chain with no noise gate. At a fixed range, each held value and a o - d is at most the range, so the min changes no bit.
- The parameters come from `CompressorDetector+Design.swift`, off the real-time thread. The step uses no libm function.
- At a clip start, the box and the hold hear the silence before the clip, so the first frames of a clip can get a cut until the box fills. A tone at -20 dBFS plays within 0.1 dB of its input from 2 ms after its start. A chain whose threshold is under each box level that the detector hears gives the bits of the same chain with no noise gate from 0.3 s after the clip start.

**D3. One gain.** The gain of a grid frame is 10^((makeup - e - e_g) / 20), with one `vvexpf` for both cuts, and the straight line of 0084 D2 between grid frames.

- A frame with e = 0 and e_g = 0 takes the gain at e = 0 from the same call. So a noise gate that does not cut gives the bits of the compressor alone.
- A noise gate with no compressor runs the detector with no compressor curve: no compressor reduction, a makeup of 0 dB, and a gain of exactly 1 at e_g = 0.
- `CompressorDetector.Parameters` holds two optional parts: `compressor` (the curve) and `noiseGate` (`NoiseGateParameters`). There is no sentinel value for no compressor. The stage chain holds nil when both parts are absent.

**D4. Memory.** The memory of the noise gate is M_g = box + hold - 2 + j + 64 + G, where j is the number of frames that the release map of one frame needs from the cap of 20 dB at tau 30 ms. M_g is 5,411, 5,884, 11,697, 21,434, and 23,324 frames at 44.1, 48, 96, 176.4, and 192 kHz. Each is at most the M + G of the compressor: 5,444, 5,919, 11,767, 21,564, and 23,461.

- So `CompressorDetector.memory(sampleRate:)` stays the lead of each chain with a compressor or a noise gate. The noise gate adds no lead and no match block. `CompressorDetector.gateMemory(sampleRate:)` gives M_g and is at most `memory(sampleRate:)` at each rate from 8 to 192 kHz.
- The proof of 0084 D2 holds. The map o -> min(max(h, a o - d), range) is monotone. So a cold start (o = 0 and the hold ring at 0) gives the bits of a run from frame 0 after M_g frames, for the same detector input.
- A cap over 20 dB breaks the bound: a cap of 24 dB with the same hold and tau gives 6,114 frames at 48 kHz, over the M + G of 5,919.
- The cold start (`start`) clears the hold ring of each part that exists and sets the opening to 0. The memory forgets a stale ring and a stale opening, so a test of the memory cannot see a `start` that keeps them. A separate test of `start` checks it.
- The hold ring has `holdCount - 1 + gridLimit` values: the hold history, and one block of new grid values (as the ring of the compressor).

**D5. Stage.** The order is match, the clip-extent gate, EQ, de-ess, then the noise gate and the compressor as one gain.

- The noise gate and the compressor are one detector on the EQ output over the lead frames. The gain multiplies the de-essed signal. So the compressor hears the track before the noise gate, and the noise gate hears the track before the compressor gain.
- `TrackStage.Chain.compressor` becomes `dynamics: CompressorDetector.Parameters?`.
- Each chain with a noise gate takes the post order (0084 D3, 0085 D3, 0086 D4). The detector input is the same with and without a pan, a duck, or a track gain, so none of them moves the cut.
- `off` or a bypassed noise gate makes no noise gate part and keeps the bits of the base chain. Zeros stay zeros, because the gain multiplies the input.
- A chain with no part left is no chain: the track plays its plain mix.

**D6. Meter.** `TrackStage.play` returns the largest noise gate cut e_g of the piece frames (not the lead frames) next to the largest compressor reduction and the largest de-ess cut. `MixReader` writes the compressor value only for a chain with the compressor part, so a track with a noise gate and no compressor has no compressor value. `CompressionMeter`, the Player reading, and `Studio.gateReductions` carry the gate value as they carry the compressor value (0084 D8, 0086 D5). The scale is 0 to 20 dB.

Next to the cut, the stage gives the level: the largest box sum that the noise gate compared in the piece frames, as a power. So the level is that of the EQ output, before the cut of the de-ess. `MixReader.gateLevels` makes the dB, off the audio thread, and gives no value for digital silence. `CompressionMeter`, the Player reading, and `Studio.gateLevels` carry it beside the cut. A track whose noise gate is off or bypassed has no level.

**D7. Record monitor.** The fused push calls the same `CompressorDetector.step`, so the entry plays the noise gate with its design and its state only. It uses the grid of the entry input count (0044, 0084 D5).

- Stage change. A compressor or a noise gate that goes on, off, or bypassed is a stage change: the push dips through the dry input over 240 frames at 48 kHz, and the detector restarts from zero state. A rate change is a stage change too. The compare looks at the presence of each part and at the lengths of each part. A compare of the presence of `dynamics` only would let a compressor change with a noise gate on pass with no dip, as a step click.
- Threshold change. A threshold change keeps the state and has no dip.
- Range clamp. A range change keeps the state. The min of D2 keeps the cut in [0, range] at each grid frame, so the push has no range-change code and a slider drag gives no loud jump in the headphones. After a range drop in a pause, the gain follows the straight line of 0084 D2 from the last grid gain, so the gain is at least the gain at the new cut only from G - 1 frames after the first grid frame that the detector computes with the new range.
- Meter. Each `ListenMix` entry gets a third meter word: the generation of the entry over the bits of the largest noise gate cut of the last push (the generation rule of 0084 D8). The compressor meter word is written only when the compressor part is present.
- Level. Each `ListenMix` entry has a fourth meter word, in the same form, with the held level as a power (`ListenHeldLevel`): the largest level of the current block of 0.1 s and of the block before it. A push can have 128 frames (2.7 ms), and the meter reads 15 times a second, so the level of the last push alone misses most of the sound. The held level starts from zero when the detector starts. The reader makes the dB, so the push runs no logarithm for it.
- Rate. A design at a rate over `ListenMix.detectorRateLimit` (192 kHz) plays no noise gate. The design is made at the device rate, off the IO thread, and the push calls no design and no libm function.
- Cost. The push takes 1 ms or less at p99 with 8 stereo tracks, each with a match, 4 EQ slots, a de-ess, a compressor, and a noise gate, and it allocates nothing. The base spread of the push cost (0.877 to 0.943 ms) is larger than the margin (0.057 ms), so the bench times the chain with no noise gate and with the noise gate in turn in each run, and a run whose no-gate case is over 1 ms p99 is a loaded run that does not count. In 3 valid runs on an Intel Core i5-8259U, the p99 with the noise gate was 0.903 to 0.968 ms, and with no noise gate 0.908 to 0.936 ms.

**D8. Format.** `<noisegate threshold="-55" range="20"/>` in `<track>`, after `<deess>`, else after `<eq>`, else after `<match>`, else after `<route>`, and before `<compressor>`. `bypassed="true"` appears only on a bypassed noise gate.

- A track with `off` writes no element, so `session.xml` is version 28 (`noiseGateSessionVersion`) only when a track has a noise gate (0024 P6, P7), also after the last noise gate goes off.
- The reader refuses a `<noisegate>` in a file of version 27 or lower, two in one track, a `threshold` or a `range` that is not a whole number in range, and a `bypassed` other than `true` or `false`. Each refusal names the attribute. The reader reads the direct children of `<track>` only.

**D9. Front ends.** `dirigible track gate <package> <track>... [--threshold <-80 to -20>|off] [--range <1-20>] [--bypass|--no-bypass]`: an option that is not given keeps its value. `--threshold off` removes the noise gate and takes no `--range`: the two together exit 64. `--threshold` on an `off` track turns it on at a range of 20 dB, and `--range` turns it on at -55 dBFS. `--bypass` on an `off` track keeps `off`.

- The tool `track_gate` takes the same values and is a batch step (0063). `info` writes one noise gate line for each track whose noise gate is not off, and `info --json` has `noiseGate`. The agent manual names `track gate`.
- Split Stereo to Mono gives each mono track the noise gate of its source, and Import Session copies it.
- In the app, the `FX` popover gets a Noise Gate section between De-ess and Compressor. It has a power switch, a Threshold slider, the Range slider, and a Reduction meter (0084 D8). A drag previews through `Studio.preview` with no edit, and the release is one undo step. A move of Threshold or Range turns on an off or bypassed noise gate. The two sliders follow the slider rule of 0083 D7: an arrow key steps by 1 dB, a Shift-arrow by 5 dB, and a reset sets -55 dBFS or 20 dB. The power switch turns an off noise gate on at -55 dBFS and 20 dB, plays a bypassed one again, and bypasses an active one. The controls are off during a take. The `FX` button counts the noise gate, and an Option-click bypasses it with the other stages. The Compressor, De-ess, and Noise Gate meters share one meter view.
- The level bar (`GateLevelBar`) is in the gap under the Threshold slider, so it changes no row. It has the scale of the slider: it starts at the center of the knob at -80 dB and ends at the center of the knob at the level, so the noise gate opens when the bar passes the knob. It runs only while the Reduction meter runs (0084 D8), and at rest it draws nothing. Orange means a cut in this popover, so the bar has the quiet text color. No command and no tool gives the level (0011).

## Consequences

- A voice with a noise gate plays it at once in playback, export, and the record monitor, with 0 latency and no render. The detector is the one of the compressor, so the track stage has no new lead, no new match block, and no new proof of the read pattern.
- The default of -55 dBFS and 20 dB cuts the pauses of a quiet room by 16 to 18 dB and bites 0.6 % or less of the active frames of the probe voices. It is a starting point. The user sets the Threshold just over the noise between words.
- A limit that the measure shows: a room whose noise is within about 10 dB of the soft speech gets a small cut at a threshold that keeps the speech. On the tester recording with a noise floor of -56.0 dBFS and soft speech at -47.7 dBFS, the mean pause cut is 1.56 dB at -55 dBFS and 4.44 dB at -50 dBFS, and -50 dBFS bites 2.99 % of the speech. This is a property of the recording and not of the detector. A noise gate cannot cut such noise and keep such speech. The user needs another tool for it. A threshold set from a measured noise floor is a later item.
- A track with bleed of another voice gets a cut on the frames where the other voice is louder by 10 dB or more (66.51 % of them on the probe voice). This is the wanted effect, and it also means that a threshold set for the bleed can cut the own speech of a quiet speaker.
- The noise gate cut is not in the compressor detector input. The compressor does not hear it. This matters only under the knee of the compressor, where the noise gate already works.
- The hold, the release, and the ratio are fixed, and the range stops at 20 dB. A user who needs a faster or a slower gate has no control for it. Controls for attack, hold, release, and hysteresis, and a range over 20 dB, are a later item. A range over 20 dB needs a longer lead (D4).
- A slider drag previews the noise gate in the Player and in the monitor. The preview sends the value at each step, and the clamp of D2 keeps each step safe.
- A session of version 28 does not open in an older build, as for each file feature (0024).
- The margin of the push bound is thin (D7). A change that adds work to the push must run the paired bench again.

## Alternatives considered

- **A hard gate.** Not taken: it bit more speech than the expander at the same threshold on the probe voices (D2, Context), and a closed gate cuts a soft word start. Reverse: a hard gate, with new sound criteria.
- **A ratio of 1:2.** Rejected: it cut 7.17 dB of the pause noise against 16.60 dB at the same threshold.
- **A gate in series before the EQ, with its own lead.** Not taken: the gate needs output over the EQ length before each piece, and the detector memory before that. That is over the 6,071 free frames at 48 kHz, so the 1x chunk of a matched track needs a second match block and the 10 ms budget cannot hold. The compressor detector would then hear the gated signal, which is the order of each reference chain. Reverse: series with a second block, and a new bench.
- **The compressor hold and release constants.** Rejected: a hold of 10 ms with tau 50 ms bit 2.37 % of the word frames of the tester recording, against 1.17 % with a hold of 50 ms and tau 30 ms, at about the same pause cut on the two other voices.
- **A range over 20 dB.** Not taken: the memory M_g then goes over M + G (D4), and each chain with a noise gate needs a longer lead. It is a later item.
- **A van Herk block form for the hold.** Not taken: it gives the same bits as `vDSP_vswmax` and costs more: +0.205 and +0.271 ms p95 against +0.083 and +0.149 ms in the probe of 8 stereo tracks.
- **Lookahead (Logic Pro, FabFilter Pro-G).** Not taken: the record monitor cannot look ahead, so the monitor and the Player would differ (0084, Alternatives). The box of 10 ms is the attack, and the noise gate opens at once.
- **Attack, hold, release, and hysteresis controls (Logic Pro, Nectar 3).** Not taken: the first version has fixed constants that the probe voices set. They are a later item.
