# Research: FLAME as the MP3 encoder in place of LAME 4.0 (CLame)

Date: 2026-12-23

Scope: five questions from the lead orchestrator on FLAME, for a decision between "stay", "switch", and "measure more". The facts of decisions 0007 and 0034 are not repeated.

Method: the FLAME repository at commit `7f495df` (source tarball, GitHub API for commits and issues), the LAME 4.0 and 4.1 release tarballs from SourceForge, the announcement of the author, one listening test thread, and `Sources/CLame` of this repo. No build, no encode, and no probe happened. A claim with no owner source is marked "Inference:".

## Summary

Recommendation: **measure more. Do not switch now.**

The strongest reason: no evidence covers the export that the app is most likely to make. The podcast preset is MP3, mono, 128 kbit/s, 44.1 kHz. The quality tests of the FLAME author use stereo input only (F4). The baseline of those tests is LAME 4.1 beta 1, not the LAME 4.0 that the app ships.

| Question | Answer |
|---|---|
| What is it | A fork of LAME 4.1 beta 1 by the author of the Forecast podcast tool (F1, F2) |
| Changes | A new CBR quantizer and new CBR defaults (F3) |
| License | LGPL-2.0-or-later. Decision 0034 can ship it in the same way (F7) |
| Maintenance | 31 commits in two weeks, one owner, no release, no tag (F8) |
| API | All calls that we make exist. It is not a drop-in: the flush needs more room, and a new global table has no lock (F9) |
| Platforms | arm64 and x86_64. AVX2 is not necessary (F10). The SwiftPM build is not verified |

A second finding does not depend on FLAME. LAME 4.1 is out, and its change log says that a setting which our CBR export uses makes the result worse (F11).

## Findings

### F1. FLAME is a LAME fork for podcasts, published by Marco Arment

- The repository is `marcoarment/flame`. The README says: "FLAME is Forecast's modifications of the LAME MP3 encoder, optimized for podcasts." It also says that AI wrote the changes and most of the documentation [1].
- The author announced it on 2026-12-18 at 00:41 UTC [2].
- A GitHub repository search for "flame mp3 encoder" gave five results. By their descriptions, the other four are a Go encoder, a WebAssembly build, a REAPER package, and a Homebrew tap. This file is about `marcoarment/flame` [3].

### F2. FLAME starts from LAME 4.1 beta 1

- The base is LAME 4.1 beta 1 at SVN revision 7153. `CHANGES.patch` holds the changes to that revision [1]. `version.h` says 4.1 beta 1 [4].
- LAME 4.1 final came out on 2026-12-09 [8]. The FLAME README does not name it as the base [1].

### F3. What FLAME changes (claims of the author, checked against the code)

The changes act on CBR only. VBR and ABR do not change [1].

- **Quantizer.** `flame_quant.h` (14,713 lines) replaces `CBR_iteration_loop`. It does a rate and distortion search over each frame, with a plan of the bit reservoir over the next 48 frames [1] [4].
- **Defaults.** `lame_init_params` applies new CBR defaults with no new call: low-pass, high-frequency masking limit, attack threshold, `msfix`, noise shaping amplification, and others. A value that the caller sets wins. The quality setting changes only when the caller set none [4].
- **Where it runs.** The output rate must be 44.1 or 48 kHz, and the bit rate 160 kbit/s or less for each channel [1] [4]. For our presets, that means all stereo bit rates and mono 64 to 160 kbit/s. Mono 192, mono 256, and each 32 kHz export use the standard LAME loop.
- **Standard loop.** FLAME also sets noise shaping amplification to 1 for CBR, on each path [4]. LAME 4.1 turned that setting off for CBR (F11). Inference: at mono 192 and 256 kbit/s, and at 32 kHz, FLAME does not have that LAME 4.1 change.
- **Speed.** NEON code on arm64, the same code as compiler vector types on Intel, and a faster bit writer in `bitstream.c` [4].
- **Threading.** None in `main`. A pull request with threads was closed and not merged [5, PR 1].
- **Neural weights.** The source holds them. The defaults leave them off [1] [4].
- **Bug fixes of LAME.** The README claims none. It names compatibility changes for the decoders of mpg123, Chrome, and FFmpeg [1].

### F4. Quality: the claim of the author

The claim: FLAME "effectively matches LAME's 128k quality at 96k" [1]. The evidence is objective metrics. Means of the balanced set, 24 stereo excerpts [6]:

| Encoder, kbit/s | ViSQOL (higher is better) | CDPAM x1000 (lower is better) | Spectral distance, dB (lower is better) | Noise to mask, dB (lower is better) |
|---|---:|---:|---:|---:|
| Stock 4.1 beta 1, 128 | 4.450 | 14.1 | 1.07 | -5.51 |
| FLAME, 96 | 4.393 | 16.7 | 1.05 | -6.38 |
| FLAME, 128 | 4.495 | 8.8 | 0.64 | -9.91 |

Limits of this evidence:

- The repository holds no listening test. The README calls the results "objective estimates" [1].
- All quality inputs are stereo. `encode.py` line 97 asserts two channels, and mono sources were copied to two channels [6]. There is **no mono quality data**.
- The baseline is stock 4.1 beta 1 at quality 2 [6]. The app uses LAME 4.0 at quality 3 (F11).
- The set includes material that the author used during development [1].
- The audio is private, so nobody can repeat the numbers [6].

### F5. Speed: the claim of the author

Multiples of real time on one Apple M6, both CLI builds with quality 2 [1]:

| Target | FLAME | Stock LAME |
|---|---:|---:|
| 64 kbit/s stereo | 213 | 187 |
| 128 kbit/s stereo | 175 | 110 |
| 48 kbit/s mono | 318 | 334 |
| 64 kbit/s mono | 310 | 295 |

- There is no timing for mono 128 kbit/s and none for an Intel CPU [1] [6].
- The builds use `-O3 -ffast-math` [6]. `CLame` does not set those flags (`Package.swift`), and decision 0034 refuses `unsafeFlags`. So the speed in the app is unknown.

### F6. Independent evidence

One thread on Hydrogenaudio, early posts only [7]:

- Blind ABX tests at 112 kbit/s CBR against LAME 4.1, on music with sharp transients or ringing: 14/16 and 16/16 (SimpleWave), 15/16 (Kamedo2). The posters describe FLAME as cleaner.
- Informal listening at 64 kbit/s stereo: transients and speech better, tonal material worse (C.R.Helmrich). A clear gain, with a low-frequency rumble (maikmerten).
- Informal listening at 96 kbit/s: transients better, low-frequency noise on a trumpet, and occasional noise bursts on one sample (C.R.Helmrich).

No post tests mono speech, and no post tests against LAME 4.0.

### F7. License: the same as LAME, and decision 0034 can ship it

- The library and the changes are under the GNU Library General Public License, version 2 or later. `COPYING` is the version 2 text [1]. `flame_quant.h` states the same license in its header. The changed files that were read have dated change notices [4].
- A build with no decoder stays possible: `build-dylib.sh` uses `--disable-decoder`, so no GPL `mpglib` code is necessary [9].
- To ship it as decision 0034 does: keep `LAME-COPYING.txt`, name FLAME and its commit in `LAME-NOTICE.txt` and `README.dirigible`, and publish our changes.

Points for a person to judge (this is not legal advice):

- `flame_quant.h` has no copyright holder line [4].
- AI wrote the changes [1]. The legal status of such code is not settled by any source that was read.
- The neural weights were trained on podcast material [1]. No source gives the origin of that audio. The weights are off by default.

### F8. Maintenance: very new, one owner

- The repository was created on 2026-12-08 [5]. The last commit is `7f495df` of 2026-12-20. It has 31 commits, no release, and no tag [5].
- Authors of the commits: 24 "Agent", 3 `marcoarment`, 2 `overcastagent`, and 1 each from two outside people [5]. Count one maintainer.
- Open issues: 7 (a flush failure through ffmpeg at 128 kbit/s and up, with no answer from the owner), 8 (binaries), and 2 (a web page) [5].
- Two crash bugs were fixed on 2026-12-20: an assert in `writeMainData` stopped mono CBR encodes at 40 and 80 kbit/s (issues 3 and 4, fixed by pull request 5). A comment on issue 3 reports the same assert at 32 kbit/s. Nobody reported a new test of that case after the fix [5].
- The author of pull request 5 reports five unit test failures on the unchanged commit `1a4f065`. They were not checked at `7f495df` [5].

Inference: decision 0034 keeps the asserts on, so an assert in FLAME stops the app, and with it a running take. This rule was made for LAME, not for FLAME. It is an open question for the plan (Q1).

### F9. API: the calls exist, but it is not a drop-in

All functions and constants that `MP3File.swift` uses are in the FLAME `lame.h`. FLAME only adds declarations [4]. We compile the source into a static target, so a binary interface does not matter.

Differences in behavior:

1. **Flush size.** `lame_encode_flush` also writes the 48 frames of the lookahead. The safe size is `LAME_FLAME_FLUSH_BUFFER_SIZE`, 7200 + 48 x 1441 = 76,368 bytes. A smaller buffer gets -1 and the end of the stream is lost [4] [5, issue 7].
2. **Our buffer.** `MP3File.swift` sizes it from the largest chunk, 1.25 x frames x ratio + 7200. Inference: with the default chunk of 48,000 frames, it is at least 67,200 bytes. That is above the need at our bit rates (at most about 47,000 bytes at 256 kbit/s stereo). A small chunk is not safe: some export tests pass 480 or 4,800 (which of them write MP3 was not checked). A switch must raise the floor to the FLAME constant.
3. **Delay.** The first calls return no bytes [4]. Our loop accepts 0.
4. **Lengths.** `CHANGES.patch` does not change `VbrTag.c`, and the flush counts the waiting frames [4]. The decoded length with Core Audio is not verified (probe U3 of decision 0034).
5. **Levels.** The new defaults can change the LAME level scale (probe U4). The MP3 level tests pin it.
6. **Race.** `fq_tables_init` writes global tables on the first encoded frame, with a plain flag `fq_tables_ready` and no lock [4]. The call `lame_close(lame_init())` in `MP3File.swift` does not reach it. Inference: two MP3 exports in two windows can race, and on arm64 the second one can read a table before the write is visible. Decision 0034 accepts races of equal values. That acceptance is an analogy here (Q2).
7. **Memory.** An outside contributor measured 28 MB of heap for a CBR 64 stereo encode [5, PR 1].

### F10. Platforms: both Mac architectures, no AVX2 requirement

- `build-dylib.sh` builds x86_64 (macOS 10.11 and later) and arm64 (11.0 and later) with the `configure` script of LAME [9]. Both cover macOS 14.
- The FLAME quantizer selects its vector code at compile time. arm64 uses NEON. Else, a Clang build uses compiler vector types, which become SSE [4]. So it needs no AVX2 and no `config.h` define. A CPU with no AVX2 runs the same code.
- The AVX2, AVX-512, and SSE2 routines in `libmp3lame/vector` come from LAME 4.1. LAME selects them at run time [8]. They need configure defines and compiler flags. Our `config.h` enables no such path today.
- Not verified: the SwiftPM build, the warnings under `treatAllWarnings`, the two-architecture build, the speed of a debug build, and the output with no `-ffast-math`.

### F11. LAME 4.0 is no longer the current LAME

- LAME 4.1 came out on 2026-12-09 [8]. Decision 0034 says that 4.0 is the current release. That sentence is now out of date.
- The 4.1 change log says: "Noise-shaping amplification is disabled for CBR and ABR, where it degraded the result instead of improving it." It names the default quality setting as affected (ticket 516) [10].
- Our copy of 4.0 sets `noise_shaping_amp = 1` at quality 3, with no CBR override (`Sources/CLame/lame.c` line 431). The app exports CBR at quality 3. So by the claim of upstream, our export uses that setting today.
- A second 4.1 change stores the bit count of the accepted quantization. Upstream calls the difference "not perceptible" [10]. The FLAME author says that it loses about 15% of the bit rate at 128 kbit/s on speech, and FLAME reverts it [4]. Our 4.0 has the older line (`Sources/CLame/quantize.c` line 1139).

So the FLAME baseline differs from our encoder in two places. The measured gap of F4 can be larger or smaller against 4.0. No source says which.

## Open questions

- **Q1.** Inference (decision 0034): keep the asserts on for FLAME? Not checked against the most common gesture, a podcast preset export (mono, 128 kbit/s, 44.1 kHz) of a full episode while a take records in a second window.
- **Q2.** Inference (decision 0034): accept the table race of F9.6, or prime the tables with one encoded frame? Not checked against two podcast preset exports that start at the same time.
- **Q3.** Is mono 128 kbit/s better with FLAME? No source has data. At this rate FLAME is active with its defaults for more than 64 kbit/s per channel [4].
- **Q4.** Do we update CLame to LAME 4.1 (F11)? This is a separate decision from FLAME.
- **Q5.** Speed on Intel and speed with the SwiftPM flags.

## Measurement plan

Not run. The commands are untested. The build runs `configure` scripts from downloaded source, so review them first and run the build only inside `scripts/probe.sh`.

### Arms

| Arm | Source |
|---|---|
| `lame40` | LAME 4.0 tarball [8], SHA-256 `3df5124d5ad3a98312ffd7ba6a9b36230e4f8a3e66d3ce0f425e336c32d216eb` (the encoder of the app) |
| `lame41` | LAME 4.1 tarball [8] |
| `flame` | `marcoarment/flame` at `7f495df1fab3872e51bdd28ddcdc6dec3a5777c1` |

Make a new probe folder in the scratch folder of the repo. Unpack the three sources there as `lame40/lame-4.0`, `lame41/lame-4.1`, and `x/marcoarment-flame-7f495df`, from [1] and [8].

### Build

`build.sh` in the probe folder:

```sh
#!/bin/sh
set -e
P="$PWD"
build() { # name, source folder
    rm -rf "$P/build/$1"; mkdir -p "$P/build"; cp -R "$P/$2" "$P/build/$1"
    cd "$P/build/$1"
    CFLAGS="$OPT" sh configure --disable-shared --enable-static --disable-decoder > "$P/build/$1-configure.log"
    make -j8 > "$P/build/$1-make.log"
}
build lame40 lame40/lame-4.0
build lame41 lame41/lame-4.1
build flame x/marcoarment-flame-7f495df/lame
```

`PROBE` is the path of the probe folder:

```sh
scripts/with-lock.sh scripts/probe.sh "$PROBE" env OPT="-Os" sh build.sh
```

Build twice for the speed question: `OPT="-Os"` (near the app) and `OPT="-O3 -ffast-math"` (the author). Read one compile line of each make log, because `configure` can add its own flags.

### Sample

Use real speech. Keep it private and out of git, in the probe folder:

- One mono episode of 30 minutes or more, 44.1 kHz, for time, size, and crash checks.
- Three excerpts of 10 to 15 s for listening: dry speech, speech with strong sibilants and plosives, and speech over music (stereo).
- One 48 kHz mono file and one stereo file with music.

### Matrix

Mono 44.1 kHz at 64, 96, **128** (podcast preset), and 192 kbit/s. Stereo 44.1 kHz at 96, 128, and 192 kbit/s.

```sh
build/$ARM/frontend/lame --silent --cbr -b "$BR" -q 3 -m m in.wav out-$ARM-$BR.mp3   # -m j for stereo
```

### Metrics

| Metric | Command | Pass |
|---|---|---|
| Encode time | `/usr/bin/time -p` around the encode, 5 rounds, arms alternate. Apply the benchmark-checklist skill. Run on Apple silicon and on Intel | FLAME is not slower than `lame40` |
| Output size | `stat -f %z out.mp3` | CBR gives about equal sizes. The size question is the lowest FLAME bit rate that ties `lame40` at 128 |
| Decoder errors | `mpg123 -q -w dec.wav out.mp3` and `ffmpeg -v error -i out.mp3 -f null -` | No message |
| Decoded length | `afconvert -f WAVE -d LEI16 out.mp3 ca.wav && afinfo ca.wav` | Equal to the input (the exceptions of probe U3 apply) |
| Level and true peak | `ffmpeg -nostats -i ca.wav -af ebur128=peak=true -f null -` | Within 0.2 LU of the other arms, or note the offset |
| Crashes | Encode 10 hours or more of speech at each preset, asserts on | No abort |
| Objective quality | Optional: ViSQOL speech mode against the source. ViSQOL is not installed | Report only |

### Listening

This is the deciding check. `listen.sh`, run by the listener with no lock (it only plays files). Give it decoded WAV files of equal level:

```sh
#!/bin/bash
# listen.sh reference.wav one.wav two.wav  -> which is closer to the reference, 16 blind trials
ref=$1; a=$2; b=$3; wins=0
for i in $(seq 16); do
    if [ $((RANDOM % 2)) = 0 ]; then x=$a; y=$b; else x=$b; y=$a; fi
    while :; do
        read -r -p "$i/16  r, x, y = play. 1 = x is closer, 2 = y is closer: " k
        case $k in
            r) afplay "$ref" ;;
            x) afplay "$x" ;;
            y) afplay "$y" ;;
            1) [ "$x" = "$b" ] && wins=$((wins + 1)); break ;;
            2) [ "$y" = "$b" ] && wins=$((wins + 1)); break ;;
        esac
    done
done
echo "$b chosen $wins of 16"
```

Pairs, in this order: `lame40` 128 against `flame` 128, `lame40` 128 against `flame` 96, and `lame40` 128 against `lame41` 128. All mono. 12 of 16 or more is a real preference (p = 0.04). 4 or fewer is a preference for the other file.

### Decision rule

Switch only if all of these hold. If not, stay, and judge `lame41` on its own result.

1. The listener prefers `flame` 128 to `lame41` and `lame40` at 128, or cannot separate `flame` 96 from `lame40` 128 and the smaller file has value.
2. No abort and no decoder message in the crash run.
3. A `CLame` trial build gives zero warnings on both architectures.
4. FLAME has a fix or a clear answer for new crash reports since `7f495df`.

## Sources

1. FLAME README: <https://github.com/marcoarment/flame/blob/7f495df1fab3872e51bdd28ddcdc6dec3a5777c1/README.md>
2. Announcement of the author, 2026-12-18: <https://mastodon.social/@marcoarment/117804529493248057>
3. GitHub repository search, run on 2026-12-23: <https://api.github.com/search/repositories?q=flame+mp3+encoder>
4. FLAME source and patch at `7f495df` (`CHANGES.patch`, `lame/include/lame.h`, `lame/libmp3lame/`): <https://github.com/marcoarment/flame/tree/7f495df1fab3872e51bdd28ddcdc6dec3a5777c1>
5. FLAME commits, contributors, issues, and pull requests, read on 2026-12-23: <https://github.com/marcoarment/flame/issues?q=> and <https://api.github.com/repos/marcoarment/flame>
6. FLAME benchmark method and data (`benchmarks/comparison/README.md`, `means.csv`, `run/encode.py`): <https://github.com/marcoarment/flame/tree/7f495df1fab3872e51bdd28ddcdc6dec3a5777c1/benchmarks/comparison>
7. Hydrogenaudio thread, two pages, read on 2026-12-23: <https://hydrogenaudio.org/index.php/topic,130337.0.html> and <https://hydrogenaudio.org/index.php/topic,130337.25.html>. Read through a page-to-text tool, so check a quotation against the page before you repeat it.
8. LAME releases and dates (SourceForge file list and its RSS feed): <https://sourceforge.net/projects/lame/files/lame/>
9. FLAME `build-dylib.sh`: <https://github.com/marcoarment/flame/blob/7f495df1fab3872e51bdd28ddcdc6dec3a5777c1/build-dylib.sh>
10. LAME 4.1 change log, `doc/html/history.html` in `lame-4.1.tar.gz`: <https://sourceforge.net/projects/lame/files/lame/4.1/>
