# Bleed removal: offline echo cancellation of the remote guest in the local mic track (F42, R14)

Date: 2026-12-16

Question: how can the app remove the remote guest's voice that leaks from the speakers into the local mic track, offline after the take, with the call track (or the guest's own file after F74) as the reference, and with no harm to the host's voice, also in double talk?

Method: two independent research passes (a Claude agent and a Gemini agent) answered the same six questions. A third pass checked each claim that moves the design against a primary source (the paper abstract, the vendor page, the license file, the local SDK header). Marks: "Checked:" means the third pass read the primary source. "Inference:" is a conclusion of the research. "Unconfirmed:" means no primary source was read. No build and no probe ran.

## 1. Methods

1. Checked: SpeexDSP `mdf.c` is an echo canceller on the MDF algorithm (Soo and Pang 1990). Its `COPYING` and the `mdf.c` header are 3-clause BSD. [S1]
2. Checked: `mdf.c` says "There is no explicit double-talk detection". The learning rate comes from the residual-to-error ratio (Valin 2007): it drops in double talk and comes back after it, and the filter does not freeze. `mdf.c` also enables `TWO_PATH`, a foreground and background filter "to be more robust to double-talk", which the paper does not describe. [S1, S2]
3. Checked: the Speex manual advises a filter tail of about a third of the reverberation time. The reference must reach the canceller "slightly before" its echo. A linear filter cannot model non-linear distortion. [S3]
4. Checked, in part: the frequency-domain adaptive Kalman filter (FDKF, Enzner and Vary 2006) adapts the canceller and the postfilter together, and its abstract says it "does not require additional regularization or control mechanisms". Unconfirmed: an ERLE of 30 to 40 dB in continuous double talk. An open FDKF is in `ewan-xu/pyaec` (Apache-2.0), in a one-block form (`fdkf.py`) and a partitioned form (`pfdkf.py`); nobody checked it against the paper. [S4, S5]
5. WebRTC AEC3 has a linear filter, a shadow filter, a delay estimator, a clock drift detector, and a suppressor with near-end detection. Checked: its `LICENSE` is BSD 3-clause and its `PATENTS` file grants a no-charge patent license. The `webrtc-audio-processing` build needs Meson and Abseil. [S6, S7]
6. Neural AEC: in the ICASSP 2023 challenge, 3 of the top 5 of track 1 were hybrids (a linear filter plus a neural model). DTLN-aec is MIT, 1.8M to 10.4M parameters, 16 kHz only, with no delay estimate. NKF-AEC has about 5.3K parameters, 16 kHz, and no license in its repo. Community DeepVQE ports target 16 kHz. Inference: no 48 kHz model with a clear license exists for a commercial app. [S8, S9, S10]
7. Inference: the best offline form is a linear filter in two passes and then a gentle suppressor. Pass 1 converges and marks double talk; pass 2 starts from the pass 1 weights and adapts only where the guest talks alone. No source shows the gain of two passes over one; probe it. Inference: `mdf.c` keeps its state between calls, so a second run over the same audio with no reset starts warm.

## 2. Alignment and drift

8. Checked: the Speex manual says two sound cards "will not work" unless their sampling clocks lock to one source. [S3]
9. Repo: finalize fits a line through the host-time checkpoints of each segment (0004, **Finalize at stop**; `RateChoice`). It converts from the fitted rate only when the drift over the segment at the nominal rate is more than 1 ms; else it converts from the nominal rate. When it does not trust the fit (rule 3), it converts from the header rate and sets `driftCorrected="false"`. A device change starts a new segment (0006). So a take file keeps up to 1 ms of drift against the host clock over a segment, two take files of one take keep up to 2 ms between them, and a rule 3 file keeps any drift. What stays between the mic track and the call track is one lag for each segment pair (the speaker output latency plus the room path) and that drift.
10. Repo: `syncLag` (0076) finds a lag by a 2 kHz correlation and a fine step; a match needs a score of 0.2 and a peak ratio of 3. A host clip against the call track of another speaker scores 0.018 (0076, Context). `driftMeasure` gives one lag for each 60 s cell, `DriftFit` one rate for each clip and one offset for each segment, and `ClipConversion.convert` one resample (0077 D5 to D7). Their limits (`WaveformMatch`, `DriftFit`): the coarse step low-passes at 800 Hz; the coarse and the fine search take the largest signed score; a position whose reference window has under 1e-4 of the energy of the clip excerpt scores 0; `DriftFit` needs 5 points, refuses a later segment with less lag, and finds a new segment only at a lag step of 50 ms or more.
11. Inference: the bleed is a filtered, quieter copy of the reference under the host's voice, so the 0076 match rule may fail on it. Measure the lag only on the reference speech runs, and probe the match rate on synthetic bleed at -20, -30, and -40 dB.
12. Inference: the process tap records what the call app sends to the speaker, after the jitter buffer of the call. So the call track is the closer reference. The guest's own file differs by the codec and the call-side processing, and has its own clock, so it needs the sync and the drift fix of F74 first. Unconfirmed: the jitter buffer of a call app can time-stretch the call audio against the guest file (X6), which a line fit does not align.

## 3. Apple frameworks

13. Checked: `AVAudioIONode.h` says "Voice processing is only supported when the engine is rendering to the audio device and not in the manual rendering mode." No `kAUVoiceIOProperty_*` feeds a reference signal: the reference is the device output. [S11]
14. Repo: 0004 rejects voice processing for capture (an aggregate device, ducking, noise suppression, AGC). `AUSoundIsolation` (0054) keeps each voice, so it keeps the bleed.
15. Unconfirmed: a raw `kAudioUnitSubType_VoiceProcessingIO` unit in a non-real-time render call. Inference: it still takes no reference file.

## 4. Open source and port effort

16. The repo already vendors `CLame` and `CWhisper` as SwiftPM targets, so a C target has a precedent. A port of code keeps its license notice (`docs/provenance.md`).
17. Inference: an MDF port is a block FFT (`vDSP_DFT_zrop`, as `WaveformMatch.swift`), a complex multiply-add across blocks, and the learning-rate rules: about 400 to 700 lines for the filter, 250 to 350 for the suppressor. The speed at 48 kHz with a 250 ms tail is not measured.
18. Inference: WebRTC AEC3 in Swift takes months, and the vendored C++ with Abseil under `.treatAllWarnings(as: .error)` costs a lot. A Rust port (`aec3`) needs a Rust toolchain.

## 5. Reference apps

19. Checked: iZotope RX 8 and 9 De-bleed take a Bleed Source track and an Active track, "time aligned within a few milliseconds". The user selects a part with bleed, clicks Learn, then Process. A high Strength "may result in the removal of audio you wish to preserve". The RX 12 page adds a machine-learning mode with no reference and keeps a Classic mode with a reference. [S12, S13]
20. Checked, in part: Hindenburg PRO says that Magic Levels "reduces microphone bleed", together with ducking and gain riding. No official page names a reference or a method. Unconfirmed: a forum calls it a side-chained gate. [S14]
21. Auphonic's Mic Bleed Remover "listens to all tracks together"; Descript Studio Sound and Adobe Enhance Speech name no reference; Riverside and Zencastr cancel echo live or advise headphones; Audacity has no echo cancellation. [S15, S16, S17]
22. Inference: among the apps checked, only iZotope RX De-bleed (Classic) removes bleed offline with a reference track.

## 6. Measures and test material

23. The challenge paper says ERLE "is only appropriate when measured in a quiet room with no background noise", and ERLE has a low correlation with listener scores. It offers AECMOS. [S8]
24. Checked: the AEC-Challenge repo is MIT, and AECMOS has no license of its own. ViSQOL is Apache-2.0. PESQ and POLQA need a commercial license. [S18, S19]
25. Checked: OpenSLR SLR28 (room responses and noise) is Apache-2.0; pyroomacoustics is MIT; LibriVox is public domain in the USA. [S20, S21, S22]
26. Inference, test set: mic = host + g x (guest convolved with h) + noise, with host, guest, and h known. Sets: linear; a soft clip before the room; a lag step; a drift of up to 2 ms over a segment (item 9) and of 1000 ppm. Spans: guest only, host only, double talk at -10, 0, and +10 dB host to bleed. Measures: ERLE in the guest-only spans, SI-SDR of the output against the clean host in the host-only spans and in double talk, and a null test at no suppression.

## 7. Where the two passes disagreed

| ID | Topic | Pass A | Pass B | Settled |
|---|---|---|---|---|
| X1 | Filter form ranked first | Swift MDF (or Kalman) | Swift FDKF | Checked items 2 and 4. MDF has a BSD oracle and a test oracle; FDKF has no sourced double-talk number. Default MDF; a probe compares FDKF. |
| X2 | Second option | Vendor SpeexDSP | Vendor WebRTC AEC3 | Inference 18: AEC3 costs more and its delay estimator adds nothing when the delay is known for each segment. SpeexDSP stays the baseline of the probe. |
| X3 | FDKF in double talk | Needs no detector | 30 to 40 dB ERLE in double talk | Checked item 4: the abstract says no control mechanisms; the ERLE number has no source. |
| X4 | Double-talk control offline | Adapt only where the guest talks alone | Non-causal double-talk marks of pass 1 slow pass 2 | Both: pass 1 marks, pass 2 adapts outside the marks. |
| X5 | Finalize rule | One line fit and one resample per segment | Resample of segments with over 1 ms drift | Repo item 9: pass B is right. Finalize converts from the fitted rate only over 1 ms of drift (`RateChoice`). |
| X6 | Jitter of the guest file | Not named | 10 to 40 ms, cited to 0077 | Repo: 0076 and 0077 have no jitter text. Unconfirmed. |
| X7 | Hindenburg Magic Levels | Cleans up bleed, method unknown | Cross-gating only | Checked item 20: no method on an official page. |
| X8 | iZotope method | Reference, Learn, Process | Learn Bleed spectral subtraction | Checked item 19: reference and Learn; no page names spectral subtraction. |
| X9 | AECMOS and ViSQOL license | Not stated | MIT, Apache-2.0 | Checked item 24. |
| X10 | Room responses | pyroomacoustics or a measured response | OpenSLR SLR28 or an image-source model | Checked item 25: each is permissive. |
| X11 | Quality bars | None | ERLE 20 dB linear, 30 dB with the suppressor; host SI-SDR over 25 dB | No source. A probe against SpeexDSP sets the bars. |

## Ranked options

| Rank | Option | Quality | Effort | Risk | License |
|---|---|---|---|---|---|
| 1 | Swift MDF in two passes, double-talk marks of pass 1, gentle suppressor, lag from the sync tools | Good for linear bleed | Medium | The lag match on bleed (item 11); the residual of speaker distortion | Own code; SpeexDSP notice for ported rules |
| 2 | The same with FDKF | Maybe better in double talk | Medium | No sourced gain | Own code |
| 3 | Vendor SpeexDSP `mdf.c`, run twice with no reset | Fair | Small | No gate for the marks of pass 1 | BSD 3-clause |
| 4 | Vendor WebRTC AEC3 | Good for calls | Large | Build weight, Abseil | BSD 3-clause with a patent grant |
| 5 | Neural stage after 1 | May cut the nonlinear residual | Large | 16 kHz, weights | Mixed |
| 6 | Apple voice processing | None offline | None | Cannot run (item 13) | None |

## Recommendation

Build option 1, with option 2 and option 3 in a first probe on the synthetic set of item 26 (a port needs a win of 3 dB over option 3), and a second probe of the lag match on bleed (item 11). Render a new file of the mic clip with a Strength control and a link back to the source (the iZotope pattern, decisions 0054 and 0057). Defer neural models until a 48 kHz model with a clear license exists.

## Sources

- S1. SpeexDSP, `COPYING` and `libspeexdsp/mdf.c`: https://github.com/xiph/speexdsp
- S2. J.-M. Valin, "On adjusting the learning rate in frequency domain echo cancellation with double-talk", IEEE TASLP 15(3), 2007: https://jmvalin.ca/papers/valin_taslp2006.pdf
- S3. Speex manual, echo cancellation: https://www.speex.org/docs/manual/speex-manual/node7.html
- S4. G. Enzner and P. Vary, "Frequency-domain adaptive Kalman filter for acoustic echo control in hands-free telephones", Signal Processing 86(6), 2006: https://www.iks.rwth-aachen.de/en/publications/publications-detail//enzner06a/
- S5. pyaec: https://github.com/ewan-xu/pyaec
- S6. WebRTC `LICENSE`, `PATENTS`, and `api/audio/echo_canceller3_config.h`: https://webrtc.googlesource.com/src/
- S7. https://gitlab.freedesktop.org/pulseaudio/webrtc-audio-processing
- S8. ICASSP 2023 AEC Challenge: https://arxiv.org/abs/2309.12553
- S9. DTLN-aec: https://github.com/breizhn/DTLN-aec
- S10. NKF-AEC: https://github.com/fjiang9/NKF-AEC
- S11. Xcode macOS SDK headers `AVFAudio.framework/Headers/AVAudioIONode.h` and `AudioToolbox.framework/Headers/AudioUnitProperties.h`.
- S12. iZotope RX 9 De-bleed: https://s3.amazonaws.com/izotopedownloads/docs/rx9/en/de-bleed/index.html
- S13. iZotope RX 12 features page: https://www.izotope.com/en/products/audio-repair/rx/features/
- S14. https://hindenburg.com/hindenburg-pro-features/story-editing/ and https://hindenburg.com/products/radio-podcast/features/
- S15. https://auphonic.com/blog/2025/10/08/mic-bleed-remover/
- S16. https://help.descript.com/hc/en-us/articles/10327603613837-Studio-Sound and https://podcast.adobe.com/en/guides/what-is-enhance-speech
- S17. https://support.riverside.com/hc/en-us/articles/5460377113501, https://support.zencastr.com/en/articles/6688369-selecting-headphones, and https://forum.audacityteam.org/t/echo-removal-function/38012
- S18. https://github.com/microsoft/AEC-Challenge
- S19. https://github.com/google/visqol
- S20. https://www.openslr.org/28/
- S21. https://github.com/LCAV/pyroomacoustics
- S22. https://librivox.org/pages/public-domain/
- Repo: decisions 0004, 0006, 0054, 0057, 0060, 0064, 0076, 0077; `docs/provenance.md`.
