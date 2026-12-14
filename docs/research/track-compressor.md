# Track compressor: how one-dial and simple voice compressors are shaped (F36 landing 2)

Date: 2026-12-14

Scope: the facts that choose the detector, the curve, and the dial map of a one-dial compressor per track for Dirigible. F36 is "EQ and one-dial compressor per track" in `docs/research/podcast-features.md`. The EQ is in `docs/research/track-eq.md`. This file covers the compressor only.

Method: no probe, no build, no `swift`, no `make` ran. Another run holds the build lock. Each source below is a primary source: a vendor manual, a vendor help page, a vendor spec sheet, an SDK header, or a paper. A forum or a blog is not a source here.

- Apple Support pages were fetched with `curl`, and the article text was extracted from the HTML.
- The two papers (JAES 2012 and JAES 2013) were fetched as PDF files from the home page of an author. The text of the paragraphs is exact. The text of the equations is partly garbled by the PDF font encoding. This file quotes an equation only where the symbols are clear from the paragraph text.
- The Apple SDK header is from Xcode 26.3.

Marks: "Observed:" is a fact that a source shows. "Inference:" is our reading, with no source that states it. "(unconfirmed)" marks a claim that no source confirmed. Numbers in brackets point to `## Sources`.

## 1. Hindenburg

1. The Hindenburg PRO feature page names the effect "One-Dial Compressor". The text is: "We've covered your bases with 3-Band Graphic Equaliser, One-Dial Compressor, Loudness noise reduction." [1] The page gives no control, no range, and no behavior of the compressor.
2. The Hindenburg Journalist 1.21 guide (the product before PRO 2) has a page "Compressor". The page says: "The Compressor is a One Dial Compressor. Making it easy to add compression simply turn up the dial." It adds: "Use the mouse to adjust the dial." [2] An older Hindenburg Journalist guide adds one rule: "For speak, set the dial in the middle." [3]
3. Observed: no Hindenburg text says what the dial drives. No Hindenburg text gives a threshold, a ratio, a makeup gain, a blend, an attack time, a release time, a knee, a detector type, an auto makeup rule, or a gain-reduction meter for the compressor (unconfirmed). The pages [1], [2], and [3] were searched for each of these terms. A web search of the Hindenburg site found no PRO 2 manual page for the compressor (unconfirmed).
4. The Journalist guide says that the effects are in an "Effects Bin". It says: "It is possible to bypass single effects in the Effects Bin." [2] So the product has a bypass for each effect. The guide does not say if the bypass is a switch of the compressor panel or a switch of the bin slot.
5. The Journalist guide says: "The effects are applied to the entire track." [2] The effect list is: Voice Profiler, EQ, Compressor, Loudness meter (PRO), and third-party plug-ins (AU) [2]. This agrees with finding 55 of `docs/research/track-eq.md`.
6. The Journalist guide lists "Auto EQ" and "Compression" under the Voice Profiler [2]. The guide does not say what the compression of the profiler is. Observed: a tester session file of Hindenburg PRO 2.00.2540 stores one `Comp` value from 0 to 1 in the Voice Profiler plug-in (finding 57 of `docs/research/track-eq.md`). Inference: the one dial is a normalized value from 0 to 1. No source maps it to a threshold, a ratio, or a time (unconfirmed).
7. The Auto Level of Hindenburg is a separate feature. The guide lists "Automated Levels", "Standard Levels", "Manual Auto Level", and "Advanced Levels - Station Profile" in the table of contents, before the "Effects" chapter [2]. The guide gives no link between the Auto Level and the Compressor (unconfirmed).

## 2. Logic Pro Compressor

8. The Compressor has circuit types. The Logic Pro 13.0 guide says: "The choices are Platinum Digital, Studio VCA and FET, Classic VCA, or Vintage VCA, FET, and Opto." [4] The Final Cut Pro guide names seven types: "Platinum Digital, Studio VCA, Studio FET, Classic VCA, Vintage VCA, Vintage FET, and Vintage Opto." [5]
9. Apple describes Platinum Digital as: "A clean-sounding compression type with a fast transient response. It can be used on a variety of sources." [4] Apple describes Opto as having "non-linear attack and release behavior" and as "well suited for leveling vocals" [4].
10. The main controls are [4]: Input Gain, Threshold, Ratio, Make Up, Auto Gain, Knee, Attack, Release, Auto Release, and Output Gain. The window has a gain-reduction display with a Meter view and a Graph view. The guide says: "Gain Reduction meter/graph: Click either the Meter or Graph button to change the real-time compression amount display." [4]
11. Auto Gain has three buttons. "The Off button stops all autogain compensation. The 0 dB and -12 dB buttons compensate for volume reductions caused by compression." [4] The guide gives no formula for this compensation (unconfirmed). The guide warns: "If you turn on Auto Gain and RMS simultaneously, the signal may become oversaturated." [6]
12. Make Up is a separate knob: "Set the amount of gain applied to the compressed signal." [4]
13. The detector is Peak or RMS. The guide says: "When the Platinum Digital type is chosen, Compressor can analyze the signal using one of two methods Peak or root mean square (RMS). While Peak is technically more accurate, RMS provides a better indication of how people perceive the signal loudness." [6] The Side Chain page adds: "Click Peak or RMS to determine whether signal peaks or a signal average is used for detection." [7] This text suggests that Apple offers the choice for Platinum Digital only. The guide does not say what the other circuit types use (unconfirmed).
14. Knee: "Lower values result in more severe or immediate compression (hard knee). Higher values result in gentler compression (soft knee)." [4] The guide says that a Knee near 0 compresses a level at the threshold "by the full Ratio amount" [6]. The guide gives no knee formula and no knee range (unconfirmed).
15. Attack and Release: the guide says that the Attack knob sets "the time it takes for Compressor to react when the signal exceeds the threshold" [4]. The Release knob sets "the time it takes for Compressor to stop reducing the signal after the signal level falls below the threshold" [4]. The guide gives no range for Attack or Release (unconfirmed). The guide advises a high Attack for voices: "When compressing these types of sounds, set higher Attack values to make sure that the attack transients of the source signal aren't lost or altered." [6]
16. Auto Release: "Make the release time dynamically adjust to the audio material. The behavior of the auto release function (and compression results) change when different Release knob values are used." [4] The guide gives no rule for this adaptation (unconfirmed).
17. Output page: a Limiter, a Distortion knob, and a Mix knob. The Mix knob sets "the balance between dry (source) and wet (effect) signals" [8]. The Final Cut Pro page adds a Lookahead button: "Turn on to pre-buffer incoming audio, enabling perfect compression of very fast transients." [5] So Apple has a dry and wet blend inside its Compressor.
18. The channel strip has a gain-reduction meter: "Gain Reduction meter: Displays the gain reduction of the first Compressor plug-in, or (if no compressor is inserted), the gain reduction of an inserted Limiter or Adaptive Limiter plug-in on the channel strip." [9]
19. Smart Controls: the Logic guide says that Smart Controls can change "one or more parameters" with one screen control [10]. Observed: the only Compressor knob that the guide documents is the Drum Machine Designer kit control. The text is: "Compressor knob: Set the amount of compression for the kit. This controls dynamics, and can make the kit punchier and fuller sounding." [11] No Logic page documents a one-knob Compressor of the "Vocal" Smart Controls, and no page says what a Smart Control Compressor knob maps to (unconfirmed).
20. Observed: Logic Pro 12.4 ships 32 Compressor settings in the folder "04 Voice", for example "Narration Vocal", "Natural Vocal", "Vocal Smooth", and "Vocal Hard" [12]. This file did not decode them. Probe idea: decode the Threshold, Ratio, Attack, Release, and Knee of "Narration Vocal.pst". See section 8, question 1.

## 3. GarageBand

21. The GarageBand guide says: "Each patch has up to four built-in effect plug-ins." It says of the Compressor: "A compressor adjusts the volume of the audio signal to smooth out sudden level changes." [13]
22. The Smart Controls of GarageBand have a Compressor as an effect on some patches. The guide says: "Effects include Compressor, Ambience, and Reverb." (acoustic guitar and bass patches), and "Effects include Compressor, Delay, Ambience, and Reverb." (acoustic piano patches) [14]. For Acoustic Drum Kit patches the guide says: "Compression adds punch to the sound." [14]
23. Observed: no GarageBand page says what the Compressor Smart Control maps to, and no page gives the range, the detector, or the curve of the GarageBand Compressor (unconfirmed). The guide pages [13] and [14] were searched. No GarageBand page lists a vocal or voice patch with a Compressor control (unconfirmed).

## 4. Final Cut Pro

24. The Compressor effect of Final Cut Pro is the Logic Compressor. Its controls are the same as in Logic, with the same text for Threshold, Ratio, Make Up, Auto Gain, Knee, Attack, Release, Auto, and Mix [5]. Peak and RMS are in the Side Chain controls [5]. The page has no range for Attack or Release (unconfirmed).
25. Audio enhancements: the Audio inspector has "Voice Isolation", "Loudness", "Background Noise Removal", and "Hum Removal". The guide says: "Loudness: Improves the main audio signal and makes it more uniform." [15]
26. The Loudness enhancement has two sliders. The guide says: "Drag the Amount and Uniformity sliders in the Loudness section. The Amount slider adjusts the overall loudness (compression) of the clip, and the Uniformity slider adjusts the dynamic range affected." [15] The guide gives no range, no detector, no time, and no map from a slider to a threshold or a ratio (unconfirmed). Voice Isolation also has an "Amount" slider, which Apple calls a "percentage" [15].
27. Inference: Apple names the Loudness Amount "compression", so a one-slider design with a second slider for "dynamic range affected" exists in a shipped Apple product. The guide does not say what Uniformity maps to.

## 5. Release as a rate in dB per second

28. The dbx 160A spec sheet gives the timing in two forms [16]. Observed: "Attack Time: Program dependent; typically 15ms for 10dB, 5ms for 20dB, 3ms for 30dB." And: "Release Time: Program Dependent; Typically 8ms for 1dB, 80ms for 10dB, 400ms for 50dB; 125dB/sec rate."
29. Inference: the three release pairs of finding 28 are one rate. 1 dB in 8 ms, 10 dB in 80 ms, and 50 dB in 400 ms each equal 125 dB per second. So the release of the dbx 160 family is a constant rate in dB per second, and the time to release grows with the depth of the gain reduction. The attack pairs are not one rate (about 0.67, 4, and 10 dB per ms), so the attack is not a constant rate. The sheet does not call the release "fixed" in these words (unconfirmed).
30. The dbx 160A spec sheet says "True RMS level detection" [16]. The dbx 162SL manual says that its detector is "the patented dbx RMS level detector with its program-dependent attack/release characteristics" [17]. So the dbx 160 family uses an RMS detector, with a release in dB per second.
31. The dbx 162SL manual gives release as a rate on its Manual setting: "The 162SL's release times range from 4000dB/second (very fast release time), to 10dB/second (slow release time)." [17] It gives attack as a rate: "this control ranges from 400dB/mS (extremely fast) to 1dB/mS." [17] The spec table says: "Auto Release Time: Program dependent, typically 120dB/sec." [17] The manual says that the Auto mode has the same attack and release as the models 160, 161, 162, 163, and 164 [17]. This supports finding 29 for the classic 160.
32. The dbx 162SL manual says: "the front panel Attack and Release rate controls determine the maximum rate of gain change and the behavior of the level detector circuitry." [17] So the dbx control sets a maximum slew rate of the gain in dB per unit of time.
33. The dbx 160 manual of the classic model was not found at a vendor site. Findings 28 to 32 are from the 160A sheet and the 162SL manual. The statement that the classic 160 has a 125 dB per second release is not confirmed by a source (unconfirmed).
34. The Giannoulis paper of 2012 states what a constant dB rate means. Observed: when a detector is in the linear domain and returns to zero, "the release envelope discharges exponentially toward zero in the linear domain, this is equivalent to a linear discharge in the log (or decibel) domain. Although the release rate in terms of decibels per time is now constant, it also means that the release time will be longer for heavier and shorter for lighter compression." [18] The paper adds: "Unfortunately, this is not what the ear perceives as a smooth release trajectory". [18] The paper says that such a detector "is therefore mostly used by compressors where artifacts are generated on purpose". [18]
35. Inference (memory): a release at a constant rate of R dB per second brings a gain reduction of G dB back to 0 dB in exactly G / R seconds. At 125 dB per second, 20 dB of gain reduction ends after 160 ms. The detector then keeps no state after that time. A one-pole detector in the log domain falls exponentially in dB, and never reaches 0 dB in finite time (Giannoulis, Eq. 23 and the text of finding 42). This reading comes from the arithmetic of the two shapes. No source states "finite memory" (unconfirmed).

## 6. Giannoulis, Massberg, Reiss (JAES 2012)

The paper is "Digital Dynamic Range Compressor Design - A Tutorial and Analysis", J. Audio Eng. Soc., vol. 60, no. 6, pp. 399 to 408, June 2012 [18]. A copy is on the home page of Joshua Reiss. The equation numbers below are the numbers of the paper.

36. Signal chain: the paper splits the compressor into a gain stage and a side-chain with a level detector and a gain computer [18]. Make-up gain is a constant M in decibels: Eq. (1) is y_dB[n] = x_dB[n] + c_dB[n] + M, with c_dB the control voltage [18]. The text says that the make-up gain "allows for matching the input and output loudness level." [18]
37. The static curve, hard knee: the ratio is "R = (x_G - T) / (y_G - T) for x_G > T", Eq. (2). The hard curve is y_G = x_G for x_G <= T, and y_G = T + (x_G - T) / R for x_G > T, Eq. (3) [18].
38. The soft knee, Eq. (4), with a knee width W in dB, "equally distributed on both sides of the threshold" [18]:
    - y_G = x_G, for 2(x_G - T) < -W.
    - y_G = x_G + (1/R - 1)(x_G - T + W/2)^2 / (2W), for 2|x_G - T| <= W.
    - y_G = T + (x_G - T) / R, for 2(x_G - T) > W.
    The paper says: "When the knee width is set to zero, the smooth knee is identical to the hard knee." [18] The symbols of the three cases come from the paragraph text and the equation fragments of the PDF. A check against the printed page is advisable before code uses the exact form.
39. One-pole smoothing: s[n] = alpha s[n-1] + (1 - alpha) r[n], Eq. (5), with alpha = exp(-1 / (tau fs)), Eq. (7). The time constant tau is the time to reach 1 - 1/e of the final value [18].
40. RMS detector: y_L^2[n] = alpha y_L^2[n-1] + (1 - alpha) x_L^2[n], Eq. (10). The paper says that RMS "is more closely related to perceived signal loudness", and that the true windowed form "enforces a latency of M/2 samples", so real-time code uses the one-pole form [18].
41. Peak detectors [18]:
    - Standard peak detector, Eq. (12): the attack and release coefficients mix. The paper says that this "will get a correct peak estimate only when the release time constant is considerably longer than the attack time constant", and that "the attack time also gets slightly scaled by the release time".
    - Decoupled peak detector, Eq. (14): y1[n] = max(x_L[n], alpha_R y1[n-1]), then y_L[n] = alpha_A y_L[n-1] + (1 - alpha_A) y1[n]. The paper says that its measured release is "approximately tau_R + tau_A".
    - Branching peak detector, Eq. (15): the filter uses alpha_A when x_L[n] > y_L[n-1] and alpha_R otherwise. The paper says that it "produces the intended release time constant".
    - Smooth branching, Eq. (16), and smooth decoupled, Eq. (17): the release discharges toward the input (y1[n] = max(x_L[n], alpha_R y1[n-1] + (1 - alpha_R) x_L[n]) for Eq. 17). The paper says that the non-smooth forms have release envelopes "far too short", and that the smooth forms "make full use of the release time" [18].
42. Detector placement [18]: Eq. (20) is the return-to-zero detector in the linear domain. Eq. (21) is the return-to-threshold detector. Eq. (22) and Eq. (23) put the detector in the log domain: x_G = 20 log10 |x|, then the detector smooths the control voltage, c_dB = -y_L. The paper says: "The trajectory now behaves exponentially in the decibel domain, which means that the release time is independent of the actual amount of compression." [18]
43. The paper's recommendation (conclusion): "Feedforward compressors are preferred", "The detector is placed in the log domain after the gain computer, since this generates a smooth envelope, has no attack lag, and allows for easy implementation of variable knee width.", and "the smooth, decoupled peak detector should be used". It names the smooth, branching peak detector as the alternative [18].
44. Observed: this paper has no automatic make-up rule. Its make-up gain is a manual constant M in Eq. (1) [18]. The rule is in the later paper (finding 45).
45. Auto make-up: Giannoulis, Massberg, Reiss, "Parameter Automation in a Dynamic Range Compressor", J. Audio Eng. Soc., vol. 61, no. 10, October 2013 [19]. Section 2.4 says: "The aim of the make-up gain function is to achieve equal loudness between the compressor input and output signals." [19] The first rule is Eq. (18): c_make-up[n] = -(c_Dev[n] + c_Est). Here c_Dev is the slow average of the control voltage, from Eq. (14): c_Dev[n] = alpha c_Dev[n-1] + (1 - alpha)(c[n] - c_Est). The bias is c_Est = T(1 - 1/R) / 2. The time constant of the average is 2 s [19]. The second rule measures the loudness before and after the compressor with the EBU standard, and uses the difference [19]. The paper reports that the average-based rule "is quite accurate for the guitar and the vocal samples" and that testers chose make-up within about 3 dB of each other [19]. The text of Eq. (14) and Eq. (18) comes from the PDF with some symbols garbled. A check against the printed page is advisable.

## 7. Apple AUDynamicsProcessor

46. The component is `kAudioUnitSubType_DynamicsProcessor` ('dcmp'). The header describes it as "A dynamics compressor/expander" [20].
47. Observed: the header lists these parameters, each Global [20]:
    - `kDynamicsProcessorParam_Threshold`: dB, -40 to 20, default -20.
    - `kDynamicsProcessorParam_HeadRoom`: dB, 0.1 to 40, default 5.
    - `kDynamicsProcessorParam_ExpansionRatio`: rate, 1 to 50, default 2.
    - `kDynamicsProcessorParam_ExpansionThreshold`: dB, no range in the header.
    - `kDynamicsProcessorParam_AttackTime`: seconds, 0.0001 to 0.2, default 0.001.
    - `kDynamicsProcessorParam_ReleaseTime`: seconds, 0.01 to 3, default 0.05.
    - `kDynamicsProcessorParam_OverallGain`: dB, -40 to 40, default 0. The old name `kDynamicsProcessorParam_MasterGain` is deprecated and is an alias of OverallGain.
    - `kDynamicsProcessorParam_CompressionAmount`, `_InputAmplitude`, `_OutputAmplitude`: dB, read-only.
48. The header states the curve: "the dynamics processor does not have fixed compression ratios. Instead, kDynamicsProcessorParam_HeadRoom adjusts the amount of compression. Lower kDynamicsProcessorParam_HeadRoom values results in higher compression. The compression ratio is automatically adjusted to not exceed kDynamicsProcessorParam_Threshold + kDynamicsProcessorParam_HeadRoom values." [20] So Apple exposes a threshold plus a headroom and no ratio. The ratio follows from the headroom.
49. Observed: the header and the web page for the subtype [21] do not document the detector (peak or RMS), the knee, the auto makeup rule, or the release shape (unconfirmed). The web page needs JavaScript. This pass read the header, not the rendered page.
50. Inference: a design with "threshold plus headroom" is a one-dial design in disguise. The headroom is the one control that sets how hard the compressor works, and a fixed threshold fits it. No source says that Apple built it for this use.

## 8. Open questions

1. Logic and GarageBand patch values: the Compressor settings of the Logic "04 Voice" folder, for example "Narration Vocal", hold Threshold, Ratio, Attack, Release, and Knee values that an Apple engineer chose for speech. Probe: decode the `.pst` files as in finding 7 of `docs/research/track-eq.md`. The Smart Control to parameter map of a vocal patch is in the patch files of the installed apps, and no guide text gives it.
2. What the Hindenburg dial drives. No source gives it (findings 3 and 6). The Voice Profiler `Comp` value and the dial in a PRO 2 session could be compared by a test that changes only the dial and reads the file. This needs the Hindenburg app.
3. The detector of the Hindenburg, Logic Platinum Digital, and Apple dynamics processor: Logic offers Peak and RMS (finding 13). Apple does not document the AU detector (finding 49). The Hindenburg detector is unconfirmed (finding 3).
4. Whether a release at a constant rate in dB per second is wanted for speech: the dbx 160 family uses it (findings 28 to 31), but Giannoulis says that the ear prefers a release that does not depend on the depth (finding 34). No listening test of speech was found. Finding 35 (finite memory) is our arithmetic.
5. The soft knee Eq. (4) and the auto make-up Eq. (18) come from PDF text with garbled symbols (findings 38 and 45). A check against the printed pages is needed before the code cites an equation number.
6. The Apple auto gain rule (0 dB and -12 dB, finding 11) has no formula. The Giannoulis rule (finding 45) is a candidate, but Apple does not say that Logic uses it.
7. The classic dbx 160 manual: the 125 dB per second figure is from the 160A sheet, not from the original 160 (finding 33).
8. Final Cut Pro Loudness: the map of Amount and Uniformity to a threshold, a ratio, and a time is not given (finding 26).

## Sources

1. Hindenburg PRO features, Sharing (the page text "3-Band Graphic Equaliser, One-Dial Compressor, Loudness noise reduction"): https://hindenburg.com/hindenburg-pro-features/sharing/
2. Hindenburg Journalist 1.21 guide for OS X, "Effects", "Voice Profiler", "Compressor" (page 52 of the guide), Hindenburg Systems: https://www.willyurman.com/teaching/handouts/Hindenburg_Journalist.pdf (a copy of the vendor guide).
3. Hindenburg Journalist Guide for Windows, "Effects" and "Compressor" page, Hindenburg Systems: http://hindenburgsystems.com/wordpress/wp-content/uploads/2010/07/Hindenburg-Journalist-Guide-Windows.pdf
4. Compressor main parameters, Logic Pro for Mac (13.0 guide): https://support.apple.com/guide/logicpro/compressor-main-parameters-lgcead9636ef/mac
5. Compressor effect controls, Final Cut Pro for Mac: https://support.apple.com/guide/final-cut-pro-logic-effects/lgex931a1d54/mac
6. Use Compressor, Logic Pro for Mac: https://support.apple.com/en-my/guide/logicpro/lgcef1bec9f3/mac
7. Compressor side chain parameters, Logic Pro for Mac: https://support.apple.com/guide/logicpro/compressor-side-chain-parameters-lgce0b2501de/mac
8. Compressor output parameters, Logic Pro for Mac: https://support.apple.com/guide/logicpro/compressor-output-parameters-lgcec5af48de/mac
9. Channel strip controls, Logic Pro for Mac: https://support.apple.com/guide/logicpro/channel-strip-controls-lgcpbc219210/mac
10. Overview of Smart Controls, Logic Pro for Mac: https://support.apple.com/en-mn/guide/logicpro/lgcp7e59f24b/mac
11. Kit Tone and Effect Smart Controls, Logic Pro (10.7 guide): https://support.apple.com/guide/logicpro/kit-tone-and-effect-smart-controls-pane-lgcp245449c1/10.7/mac/11.0
12. Observed: the file list of the folder "Plug-In Settings/Compressor/04 Voice" in the installed Logic Pro 12.4 app. The list names 32 settings. The files were not decoded.
13. Add and edit effect plug-ins, GarageBand for Mac (10.4.14): https://support.apple.com/guide/garageband/add-and-edit-effect-plug-ins-gbndac55f7f8/mac
14. Smart Control types, GarageBand for Mac: https://support.apple.com/guide/garageband/gbndf553bab8/mac
15. Enhance audio, Final Cut Pro for Mac: https://support.apple.com/guide/final-cut-pro/enhance-audio-verc1fab873/mac
16. dbx 160A Compressor/Limiter spec sheet (dbx Professional Products, Harman): https://c3.zzounds.com/media/160ACutSheet-160ae9a0b6f5c925275ab71466c59d56.pdf and https://images.static-thomann.de/pics/atg/atgdata/document/specs/106584.pdf (two retailer hosts of the vendor sheet. The Thomann copy has the text of finding 28 and the "True RMS level detection" text. The zzounds copy has the same attack line.)
17. dbx 162SL user manual (Harman), "Auto Switch", "Attack and Release Controls", "Specifications": https://archive.org/download/manualsonline-id-358736fa-3b10-429b-a51e-070a579cd35a/358736fa-3b10-429b-a51e-070a579cd35a.pdf (a scan of the vendor manual).
18. D. Giannoulis, M. Massberg, J. D. Reiss, "Digital Dynamic Range Compressor Design - A Tutorial and Analysis", J. Audio Eng. Soc. 60(6), 399-408, June 2012: https://joshreiss.github.io/documents/2012/GiannoulisMassbergReiss-dynamicrangecompression-JAES2012.pdf (AES library page: https://aes.org/publications/elibrary-page/?id=16354)
19. D. Giannoulis, M. Massberg, J. D. Reiss, "Parameter Automation in a Dynamic Range Compressor", J. Audio Eng. Soc. 61(10), October 2013: https://joshreiss.github.io/documents/2013/Giannoulis%20Massberg%20Reiss%20-%20dynamic%20range%20compression%20automation%20-%20JAES%202013.pdf
20. SDK headers `AudioUnitParameters.h` and `AUComponent.h` of AudioToolbox, Xcode 26.3 (MacOSX SDK). Parameters of the "AUDynamicsProcessor unit" and the constant `kAudioUnitSubType_DynamicsProcessor`.
21. Apple Developer Documentation, `kAudioUnitSubType_DynamicsProcessor` (the page needs JavaScript and was not read as text): https://developer.apple.com/documentation/audiotoolbox/kaudiounitsubtype_dynamicsprocessor
