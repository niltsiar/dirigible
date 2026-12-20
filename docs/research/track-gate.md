# Track noise gate and downward expander in reference apps

Date: 2026-12-20

Scope: how reference apps expose a gate or a downward expander on a track. This file serves F104 (a live gate per track, sharing the level detector of the one-dial track compressor). It does not repeat `docs/research/live-deess.md`. It cites that file where it reuses a finding.

Method. I read each page with `curl` (marked "read in full") or through the WebFetch tool, which gives a model summary of the page (marked "WebFetch extract"). A "search extract" is a text that a web search returned. I did not open that page. I ran no build, no swift, and no probe. I read code only with `curl` and `rg` on the raw files. A claim that a page does not say something means that I read the page and the text is absent. It does not prove that the product lacks the feature. A claim that no source owns is marked "Inference:".

Pages that I could not read:
- Adobe Help (HTTP 403 on `curl` and on WebFetch, for three URLs). I did not retry with a changed browser identity.
- The Cockos wiki page for ReaGate (HTTP 403 on `curl`; the redirect host was outside the sandbox allowlist).
- The REAPER Effects Guide PDF (host outside the allowlist; also not readable in the earlier run).
- Final Cut Pro and GarageBand pages on `support.apple.com` returned HTTP 429 to `curl` after many requests. I read those through WebFetch.

Terms. In this file, "gate" means a downward effect with a closed state. "Expander" means a downward effect with a ratio. "Range" and "Reduction" mean the amount of attenuation in the closed state.

## Hindenburg PRO (base app)

Finding 1. No first-party Hindenburg page that I read names a gate, an expander, or a silence feature on a track. The features page lists the built-in effects as "3-Band Graphic Equaliser, One-Dial Compressor, Loudness noise reduction". It adds "any external plug-in using the Apple AU or Windows VST standards". Read in full: https://hindenburg.com/hindenburg-pro-features/sharing/ . The academy features page (https://hindenburg.com/academy/features/features-hindenburg-pro/) has no match for "gate", "expander", "silence", or "noise". Read in full. The products page lists a "Noise Reduction" tile: "Clean up background noise efficiently without over-processing dialogue." It also says "Use Voice Profiler, Noise Reduction, EQ, Compression for cleanup". Read in full: https://hindenburg.com/products/radio-podcast/features/ . So the base app has no gate and no expander in the pages that I read.

Finding 2. I downloaded all 56 Hindenburg PRO 2.x release notes that the index lists (builds 2540 to 2762) and searched them with `rg` for "gate", "expander", "downward", "silence", "noise", and "denois". Index: https://hindenburg.com/support/release-notes/hindenburg-series/ . Read in full. The notes have 5 matches. None is a gate or an expander:
- Build 2550: "This can be used to apply Voice Profile, Compression, Noise Reduction and Auto Levels to individual tracks." This is the per-track tool list of Split by Speaker.
- Build 2730: effect windows such as "Voice Profiler or Noise Reduction" reopen with the session.
- Build 2646: "Fixed: Noise bursts during Export Tracks on macOS".
- Build 2644: a double-click "will still select the silence between words". This is a selection gesture, not an effect.
- Build 2576: "Fixed possible noise burst at end of regions".
So Hindenburg never shipped a gate in the 2.x series that these notes cover (2023 to 2026).

Finding 3. The Hindenburg guide search for "effect" returns two guides: "Tracks - Effects" ("Add effect to the bin") and "Tracks - Rearrange Effects" ("Drag to Reorder the FX in the slots"). The guide list has no guide for a gate, an expander, a compressor, or noise reduction. WebFetch extract: https://hindenburg.com/support/guides/?search=effect&product=2127 . So the user orders the effect slots, and no page states a default order. This agrees with `live-deess.md` finding 4.

Finding 4. Hindenburg has no documented gate-state meter, because it has no gate. A user who wants a gate in Hindenburg must load an AU or VST plug-in (finding 1). Inference: a built-in gate would be a new feature, and no Hindenburg look exists to copy.

## Logic Pro (Apple)

Finding 5. The Logic Pro Noise Gate is one plug-in with the controls below. The guide gives no numeric range and no numeric default for any of them. Read in full: https://support.apple.com/guide/logicpro/noise-gate-overview-lgcef1bececd/mac (current guide) and https://help.apple.com/logicpro-effects/mac/10.2/en.lproj/lgcef1bececd.html (Effects guide 10.2).
- Gate and Ducker buttons: set the operating mode.
- Threshold knob and field: "Signals that fall below the threshold are reduced in level."
- Reduction/Ducking knob and field: the amount of signal reduction.
- Hysteresis slider and field: "the difference (in decibels) between the threshold values that open and close the gate".
- Open/Close indicators: "Show current gate state."
- Attack knob: "the time it takes to fully open the gate after the signal exceeds the threshold".
- Hold knob: "the time the gate remains open after the signal falls below the threshold".
- Release knob: "the time it takes to reach maximum attenuation after the signal falls below the threshold".
- Lookahead slider: "how far ahead Noise Gate analyzes the incoming signal, allowing the effect to respond more quickly to peak levels".
- Characteristics menu: Bandpass or Band Reject for the side-chain filter.
- Monitor button: plays the side-chain signal with the filters.
- Filter button, High Cutoff, Low Cutoff: filters on the detector only.
- Side chain: "When no external side chain is selected, the input signal is used as the side chain control signal."
The older Effects guide 10.2 page has no Open/Close indicators and no Gate or Ducker buttons. The current guide adds them.

Finding 6. The Logic guide "Use Noise Gate" gives these usage rules. Read in full: https://support.apple.com/guide/logicpro/use-noise-gate-lgcef1bec259/mac and https://help.apple.com/logicpro-effects/mac/10.2/en.lproj/lgcef1bec259.html .
- "In most situations, set the Reduction slider to the lowest possible value" so that sounds below the threshold are "completely suppressed". A higher value "attenuates low-level sounds but still allows them to pass".
- Reduction can also boost the signal by up to 20 dB, "which is useful for ducking effects".
- The Hold knob "determines the minimum amount of time that the gate stays open" and prevents "chattering".
- The Hysteresis slider is "another option for preventing chattering, without needing to define a minimum Hold time". "This value is always negative. Generally, -6 dB is a good place to start."
- Side-chain High Cut and Low Cut filters isolate the trigger signal. They "have no influence on the actual gated signal".
So Logic offers two cures for chatter (Hold and Hysteresis) and one floor control (Reduction). It has no ratio control on its gate.

Finding 7. The Logic Pro Expander plug-in is an upward expander. Apple says: "Expander is a genuine upward expander, in contrast to a downward expander, which increases the dynamic range below the Threshold". The Ratio range is "1:1 to 0.5:1". Controls: Threshold, Ratio, Knee, Attack, Release, Gain, Auto Gain, Output Clip, and Peak/RMS buttons. Threshold means "Signals above this level are expanded." The guide gives no default. Read in full: https://support.apple.com/en-gw/guide/logicpro/lgcef1bee3e7/10.7/mac/11.0 . The legacy page (Logic 9) says the same and adds an "Expansion display": https://help.apple.com/logicpro/mac/9.1.6/en/logicpro/effects/chapter_4_section_7.html (read in full). So the Logic Expander does not serve as a noise gate. Inference: Logic has no downward expander plug-in with a ratio. I did not read the full Dynamics list of the current guide to prove this.

Finding 8. The legacy Logic 9 Compressor page has no word "gate". Read in full: https://help.apple.com/logicpro/mac/9.1.6/en/logicpro/effects/chapter_4_section_3.html . I did not read the current Compressor page. So the Logic Compressor has no built-in gate in that version. Logic Pro for Mac 13 may differ (not confirmed).

Finding 9. Not found: the plug-in order of a Logic voice preset. Apple documents "Channel Strip Setting" menus and a "Vocal Tools" submenu. It says that inserts run in series, with up to 15 slots. It gives no gate-versus-EQ-versus-compressor order for a vocal patch. Search extract only: https://support.apple.com/guide/logicpro/work-with-channel-strip-settings-lgcp35966da6/mac , https://support.apple.com/en-ng/guide/logicpro/lgcp8e838ae3/mac . This agrees with `live-deess.md` finding 13.

## GarageBand and Final Cut Pro (Apple)

Finding 10. GarageBand for Mac shows the noise gate as a tick box and one slider. The guide says: "Select the Noise Gate tick box" and "Drag the Noise Gate slider left or right". The first tick adds the Noise Gate plug-in "to the first effect slot in the Plug-ins area". The page gives no numeric default, no range, no on-by-default statement, and no meter. WebFetch extract: https://support.apple.com/en-au/guide/garageband/gbndac55f7f8/mac . So the gate sits first in the track effect chain when the user ticks it. It is off until the user ticks it (the page says the plug-in loads at the first tick).

Finding 11. The Apple article "Preventing noise from effects in GarageBand" explains the purpose. A noise gate "can prevent these unwanted, low-level sounds from entering the effects". It names distortion, overdrive, and amp simulators. The steps use the Gate checkbox and the Gate slider in Track Info, and they say to adjust the slider until noise disappears in silent passages while the instrument still plays normally elsewhere. The article has no default, no number, and no voice-track statement. WebFetch extract: https://support.apple.com/en-ke/102011 . I found no source for a default of -40 dB in GarageBand. Not confirmed.

Finding 12. An Apple Community thread says that the Smart Controls Inspector has "two Noise Gate controls" (On/Off and a Threshold slider) that are "grayed out" when the plug-in is not loaded. This is a user post on an Apple forum, not the guide. Search extract only: https://discussions.apple.com/thread/7116604 .

Finding 13. Final Cut Pro uses the same Apple Noise Gate plug-in as Logic. The Final Cut Pro page lists: Gate and Ducker buttons, Threshold, Reduction/Ducking, Hysteresis, Open and Close indicators, Attack, Hold, Release, Lookahead, a Characteristics menu, Monitor, Filter, High Cutoff, and Low Cutoff. It gives no range and no default. It has no level meter. The only state display is the Open and Close indicators. WebFetch extract: https://support.apple.com/en-mk/guide/final-cut-pro-logic-effects/lgex931a1816/mac . I did not check whether Final Cut Pro has an Expander page.

## Audacity

Finding 14. Audacity has a Noise Gate effect. It is an offline effect (Effect menu, then Preview and Apply). Controls, ranges, and defaults from the current manual (last updated 14 December 2026). Read in full: https://www.audacityteam.org/manual/effects/noise-removal-and-repair/noise-gate .
- Select Function: Gate (default) or Analyze Noise Level.
- Stereo Linking: Link Stereo Tracks (default) or Don't Link Stereo.
- Gate threshold: -96 to -6 dB, default -40 dB.
- Gate frequencies above: 0 to 10 kHz, default 0. At 0 the gate acts on the whole signal.
- Level reduction: -100 to 0 dB, default -24 dB. "This is an amount of gain rather than a fixed floor." A value of -96 dB or lower silences the gated audio.
- Attack: 1 to 1000 ms, default 10 ms.
- Hold: 0 to 2000 ms, default 50 ms.
- Decay: 10 to 4000 ms, default 100 ms.
- The manual says: "Milder settings usually sound more natural, because the noise ducking under the speech is less noticeable than noise switching on and off."
- The manual says: "The gate looks ahead by the attack time, so it is already fully open by the time the signal crosses the threshold. That stops it clipping the front of words and other transients."
The effect has no hysteresis control and no state meter. It has no on-screen gain trace in the pages that I read.

Finding 15. The older Audacity manual page adds these facts. Read in full: https://manual.audacityteam.org/man/noise_gate.html .
- "Unlike most hardware noise gates, this effect is able to look ahead." At the 1000 ms maximum, the gate starts to open 1 second before the sound crosses the threshold.
- Level reduction: "Some noise gates refer to this control as 'Range' or 'Ratio'." Lower settings "may also produce noticeable pumping of the audio as the gate opens and closes".
- Hold: "When gating low frequency sounds, Hold should normally be set long enough to prevent the gate from closing between the waveform's peaks."
- Decay: "Some noise gates refer to this as 'Release time'."
- Workflow: analyze the noise, test with Level reduction at -100 dB, adjust the threshold, then raise Level reduction. "For the most 'transparent' results avoid setting the Level reduction any lower than absolutely necessary."
- With an envelope on the track, the effect removes the envelope (a known bug).

Finding 16. Source check. I read the header and selected lines of `plug-ins/noisegate.ny` at tag `Audacity-3.7.3` (https://raw.githubusercontent.com/audacity/audacity/Audacity-3.7.3/plug-ins/noisegate.ny). The license header says "GNU General Public License v2.0 or later". I record ideas and numbers only. I copied no code. The defaults in the file match the manual (finding 14). The file comments say:
- The detector is a peak follower (it uses a peak envelope, not RMS).
- For a linked stereo track, the detector takes the maximum of the two channels.
- The gate uses lookahead equal to the Attack time, "so that the gate begins to open before the signal rises above the THRESHOLD".
- A Hold signal keeps the gate open for the Hold time after the level falls below the threshold.
- Level reduction is "similar to Range or Floor, but is a (negative) amount of gain". Gain above the threshold is unity.
- The gate is fully silent when Level reduction is -96 dB or lower.
- The control list has no hysteresis.

## Adobe Audition

Finding 17. Adobe Help returned HTTP 403 to every try (`curl` and WebFetch). I read no Adobe page. These facts come from search extracts of the page "Apply amplitude and compression effects to audio": https://helpx.adobe.com/audition/using/amplitude-compression-effects.html .
- The Dynamics effect has four sections: Auto Gate, Compressor, Expander, and Limiter.
- The Auto Gate "removes noise below a certain amplitude threshold". Its LED meter is green while audio passes, red while no audio passes, and yellow during the attack, release, and hold times.
- The Expander "increases dynamic range by reducing the level of low-level signals". "With extreme expander settings, you can create a noise gate that totally eliminates noise below a specific amplitude threshold."
- Adobe warns that a short sum of Attack and Release (less than about 30 ms) can make audible artifacts.
No control range and no default were in the extracts. I found no page on the Speech Volume Leveler noise gate. Not confirmed. The order of the four sections is the order of the extract. Adobe does not state it as the signal order. Inference only.

## soundcraft (Rust)

Finding 18. Repo and commit. The repo `storytold/soundcraft` has license Apache-2.0 (GitHub API field `license.spdx_id`). I read the file at `main` HEAD `66a6be1fdacda84e8720e862926190ec92506693` (committed 2026-12-19). The file is `crates/dsp/src/plugins/dynamics.rs`. The path `crates/dsp/src/dynamics.rs` from the earlier notes does not exist (HTTP 404). The last commit that touched the file is `ceb3404c31a4b5a50fd827d181c16d8ea0c93b8a` (2026-10-27). Read in full: https://raw.githubusercontent.com/storytold/soundcraft/66a6be1fdacda84e8720e862926190ec92506693/crates/dsp/src/plugins/dynamics.rs . The file header says: "All detectors are stereo-linked (the loudest channel drives a shared gain)".

Finding 19. The soundcraft plug-in "Expander/Gate" (id `expander_gate`, short name "Gate") has six parameters. The numbers are from the `GATE_PARAMS` table.
- Threshold: -80 to 0 dB, default -40 dB.
- Ratio: 1 to 100 (log scale), default 100.
- Range: 0 to 80 dB, default 80 dB.
- Attack: 0.01 to 100 ms (log scale), default 0.5 ms.
- Hold: 0 to 2000 ms, default 50 ms.
- Release: 1 to 4000 ms (log scale), default 100 ms.
So the default is a gate (ratio 100, range 80 dB). A lower ratio and range make it a gentle downward expander. One plug-in covers both cases.

Finding 20. The soundcraft detector and gain computer work as follows (read from `ExpanderGate::tick` and `process`).
- Detector: peak. It takes the largest absolute sample across all channels. The envelope is `max(level, previous envelope times a decay)`, with a 5 ms decay constant. It is not RMS.
- Gain target: when the envelope is below the threshold, the reduction is `(threshold - level in dB) times (ratio - 1)`, capped at Range. When the level is above the threshold, the reduction is 0 dB.
- Hold: the Hold counter resets to full while the level is above the threshold. It counts down only while the level is below the threshold and the target reduction is larger than the current reduction. During the count, the gain reduction stays where it was.
- Smoothing: one pole in the dB domain. Opening (less reduction) uses the Attack coefficient. Closing uses the Release coefficient.
- No lookahead and no delay line in this plug-in. No hysteresis control.
- The plug-in has a `gain_reduction_db()` method that returns the largest gain reduction of the last block. So a gain-reduction meter has a source.

Finding 21. The soundcraft channel strip (`crates/dsp/src/plugins/strip.rs`, same commit) orders the stages as: "input trim, gate, compressor, 3-band EQ with HPF, output". Read in full: https://raw.githubusercontent.com/storytold/soundcraft/66a6be1fdacda84e8720e862926190ec92506693/crates/dsp/src/plugins/strip.rs . The strip exposes one toggle and three gate sliders: `gate_on` (default off), `gate_threshold` (-80 to 0 dB, default -50 dB), `gate_range` (0 to 80 dB, default 40 dB), and `gate_release` (1 to 4000 ms, default 150 ms). That is a toggle and three sliders. The compressor is also off by default (`comp_on` false). The EQ is on by default. Inference: the strip uses the plug-in defaults for Attack (0.5 ms), Hold (50 ms), and Ratio (100) because the strip does not forward them. I did not read the UI code, so the look of the strip is not confirmed.

## Other apps

Finding 22. iZotope Nectar 3 has a Gate module. Controls: Open threshold, Close threshold, Ratio, Attack, Release. The Close threshold "(also referred to as hysteresis) can be set a few dB below the Open threshold to help eliminate this chattering effect". Ratio "Determines the amount of gain reduction applied to signals that fall below the Close threshold." The module shows scrolling waveforms (input behind, output in front) and a gain reduction meter. Each module has Bypass, Solo, Remove, Reorder, and Wet/Dry Mix. The guide gives no number and no default. Read in full: https://s3.amazonaws.com/izotopedownloads/docs/nectar300/en/gate/index.html and https://s3.amazonaws.com/izotopedownloads/docs/nectar300/en/global-controls/index.html . The module chain is reorderable, the Pitch module is always first, and only EQ and Compressor can be added twice. The pages do not state the default order of the Gate against the others.

Finding 23. FabFilter Pro-G is a gate and expander in one plug-in. Read in full: https://www.fabfilter.com/help/pro-g/using/dynamiccontrols , https://www.fabfilter.com/help/pro-g/using/timecontrols , https://www.fabfilter.com/help/pro-g/using/metering , https://www.fabfilter.com/help/pro-g/using/expertmode .
- Controls: Threshold, Ratio, Range (called "often also called floor"), Attack, Release, Hold, Knee, Lookahead, and a Style button.
- "If you set the ratio to values larger than about 5:1, Pro-G will starting acting more and more as a gate."
- Range: "when you set it to 20 dB, Pro-G will reduce the signal level with a maximum of 20 dB."
- Style "Vocal": a "special vocal gating algorithm. It retains the natural feel of the vocal, opening the gate gently when the singer breathes in, and releasing gently, yet fast enough to reduce unwanted noise or bleed."
- "All styles have built-in, carefully tuned hysteresis where needed." So hysteresis is not a user control in Pro-G.
- Lookahead: up to 10 ms. "When look-ahead is disabled and oversampling is off, Pro-G works without any latency. When enabled, the latency will be 10 ms."
- Meter: a real-time display with the input level (dark) and the output level (light) on a fixed 60 dB scale, plus a transfer curve.
- Expert mode: side-chain filters (48 dB per octave), a side-chain Audition button, and stereo link control.

Finding 24. REAPER ReaGate. The Sound On Sound article says: Pre-open is "a 'lookahead' function". Negative Hysteresis lowers the closing threshold against the opening threshold. "Positive settings are unusual", and at maximum the gate becomes "a triggered envelope generator". Chatter is "sporadic bursts of opening/closing" when the signal hovers around the threshold. The article gives no default. WebFetch extract: https://www.soundonsound.com/techniques/reagate-noise-reduction . The Cockos wiki page was not readable (HTTP 403). A search extract from ProRec suggests Hold near 40 ms and Release near 100 ms. That is a secondary source. Not confirmed by a first-party page.

Finding 25. Soundtrap (browser studio) has a Noise Gate effect with four controls: Threshold, Attack, Hold, Release. The post gives no default, no chain position, no on-by-default statement, and no meter. WebFetch extract: https://blog.soundtrap.com/noise-gate/ .

Finding 26. Auphonic warns against gates before its own noise reduction. The Auphonic help page for single-track recordings says: "No noise gates: we need the noise in quiet segments, which noise gates try to remove!" The reason is that its algorithm learns a noise print from the quiet segments. Read in full (searched for "gate"; one hit): https://auphonic.com/help/algorithms/singletrack.html . I found no Auphonic page about its own gate. Not confirmed.

Finding 27. Descript has no gate in its effects overview (`live-deess.md` finding 24). Its Studio Sound has one Intensity slider (search extract: https://help.descript.com/hc/en-us/articles/10327603613837-Studio-Sound). A user feature request for a noise gate exists on the Descript feedback board. A user wrote there that Studio Sound can treat headphone bleed as speech. That is a user claim, not documentation. Search extract only: https://feedback.descript.com/feature-requests/p/noise-gate .

Finding 28. Ferrite and iZotope RX gate: a web search for a Ferrite noise gate returned no Ferrite page. I read no iZotope RX gate page. Not confirmed.

## Gate versus expander, and cures for speech

Finding 29. Sound On Sound defines the difference. "A gate is essentially a downward expander with an infinite ratio." Setting the ratio below infinity "can sound more natural than hard gating, especially with fast attack and release times". With the range at maximum, a gate mutes everything below the threshold. A lower range attenuates without muting. WebFetch extract: https://www.soundonsound.com/techniques/production-techniques-using-gates-expanders and https://www.soundonsound.com/techniques/using-your-daws-gates-expanders . FabFilter (finding 23) and soundcraft (finding 19) state the same relation in their controls: ratio near 5:1 or higher acts as a gate.

Finding 30. Problems and cures, with the source for each. WebFetch extract unless noted.
- Chatter (the gate opens and closes quickly while the level hovers at the threshold). Cures: Hold ("the minimum time for which the gate will remain open"), and Hysteresis ("raises the threshold for opening the gate and lowers that for closing it"). Source: https://www.soundonsound.com/techniques/advanced-gating-techniques-part-1 . Another Sound On Sound article says chatter "is only usually a problem with fast attack and release settings" and that a long enough Hold stops it. Source: https://www.soundonsound.com/techniques/using-your-daws-gates-expanders . A voice that fades "can hover around the gate's threshold, causing chatter". Source: https://www.soundonsound.com/techniques/production-techniques-using-gates-expanders .
- Cut word ends. A slow decay can be cut early. A longer release lets it fade naturally. Too long a release lets noise linger after the sound. Source: https://www.soundonsound.com/techniques/using-your-daws-gates-expanders .
- Breaths. Use a Range value to reduce them "without silencing them altogether". Same source. Logic says that a Reduction above its lowest value "still allows them to pass" (finding 6). Audacity says that milder reduction sounds more natural (finding 14). FabFilter has a Vocal style that opens gently on a breath (finding 23).
- Clipped word starts. Lookahead lets the gate open early. It "is only an advantage when dealing with sounds that have a very fast attack" (same Sound On Sound article). Audacity ties lookahead to Attack (finding 16). Pro-G offers up to 10 ms, with a latency cost (finding 23). Logic has a Lookahead slider (finding 5).
- Detector choice. "RMS works well for more consistent sounds, such as vocals" (same Sound On Sound article). Audacity and soundcraft use a peak detector (findings 16 and 20). Logic's Expander offers a Peak or RMS choice (finding 7).
- A gate cannot remove noise that sits under the voice. A tutorial says that switching between noisy speech and silence "makes the problem more obvious". That is a search extract from a non-first-party tutorial and I did not open it.

Finding 31. Starting values that a source gives for speech or general use:
- Logic: Hysteresis -6 dB (finding 6).
- Audacity: threshold -40 dB, reduction -24 dB, attack 10 ms, hold 50 ms, decay 100 ms (finding 14).
- soundcraft: threshold -40 dB (plug-in) or -50 dB (strip), range 80 dB (plug-in) or 40 dB (strip), attack 0.5 ms, hold 50 ms, release 100 ms (plug-in) or 150 ms (strip) (findings 19 and 21).
- A tutorial (search extract, non-first-party) suggests attack 1 to 5 ms, hold 50 to 150 ms, release 100 to 300 ms, and a range of 10 to 20 dB for spoken voice. Not confirmed by a first-party page.

## Chain position

Finding 32. Where the gate sits, per app.
- Hindenburg: no gate. The user orders the effect slots (finding 3).
- GarageBand: the gate loads into the first effect slot (finding 10).
- soundcraft channel strip: gate, then compressor, then EQ (finding 21).
- Cubase vocal preset in Sound On Sound: "from top to bottom, this chain uses the Gate, DeEsser, two instances of the Compressor, Studio EQ and DaTube". The article says to put corrective processing before compression ("compression tends to emphasise frequencies that already dominate a sound"). It does not justify the gate position in words. WebFetch extract: https://www.soundonsound.com/techniques/vocal-processing .
- Auphonic: a gate must not come before its noise reduction (finding 26).
- Logic, Nectar: no default position is documented (findings 9 and 22).
- A search extract of a non-first-party article says that a compressor raises the noise floor, so the gate goes first. An Audacity manual page (search extract) says to apply Noise Reduction first and then the gate. I did not open either page. Not confirmed.
Inference: the common rule is "gate first, then compressor", because a compressor raises quiet noise and narrows the gap between speech and noise. Two sources conflict in one case. A gate after noise reduction is fine, and a gate before an Auphonic-style noise print is not.

## Meter and look of the main control

Finding 33. Gate-state or gain-reduction display, per app (from findings above).
- Logic and Final Cut Pro: Open and Close indicators (finding 5, finding 13). No meter in the guide.
- Audition: one LED that is green, red, or yellow (finding 17, search extract).
- Nectar 3: scrolling input and output waveforms and a gain reduction meter in dB (finding 22).
- Pro-G: input and output level display, transfer curve, and level meter (finding 23).
- soundcraft: a gain-reduction value exists in the DSP (finding 20). The UI is not read.
- Audacity: none (finding 14). It is an offline effect.
- GarageBand: none documented (finding 10).

Finding 34. Look of the main control, per app.
- GarageBand: one tick box and one slider (finding 10). This is the one-control case.
- Logic and Final Cut Pro: knobs for Threshold, Reduction, Attack, Hold, Release, sliders for Hysteresis and Lookahead (finding 5). Many controls.
- Audacity: sliders with numeric fields, eight controls (finding 14).
- Nectar 3: five controls (finding 22). Pro-G: knobs, with a Style button (finding 23).
- soundcraft strip: a toggle and three sliders (finding 21).
- Soundtrap: four controls (finding 25).

## What this means for Dirigible (inference)

Each point below is inference from the findings. No source states it for Dirigible.

Inference 1 (gate or expander). The apps split in two groups. Logic, Audacity, GarageBand, Soundtrap, and Audition's Auto Gate give a gate with a closed-state amount (Reduction, Level reduction, Range) and no ratio. Pro-G, Nectar 3, and soundcraft give a ratio and often a range. A gate with a Range or Reduction floor covers both cases: a Range of 80 dB or more is a hard gate, and a Range of 10 to 20 dB is a gentle expander. Ratio is the control that only the expert tools expose. Hindenburg's one-dial style (the track compressor is one dial) suggests that a ratio control is not needed.

Inference 2 (minimum control set). The common set across the readable sources is Threshold, a closed-state amount (Reduction, Range, or Level reduction), Attack, Hold, and Release. Hysteresis is a user control in Logic, Nectar (as a Close threshold), and ReaGate. It is built in (not a control) in Pro-G, and absent in Audacity and soundcraft. Hold and Hysteresis are the two documented cures for chatter. A one-dial design could fix Attack, Hold, Hysteresis, and Release, and expose Threshold and Range only. GarageBand is the existing proof that one slider (Threshold) is enough for a user (finding 10).

Inference 3 (defaults). Three sources give a threshold default: Audacity -40 dB, soundcraft plug-in -40 dB, soundcraft strip -50 dB. Hold is 50 ms in Audacity and soundcraft. Release is 100 to 150 ms in both. Reduction is -24 dB in Audacity (a floor, not a mute) and 40 dB in the soundcraft strip. Logic gives no default, only the -6 dB Hysteresis hint. The gate is off by default in the soundcraft strip and in GarageBand.

Inference 4 (chain position). The documented and shipped orders put the gate before the compressor and the EQ (soundcraft, Cubase preset in Sound On Sound, GarageBand first slot). No source puts it after. Hindenburg lets the user reorder slots, so a fixed position would not match the base app. Case not checked: the most common gesture in Dirigible (a user turns the gate on for a voice track that already has noise reduction, Voice Profile, EQ, and a compressor). For that case, only Auphonic gives an order rule, and it is about a noise-print algorithm, not about Hindenburg's Noise Reduction. The order against Noise Reduction needs a decision, not a citation.

Inference 5 (detector sharing). Audacity and soundcraft gate with a peak detector. SOS says RMS suits vocals. The compressor's detector type is a Dirigible fact that this file does not check. A gate that shares the compressor's detector keeps one level path, but the plan must check the detector kind (peak or RMS) against the chatter risk. A hysteresis gap and a Hold time reduce that risk for either kind (findings 6 and 30).

Inference 6 (latency). Lookahead costs latency in Pro-G (10 ms). Audacity gets it for free because it is offline. Logic has a Lookahead slider with no stated latency. Hindenburg already runs latency plug-ins (`live-deess.md` finding 3, build 2604). A gate without lookahead has no latency (Pro-G finding 23, soundcraft finding 20). Clipped word starts are the cost of no lookahead. A short Attack (0.5 ms in soundcraft) is the other cure.

Inference 7 (meter). Four of the apps that have a live gate show a state or gain-reduction display (findings 5, 17, 22, 23). A live gate with only a slider and no state display (GarageBand) is the minimum case. A gate-state indicator is a low-cost addition that matches Logic and Audition.

## Not confirmed by any source

- Any Hindenburg gate, expander, or silence effect on a track (findings 1 to 4). The pages that I read have none. This does not prove that none exists.
- The default order of the Hindenburg effect slots (finding 3).
- Numeric ranges and defaults of the Logic Noise Gate controls (finding 5).
- The Logic voice-preset plug-in order (finding 9).
- A GarageBand noise gate default of -40 dB, or an on-by-default gate on a voice track (findings 10 to 12).
- Final Cut Pro Expander (finding 13).
- Any Adobe Audition range, default, hold behavior, or Speech Volume Leveler gate (finding 17). The pages were not readable.
- The look of the soundcraft strip UI (finding 21).
- The ReaGate defaults (finding 24). The Cockos wiki and the Effects Guide were not readable.
- Ferrite and iZotope RX gate facts (finding 28).
- The Nectar default module order (finding 22).
- A source for "gate first, then compressor" on speech beyond the Sound On Sound Cubase preset and the non-first-party articles (finding 32).
- The Dirigible compressor detector type (Inference 5). The plan author must check the repo.

## Open questions

1. Does the gate sit first, or after Noise Reduction and Voice Profile? No source covers the Hindenburg effect set (Inference 4).
2. Does a one-dial gate expose only Threshold, or Threshold and Range? GarageBand shows one slider. Audacity, Logic, and soundcraft strip show a floor control.
3. Is the detector peak or RMS? The compressor sets the answer if the gate shares it.
4. Does the gate need lookahead? It costs latency live (Pro-G: 10 ms). A short Attack could replace it.
5. Is hysteresis a fixed gap (for example -6 dB, from Logic) or a user control?
6. Does the gate show a state indicator, a gain-reduction trace, or nothing?
7. Is the gate off by default for a new track? GarageBand and soundcraft keep it off.
8. Does a UI expert need a read of the Logic Noise Gate window, the Audition Dynamics window, and the soundcraft strip? The guides do not show control ranges or layouts in text.
9. Probe source for later: none needed. The open facts need the apps or the readable Adobe and Cockos pages, not code.

## Sources

Hindenburg
- https://hindenburg.com/hindenburg-pro-features/sharing/
- https://hindenburg.com/academy/features/features-hindenburg-pro/
- https://hindenburg.com/products/radio-podcast/features/
- https://hindenburg.com/support/guides/?search=effect&product=2127
- https://hindenburg.com/support/release-notes/hindenburg-series/ (and the 56 notes under /release-notes-hindenburg-pro_version-2/)

Apple
- https://support.apple.com/guide/logicpro/noise-gate-overview-lgcef1bececd/mac
- https://support.apple.com/guide/logicpro/use-noise-gate-lgcef1bec259/mac
- https://help.apple.com/logicpro-effects/mac/10.2/en.lproj/lgcef1bececd.html
- https://help.apple.com/logicpro-effects/mac/10.2/en.lproj/lgcef1bec259.html
- https://support.apple.com/en-gw/guide/logicpro/lgcef1bee3e7/10.7/mac/11.0
- https://help.apple.com/logicpro/mac/9.1.6/en/logicpro/effects/chapter_4_section_7.html
- https://help.apple.com/logicpro/mac/9.1.6/en/logicpro/effects/chapter_4_section_3.html
- https://support.apple.com/guide/logicpro/work-with-channel-strip-settings-lgcp35966da6/mac (search extract)
- https://support.apple.com/en-ng/guide/logicpro/lgcp8e838ae3/mac (search extract)
- https://support.apple.com/en-au/guide/garageband/gbndac55f7f8/mac
- https://support.apple.com/en-ke/102011
- https://discussions.apple.com/thread/7116604 (search extract, user post)
- https://support.apple.com/en-mk/guide/final-cut-pro-logic-effects/lgex931a1816/mac

Audacity
- https://www.audacityteam.org/manual/effects/noise-removal-and-repair/noise-gate
- https://manual.audacityteam.org/man/noise_gate.html
- https://raw.githubusercontent.com/audacity/audacity/Audacity-3.7.3/plug-ins/noisegate.ny (GPL v2 or later; ideas and numbers only)

Adobe (not read, HTTP 403)
- https://helpx.adobe.com/audition/using/amplitude-compression-effects.html (search extract)

soundcraft (Apache-2.0)
- https://github.com/storytold/soundcraft (commit 66a6be1fdacda84e8720e862926190ec92506693)
- https://raw.githubusercontent.com/storytold/soundcraft/66a6be1fdacda84e8720e862926190ec92506693/crates/dsp/src/plugins/dynamics.rs
- https://raw.githubusercontent.com/storytold/soundcraft/66a6be1fdacda84e8720e862926190ec92506693/crates/dsp/src/plugins/strip.rs
- https://raw.githubusercontent.com/storytold/soundcraft/66a6be1fdacda84e8720e862926190ec92506693/crates/dsp/src/util.rs
- https://api.github.com/repos/storytold/soundcraft (license, commit list)

Others
- https://s3.amazonaws.com/izotopedownloads/docs/nectar300/en/gate/index.html
- https://s3.amazonaws.com/izotopedownloads/docs/nectar300/en/global-controls/index.html
- https://www.fabfilter.com/help/pro-g/using/dynamiccontrols
- https://www.fabfilter.com/help/pro-g/using/timecontrols
- https://www.fabfilter.com/help/pro-g/using/metering
- https://www.fabfilter.com/help/pro-g/using/expertmode
- https://www.soundonsound.com/techniques/reagate-noise-reduction
- https://www.cockos.com/wiki/index.php/ReaGate (not read, HTTP 403)
- https://blog.soundtrap.com/noise-gate/
- https://auphonic.com/help/algorithms/singletrack.html
- https://help.descript.com/hc/en-us/articles/10327603613837-Studio-Sound (search extract)
- https://feedback.descript.com/feature-requests/p/noise-gate (search extract)

Sound On Sound (named secondary source)
- https://www.soundonsound.com/techniques/production-techniques-using-gates-expanders
- https://www.soundonsound.com/techniques/using-your-daws-gates-expanders
- https://www.soundonsound.com/techniques/advanced-gating-techniques-part-1
- https://www.soundonsound.com/techniques/vocal-processing

Repo
- docs/research/live-deess.md (findings 3, 4, 13, 24)
