# Live de-esser in real editors: reference behavior

Date: 2026-12-16

Scope: how real editors offer a live (real-time, per-track) de-esser. This file extends `docs/research/repair-set.md` (F100). It does not repeat the offline findings there. It reads against `docs/decisions/0064-repair-effects.md` D5.

Method. I read each page in full with `curl` (marked "read in full") or through the WebFetch tool, which gives a model summary of the page (marked "WebFetch extract"). I ran no build, no swift, and no probe. A claim that a page does not say something means that I read the page and the text is absent. It does not prove that the product lacks the feature.

Pages that I could not read: Adobe Help (HTTP 403 on every variant, also with a browser user agent), the REAPER Effects Guide PDF (the text streams do not decode), the iZotope Nectar 2 PDF (page images only), the UAD Precision De-Esser manual (HTTP 403). Findings that depend on them are marked "not read".

## Hindenburg PRO 2.x

Finding 1. No first-party Hindenburg source names a built-in de-esser. The Hindenburg PRO features page lists the built-in effects as "3-Band Graphic Equaliser, One-Dial Compressor, Loudness noise reduction". It adds "any external plug-in using the Apple AU or Windows VST standards". Read in full. Source: https://hindenburg.com/hindenburg-pro-features/sharing/ . Absence is not proof, but no page that I read lists one.

Finding 2. The other first-party feature pages list the same set. The cleanup list is "Noise Reduction, Voice Profiler, Compression, EQ, VST & AU". The text for plug-ins is "Built-in processing plus VST and AU support." Neither page names a de-esser. WebFetch extract. Sources: https://hindenburg.com/academy/features/features-hindenburg-pro/ and https://hindenburg.com/products/radio-podcast/features/ .

Finding 3. I read all 55 Hindenburg PRO 2.x release notes (builds 2540 to 2760, 2023 to 2026) with `rg` for "de-ess", "sibil", "latency", "plug-in", "bypass". No note mentions a de-esser. Read in full. Index: https://hindenburg.com/support/release-notes/hindenburg-series/ . Notes that matter:
- Build 2604 (28 Feb 2024): "Fixed missing audio playback when using pre roll with latency introducing plug-ins". So Hindenburg runs latency-adding track plug-ins and has a delay path for them. The note gives no number. https://hindenburg.com/release-notes-hindenburg-pro_version-2/pro-v2_02-build-2604/
- Build 2604 also names "AUMultibandCompressor" (an Apple AU) as a plug-in that users open. This shows that a user can add an Apple multiband AU as a track effect. The note says nothing about de-essing.
- Build 2624 (5 Jul 2024): Effect Presets. A user saves an effect setting and reuses it on other tracks and sessions. https://hindenburg.com/release-notes-hindenburg-pro_version-2/pro-v2_03-build-2624/
- Build 2728 (12 Feb 2026): Per Plug-in Preset save and load.
- Build 2730 (20 Feb 2026): "Effect windows now reopen with the session", for example Voice Profiler and Noise Reduction. https://hindenburg.com/release-notes-hindenburg-pro_version-2/pro-v2_05-build-2730/

Finding 4. Hindenburg shows the track effects as slots that the user reorders. The guide index has "Tracks - Effects" ("Add effect to the bin") and "Tracks - Rearrange Effects" ("Drag to Reorder the FX in the slots"). So the chain order is the user's choice. The default order is not stated. The guide pages are video pages with a title only. WebFetch extract. Source: https://hindenburg.com/support/guides/?search=&product=2127 .

Finding 5. Voice Profiler is an EQ. The vendor says "Voice Profiler automatically adds equalisation based on samples of great radio voices. You can even create a profile based on your best production." It is not a de-esser. Read in full. Source: https://hindenburg.com/hindenburg-pro-features/sharing/ . The July 2023 note for Split by Speaker lists "Voice Profile, Compression, Noise Reduction and Auto Levels" as the per-track tools. https://hindenburg.com/release-notes-hindenburg-pro_version-2/pro-v2_build-2550/

Finding 6. Not found in first-party text: the number of effect slots per track, a bypass control, a default chain order, and any latency figure. Only a 2018 user-forum post (not first-party) says Windows has 6 slots per track. The Hindenburg support site was down (connection refused) during this run, so the older knowledge-base pages were not read. Source of the forum post: http://support.hindenburg.com/forums/224350-general/suggestions/11649309-increase-the-number-of-effects (search extract only).

## Logic Pro (Apple)

Finding 7. DeEsser 2 is "a fast-acting dynamics compressor designed to isolate and attenuate a particular band of high frequencies". It attenuates the band "only if it exceeds a set threshold level, preventing the sound from becoming darker when no sibilance is present". It has "extremely fast attack and release response times for the shortest of transients". The page gives no attack or release number, and no lookahead or latency statement. Read in full. Source: https://support.apple.com/guide/logicpro/deesser-2-controls-lgcef1bec850/mac . The same text is in the Final Cut Pro effects guide: https://support.apple.com/guide/final-cut-pro-logic-effects/deesser-2-controls-lgex1eda7296/mac (WebFetch extract).

Finding 8. DeEsser 2 controls, from the page. None has a documented range or default except the mode.
- Threshold knob and field: the level above which gain reduction starts.
- Max Reduction knob and field: "the maximum amount of dynamic gain reduction applied". This is a cap, not a ratio.
- Frequency knob and field: "the center or maximum frequency of the detection filter, depending on the chosen filter".
- Mode menu: Relative or Absolute. The default is Relative ("The default Relative mode works for most signals").
- Range buttons: Split or Wide. "Split affects only signals within the set frequency band. Wide affects the entire frequency range."
- Filter buttons: a lowpass shelving shape (broad range) or a peak shape (narrow range). "The filter is applied before detection."
- Filter Solo: plays the filtered band. It works when Split is on.
- Meters: a Detection meter (level of the selected band), a Reduction meter, and a peak-hold field for each.
- There is no separate attack, release, or lookahead control.
Source: https://support.apple.com/guide/logicpro/deesser-2-controls-lgcef1bec850/mac .

Finding 9. Relative mode and Absolute mode work as follows.
- Relative: the level of the filtered band is compared with the full bandwidth level of the input. The Threshold sets the amplification of the filtered level, because the filtered level is always lower than the full-band level. Processing starts when the amplified band level is higher than the full-band level. Apple says that Relative "is highly responsive and works with both high- and low-level signals".
- Absolute: the Detection meter shows the level of the filtered input. Processing starts when that level passes the Threshold. Apple says that Absolute "works with high level signals, fulfilling the role of a classic de-esser". "Low level signals can only be processed in Absolute mode if the Threshold parameter is set to a very low value."
Source: https://support.apple.com/guide/logicpro/deesser-2-controls-lgcef1bec850/mac . Inference: Relative mode is the same idea as the ratio detector in D5 (band level against full-band level). Apple does not say so.

Finding 10. Apple guidance for use. "Sibilance in human voices typically occurs between 5 and 10 kHz." The support article gives "female voices ... between 5 and 8 kHz and ... male voices between 3 and 6 kHz". Apple advises Channel EQ with its analyzer before DeEsser 2 to find the frequency: "Add it before DeEsser 2 in the signal path." The factory presets include "Male Vocal - Wide Band". Apple adds: "Be prudent with how much reduction you apply. Sibilance is a natural part of speech and removing too much may make your vocals sound strange." Sources: https://support.apple.com/guide/logicpro/deesser-2-controls-lgcef1bec850/mac and https://support.apple.com/en-in/102006 (published 1 June 2026; read in full).

Finding 11. Apple names a compressor as one cause of sibilance: "settings on a compressor inserted on the track". The article does not say whether to put DeEsser 2 before or after the compressor. Source: https://support.apple.com/en-in/102006 .

Finding 12. The legacy DeEsser has two sections.
- Detector: Frequency (the analysis range), Sensitivity (responsiveness), and a Monitor menu with Det, Sup, Sens, and Off.
- Suppressor: Frequency (the reduction range), Strength (the amount of gain reduction), and an Activity LED.
- Common: one Smoothing slider that "controls both the attack and release times".
- Design: the detector band and the suppressor band are independent. "DeEsser does not use a frequency-dividing network ... Rather, it isolates and subtracts the frequency band, resulting in no alteration of the phase curve." It has "extremely fast attack and release times". The page gives no range, default, or latency.
Source (read in full): https://support.apple.com/en-ca/guide/logicpro/lgcp2f99b473/mac .

Finding 13. Not found: the order of plug-ins in the Logic vocal patches. Apple's pages on channel strip settings and Vocal Tools (selection-based processing) do not list a plug-in order for a vocal patch. Apple documents a plug-in order only for the surround master strip. A user must open a patch to read its order. Search extract only. Sources: https://support.apple.com/guide/logicpro/work-with-channel-strip-settings-lgcp35966da6/mac and https://support.apple.com/en-gb/101961 .

## Adobe Audition

Finding 14. Adobe Help returned HTTP 403 for every URL that I tried, so I read no Adobe page. These facts come from a search extract of the Adobe page "Apply amplitude and compression effects to audio" and from `repair-set.md` F100. The DeEsser effect has Threshold, Center Frequency, Bandwidth, Output Sibilance Only (a listen mode), a Gain Reduction meter, and a Mode of Broadband or Multiband. Adobe says Broadband "uniformly compresses all frequencies", and Multiband "compresses only the sibilance range" and "is best for most audio content but slightly increases processing time". No default, range, lookahead, or latency was in the extract. Source (not read): https://helpx.adobe.com/audition/using/amplitude-compression-effects.html .

Finding 15. An Adobe page for the After Effects De-esser (a different product) was reported to suggest 7,000 Hz center, 3,000 Hz bandwidth, and about -20 dB threshold. I did not read that page, so treat it as unconfirmed.

## FabFilter Pro-DS

All text below is read in full from the FabFilter help.

Finding 16. Pro-DS controls.
- Threshold knob: "the threshold of the side-chain level above which the de-esser will trigger and apply gain reduction". A ring meter around the knob shows the detection level. In Single Vocal mode the Threshold can go to -INF dB. All sibilance is then reduced by about the same amount, set by Range.
- Range knob: "simply scales the detected gain reduction so that it stays within a desired range".
- Detector band: a high-pass slider and a low-pass slider. "You can choose any range between 2 kHz and 20 kHz." The help says that normal vocal s sounds are usually around 8 to 10 kHz.
- Audition buttons: Audition Triggering (hear what the de-esser reduces) and Audition Sidechain (hear the detector signal).
- Mode: Single Vocal ("a highly intelligent detection algorithm, which splits sibilance from non-sibilance") or Allround ("triggering only depends on the frequency range ... in combination with the Threshold"). Allround is for full mixes.
- Processing: Full Band ("lower the overall gain of the audio when sibilance is detected") or Split Band ("only high frequencies will be attenuated"; the split frequency "is determined automatically according to the chosen high-pass sidechain filtering setting"). The help says "when working with single vocals, the Wide Band option often gives you great results already" and "Wide Band sounds more natural" in some cases.
- Stereo Link knob: 0 to 100 percent linking, then mid-only or side-only processing.
- Sidechain input: the normal input or an external side-chain.
Sources: https://www.fabfilter.com/help/pro-ds/using/basiccontrols and https://www.fabfilter.com/help/pro-ds/using/advancedcontrols .

Finding 17. Pro-DS lookahead and latency (numbers).
- Lookahead: "start de-essing up to 15 ms before the trigger audio level actually exceeds the threshold". The help says "about 10 ms is optimal" for vocals, and "leaving a bit of the initial transient untouched might help to preserve a natural s-sound".
- Latency: "When look-ahead is disabled, processing is set to Wide Band and oversampling is off, Pro-DS works without any latency. When look-ahead is enabled, the latency will be 15 ms, plus a small additional latency if oversampling or split-band processing is used."
- So the full-band detector with no lookahead has zero latency. Split-band and oversampling add latency.
Source: https://www.fabfilter.com/help/pro-ds/using/advancedcontrols .

Finding 18. The Pro-DS "About" page and the basic page give no advice on place in the chain. The intro says over-sibilance gets worse "during post-processing like compression, saturation or limiting". Source: https://www.fabfilter.com/help/pro-ds .

## iZotope (Nectar 3, RX)

Finding 19. Nectar 3 De-esser (read in full). It is "level independent": it analyzes the level above a cutoff and "comparing that level against the level of the full frequency bandwidth of the signal". On a large difference, "gain reduction will be applied to the entire incoming vocal signal" (a broadband cut). Controls: Detection Filter Cutoff (800 Hz to 8 kHz; content above the cutoff is the detector), Threshold ("more gain reduction will be applied as the sibilance level increases farther above the Threshold"), and Listen ("the signal content that is being reduced ... is played back in isolation"). Each module has Bypass, Solo, Remove, Reorder, and Wet/Dry Mix. The page gives no latency and no chain-order advice. Source: https://s3.amazonaws.com/izotopedownloads/docs/nectar300/en/de-esser/index.html and https://s3.amazonaws.com/izotopedownloads/docs/nectar300/en/global-controls/index.html .

Finding 20. Nectar Vocal Assistant sets the de-esser: it "analyzes the frequency content of your vocal for harsh, sibilant frequency content" and sets "the optimal cutoff frequencies and threshold value". Source: https://s3.amazonaws.com/izotopedownloads/docs/nectar300/en/vocal-assistant/index.html .

Finding 21. RX 9 De-ess (read through WebFetch, extends F100). Modes: Classic ("a broadband gain envelope") and Spectral ("a multiband compressor with dozens of bands"). Threshold is relative to speech level by default, or absolute in dBFS. Cutoff is the lower boundary of the detector. Speed is Fast or Slow, and "attack times are program-dependent in both modes". The page has no latency or real-time statement. Source: https://s3.amazonaws.com/izotopedownloads/docs/rx9/en/de-ess/index.html . iZotope's support page says that an RX plug-in reports its delay to the host with delay compensation (https://support.izotope.com/hc/en-us/articles/47669713012237-Latency-and-Delay-Compensation, search extract). No De-ess figure was found.

Finding 22. Nectar 2 has a Tracking mode and a Mixing mode. Mixing uses lookahead and has more latency. Tracking has less latency. I did not read this (PDF of images). Search extract only: https://help.izotope.com/docs/izotope-nectar2-help.pdf .

## Steinberg Cubase and WaveLab DeEsser

Finding 23. The Steinberg DeEsser has Reduction, Threshold, Release, Auto, Diff, Filter Lo and Hi, and Live. "Auto" sets the threshold and "doesn't work on signals below about -30 dB peak". "Diff plays back what DeEsser removed." The Live button "deactivates" the look-ahead. The manual says: "Look-ahead produces more accurate processing, but adds a specific amount of latency as a trade-off." WebFetch extract. Source: https://www.steinberg.help/r/cubase-pro/cubaseplugref/14.0/en/_shared/topics/plug_ref/deesser_r.html . The manual gives no latency number.

## Descript, Audacity, REAPER, Final Cut Pro

Finding 24. Descript has no de-esser. The effects overview lists Studio Sound, Compressor, Limiter, Equalizer, Graphic EQ, shelf and pass filters, Reverb, Bitcrusher, Distortion, and Flanger. WebFetch extract. Source: https://help.descript.com/hc/en-us/articles/13593402120333-Effect-and-properties-overview . Studio Sound is a file-level effect with an Intensity slider (search extract).

Finding 25. Audacity: no bundled de-esser (repair-set.md F100; not re-checked).

Finding 26. REAPER: the REAPER site hosts the "ReaEffects Guide" PDF (https://www.reaper.fm/userguide/REAPEREffectsGuide2021.pdf). I could not decode its text, so I have no ReaXcomp or de-esser fact. Not read.

Finding 27. Final Cut Pro uses the same Apple DeEsser 2 page as Logic (finding 7). The page lives in the "Final Cut Pro / Logic effects" guide. No FCP-specific control or latency text.

## Guidance: de-ess before or after compression

Finding 28. Primary sources disagree. The vendors that state a rule:
- Steinberg (Cubase, WaveLab): "the position of DeEsser in the signal chain is usually after the microphone pre-amp and before a compressor/limiter." Reason: "This keeps the compressor/limiter from unnecessarily limiting the overall signal dynamics." The context is vocal recording. WebFetch extract. Source: https://www.steinberg.help/r/cubase-pro/cubaseplugref/14.0/en/_shared/topics/plug_ref/deesser_r.html
- Waves: "Typically a de-esser should be put late in the vocal chain, certainly after EQ and compression. Both processes can be the source of the problem, and can accentuate sibilance." Read in full. Source: https://www.waves.com/how-to-de-ess-vocals
- iZotope (Nectar article): the de-esser is step 4, after EQ and compression (step 3), before delay and reverb. Reason: an EQ high-end boost "can also cause your vocal to gain a lot of sibilance". iZotope also says the order can change with style. Read in full. Source: https://www.izotope.com/en/learn/crafting-a-basic-vocal-chain
- iZotope (blog): "You'll find lots of tutorials telling you to put the de-esser after the EQ and before the compressor. This is correct." "You'll also find opposing instructions, such as placing the de-esser last ... This is also correct. Some people say to put the de-esser first ... Also correct. Even putting one de-esser after the EQ and another after the compressor isn't wrong." Reason: "compressors can affect the sibilance of a sound, as an untreated spiky ess can make the compressor work extra hard." Read in full. Source: https://izotope.com/community/blog/the-dos-and-donts-of-de-essing
- Apple: names a compressor as a cause of sibilance, gives no order (finding 11).
- iZotope also says: "if your de-esser isn't the first process in line", a clip-gain fix on one syllable "affects all the other processors you have before the de-esser". So a de-esser first in line sees a clip-gain edit as input. Same blog URL as above.

Finding 29. Where a source gives a reason, the reasons are these: before the compressor, a loud ess does not drive the compressor, and the compressor does not flatten the dynamics (Steinberg, iZotope). After the compressor, the compressor and EQ can raise sibilance, so the de-esser fixes the result (Waves, iZotope Nectar). Pro-DS says compression, saturation, and limiting can exaggerate "s" and "t" sounds (finding 18).

## What this means for Dirigible (inference)

Each point below is inference from the findings. No source states it for Dirigible.

Inference 1 (controls). Three kinds of control set appear across editors.
- Logic DeEsser 2: Frequency, Threshold, Max Reduction, Mode, Range (Split or Wide), Filter shape, Filter Solo. About 6 to 7 controls.
- Pro-DS: Threshold, Range, detector HP and LP, Mode, Full or Split band, Lookahead, Stereo Link, two audition buttons.
- Nectar 3: Cutoff (800 Hz to 8 kHz), Threshold, Listen. 3 controls.
- D5 has Freq (2,000 to 16,000 Hz), Range (1 to 40 dB), and a split at one corner. The minimum common set is Frequency, an amount (Max Reduction or Range), a Listen or Solo switch, and a Threshold. The offline D5 has no Threshold control (a fixed ratio rule: ratio in dB plus 10). A live effect that follows Logic, Nectar, or Pro-DS has a Threshold. The planner decides if the live effect keeps D5 as it is or adds one.
- Every product with a Listen, Solo, Audition, or Diff control has it (Logic Filter Solo, Pro-DS two Audition buttons, Nectar Listen, Steinberg Diff, Audition Output Sibilance Only). A live effect needs this control to set the frequency by ear.

Inference 2 (detector). Logic Relative mode, Nectar 3, and RX Classic compare the band level with the full-band level. This makes the detector independent of the input level. D5 does the same (ratio of the high-pass envelope to the full-band envelope). Apple says that Relative mode "works with both high- and low-level signals" and that Absolute mode needs a very low threshold for quiet signals. This supports keeping the relative ratio detector for a live track effect, where the level changes with the clip gain and the track fader position in the chain.

Inference 3 (split or wide). Logic, Pro-DS, and Audition all offer both a split-band (cut only the high band) and a wideband (cut the whole signal) mode. Pro-DS says wide band "often gives you great results" on one voice and can sound "more natural". Nectar 3 is wideband only. D5 is split-band only. A live effect with one mode is the Nectar or D5 case. A Range or Mode switch is the common option.

Inference 4 (latency and lookahead). No Apple or iZotope page gives a latency number for its de-esser. The two numbers that exist:
- Pro-DS: 0 ms with lookahead off (wide band, no oversampling). 15 ms with lookahead on, plus a small extra for split-band or oversampling. A usual lookahead setting is about 10 ms.
- Steinberg: a Live button turns off the look-ahead and the latency.
D5 has no lookahead (attack 0.5 ms, release 60 ms) and a Linkwitz-Riley split, which has no delay except the filter phase shift. So a live D5 can run at 0 latency like Pro-DS with lookahead off. If the planner adds lookahead, 10 to 15 ms is the range that a vendor gives. Hindenburg already has a pre-roll path for latency-adding plug-ins (build 2604), but the note gives no number and no description of delay compensation.

Inference 5 (phase). Apple says that the legacy DeEsser "isolates and subtracts the frequency band, resulting in no alteration of the phase curve", and that it does not use a crossover. D5 uses a Linkwitz-Riley crossover and an allpass sum, and `0064` D5 says that the input minus a 2nd-order high band raises the corner by up to 1.4 dB. The Apple text supports that subtraction is a known design, but D5 already chose the crossover for a stated reason.

Inference 6 (chain order). The sources split on before or after the compressor. Hindenburg has no built-in de-esser and lets the user reorder effects, so there is no Hindenburg default to copy. Case not checked: the most common gesture in Dirigible (a user de-esses a voice track that has a compressor, EQ, noise reduction, and Voice Profile). For that case I found no source that gives an order for the Hindenburg effect set, so the rule needs a decision, not a citation. Three options have a vendor behind them: before the compressor (Steinberg, iZotope option), after the EQ and before the compressor (iZotope tutorials), and last (Waves, Nectar). Because Dirigible effects come in a user-reorderable chain (if the planner follows Hindenburg slots), the default position matters less if the user can drag it.

Inference 7 (bypass and automation). iZotope says a user can "automate your de-esser" and bypass it. Nectar has Bypass and Wet/Dry per module. A live per-track effect has a bypass switch in every product that I read.

## Not confirmed by any source

- Any Hindenburg de-esser, effect slot count, bypass control, default chain order, or latency number (findings 1 to 6).
- Logic DeEsser 2 attack and release numbers, ranges, defaults for Threshold, Max Reduction, Frequency, and any latency (findings 7 and 8).
- The Logic vocal patch plug-in order (finding 13).
- Any Adobe Audition default, range, or latency (findings 14 and 15; the page was not readable).
- The REAPER ReaXcomp controls (finding 26).
- The iZotope RX De-ess latency figure and the Nectar 2 Tracking and Mixing mode numbers (findings 21 and 22).
- Any vendor statement on de-essing before or after Voice Profiler or noise reduction.
- Probe source for later: none needed. The open facts above need the apps, not code.

## Sources

Hindenburg
- https://hindenburg.com/hindenburg-pro-features/sharing/
- https://hindenburg.com/academy/features/features-hindenburg-pro/
- https://hindenburg.com/products/radio-podcast/features/
- https://hindenburg.com/support/guides/?search=&product=2127
- https://hindenburg.com/support/release-notes/hindenburg-series/ (and the 55 notes under /release-notes-hindenburg-pro_version-2/)
- https://hindenburg.com/release-notes-hindenburg-pro_version-2/pro-v2_02-build-2604/
- https://hindenburg.com/release-notes-hindenburg-pro_version-2/pro-v2_03-build-2624/
- https://hindenburg.com/release-notes-hindenburg-pro_version-2/pro-v2_05-build-2730/
- https://hindenburg.com/release-notes-hindenburg-pro_version-2/pro-v2_build-2550/
- http://support.hindenburg.com/forums/224350-general/suggestions/11649309-increase-the-number-of-effects (search extract; site down)

Apple
- https://support.apple.com/guide/logicpro/deesser-2-controls-lgcef1bec850/mac
- https://support.apple.com/en-ca/guide/logicpro/lgcp2f99b473/mac
- https://support.apple.com/en-in/102006
- https://support.apple.com/guide/final-cut-pro-logic-effects/deesser-2-controls-lgex1eda7296/mac
- https://support.apple.com/guide/logicpro/work-with-channel-strip-settings-lgcp35966da6/mac
- https://support.apple.com/en-gb/101961

Adobe (not read)
- https://helpx.adobe.com/audition/using/amplitude-compression-effects.html

FabFilter
- https://www.fabfilter.com/help/pro-ds
- https://www.fabfilter.com/help/pro-ds/using/basiccontrols
- https://www.fabfilter.com/help/pro-ds/using/advancedcontrols

iZotope
- https://s3.amazonaws.com/izotopedownloads/docs/nectar300/en/de-esser/index.html
- https://s3.amazonaws.com/izotopedownloads/docs/nectar300/en/global-controls/index.html
- https://s3.amazonaws.com/izotopedownloads/docs/nectar300/en/vocal-assistant/index.html
- https://s3.amazonaws.com/izotopedownloads/docs/rx9/en/de-ess/index.html
- https://www.izotope.com/en/learn/crafting-a-basic-vocal-chain
- https://izotope.com/community/blog/the-dos-and-donts-of-de-essing
- https://support.izotope.com/hc/en-us/articles/47669713012237-Latency-and-Delay-Compensation (search extract)
- https://help.izotope.com/docs/izotope-nectar2-help.pdf (not read)

Others
- https://www.steinberg.help/r/cubase-pro/cubaseplugref/14.0/en/_shared/topics/plug_ref/deesser_r.html
- https://www.waves.com/how-to-de-ess-vocals
- https://help.descript.com/hc/en-us/articles/13593402120333-Effect-and-properties-overview
- https://www.reaper.fm/userguide/REAPEREffectsGuide2021.pdf (not read)

Repo
- docs/research/repair-set.md (F100)
- docs/decisions/0064-repair-effects.md (D5)
