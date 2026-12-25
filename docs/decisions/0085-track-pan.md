# 0085. Track pan: a constant-power pan for a mono track, a balance for a stereo track, after the track stage

- Status: accepted
- Date: 2026-12-15
- Accepted: 2026-12-16, after the plan gates of run `2026-12-15-track-pan`.
- Feature: F150 (Release 9 bullet 3).
- Amends: 0007 (Mix layout: a mono track feeds both channels at unity at the center pan; a mono export plays each track at the center pan), 0016 (Mix: the pan factor of each channel), 0044 (the monitor plays each side of a track at its own gain), 0084 (D3: the pan comes after the compressor, with the track gain), 0024 (the version table: version 25 with a pan, whose value the D2 law defines), 0002 (Folders: `DirigibleCore/TrackPan.swift`), 0011 (CLI parity: `track pan`), 0053 (Split Stereo to Mono gives each new mono track the center pan), 0075 (Import Session copies the pan), 0062 (the meter reads the session pan, and the level scans read the center pan), 0078 (a mono stem plays each track at the center pan).
- Amended: 2026-12-17, run `2026-12-16-live-deess` (F175, see [0086](0086-live-deess.md) D4). D3: a track with a de-ess stage plays its pan after the stage, with the track gain, as a track with a compressor. The de-ess detector reads the track before the pan.
- Amended: 2026-12-20, run `2026-12-20-track-gate` (F104, see [0088](0088-track-gate.md) D5). D3: a track with a noise gate plays its pan after the stage, with the track gain. The detector reads the track before the pan.
- Amended: 2026-12-24, run `2026-12-23-ui-polish-release-9` (F150). D8 has the header widths of the pan dial.

## Context

F150 asks for a pan control in the track header, in playback, export, and stem export; D4 gives the rule of a mono export (R15). Hindenburg calls the control "Track Balance" and resets it with a double-click; it documents no law ([research](../research/track-pan.md), section 2). Logic Pro and GarageBand reset the knob with Option-click; Logic balances a stereo strip by default and offers seven pan laws, among them "-3 dB Compensated" (center level kept, +3 dB at a hard pan) (section 3). Apple's `AudioBalanceFadeType` defines the same EqualPower form (1.0 at the center, 1.414 at the sides) and a MaxUnityGain balance in which "the opposite channel fades out" (section 6).

Three facts of the code set the frame:

- A track has one layout, and each of its clips has that layout (`Session+Clips.swift`: `layoutMismatch`). So the pan rule can depend on the track layout, not on each clip.
- The mix is stereo; a mono export folds it to 0.5 x (L + R) after the render (0007). Today a mono track plays at unity in both channels, so a mono-only session exports at the track level (0007).
- The compressor detector reads the mean power of a linked stereo frame, (L^2 + R^2) / 2 (`CompressorDetector.power`, 0084 D2). A balance changes that power; a constant-power pan of a mono track does not.

## Decision

**D1. Stored value.** `Track.pan: TrackPan`, in `DirigibleCore`. `TrackPan` holds a whole position p from -100 (left) to 100 (right); 0 is the center, `TrackPan.center`, the value of a new track. Only the checked init makes a value, and its refusal names the position. One setter, `Session.setPan(_:track:)`, as `setGain`. The UI text is "L 30", "C", and "R 30" (research: range and labels).

**D2. Law.** `TrackPan.factors(for: ChannelLayout) -> (left: Double, right: Double)` is the one law; the Player, the export, the stems, and the monitor call it.

- Mono track: a constant-power pan normalized to unity at the center (the "-3 dB compensated" law). The near side is sqrt(2) x sin(pi / 4 + |p| x pi / 400), and the far side is sqrt(2) x sin(pi / 4 - |p| x pi / 400), in Double. At p = 0 the law returns exactly (1, 1), and at |p| = 100 the far side is exactly 0 (sin(0)); the D2 form in Double gives both (`probes/pan-law/law.log` of the run), and `TrackPanTests` asserts them. The law depends on |p| only, so the factors of p and -p are the same pair, swapped, bit for bit. L^2 + R^2 = 2 at each p: the BS.1770 loudness of a stereo export does not change with the pan, and the detector power of D4 does not change.
- Stereo track: a balance. The far side gets 1 - |p| / 100, the near side 1. At p = 0 both are 1.
- Values (`probes/pan-law/law.log` of the run, the D2 form): mono p = -50 gives (1.3065629648763766, 0.541196100146197), +2.32 dB and -5.33 dB; mono p = -100 gives (1.4142135623730951, 0), +3.01 dB; the largest |L^2 + R^2 - 2| over p is 8.9e-16; stereo p = -50 gives (1, 0.5). A test takes its expected factors from `factors(for:)`, not from rounded literals.

**D3. Stage.** The pan is a constant factor for each channel of the track, with the track gain.

- A track with no compressor, no noise gate, and no de-ess: `MixReader.add` multiplies the gain of each channel by its pan factor, also in front of a match and an EQ. The match, the gate, and the EQ are linear and run each channel with the same kernel, so the place changes only rounding (0083 D3, 0074 D1).
- A track with a compressor, a noise gate, or a de-ess: the detector reads the track before the pan, and the pan factor multiplies each channel after the compressor and the noise gate, with the track gain, the envelope, and the ride (0084 D3, 0088 D5). So a balance does not change the compression or the cut of the noise gate.
- At p = 0 no path multiplies by a pan factor: a session with no pan renders the bits of the base.
- Each channel takes its factor from the unscaled factors of each frame (a `vDSP_vsmul` for each channel into existing scratch), never from a ratio of the two sides. So a hard pan, whose far factor is 0, gives 0 on that side and a finite sample on each side, also where a fade or a compressor gain is 0.

**D4. Mono export.** A mono export and a mono stem render each track at the center pan, then fold to 0.5 x (L + R) (0007). So a pan never changes the level of a voice in a mono file, and a mono-only session exports at the track level, as before. The export loudness pass of a mono export reads the same render. One owner has the rule: `Session.centeringPans` in `DirigibleCore`, next to `ignoringMuteAndSolo`, gives each track the center pan. A mono export and a mono stem apply it once at their start, and so do `mixLevels` (the silences, `nearest_pause`, and the duck read the levels with no mute and solo, so also with no pan, 0039, 0062) and `syncSource` (the sync lag, 0076). Play, a stereo export, a stereo stem, and `measureMix` (it reads the mix as a stereo export, 0062) read the session pan. `MixReader` takes no new argument.

**D5. Player.** `Player.mixChanged` compares the pan of each shared track, as it compares the gain. A change crossfades the next chunk (0074 D6).

**D6. Record monitor.** A listen entry carries a gain for each side: the track gain times the pan factor of that side (0044: a mono track plays in both channels at the gain of each side). The push ramps each side gain linearly over 5 ms, as the gain ramp of 0044. In the steady state the push multiplies each side by its own gain in place of one shared gain: the same operation count. With a compressor, the side gains multiply the output of the fused loop (0084 D5), after the detector. Each side ramps and multiplies by its own gain, never by a ratio of the other side, and the gain-0 skip of an entry tests both sides.

**D7. Format.** `pan="-30"` on `<track>`, after `gain`; a track at the center writes no attribute, so `session.xml` is version 25 (`panSessionVersion`) only when a track has a pan that is not 0 (0024 P6, P7), and an archived session writes the larger of 22 and the version of its features (0072). The reader parses an optional `-` and digits: it refuses a `pan` in a file of version 24 or lower and a value that is not a whole number from -100 to 100 ("101", "-101", "1.5", "+5", "abc"), and the refusal names the attribute. The pan value of version 25 is defined by the law of D2: a change of the law needs a new session version (0024), so a saved session never plays another mix. A pan value is copied only between tracks of the same layout. Split Stereo to Mono gives each new mono track the center pan: the pan of a stereo source is a balance, and a copy would change the mix (a balance of -100 makes the new R track play at +3 dB on the left). Import Session copies the pan, and a template keeps it (it copies the session): both keep the layout of the track. A layout change of a track (`Session.setLayout`: the input choice of the app, `track layout`, `track_layout`) gives the center pan for the same reason; a call with the same layout keeps the pan.

**D8. Front ends.** `dirigible track pan <package> <track> --position <-100...100>`. The tool `track_pan` takes the same values and is a batch step (0063). `info` writes the pan of each track that is not at the center; `info --json` has `pan`. The app: a pan dial in row 1 of the track header, beside `FX` (F36 UI panel item 8). A two-line row shows it at each header width, and a one-line row from 221 pt (`TrackHeaders.panWidth`; 0039 **Header** has the order in which the parts hide). A drag previews through `Studio.previewPan` in the Player and the monitor, and the mouse-up makes the one edit. A double-click or an Option-click sets the center, in one undo step, as the fader (research: reset). The header menu has Center Pan (Center Balance on a stereo track) for a track that is not at the center. A pan is a mix change, as the gain: it is allowed during a take (`checkMixChange`).

## Consequences

- A hard-panned mono track plays 3.01 dB over its center level in one channel. The push clips each frame to [-1, 1] (0044), and an export warns when its sample peak is over 0 dBFS (`ExportResult.samplePeak`, 0078). A voice at the usual peak level of a podcast has the headroom.
- A stereo export of a mono track keeps its loudness at each pan; a balance of a stereo track lowers it (by 3.01 dB at |p| = 100).
- A mono export ignores the pan: a user who pans two voices apart for a stereo file gets the same mono file as with no pan.
- A listener who sums the stereo file to mono (one phone speaker) hears a hard-panned mono track 3.01 dB lower than at the center (0.5 x 1.414, `law.log` mono fold column). The mono export of Dirigible does not have this loss (D4).
- A pan-only session uses no track stage: the factor goes in the gain of `MixReader.add`, so play costs no more.

## Alternatives considered

- **The linear compensated law that a third party measured in Hindenburg PRO 2.05 (gains 1 + p and 1 - p, +6 dB at a hard pan, research [11]).** Not taken: the stereo loudness rises by up to 3 dB toward the sides, and a hard pan has 6 dB less headroom. Its one gain, a flat mono fold, D4 gets with no law change. It is the Reverse if a reference test of Hindenburg confirms the measurement and the maintainer wants its sound: change `TrackPan.factors`, the C1 values, and the session version (D7) in one commit.
- **A plain -3 dB constant-power law (0.707 at the center).** Rejected: each existing session would play 3 dB lower, and the base bits of a center pan would change.
- **A 0 dB law (the balance form) for a mono track.** Not taken: the stereo loudness drops by 3.01 dB at a hard pan, and a mono fold by 6.02 dB (`law.log`).
- **A stereo pan (both channels move to one side, the W3C StereoPannerNode form) for a stereo track.** Not taken: Logic balances a stereo strip by default and offers Stereo Pan as a second mode (research section 3); no source gives the Hindenburg rule. A stereo pan mode is a later item.
- **An EqualPower balance for a stereo track (+3 dB on the near side, the Logic "Apply Pan Law compensation to stereo balancers" box).** Not taken: a stereo music bed gets louder on one side, and no source gives it as a default. The far-side curve of the balance (linear) is a default: Reverse in `TrackPan.factors` and the C1 values.
- **A pan in the mono export (fold after the pan).** Not taken: a hard-panned voice gets 3.01 dB lower in the mono file than at the center. It is the Reverse: drop `Session.centeringPans` at the start of a mono export and a mono stem.
- **A track bus: each track renders into its own stereo buffer, then one pan and gain pass adds it to the mix.** Rejected: one more pass over each track in each chunk, and the gain of each track moves out of `add`, so a session with no pan loses its base bits.
- **The pan before the compressor.** Rejected: a balance then changes the detector power, so the compression changes with the pan.
