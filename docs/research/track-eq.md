# Track EQ: reference behavior and filter math (F36 landing 1)

Date: 2026-12-12

Scope: the facts that set the band set, the value ranges, the presets, and the filter math of a per-track EQ (a high-pass plus a few parametric bands) for Dirigible. F36 is "EQ and one-dial compressor per track" in `docs/research/podcast-features.md`. This file covers the EQ only. The compressor is landing 2.

Method: no probe, no build, no `swift`, no `make` ran. Another run holds the build lock. The findings come from four kinds of source.

- Apple Support pages, fetched as HTML and read as text (Logic Pro guide, GarageBand guide, Final Cut Pro guide).
- Files that Apple ships inside the apps that are installed on this Mac (Logic Pro 12.4 build 6707, GarageBand 10.4.15, Final Cut Pro 12.3), and the Apple SDK headers of Xcode 26.3. These are read-only listings and reads of files.
- The W3C copy of the RBJ Audio EQ Cookbook, and the Stanford CCRMA text of Julius O. Smith.
- Hindenburg web pages, and one Transom article (secondary).

Marks: "Observed:" is a fact that a file or a page shows. "Inference:" is our reading, with no source that states it. "(unconfirmed)" marks a claim that no source confirmed. Numbers in brackets point to `## Sources`. Decision 0074 and `docs/research/voice-match.md` hold the facts about the Voice Profiler of Hindenburg and the match EQ. This file does not repeat them.

Fetch note: the current Apple Support pages put the article text after about 100 KB of menu text. A fetch tool that returns only the first part shows no article. These pages were fetched with `curl` and the text was extracted from the HTML. Each quote below comes from that text.

## 1. Logic Pro Channel EQ

The Logic Pro guide in the page menu lists version 13.0 as the newest version. The Logic Pro app on this Mac is 12.4. The Channel EQ pages cited here are the pages of the 13.0 guide [1] to [5].

1. The Channel EQ has eight bands. The 9.1.6 guide says: "It provides eight frequency bands, including lowpass and highpass filters, low and high shelving filters, and four flexible parametric bands." [6]
2. The band types, in order [6] [1]:
   - Band 1: high-pass filter. "Only frequencies above the set frequency value are allowed to pass."
   - Band 2: low shelving filter. It "cuts or boosts frequencies below the set frequency".
   - Bands 3 to 6: parametric bell filters. "Frequency sets a center frequency. Q sets the width of the frequency band around the center frequency. Gain sets the level of the band."
   - Band 7: high shelving filter.
   - Band 8: low-pass filter. "Only frequencies below the set frequency value are allowed to pass."
3. Each band has an On/Off button [1]. Observed: the parameter list of the file `CSParameterOrder.plist` names the bands "Low Cut", "Low Shelf", "Peak 1" to "Peak 4", "High Shelf", and "High Cut". Each band has On/Off, Frequency, Gain (Slope for the two cut bands), and Q-Factor. The list also has "Master Gain", "Analyzer On/Off", "Gain-Q coupling", and "Gain-Q Couple Strength" [7].
4. Bands 1 and 8 have a slope in place of a gain. "Gain/Slope control: Drag to set the amount of gain for the selected band. For bands 1 and 8, this changes the slope of the filter." [1]
5. Bands 1 and 8 have a Q. "The Q parameter of band 1 and band 8 has no effect when the slope is set to 6 decibels per octave. When the Q parameter is set to an extremely high value, such as 100, these filters affect only a very narrow frequency band." [1] The 9.1.6 guide adds that they "can be used as notch filters" at such a Q [6].
6. The guide gives no number for the frequency range, the gain range, the Q range, or the list of slope values of the Channel EQ. A search of pages [1] to [6] found none (unconfirmed). The Analyzer Top control has a range of +20 dB to -80 dB [8]. That range is the display range, not the gain range.
7. Observed: the 149 Channel EQ preset files that ship with Logic Pro 12.4 hold the band values as 32-bit little-endian floats [7]. The layout that fits all 149 files is: one header word, then eight groups of (On, Frequency, Gain or Slope, Q) in band order. The file `#default.pst` and the file `Low Cut 60Hz.pst` decode to values that match their names. Inference: this layout is our decode. No Apple text describes it. Over all 149 presets the decoded values are:
   - Frequency: 20 Hz to 20000 Hz.
   - Gain of bands 2 to 7: -24 dB to +16 dB.
   - Q: 0.1 to 21.
   - Slope value of the cut bands: 1, 2, 3, 4, 6, and 8.
   These are the extremes that presets use. They are not the limits of the control. The limits are unconfirmed.
8. Inference: the slope value is an index of 6 dB per octave steps, so 1 is 6 dB per octave, 2 is 12, 4 is 24, and 8 is 48. The reason: the guide names 6 dB per octave as a slope [1], the largest preset value is 8, and "Low Cut 60Hz" uses 4. No source lists the slope names (unconfirmed). Probe idea: see section 8, question 1.
9. The default curve. Observed: `#default.pst` decodes to these values [7]. Inference: these values come from our decode.

   | Band | On | Frequency (Hz) | Gain or slope | Q |
   |---|---|---|---|---|
   | Low Cut | off | 20 | slope 2 | 0.71 |
   | Low Shelf | on | 75 | 0 dB | 1.0 |
   | Peak 1 | on | 100 | 0 dB | 0.6 |
   | Peak 2 | on | 250 | 0 dB | 0.3 |
   | Peak 3 | on | 1040 | 0 dB | 0.41 |
   | Peak 4 | on | 2500 | 0 dB | 0.2 |
   | High Shelf | on | 7500 | 0 dB | 1.0 |
   | High Cut | off | 20000 | slope 4 | 0.71 |

   The guide says to start from "a flat response (no frequencies boosted or cut)" [9]. The default has all gains at 0 dB, so it is flat.
10. Gain-Q coupling. The Q-Couple button "turn[s] on Gain-Q coupling to automatically adjust the Q when you change the gain on any EQ band. This preserves the perceived bandwidth of the bell curve." [1] The strengths are Proportional, Light, Medium, Strong, and Asymmetric variants [10]. "Asymmetric: These settings feature a stronger coupling for negative gain values than for positive values" [10].
11. The HQ button turns on oversampling. The guide gives the reason: "Without oversampling, filters (notably peaking filters) can sound harsh because they become narrower at high frequencies, and have an asymmetric slope." It names "5 kHz and higher" and a project sample rate "below 96 kHz" [1]. This is a primary statement that an RBJ-type bell filter near Nyquist is narrower than the set Q. See finding 54.
12. The Processing pop-up chooses stereo, Left Only, Right Only, Mid Only, or Side Only [1].
13. The Analyzer is an FFT display. It has Pre and Post, Peak and RMS modes, a decay rate in dB per second, and three resolutions. The 13.0 guide gives 2048, 4096, and 8192 points [10]. The 9.1.6 guide gives 1024, 2048, and 4096 points [6]. The visible range is 60 dB [8]. The guide warns: "Be sure to turn off the Analyzer when you're not using it." [8]
14. Where it sits. "In most mixing situations, it's used as the first effect on a channel strip" [11]. A click on the EQ area of the channel strip inserts it into the first Audio Effect slot [11]. Shift-click inserts the Linear Phase EQ instead [11].
15. Linear phase. The Linear Phase EQ has the same parameters. "The parameters of the Channel EQ and Linear Phase EQ are identical, enabling you to freely copy settings between them." [6] The Linear Phase EQ has a higher latency than a minimum-phase EQ. The statement for Match EQ is in `docs/research/voice-match.md` (Phase modes). No Apple page gives the Channel EQ latency (unconfirmed).
16. Presets with voice or podcast names. Observed: the folder `Plug-In Settings/Channel EQ` in Logic Pro 12.4 has these folders: 01 Drums, 02 Keyboards, 03 Guitar, 04 Horns, 05 Voice, 06 Mastering, 07 EQ Tools [7]. The folder "05 Voice" holds 27 presets [7]:
    Backing Vocals, Brassy Vocal, Bright Vocal, Choir EQ, Choir Overhead Mics, Classic Vocal, Clear Vocals, Compressed Vocal, Edge Vocal, Female Vocal Refresh, Female Vox 01, Female Vox 02, Fuzz Vocal, Male Lead Vocal, Male Vocal Refresh, Male Vox 01, Male Vox 02, Natural Vocal, Pop Vocal, Slammed Vocal, Soften Background Vocals, Soften Lead Vocals, Speaking Voice Improve, Vintage Vocal, Vocal Presence, Voice-Over EQ, Warm Vocal.
    No preset has "podcast" in its name. The closest are "Speaking Voice Improve" and "Voice-Over EQ".
17. Observed: the folder "07 EQ Tools" has presets for speech clean-up: "Low Cut 30Hz", "Low Cut 50Hz", "Low Cut 60Hz", "Low Cut", "Hum Killer", "Kill Hum", "Reduce Bass Boom", "Reduce Sharpness", "Add Presence to Thin Sounds", "Improve Thin Sounds", "Telephone EQ", and "Phone Filter Wide Band" [7].
18. Observed: decoded values of three presets that fit a spoken voice [7]. Inference: the values come from our decode.

    | Preset | Low Cut | Low Shelf | Peaks | High Shelf, High Cut |
    |---|---|---|---|---|
    | Speaking Voice Improve | on, 100 Hz, slope 1, Q 1 | 225 Hz, -2 dB, Q 0.1 | 900 Hz +3 dB Q 2; 2050 Hz +5 dB Q 7; 6000 Hz +4 dB Q 0.1; 7700 Hz 0 dB | 10000 Hz 0 dB; High Cut off at 355 Hz |
    | Voice-Over EQ | off, 50 Hz, slope 4, Q 0.71 | 98 Hz, +3 dB, Q 0.1 | 500 Hz -3 dB Q 0.83; 1780 Hz +5 dB Q 4; 5000 Hz +5 dB Q 0.21; 7700 Hz 0 dB | 10000 Hz 0 dB; High Cut off |
    | Low Cut 60Hz | on, 60 Hz, slope 4, Q 0.71 | 80 Hz, 0 dB, Q 1.1 | all 0 dB | all 0 dB; High Cut off at 17000 Hz |

    Inference: a preset can leave the cut band off and still store its values. A preset can also keep a band on at 0 dB.
19. Observed: 20 of the 27 voice presets keep the low cut on, at 54 Hz to 245 Hz with slope 1 to 4. The other 7 keep it off (Choir EQ, Choir Overhead Mics, Female Vox 01 and 02, Male Vox 01 and 02, Voice-Over EQ) [7]. Inference: a voice preset of Logic uses the low cut as a part of the preset, not as a fixed stage.

## 2. GarageBand for Mac

GarageBand 10.4.14 is the version of the guide pages. The app on this Mac is 10.4.15.

20. The GarageBand EQ is the same eight-band design as the Logic Pro Channel EQ. The guide says: "Eight independent colour-coded EQ bands arranged from low (bass) to high (treble)." [12] Band 1 is a high-pass filter, band 2 a low shelf, bands 3 to 6 bell filters, band 7 a high shelf, band 8 a low-pass filter [12]. Each band has Frequency, Gain/Slope, and Q fields. The Q note about 100 and notch filters is the same as in Logic Pro [12].
21. The EQ is not a three-knob control. It has the band buttons, a graphic display, an Analyser, a Gain slider, and presets: "Preset settings optimised for different uses and for specific instruments." [12] "To choose different EQ settings: Choose a different item from the Setting pop-up menu in the Plugins area." [12] "To save custom settings: Choose Save As from the Setting pop-up menu" [12].
22. The EQ opens from the EQ button of the Smart Controls bar. "If the patch doesn't already contain an EQ plugin, one is added after the last plugin in the patch." [12] It can sit on one track or on the master track [12]. "Each patch has up to four built-in effect plug-ins." [13]
23. Smart Controls of GarageBand do not have one standard set of knobs. The guide says: "Smart Controls typically include EQ or tone controls, reverb and other effect controls" [14]. The tone controls differ by instrument type. Acoustic guitar, orchestral, and acoustic piano patches have "Low and High controls that boost or cut the bottom and top end of sounds" [15]. Electric guitar patches have a "Tone" control [15]. Vintage electric piano patches have "Treble and Bass" tone controls [15]. The guide has no section for voice patches (unconfirmed). The labels of the screen controls of a voice patch are unconfirmed.
24. Observed: GarageBand 10.4.15 ships the same Channel EQ preset folders and the same 27 voice presets as Logic Pro 12.4 [7].
25. Observed: GarageBand ships voice patches in `Patches/Audio/04 Voice`: 60s Vocal Chorus, 60s Vocal Flange, 60s Vocal Phaser, Box Talking, Bright Vocal, Classic Vocal, Compressed Vocal, Dance Vocal, Edge Vocal, Fuzz Vocal, Narration Vocal, Natural Vocal, Telephone Vocal, Tracking Vocal, and Tube Vocal [16]. "Narration Vocal" is the closest to a podcast patch.
26. Observed: the strings of the "Narration Vocal" patch file name, in file order, the preset "Bright Vocal.pst", a DeEsser, a Channel EQ, a Compressor, and more Channel EQ and Compressor instances. The patches "Natural Vocal" and "Tracking Vocal" have a DeEsser, a Channel EQ, a Compressor, a Channel EQ, and an Echo [16]. Inference: the order in the file is the chain order. No source states it. The EQ and the compressor are separate plug-ins that sit in one patch.

## 3. Final Cut Pro

The Final Cut Pro guide in the page menu lists version 13.0. The app on this Mac is 12.3.

27. The Audio inspector has an Audio Enhancements section. The guide lists the enhancements: "Equalization: Choose from a handy menu of equalization presets.", Voice Isolation, Loudness, Background Noise Removal, and Hum Removal [17]. "Equalization and Voice Isolation must be turned on manually" [17].
28. "In the Equalization section, click the Equalization pop-up menu and choose an equalization preset, or click the Controls button to make manual adjustments." [17]
29. The guide names two items of the Equalization pop-up menu: "Flat" ("To remove all equalization, choose the Flat setting.") and "Match" ("click the Equalization pop-up menu ... and choose Match") [18]. The guide does not list the other preset names (unconfirmed). The name "Voice Enhance" is not in the guide (unconfirmed). A search of the installed app for the strings "Bass Reduce", "Bass Boost", "Voice Enhance", and "Hum Reduction" found no match (unconfirmed).
30. Match Audio "uses equalization (EQ) to let you match a selected clip's sound to that of another clip". The steps are: select the clip, choose Modify > Match Audio (Shift-Command-M), click the clip to match, and click Apply Match [18]. After a match, the user can adjust the settings in the Audio Enhancements section [18]. This is the same feature as F37, and `docs/research/voice-match.md` covers it.
31. The "Controls" button opens manual EQ controls. The guide pages that were read do not say how many bands the manual controls have, and they do not say if they are a graphic EQ with 10 or 31 bands (unconfirmed). The 10-band or 31-band claim has no Apple source in this pass.
32. The effects browser has the Logic effects. "Final Cut Pro includes a variety of single band and multiband EQs." [19] These are Channel EQ, Linear Phase EQ, and the vintage EQ collection (Vintage Console EQ, Vintage Graphic EQ, Vintage Tube EQ) [19] [20].
33. The Channel EQ of Final Cut Pro has the same eight bands as the one of Logic Pro. "Bands 3-6 On/Off buttons: Parametric bell filters" [21]. The Gain/Slope field is the slope for bands 1 and 8 [21].
34. The Vintage Graphic EQ has ten bands. "The 10 EQ bands provide 12 dB of cut/boost." [20] (search snippet of the page, not read in full). This is the only graphic EQ band count that a source gives. The 31-band count is unconfirmed.
35. Where it sits. The enhancement EQ is per audio component, not per clip: "Audio enhancement works on the component level, not the clip level." [17] Dirigible has a track scope, so this is a difference.

## 4. AVAudioUnitEQ and the N-band EQ audio unit

The facts below come from the SDK headers `AVAudioUnitEQ.h` and `AudioUnitParameters.h` of Xcode 26.3 [22] [23]. The Apple web page of `AVAudioUnitEQ` returned only its title to the fetch tool (unconfirmed for the web page).

36. `AVAudioUnitEQ(numberOfBands:)` makes a multi-band equalizer. `bands` is an array of `AVAudioUnitEQFilterParameters`, one per band. `globalGain` is the "Overall gain adjustment applied to the signal", with "Range: -96 -> 24", "Default: 0", unit dB [22].
37. The filter types are 11 values [22]: `parametric` (0), `lowPass` (1), `highPass` (2), `resonantLowPass` (3), `resonantHighPass` (4), `bandPass` (5), `bandStop` (6), `lowShelf` (7), `highShelf` (8), `resonantLowShelf` (9), `resonantHighShelf` (10). The default is `parametric` [22].
38. The header text for each type [22]:
    - Parametric: "Parametric filter based on Butterworth analog prototype." Parameters: frequency (center), bandwidth, gain.
    - Low pass and high pass: "Simple Butterworth 2nd order" filters, with "-3 dB cutoff at specified frequency". Parameter: frequency only.
    - Resonant low pass and resonant high pass: "resonance support (via bandwidth parameter)". Parameters: frequency, bandwidth.
    - Low shelf and high shelf: parameters frequency (center) and gain. No bandwidth.
    - Resonant low shelf and resonant high shelf: parameters frequency (center), bandwidth, gain.
39. The parameter ranges [22] [23]:

    | Parameter | Range | Default | Unit |
    |---|---|---|---|
    | `frequency` | 20 to SampleRate/2 | 1000 (the audio unit parameter) | Hz |
    | `bandwidth` | 0.05 to 5.0 | 0.5 (the audio unit parameter) | octaves |
    | `gain` | -96 to 24 | 0 | dB |
    | `bypass` | YES or NO | YES (the band starts bypassed) | Boolean |
    | `globalGain` | -96 to 24 | 0 | dB |

    The Objective-C header gives the default only for `gain` and `bypass`. The defaults of `frequency` (1000) and `bandwidth` (0.5) are in the comments of `kAUNBandEQParam_Frequency` and `kAUNBandEQParam_Bandwidth` [23]. The bypass default of YES means a new band does nothing until the code sets `bypass = false`.
40. The bandwidth of a parametric band is defined in octaves: "the bandwidth is specifed as the relationship of the upper bandedge frequency to the lower bandedge frequency in octaves, where the upper and lower bandedge frequencies are the respective frequencies above and below the center frequency at which the gain is equal to half the peak gain." [23] The cookbook defines the BW of a peaking EQ with the same "midpoint gain" rule (finding 46). Inference: the audio unit bandwidth and the cookbook BW are the same quantity. No Apple text gives the audio unit formula, so a bit-exact match is unconfirmed.
41. The audio unit has no Q parameter and no slope parameter. A cut band is always the 2nd order Butterworth type, which is 12 dB per octave [22]. A steeper cut needs more than one band in series. Inference: a series chain of bands gives 24, 36, or 48 dB per octave. No Apple text states it.
42. The band count is a run-time value. `kAUNBandEQProperty_NumberOfBands` (2200) sets the count and can be set "only if the unit is uninitialized". `kAUNBandEQProperty_MaxNumberOfBands` (2201) is read-only and "Returns the maximum number of equalizer bands" [24]. No header gives the number.
43. `kAUNBandEQProperty_BiquadCoefficients` (2203) is an array of `Float64` [24]. The header lines that were read do not describe its layout (unconfirmed).
44. Apple does not document the filter math of the audio unit beyond the lines above (the Butterworth prototype and the bandwidth rule). Apple does not document the latency of `AVAudioUnitEQ`. The headers `AVAudioUnitEQ.h` and `AVAudioUnit.h` have no word "latency" (unconfirmed for the web page).
45. A direct use of `AVAudioUnitEQ` in the mix of Dirigible has a cost that the note in decision 0074 names: the unit has state across reads. See `docs/decisions/0074-voice-match.md` and `docs/research/voice-match.md` (section on Apple units).

## 5. RBJ Audio EQ Cookbook (W3C Working Group Note, 8 June 2021)

All quotes in this section come from [25]. The cookbook uses the transfer function H(z) with the coefficients divided by a0: "you will likely normalize a_0 to be 1" [25]. The difference equation is the standard biquad. The page writes the coefficients in TeX; this file writes them in plain text.

46. Definitions [25].
    - A = sqrt(10^(dBgain/20)) = 10^(dBgain/40). "Only for peaking and shelving EQ filters." `dBgain` is "used only for peaking and shelving filters".
    - w0 = 2 pi f0 / Fs.
    - alpha, Q form: alpha = sin(w0) / (2 Q).
    - alpha, BW form: alpha = sin(w0) sinh( (ln 2 / 2) BW (w0 / sin w0) ).
    - alpha, S form (shelf only): alpha = (sin(w0) / 2) sqrt( (A + 1/A) (1/S - 1) + 2 ).
    - BW is "the bandwidth in octaves (between -3 dB frequencies for BPF and notch or between midpoint (...) gain frequencies for peaking EQ)". S is "a 'shelf slope' parameter (for shelving EQ only)". Q is "the EE kind of definition, except for peakingEQ in which A*Q is the classic EE Q."
47. High-pass filter, analog prototype H(s) = s^2 / (s^2 + s/Q + 1). The digital coefficients are [25]:
    - b0 = (1 + cos w0) / 2
    - b1 = -(1 + cos w0)
    - b2 = (1 + cos w0) / 2
    - a0 = 1 + alpha
    - a1 = -2 cos w0
    - a2 = 1 - alpha

    Inference: at Q = 0.7071 this is a 2nd order Butterworth high-pass, with -3 dB at f0. This matches the type "Simple Butterworth 2nd order high pass" of Apple (finding 38). The cookbook text does not say "Butterworth".
48. Peaking EQ, analog prototype H(s) = (s^2 + s (A/Q) + 1) / (s^2 + s/(A Q) + 1). The digital coefficients are [25]:
    - b0 = 1 + alpha A
    - b1 = -2 cos w0
    - b2 = 1 - alpha A
    - a0 = 1 + alpha / A
    - a1 = -2 cos w0
    - a2 = 1 - alpha / A
49. Low shelf, analog prototype H(s) = A (s^2 + (sqrt(A)/Q) s + A) / (A s^2 + (sqrt(A)/Q) s + 1). The digital coefficients are [25]:
    - b0 = A ( (A+1) - (A-1) cos w0 + 2 sqrt(A) alpha )
    - b1 = 2 A ( (A-1) - (A+1) cos w0 )
    - b2 = A ( (A+1) - (A-1) cos w0 - 2 sqrt(A) alpha )
    - a0 = (A+1) + (A-1) cos w0 + 2 sqrt(A) alpha
    - a1 = -2 ( (A-1) + (A+1) cos w0 )
    - a2 = (A+1) + (A-1) cos w0 - 2 sqrt(A) alpha
50. High shelf, analog prototype H(s) = A (A s^2 + (sqrt(A)/Q) s + 1) / (s^2 + (sqrt(A)/Q) s + A). The digital coefficients are [25]:
    - b0 = A ( (A+1) + (A-1) cos w0 + 2 sqrt(A) alpha )
    - b1 = -2 A ( (A-1) + (A+1) cos w0 )
    - b2 = A ( (A+1) + (A-1) cos w0 - 2 sqrt(A) alpha )
    - a0 = (A+1) - (A-1) cos w0 + 2 sqrt(A) alpha
    - a1 = 2 ( (A-1) - (A+1) cos w0 )
    - a2 = (A+1) - (A-1) cos w0 - 2 sqrt(A) alpha
51. The relation of Q, BW, and S [25].
    - Q and BW: 1/Q = 2 sinh( (ln 2 / 2) BW (w0 / sin w0) ). The factor w0 / sin w0 is the correction for the warp of the bilinear transform.
    - Q and S: 1/Q = sqrt( (A + 1/A) (1/S - 1) + 2 ).
    - The cookbook says: "When S = 1, the shelf slope is as steep as it can be and remain monotonically increasing or decreasing gain with frequency."
    - The cookbook states that the transform "with compensation for frequency warping" uses s <- (1 / tan(w0/2)) (1 - z^-1) / (1 + z^-1) [25].
52. Derived values. Inference: these come from algebra on finding 51.
    - At S = 1, 1/Q = sqrt(2) for any A. So S = 1 is Q = 0.7071 for every shelf gain.
    - For a small w0, 1/Q is near 2 sinh(0.3466 BW). One octave of BW is Q = 1.414. Two octaves of BW is Q = 0.667.
    - A shelf with Q above 0.7071 has S above 1. Its slope is steeper, and its gain is no longer monotonic (a bump before the step). A shelf with Q below 0.7071 has S below 1 and is gentler. This is our reading of the S formula. The cookbook states only the S = 1 case.
53. The cookbook does not treat the low-pass and high-pass filters with more than one biquad. A cut slope above 12 dB per octave needs a cascade of biquads. Inference: a 4th order Butterworth uses two biquads with Q = 0.5412 and Q = 1.3066. These two Q values come from the Butterworth pole angles, which are standard. This file does not source them to a primary text (unconfirmed).
54. The cookbook does not give a frequency limit. At f0 near Nyquist, sin(w0) goes to 0 and the BW form has w0 / sin(w0) grow without bound. Inference: a frequency limit below Nyquist and a clamp are needed. Logic Pro states the same cause as a reason for its HQ button (finding 11). Apple states the audio unit range as 20 Hz to SampleRate/2 (finding 39).

## 6. Hindenburg PRO

55. Hindenburg sells the EQ as "3-Band Graphic Equaliser". The page text is: "We've covered your bases with 3-Band Graphic Equaliser, One-Dial Compressor, Loudness noise reduction." [26] The same page says: "Voice Profiler automatically adds equalisation based on samples of great radio voices." [26] It gives no band names, no ranges, and no preset list. It does not say if the EQ and the compressor share a panel (unconfirmed).
56. The Transom article of 2017 (secondary, an independent author) describes the EQ of Hindenburg [27].
    - "the basic Hindy EQ, between the low cut, the two shelves and one parametric, is like a 4-band EQ". "It just has some of the bands fixed in their most common positions and shapes."
    - The bands are a low-cut ("high-pass") filter, a low shelf, a mid parametric bell, and a high shelf.
    - "The Hindenburg EQ always puts a low-cut filter on by default." The user turns it off with "the little blue box on the left side of the EQ display".
    - The user can drag the frequencies, but "you can't save custom configurations". The article does not mention presets.
    - The EQ opens from the effects button of the track: the grid that pops up has the EQ. The article does not describe a compressor inside the EQ.
    - The article says the EQ should sit before the compression in the chain.
    The article is about an older build (2017). The EQ of PRO 2 is unconfirmed.
57. Observed: the Voice Profiler plug-in in a tester session of Hindenburg PRO 2.00.2540 stores one `<Plugin Id="0" Name="Voice Profiler" UID="nhft" ...>` per track. The attributes are `HP_Freq`, `HP_Gain`, `LF_Freq`, `LF_Gain`, `LF_Q`, `LF_Type`, `MF_Freq`, `MF_Gain`, `MF_Q`, `HF_Freq`, `HF_Gain`, `HF_Q`, `HF_Type`, and `Comp` [28]. All values are normalized numbers from 0 to 1. Example values: `HP_Freq="0.00276328"`, `LF_Gain="0.575"`, `HF_Gain="0.575"`, `Comp="0.553105"` [28]. No source maps a normalized value to Hz, dB, or Q (unconfirmed).
58. Inference: the Voice Profiler stores a high-pass, a low band, a mid band, a high band, and one compressor dial in one plug-in. The EQ band set of Hindenburg is then high-pass plus low, mid, and high. The attribute names are the evidence. No Hindenburg text names the bands.
59. The Hindenburg guide page lists the header controls "Effects bin, Voice Profiler" [29]. The Voice Profiler learn, apply, and generic profile actions are in `docs/research/voice-match.md`, section 1.
60. A search of the Hindenburg site found no PRO 2 manual page for the EQ plug-in, no list of EQ presets, and no range for any EQ control (unconfirmed). The page "Voice Profile -PRO & Nar" on `hindenburg.com/data/features/` has no body text [30].

## 7. Ringing of a low or high-Q biquad

61. A pole of radius R makes an impulse response that decays like R^n. Julius O. Smith: "The exact relation between tau and R is obtained by sampling an exponential decay", which gives R = e^(-T/tau) [31]. Solved for tau, tau = -T / ln R (our algebra on the source formula).
62. The approximation of Smith: "A useful approximate formula giving the decay time-constant tau (in seconds) in terms of a pole radius R in [0,1) is" tau = T / (1 - R). "From its derivation, we see that the approximation is valid for T << tau." [31]
63. "For higher-order systems, the approximate decay time is" 1/(1 - R_max), where R_max is "the largest pole magnitude (closest to the unit circle) in the (stable) system." [31]
64. The time to fall 60 dB. Smith: "a(t60)/a(0) = 10^(-60/20) = 0.001", "t60 = ln(1000) tau, about 6.91 tau", and "t60 is about seven time constants." [32]
65. For a complex pole pair, the radius is sqrt(a2/a0) of the normalized denominator. Inference: this is the product of the two poles (Vieta), a fact of algebra. It is not a quote of the cookbook. For the cookbook high-pass, R^2 = (1 - alpha) / (1 + alpha).
66. Computed values. Inference: these come from findings 47 to 50, 61, and 64. We computed R from the exact poles of the cookbook coefficients. The numbers are in 48 kHz. The 44.1 kHz values are the same within 1 ms.

    | Filter | R (48 kHz) | tau | t60 |
    |---|---|---|---|
    | High-pass 20 Hz, Q 0.7071 | 0.998151 | 11.3 ms | 78 ms |
    | High-pass 20 Hz, Q 1 | 0.998692 | 15.9 ms | 110 ms |
    | High-pass 20 Hz, Q 5 | 0.999738 | 79.6 ms | 550 ms |
    | High-pass 80 Hz, Q 0.7071 | 0.992623 | 2.8 ms | 19 ms |
    | Peak 100 Hz, Q 21, +12 dB | 0.999844 | 133 ms | 921 ms |
    | Peak 100 Hz, Q 21, -12 dB | 0.999378 | 33.5 ms | 231 ms |
    | Low shelf 30 Hz, Q 1, -12 dB | 0.997230 | 7.5 ms | 52 ms |

    For a boost, the pole radius is larger than for a cut at the same Q. This is because the poles of the peaking filter use alpha / A in the denominator (finding 48).
67. A source for a stability limit of a stage in a stateless render was not found. Smith's text above gives the decay time only. The question "how many samples of context make the error of a chunk start under 1e-5" follows from finding 64: a context of N samples gives an error near R^N, so N = ln(1e-5) / ln(R). Inference: for R = 0.999844, N is about 74,000 samples (1.5 s at 48 kHz). The bound of 1e-5 is the tolerance of `Tests/DirigibleAudioTests/MixReaderMatchTests.swift` in the notes of the run. The range of the Q of the control sets this cost.

## 8. Open questions

No probe ran. Each idea below needs a build or a run of an Apple app, so it waits for the build lock.

1. Slope names and control ranges of the Logic Channel EQ. Probe idea: load the Channel EQ audio unit in a small host, read `kAudioUnitProperty_ParameterInfo` and `kAudioUnitProperty_ParameterValueStrings` for the parameters of `Low Cut Slope`, `Low Cut Frequency`, `Peak 1 Gain`, and `Peak 1 Q-Factor`. This gives the min, max, and default, and the strings of the slope pop-up. The same probe can confirm the decode of finding 7. Without a probe, a person can read the slope pop-up and the Q field limits in the Logic Pro app.
2. Preset list of the Equalization pop-up of Final Cut Pro, and the controls that the "Controls" button opens. A person can read them in the app. The app strings did not hold the names.
3. The labels of the Smart Control screen controls of the GarageBand voice patches. A person can read them in the app. The patch files hold them in a binary archive that this pass did not decode.
4. The latency of `AVAudioUnitEQ`. Probe idea: read `kAudioUnitProperty_Latency` of the unit with 1 band and with 4 bands at 44.1 kHz and 48 kHz, and push an impulse through it. Apple does not document the number.
5. Bit-level match of the Apple parametric band and the cookbook peaking filter. Probe idea: read `kAUNBandEQProperty_BiquadCoefficients` (2203) of a band, and compare it with the cookbook coefficients for the same f0, BW, and gain.
6. The mapping of the normalized Hindenburg values to Hz, dB, and Q (probe U4 of `f36-design-inputs.md`). A person can set a known value in Hindenburg PRO 2, save the session, and read the file.
7. The default values of the Voice Profiler dials of PRO 2 (does 0.575 mean 0 dB, as the note guesses).

## 9. Claims that no source confirmed

- The frequency, gain, and Q limits of the Logic Pro Channel EQ control (finding 6). The decoded preset values are only the extremes of shipped presets (finding 7).
- The names of the Channel EQ slope values (finding 8).
- The latency of the Channel EQ and of `AVAudioUnitEQ` (findings 15 and 44).
- The preset names of the Equalization pop-up of Final Cut Pro, a "Voice Enhance" preset, and a 10-band or 31-band graphic EQ in the Audio inspector (findings 29 and 31).
- The screen control labels of the GarageBand voice patches (finding 23).
- Any Hindenburg PRO 2 band names, ranges, presets, or a shared panel for the EQ and the compressor (findings 55 to 60).
- The mapping of normalized Hindenburg values to units (finding 57).
- The Butterworth Q values for a 4th order cascade (finding 53).
- A podcast-named EQ preset in Apple apps. None exists in the files that ship with Logic Pro 12.4 and GarageBand 10.4.15 (finding 16).

## Sources

1. Channel EQ parameters in Logic Pro for Mac (13.0 guide): https://support.apple.com/guide/logicpro/channel-eq-parameters-lgcef1edc1d7/mac
2. Use the Channel EQ in Logic Pro for Mac: https://support.apple.com/guide/logicpro/use-the-channel-eq-lgcpbc219e52/mac
3. Channel EQ extended parameters: https://support.apple.com/guide/logicpro/channel-eq-extended-parameters-lgce4d903493/13.0/mac/27
4. Pointer shortcuts for the Channel EQ: https://support.apple.com/guide/logicpro/channel-eq-lgcpccbe2262/mac
5. Channel EQ overview (the page body did not load as text): https://support.apple.com/guide/logicpro/channel-eq-overview-lgcp4f3a4bd5/mac
6. Channel EQ, Logic Pro 9.1.6 effects help: https://help.apple.com/logicpro/mac/9.1.6/en/logicpro/effects/chapter_5_section_1.html
7. Files in the installed apps, read on 2026-12-12: `/Applications/Logic Pro.app/Contents/Resources/Plug-In Settings/Channel EQ/` (Logic Pro 12.4, build 6707, folders 01 to 07, `CSParameterOrder.plist`, `#default.pst`, 149 `.pst` files) and the same folder in `/Applications/GarageBand.app` (10.4.15). The decode of the `.pst` floats is our own.
8. Channel EQ Analyzer: https://support.apple.com/guide/logicpro/use-the-channel-eq-analyzer-lgcef1edccd9/13.0/mac/27
9. Channel EQ use tips: https://support.apple.com/guide/logicpro/channel-eq-use-tips-lgcef1edc27f/13.0/mac/27
10. Use Channel EQ shortcut menus: https://support.apple.com/guide/logicpro/use-channel-eq-shortcut-menus-lgcpca4e7255/13.0/mac/27
11. Use the Channel EQ (insert into a channel strip): https://support.apple.com/guide/logicpro/use-the-channel-eq-lgcpbc219e52/mac
12. Use the EQ effect in GarageBand on Mac (10.4.14): https://support.apple.com/en-au/guide/garageband/gbnd56ab9fca/10.4/mac/11.0
13. Add and edit effect plug-ins in GarageBand on Mac: https://support.apple.com/guide/garageband/add-and-edit-effect-plug-ins-gbndac55f7f8/mac
14. Intro to Smart Controls in GarageBand on Mac: https://support.apple.com/guide/garageband/gbndfd8fa312/mac
15. Smart Control types in GarageBand on Mac: https://support.apple.com/guide/garageband/gbndf553bab8/mac
16. Patch files in the installed app, read on 2026-12-12: `/Applications/GarageBand.app/Contents/Resources/Patches/Audio/04 Voice/` (file names, and the plug-in names in `#Root.cst` of "Narration Vocal", "Natural Vocal", "Tracking Vocal", and "Compressed Vocal").
17. Enhance audio in Final Cut Pro for Mac (13.0 guide): https://support.apple.com/guide/final-cut-pro/enhance-audio-verc1fab873/mac
18. Match audio in Final Cut Pro for Mac: https://support.apple.com/guide/final-cut-pro/match-audio-ver1632db40/mac
19. Intro to equalizers in Final Cut Pro for Mac: https://support.apple.com/en-kz/guide/final-cut-pro-logic-effects/lgex25ccd530/mac
20. Intro to the vintage EQ collection in Final Cut Pro for Mac: https://support.apple.com/guide/final-cut-pro-logic-effects/lgex007965f5/mac (the band count of the Vintage Graphic EQ is from a search snippet of the Vintage Graphic EQ controls page, which this pass did not open).
21. Channel EQ controls in Final Cut Pro for Mac: https://support.apple.com/en-ke/guide/final-cut-pro-logic-effects/lgex92fd757d/mac
22. SDK header `AVAudioUnitEQ.h`: `/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk/System/Library/Frameworks/AVFAudio.framework/Headers/AVAudioUnitEQ.h` (Xcode 26.3). Web page: https://developer.apple.com/documentation/avfaudio/avaudiouniteq
23. SDK header `AudioUnitParameters.h`, the AUNBandEQ block (lines 566 to 681), in the same SDK, under `AudioToolbox.framework/Headers/`.
24. SDK header `AudioUnitProperties.h`, the AUNBandEQ properties (lines 2765 to 2793), in the same SDK, under `AudioToolbox.framework/Headers/`.
25. Audio EQ Cookbook, W3C Working Group Note, 8 June 2021 (Robert Bristow-Johnson): https://www.w3.org/TR/audio-eq-cookbook/
26. Hindenburg PRO features, Sharing: https://hindenburg.com/hindenburg-pro-features/sharing/
27. Transom, "Basic EQ in Hindenburg" (2017, secondary): https://transom.org/2017/basic-eq-hindenburg/
28. Session files of Hindenburg PRO 2.00.2540 from beta testers (kept by the maintainers, not in git), and the `<Plugin>` element of a track that [0074](../decisions/0074-voice-match.md) quotes in its Context.
29. Hindenburg Journalist 1.21 guide, p. 44 ("Effects bin, Voice Profiler"), via `docs/research/track-header.md`: https://www.willyurman.com/teaching/handouts/Hindenburg_Journalist.pdf
30. Hindenburg, Voice Profile PRO and Narrator (empty body): https://hindenburg.com/data/features/voice-profile-pro-nar/
31. Julius O. Smith, Time Constant of One Pole: https://ccrma.stanford.edu/~jos/fp/Time_Constant_One_Pole.html
32. Julius O. Smith, Audio Decay Time (T60): https://ccrma.stanford.edu/~jos/st/Audio_Decay_Time_T60.html
