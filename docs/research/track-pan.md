Track pan control (F150): vendor facts for the pan law and the stereo-source rule

Date: 2026-12-15

Question: how do Hindenburg PRO, Logic Pro, GarageBand (Mac), and Final Cut Pro show a pan control, reset it, apply a pan law, treat a stereo source, and treat a pan in a mono export? What do Apple frameworks and textbooks say about the pan law?

Method: vendor guides (fetched with curl, text extracted from the HTML on 2026-12-15), the Hindenburg Journalist 1.21 PDF (text read with PDFKit), the macOS 26.2 SDK headers (read only), and the W3C Web Audio spec. No app ran. No build ran. Marks: "Observed:" means a source states it, with a quote. "Inference:" means our reading or our arithmetic. "(unconfirmed)" means no source states it. Each claim cites a numbered entry in the Sources section. Apple pages print a minus sign as an en dash. This file prints it as "-" in quotes.

## 1. Summary table

| App | Range and labels | Reset to center | Mono-source law | Stereo-source rule | Mono export |
|---|---|---|---|---|---|
| Hindenburg PRO | Not documented in the PRO guides (unconfirmed). Journalist 1.21 calls it "Track Balance" [1]. Session file: -1 to +1 [11] | Double-click [1] | Not documented by the vendor (unconfirmed). Third-party measurement: linear, per-channel gains (1+p) and (1-p) [11] | Not documented (unconfirmed) | Channels = Mono is an export option [1]. Support says L and R are "mixed together" [2]. Pan before the sum: not documented |
| Logic Pro | Mono strip: Pan knob, value from -64 to +63 [3]. Stereo strip: Balance knob [3] | Option-click [3] | Project setting "Pan Law": 0, -3, -3 comp, -4.5, -4.5 comp, -6, -6 comp [4]. Default: not documented (unconfirmed) | Default is Balance: relative levels of L and R. Stereo Pan mode is optional [3] | Bounce format follows the output channel strip. A mono output gives a mono file [5]. Effect of pan: not documented (unconfirmed) |
| GarageBand | Pan knob, no numeric label in the guide [6] | Option-click [6] | Not documented (unconfirmed) | Not documented (unconfirmed) | Export is "a stereo audio file". No mono export is documented [7] |
| Final Cut Pro | Audio inspector Pan section: Mode menu, Pan Amount field and slider. Stereo Left/Right range: not stated. Surround modes: -100 to 100 [8] | Reset button on the Pan row [8] | Not documented (unconfirmed) | Not documented for Stereo Left/Right (unconfirmed) | Export roles: Channels menu offers Mono, Stereo, Surround [9]. Effect of pan: not documented (unconfirmed) |

## 2. Hindenburg PRO

Q1 range and labels.
- Observed: the Journalist 1.21 guide lists the header controls "Rename Track, Track Volume, Track Balance, Arm Rec, Monitor, Mute, Solo, Effects bin, Voice Profiler" [1] (page 44). The older tracks list names the control "pan" [1] (page 9, bullet list "Track name, Volume, pan, Record, Monitor, Mute").
- Observed: the PRO guide page lists "Tracks - Pan" with the description "Adjusts the track's pan position" and a 23 second video [12]. The page states no range and no labels.
- Observed: the Hindenburg session file keeps the pan as a track attribute. A third-party field guide, measured against PRO 2.05.2718, says: "`Pan` | track panorama, -1...+1" and "Pan is a track attribute; the region does not carry it" [11]. The same guide says the sign is "positive = left (the opposite of most DAWs)" [11]. This source is not the vendor. Treat it as a lead, not as a vendor fact.
- Control kind: the repo note docs/research/track-fader.md already records a horizontal pan slider under the volume slider in Journalist 1.21 screenshots and in a PRO video frame [13]. This research did not re-check the figures.
- (unconfirmed) Any on-screen number or label ("L", "C", "R", "-100") in the PRO header. No fetched source shows one.

Q2 reset and fine adjustment.
- Observed: "To reset to center, double-click on the balance button" [1] (page 45).
- (unconfirmed) Fine adjustment by a modifier key. No source found.

Q3 pan law for a mono source.
- (unconfirmed) The vendor does not document a pan law or a user setting for it. The fetched guide pages, the shortcut list, and the support article do not mention one [1] [2] [12].
- Observed (third party): "R/L = (1 - p) / (1 + p)" and "linear, constant-sum". The guide fitted this to renders of Hindenburg's own engine at Pan = 0.625, -0.55, -0.25, and 0.1, and the measured ratios match the prediction to about 3 digits [11].
- Observed (third party): "A stereo export of a mono source carries per-channel gains (1+p) and (1-p) - per-channel unity at center" [11]. At p = 0 both channels have gain 1 (0 dB). At the extreme one channel has gain 2 (+6 dB) and the other has 0.
- Inference: this is the shape of Logic's "-6 dB Compensated" law (center 0 dB, hard pan +6 dB). It is not the sin/cos law.
- Observed (third party): "Out-of-range values are clamped, not wrapped" [11].

Q4 stereo source.
- (unconfirmed) No vendor text says whether the control balances or pans a stereo source. The Journalist guide calls the control "Balance" [1]. This is a weak hint for balance. It is not a statement of the gain.
- (unconfirmed) The gain at hard pan for a stereo source.

Q5 mono export.
- Observed: the Journalist export pages give "Channels > Stereo > Mono" for WAV (page 78) and "Channels > Mono, Stereo, Joint Stereo" for MP3 (page 79) [1]. The default AAC and MP3 presets include "Low Quality 64 kbps Mono" [1].
- Observed: the vendor support article "When I export in mono I get silence": "When the left and right channel are mixed together the bad phase will result in the sound being nearly totally canceled out" [2]. Thus Hindenburg sums L and R for a mono export.
- (unconfirmed) The gain of the sum (0.5, 0.707, or 1.0 per channel). Repo note docs/research/export.md records the same gap [14].
- Observed (third party): "folding to mono must divide by two or everything is +6 dB" [11]. The author states this as a rule for a reader of the session file. It does not say what the Hindenburg export does.
- Inference: if the export uses an average (0.5 x (L + R)) of the linear-law output, a panned mono track keeps one level at every pan position, because (1+p) + (1-p) = 2. A vendor test would confirm this. (unconfirmed)
- (unconfirmed) Whether Hindenburg applies the pan before the sum in a mono export. The support article does not say.

## 3. Logic Pro

Q1 range and labels.
- Observed: "The Pan/Balance (pan is short for panorama) knob controls whether a track is heard from the left, right, or center of the stereo field." "Mono channel strips feature a Pan knob ... Stereo channel strips display a Balance knob" [3].
- Observed: "In a Logic Pro track header, drag the Pan/Balance knob counterclockwise to pan to the left, or drag clockwise to pan to the right. The line on the knob indicates the position." The knob may need a taller header: "You might have to resize the track header in order to see the Pan/Balance knob" [3].
- Observed: "Double-click the Pan knob, enter a value between -64 and +63, then press Enter" [15] (Mixer channel strip page). Thus the numeric range is -64 to +63, with 0 at center. The page names no "C" label (unconfirmed).
- Observed: the knob is a rotary knob. A mouse drag moves it "horizontally or vertically" [15].

Q2 reset and fine adjustment.
- Observed: "Option-click the Pan/Balance knob to return it to the center position" [3] and "Option-click the Pan knob to return it to the center position" [15].
- Observed: "Press and hold Shift while you drag the knob to change the pan position in finer increments" [16] (Logic 10.7.3 guide). The current guide page [15] does not repeat the Shift sentence (unconfirmed for 12.x).
- Observed: Stereo Pan mode resets with "Option-click anywhere inside the Stereo Pan knob or ring" [15].

Q3 pan law.
- Observed (current guide, General project settings): "Pan Law pop-up menu: The Pan Law changes the signal level when panned between the center and left or right to achieve a steady level when panning across the stereo field." The options are:
  - "0 dB: Setting the pan knob to the center, hard left, or hard right routes the track's signal to the output channels without any level changes."
  - "-3 dB: When panned to the center, a track's signal is routed to the left and right output channels with a -3 dB level decrease. Moving the pan knob hard left or right routes the signal ... without any level change."
  - "-3 dB Compensated: When panned to the center, a track's signal is routed ... with the same level. Moving the pan knob hard left or right routes the signal ... with a +3 dB level increase."
  - "-4.5 dB", "-4.5 dB Compensated" (+4.5 dB at the sides), "-6 dB", and "-6 dB Compensated" (+6 dB at the sides) have the same pattern [4].
- Observed: this is a project setting, in the Audio pane of Project Settings (General). The 10.1 guide had only three options: 0 dB, -3 dB, and -3 dB compensated [17]. Its text: "-3 dB compensated: A full scale signal (0 dBfs) will have a level of 0 dB when panned to the center position (or +3 dB when panned to extreme left or right positions)" [17].
- (unconfirmed) The default value for a new project. No Apple page and no shipped help string in Logic 12.4 states it. A secondary page says the setting is per project and that "-3 dB" is the usual default in most DAWs; this research did not confirm that for Logic.
- Observed: "Apply Pan Law compensation to stereo balancers checkbox: Applies the Pan Law compensation chosen from the Pan Law pop-up menu to Stereo Balance controls" [4]. The 10.1 note says the box "is selected by default when older projects are opened" [17].
- Observed: "Signals at the center of the stereo panorama might sound louder than those panned hard right or hard left. To compensate ... Logic Pro offers numerous options for pan laws" [15].

Q4 stereo source.
- Observed: "Balance: This is the default panning mode for stereo channel strips. It differs from Stereo Pan mode in that it controls the relative levels of two signals (Left and Right) at their outputs" [15]. The iPad guide is more exact: "In Balance mode, turning the knob to the left lowers the level of the right channel, and turning it to the right lowers the level on the left channel" [18].
- Observed: "Stereo Pan: The Stereo Pan mode is only available on stereo channel strips. Use this mode to place the position of the left and right signals individually in the stereo field, as if you had two separate pan knobs" [15].
- Inference: the default for a stereo source is balance. The near side keeps its gain. The text does not give a number for the near side at hard balance. With "Apply Pan Law compensation to stereo balancers" on, a compensated law may raise the near side (unconfirmed).

Q5 mono export.
- Observed: "The format (stereo, mono, or surround) of the resulting bounce file (or files) depends on the format of the output channel strip. Output 1-2 is the default output channel strip used for bounces, and produces a stereo audio file. When the output channel strip is set to mono, a mono audio file is generated" [5].
- (unconfirmed) What a panned track does on a mono output channel strip. No Logic page states it. Apple's AUMultiChannelMixer header says its pan parameter is "only valid when output is not mono" [19]. This hints that a mono output ignores the pan. Logic's mixer is not that unit, so this is Inference only.

## 4. GarageBand (Mac)

Q1 and Q2.
- Observed: "In a track header in GarageBand on Mac, drag the Pan knob counterclockwise to pan to the left, or clockwise to pan to the right. The line on the wheel indicates the position. ... Option-click the Pan knob to return it to the center position" [6].
- Observed: "The Pan knob controls whether a track is heard from the left, right, or center of the stereo field ... You can set the pan or balance position for each track in a project" [6].
- (unconfirmed) A numeric range or label. The guide gives none. (unconfirmed) Fine adjustment by a modifier key.

Q3 and Q4.
- (unconfirmed) The pan law. (unconfirmed) The rule for a stereo source. The guide page says "pan or balance position" and no more [6].

Q5 mono export.
- Observed: "You can export a project to your computer or a connected storage device as a stereo audio file" and "Select the format for the exported file (AAC, MP3, AIFF, or WAVE)" [7].
- Inference: GarageBand has no mono export option, so the pan always applies in a stereo file. The page lists no channel option. (unconfirmed for the installed 10.4.15 dialog; this research did not open the app.)

## 5. Final Cut Pro

Q1 range and labels.
- Observed: clip pan is in the Audio inspector. "In the Pan section of the Audio inspector, click the Mode pop-up menu and choose Stereo Left/Right. Move the sound left or right by doing one of the following: Type a value in the Pan Amount field. Drag the Pan Amount slider left or right" [8]. The control is a slider with a number field. It is per clip, not per track (FCP has no track header).
- Observed: "The Pan Amount settings vary according to the pan mode you choose" [8]. The guide gives ranges only for surround modes, for example "adjusted from -100 (left channels) to 100 (right channels)" for Basic Surround [8].
- (unconfirmed) The Pan Amount range of Stereo Left/Right. It is likely -100 to 100 by analogy with the surround modes. That is Inference, not a source.

Q2 reset.
- Observed: "Reset all adjustments: Move the pointer to the Pan row in the Audio inspector, then click the Reset button that appears on the right" [8]. The Surround Panner control resets with a double-click: "To move the control back to the center position, double-click it" [8].
- (unconfirmed) Fine adjustment by a modifier key for the Pan Amount slider.

Q3 and Q4.
- (unconfirmed) The pan law of Stereo Left/Right. (unconfirmed) The rule for a stereo clip. The guide says the pan modes re-create "surround sound fields from stereo source content" [8].
- Observed: the surround advanced control "Attenuate/Collapse: ... At 0, the source signals are attenuated (meaning that the original channel signals get louder and softer but are not actually diverted to other channels). At 100, the source signals are collapsed (meaning that the original channel signals aren't changed in volume, but instead are moved to other channels in the panning direction)" [8]. This names both the balance rule and the stereo-pan rule. It applies to surround panning, not to Stereo Left/Right.
- Observed: "If you add a clip with mono audio to a stereo project, Final Cut Pro plays the single mono audio in both left and right channels" [8]. The gain of that copy is not stated (unconfirmed).

Q5 mono export.
- Observed: for an export of roles, "For any audio track or file in the list, click the Channels pop-up menu and choose the channel format (Mono, Stereo, or Surround)" [9].
- Observed: "Surround source exported as stereo: The surround source is exported as a stereo (left and right channel) mix" [10]. The same page gives no rule for a stereo source exported as mono (unconfirmed).
- (unconfirmed) Whether the pan applies before the mono sum.

## 6. Apple frameworks

- Observed: the macOS 26.2 SDK header AVAudioMixing.h, protocol AVAudioStereoMixing: "Set a bus's stereo pan. Range: -1.0 -> 1.0. Default: 0.0. Mixer: AVAudioMixerNode" [19]. The Apple documentation says "Only the AVAudioMixerNode class implements this property" [20].
- Observed: AudioUnitParameters.h: "kMultiChannelMixerParam_Pan = 2, // -1 - 0 - 1, only valid when output is not mono. Setting kAudioUnitProperty_MatrixLevels overrides any previously set kMultiChannelMixerParam_Pan and vice versa" [19]. The stereo mixer unit has "kStereoMixerParam_Pan, Input, Pan, 0->1, 0.5" [19].
- (unconfirmed) The pan law of AVAudioMixerNode and of AUMultiChannelMixer. A search of the AudioToolbox, AVFAudio, and CoreAudio headers for "pan law", "panning law", "equal power", and "constant power" finds only the 3D mixer algorithm AVAudio3DMixingRenderingAlgorithmEqualPowerPanning and the dry/wet blend of effect units [19]. Neither is the AVAudioMixerNode pan. The pan law needs a measurement (a probe) before the app relies on the framework.
- (unconfirmed) What AVAudioMixerNode does for a stereo input at nonzero pan. The header gives no rule.
- Observed: the header for kAudioFormatProperty_BalanceFade names two types: "kAudioBalanceFadeType_MaxUnityGain: the gain value never exceeds 1.0, the opposite channel fades out. This can reduce overall loudness when the balance or fade is not in the center." and "kAudioBalanceFadeType_EqualPower: The overall loudness remains constant, but gain can exceed 1.0. the gain value is 1.0 when the balance and fade are in the center. From there they can increase to +3dB (1.414) and decrease to -inf dB (0.0)" [19]. This is Apple's own definition of a balance on a stereo layout. The range is "-1 is full left, 0 is center, +1 is full right" [19].
- Observed: AVAudioMixerNode "accepts any channel count and correctly upmixes or downmixes to the output channel count" [20]. The page gives no downmix gain.

## 7. The constant-power law and the later sum to mono

- Observed (textbook course reading, Carnegie Mellon): "letting L(theta) = cos(theta) and R(theta) = sin(theta) ... power is proportional to the squared amplitude, and cos^2 + sin^2 = 1 ... yields constant power panning." "The per-channel attenuation is 20 log10(0.71) = -3 dB." The same page: "If amplitudes add, then the center pan position will get a 3 dB boost. This can happen if you convert stereo to mono by adding the left and right channels." Linear panning: "ideal for mono reproduction because the center-panned signals are not boosted at all." The -4.5 dB compromise: "a maximum of only 1.5dB boost" at center for an in-phase sum [21].
- Observed (W3C Web Audio spec, StereoPannerNode): for a mono input, "x = (pan + 1) / 2; gainL = cos(x * Math.PI / 2); gainR = sin(x * Math.PI / 2); outputL = input * gainL; outputR = input * gainR". The pan range is clamped to [-1, 1]. For a stereo input: "if (pan <= 0) x = pan + 1; else x = pan", then "if (pan <= 0) { outputL = inputL + inputR * gainL; outputR = inputR * gainR; } else { outputL = inputL * gainL; outputR = inputR + inputL * gainR; }" [22]. This is a published standard for the sin/cos law and for the stereo-source rule that moves a channel into the other side (a "stereo pan"). At pan = 0 it gives unity to both channels. At hard left it gives outputL = inputL + inputR and outputR = 0. The near side is not attenuated; the far channel folds into it.
- Observed (Sound On Sound, technical editor): "if you want the panned sound to be perceived, acoustically, as remaining at a constant volume regardless of the pan position, then the centre attenuation needs to be 3dB." "If you want the panned sound to be perceived as having a constant level when summed to mono, the centre attenuation needs to be 6dB, because the electrical addition of two identical signals creates a new signal with an amplitude which is 6dB larger." "Most mixing consoles and a great many DAWs employ a compromise option of 4.5dB centre attenuation" [23]. A second Sound On Sound answer: "Constant power gives 3dB of centre attenuation, while constant voltage gives 6dB" and, for two identical signals on a -3 dB desk, "the two channels panned centrally would produce an output of +3dB in each channel" [24].
- Observed (Sound On Sound, mono compatibility): "panning any mono track off-centre reduces its level in the mono balance by a maximum of around 3dB when panning hard left or right" [25].
- Inference (arithmetic, not stated by one source in this form). Let g be the center gain per channel for one mono track, and let a hard pan have gain 1 on the near side (non-compensated laws). The sum L + R of one mono track is 2g at center and 1 at hard pan. Table of the sum at center relative to hard pan:

  | Law | g at center | Sum L+R at center | Center vs hard pan after the sum |
  |---|---|---|---|
  | 0 dB | 1.000 | 2.000 | +6 dB |
  | -3 dB (sin/cos) | 0.707 | 1.414 | +3 dB |
  | -4.5 dB | about 0.596 | about 1.19 | +1.5 dB |
  | -6 dB (linear) | 0.500 | 1.000 | 0 dB (flat) |

  The "compensated" laws of Logic scale both pan positions by the same factor, so they give the same relative column: -3 dB Compensated gives +3 dB, and -6 dB Compensated gives 0 dB. With 0.5 x (L + R) the absolute level drops by 6 dB and the relative column does not change. Sources [21] [23] [24] [25] state each row in words. The table joins them.
- Inference: for a stereo source with a balance rule (the near side keeps gain 1, the far side fades), a track of equal L and R sums to 2 at center and to 1 at hard balance. This is +6 dB at center relative to hard balance. For a stereo source with the W3C stereo-pan rule, a track with equal L and R sums to the same total at center and at hard pan (inputL + inputR in both cases), so a mono sum stays flat at the two end points. At pan = -0.5 the factor is cos(pi/4) + sin(pi/4) = 1.414 on the right input, so the sum is not flat in between. These values come from the W3C formulas [22] and from arithmetic. No vendor states them.
- Inference: a mono sum of a hard-panned mono track keeps its level under the -6 dB law and loses 3 dB against a centered track under the -3 dB law. A decision record can choose the law by the question "what level must a hard-panned voice have in a mono export, compared with a centered voice?"

## 8. Open questions for the plan

1. Hindenburg PRO range, labels, and pan law: only a third-party measurement exists [11]. A probe is possible: render a session with a known Pan value and measure. This research did not run it (no PRO install checked).
2. Logic default Pan Law for a new project: no source. A probe: create a new project in Logic and read Project Settings > General > Pan Law. This research did not run it.
3. AVAudioMixerNode pan law and its stereo-source behavior: no Apple statement. A probe: render a constant mono signal and a constant stereo signal through AVAudioMixerNode at pan = -1, 0, and 1 and measure the output. This probe needs a build, so it did not run here.
4. Pan before or after the mono sum in a mono export: no vendor states it for any of the four apps.
5. Stereo Left/Right Pan Amount range in Final Cut Pro: not stated.

## Sources

1. Hindenburg Journalist 1.21 user guide for OS X (vendor PDF), pages 9, 44, 45, 78, 79; text read with PDFKit on 2026-12-15: https://www.willyurman.com/teaching/handouts/Hindenburg_Journalist.pdf
2. Hindenburg support, "When I export in mono I get silence": https://hindenburg.uservoice.com/knowledgebase/articles/294468-when-i-export-in-mono-i-get-silence
3. Apple, "Set track pan positions in Logic Pro for Mac" (current guide): https://support.apple.com/en-gu/guide/logicpro/lgcpeea2e44c/mac
4. Apple, "General project settings in Logic Pro for Mac" (12.2 guide, Pan Law pop-up menu): https://support.apple.com/guide/logicpro/lgcp4f230784/12.2/mac/15.6
5. Apple, "Bounce a project to an audio file in Logic Pro for Mac": https://support.apple.com/guide/logicpro/bounce-a-project-to-an-audio-file-lgcp785a41c3/mac
6. Apple, "Set track pan positions in GarageBand on Mac": https://support.apple.com/guide/garageband/gbndf3f2f28c/mac
7. Apple, "Export songs to disk or iCloud from GarageBand on Mac": https://support.apple.com/guide/garageband/export-songs-to-disk-or-icloud-gbnd7cbf5ed9/mac
8. Apple, "Pan audio in Final Cut Pro for Mac": https://support.apple.com/guide/final-cut-pro/verc1fabcd8/mac
9. Apple, "Share roles as files in Final Cut Pro for Mac": https://support.apple.com/guide/final-cut-pro/share-roles-as-files-verc9c84cdbc/mac
10. Apple, "Configure audio channels in Final Cut Pro for Mac": https://support.apple.com/guide/final-cut-pro/configure-audio-channels-verc1fab5f6/mac
11. Third party (not the vendor), "The Hindenburg Session File (.nhsx) - A Field Guide", section 5, measured against Hindenburg PRO 2.05.2718: https://github.com/ollisulopuisto/podcast/blob/main/docs/hindenburg-nhsx-format.md (raw text read from https://raw.githubusercontent.com/ollisulopuisto/podcast/main/docs/hindenburg-nhsx-format.md)
12. Hindenburg Academy, guides for Hindenburg PRO (entry "Tracks - Pan", "File - Export"): https://hindenburg.com/academy/guides/guides-hindenburg-pro/
13. Repo note on the Hindenburg track header controls and the pan slider: docs/research/track-fader.md (sections on the Hindenburg control; cites [1] page 45)
14. Repo note on the Hindenburg export and the mono downmix: docs/research/export.md (section 2)
15. Apple, "Set channel strip pan or balance positions in Logic Pro for Mac" (current guide; range -64 to +63): https://support.apple.com/en-jo/guide/logicpro/lgcpbc21a438/mac
16. Apple, "Set channel strip pan or balance positions" (Logic Pro 10.7.3 guide; Shift-drag): https://support.apple.com/en-gw/guide/logicpro/lgcpbc21a438/10.7.3/mac
17. Apple, Logic Pro 10.1 help, "Audio settings" (three Pan Law options): https://help.apple.com/logicpro/mac/10.1/en.lproj/lgcp5e18c108.html
18. Apple, "Set channel strip pan or balance in Logic Pro for iPad": https://support.apple.com/guide/logicpro-ipad/lpip63b108f9/ipados
19. Apple headers in the macOS 26.2 SDK, read only: AVFAudio.framework/Headers/AVAudioMixing.h (AVAudioStereoMixing.pan), AudioToolbox.framework/Headers/AudioUnitParameters.h (kMultiChannelMixerParam_Pan, kStereoMixerParam_Pan), AudioToolbox.framework/Headers/AudioFormat.h (AudioBalanceFadeType). Path inside the SDK: System/Library/Frameworks/
20. Apple Developer documentation, AVAudioStereoMixing.pan and AVAudioMixerNode (read as JSON from developer.apple.com/tutorials/data): https://developer.apple.com/documentation/avfaudio/avaudiostereomixing/pan and https://developer.apple.com/documentation/avfaudio/avaudiomixernode
21. Carnegie Mellon University, Introduction to Computer Music, "Loudness Concepts & Panning Laws": https://www.cs.cmu.edu/~music/icm-online/readings/panlaws/
22. W3C, Web Audio API, section "StereoPannerNode Panning": https://www.w3.org/TR/webaudio/
23. Sound On Sound, "Q. What pan-law setting should I use?" (Hugh Robjohns, August 2016): https://www.soundonsound.com/sound-advice/q-what-pan-law-setting-should-use
24. Sound On Sound, "Q. Why is the signal louder when it is panned to the centre?" (Hugh Robjohns, November 2005): https://www.soundonsound.com/sound-advice/q-why-signal-louder-when-it-panned-centre
25. Sound On Sound, "Q. Are there any panning rules for maintaining mono compatibility?" (Mike Senior, October 2011): https://www.soundonsound.com/sound-advice/q-are-there-any-panning-rules-maintaining-mono-compatibility
