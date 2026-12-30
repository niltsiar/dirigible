#!/bin/bash
# Check that old-runs.sh moves each old finished run folder to the trash, keeps the recordings, the
# text, and the holdout files first, and leaves each other folder whole.
# Each case uses a temporary repo with its own .scratchpads/. No call can reach another checkout:
# GIT_CEILING_DIRECTORIES stops the repo search at the temporary folder, and `run` checks it.
# Run by `make test-hooks`.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
script="$here/old-runs.sh"
failures=0
tmp="$(mktemp -d)" || exit 1
tmp="$(cd "$tmp" && pwd -P)" || exit 1
holder=""
cleanup() {
  [[ -z "$holder" ]] || kill "$holder" 2> /dev/null
  chmod -R u+rwx "$tmp" 2> /dev/null
  rm -rf "$tmp"
}
trap cleanup EXIT
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }
ok() { # <name> <command...>: the command passes
  local name="$1"
  shift
  "$@" > /dev/null 2>&1 || fail "$name"
}
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_COMMON_DIR
export GIT_CEILING_DIRECTORIES="$tmp" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t

ago() { date -v-"$1"d +%F; }
today="$(date +%F)" old="$(ago 40)"
fixture() { # <name>: a repo in $t with the folders $s (scratch), $r (runs), $T (trash), $C (corpus), $A (archive)
  t="$tmp/$1"
  mkdir -p "$t"
  cd "$t" && git init -q -b main . && echo .scratchpads > .gitignore && echo 'let old = 1' > Old.swift &&
    git add . && git commit -q -m old && echo 'let new = 2' > Old.swift && git commit -q -a -m new || exit 1
  s=.scratchpads r=$s/runs T=$s/trash/$today C=$s/corpus A=$s/archive
  mkdir -p "$r" "$C"
}
mk() { # <run> <status> <day of the last ledger row> [<more text of run.md>]
  mkdir -p "$r/$1/logs"
  printf -- '# Run\n\n- Status: %s\n%s\n' "$2" "${4:-}" > "$r/$1/run.md"
  printf 'time\tphase\n%sT08:00\t0\n%sT10:00\t9\n' "$3" "$3" > "$r/$1/decisions.tsv"
  echo x > "$r/$1/logs/a.log"
}
bytes() { mkdir -p "$(dirname "$2")" && head -c "$1" /dev/urandom > "$2"; }
run() { # [<argument>...]: call the script in the fixture; $code and out. The alarm ends a call that waits forever.
  [[ "$(git rev-parse --path-format=absolute --git-common-dir)" == "$tmp/"* ]] || { echo "FAIL: the fixture has no repo of its own"; exit 1; }
  { PATH="${stub:+$stub:}$PATH" perl -e 'alarm 60; exec @ARGV' /bin/bash "$script" ${1+"$@"} > "$t/out" 2>&1; code=$?; } 2> /dev/null
}
said() { grep -qF -- "$1" "$t/out"; }
silent() { ! grep -qF -- "$1" "$t/out"; }
moved() { [[ -f "$T/$1/logs/a.log" && ! -e "$r/$1/logs" ]]; }
stays() { [[ -f "$r/$1/logs/a.log" && ! -e "$T/$1" ]]; }
packed() { tar -tJf "$A/$1.tar.xz" | grep -qxF "./$1/$2"; }
unpacked() { ! packed "$1" "$2"; }
state() { find "$s" . -path ./.git -prune -o -type f -exec shasum {} + | sort -u; }

# Which folders go, and which stay. Each folder that stays has a twin that differs in one fact.
fixture due
mk done done "$old"
mk text 'done (PR 7, all green)' "$old"
mk dropped 'dropped (no gain)' "$old"
mk closed closed "$old"
mk open 'open (waits)' "$old"
mk paused paused "$old"
mk day28 done "$(ago 28)"
mk day29 done "$(ago 29)"
mk header done "$old" && printf 'time\tphase\n' > "$r/header/decisions.tsv"
mk mtime-old done "$old" && rm "$r/mtime-old/decisions.tsv" && touch -t "$(date -v-40d +%Y%m%d)0800" "$r/mtime-old/run.md"
mk mtime-new done "$old" && rm "$r/mtime-new/decisions.tsv"
mk '-odd name' done "$old"
mkdir -p "$r/no-ledger/logs" "$t/linked/logs" && echo x > "$r/no-ledger/logs/a.log"
cp "$r/done/run.md" "$r/done/decisions.tsv" "$t/linked" && ln -s "$t/linked" "$r/link"
mkdir -p "$s/notes" "$s/trash/notes" && echo n > "$s/notes/n.md" && echo n > "$s/trash/notes/n.md"
state | grep -vF "$r/" > "$t.before"
run
[[ $code -eq 0 ]] || fail "due: exit $code: $(cat "$t/out")"
for name in done text dropped closed day29 mtime-old '-odd name'; do
  ok "due: $name is not in the trash" moved "$name"
  ok "due: no line for $name" said "old run: $name -> trash/$today/$name (recordings kept: 0)"
done
for name in open paused day28 header mtime-new no-ledger; do
  ok "due: $name went" stays "$name"
  ok "due: a line for $name, which is not due" silent "$name"
done
[[ -L "$r/link" && -f "$t/linked/run.md" ]] || fail 'due: the link or its target went'
ok 'due: a line for the link' silent link
ok 'due: a run with no holdout file leaves a folder' test ! -e "$r/done"
state | grep -vE "$r/|$T/|$A/" | grep -v ' ./out$' > "$t.after"
ok 'due: a file outside runs, trash, corpus, and archive changed' cmp "$t.before" "$t.after"
run
[[ $code -eq 0 && ! -s "$t/out" ]] || fail "due: a call with no due folder: exit $code: $(cat "$t/out")"

# Each argument is refused before the first write.
fixture arguments
mk a done "$old"
state | grep -v ' ./out$' > "$t.before"
for arg in --help -h '' a; do
  run "$arg"
  [[ $code -eq 2 ]] && said 'usage: scripts/old-runs.sh' || fail "arguments: [$arg]: exit $code: $(cat "$t/out")"
  state | grep -v ' ./out$' | cmp -s - "$t.before" || fail "arguments: [$arg] changed a file"
done
ok 'arguments: a made folder' test ! -e "$s/archive"
# No scratch folder, and a scratch folder with no runs.
mv "$r" "$t/kept"
run
[[ $code -eq 0 && ! -s "$t/out" ]] || fail "no runs folder: exit $code: $(cat "$t/out")"
mv "$s" "$t/kept-scratch"
run
[[ $code -eq 0 && ! -s "$t/out" && ! -e "$s" ]] || fail "no scratch folder: exit $code: $(cat "$t/out")"

# The pins: a Needs line of an open run, a git worktree, and a process.
fixture pins
for name in path slash tick text first second third spoken by-closed used watched unused; do mk "$name" done "$old"; done
mkdir "$r/spoken/eval" && echo k > "$r/spoken/eval/keys.md"
mk reader open "$old" "It speaks of spoken and of $r/spoken."
printf -- '- Needs: %s\n' "$t/$r/path" 'slash/' '`tick`' 'text (its model, still read)' 'first, second (and `third`).' >> "$r/reader/run.md"
mk ended closed "$today" '- Needs: by-closed'
mk tree-in done "$old" && git worktree add -q -b in "$r/tree-in/wt"
git worktree add -q -b whole "$r/tree-whole" && mk tree-whole done "$old"
sleep 3600 < "$r/used/logs/a.log" & holder=$!
# git leaves one of these for each repo that a probe made.
(exec -a 'git fsmonitor--daemon run' sleep 3600 < "$r/watched/logs/a.log") & watcher=$!
run
[[ $code -eq 0 ]] || fail "pins: exit $code: $(cat "$t/out")"
for name in path slash tick text first second third; do
  ok "pins: $name went" stays "$name"
  ok "pins: no line for $name" said "old run stays: $name (an open run needs it)"
  ok "pins: $name counts as no pin" silent "'$name'"
done
for name in spoken unused by-closed watched; do ok "pins: $name stays" moved "$name"; done
ok 'pins: the folder of a worktree went' stays tree-in
ok 'pins: no line for tree-in' said 'old run stays: tree-in (a git worktree is in it)'
ok 'pins: a folder that is a worktree went' stays tree-whole
ok 'pins: a folder in use went' stays used
ok 'pins: no line for used' said 'old run stays: used (a process uses it)'
kill "$holder" "$watcher" && wait "$holder" "$watcher" 2> /dev/null
holder=""
# A name that moved before gives a message only: spoken left a small
# folder in runs/, and packed has only an archive.
echo x > "$A/packed.tar.xz"
printf -- '- Needs: %s\n' spoken 'first packed' >> "$r/reader/run.md"
run
[[ $code -eq 0 ]] || fail "pins: a name that moved before: exit $code: $(cat "$t/out")"
ok 'pins: a free folder stays' moved used
for name in spoken packed; do ok "pins: no message for $name" said "'$name' in a Needs line of reader pins nothing"; done

# A line whose first word names no run folder stops the call before a move.
fixture pins-unknown
for name in due unpinned; do mk "$name" done "$old"; done
mkdir "$A"
mkdir -p "$s/trash/$(ago 3)/unknown-too" && echo x > "$A/unknown-too.tar.xz"
for name in unknown Unpinned; do
  mk reader open "$old" "- Needs: $name due"
  run
  [[ $code -eq 1 ]] && said "'$name' in a Needs line of reader" || fail "pins, $name: exit $code: $(cat "$t/out")"
  ok "pins, $name: a folder went" stays due
  ok "pins, $name: the folder with the other case went" stays unpinned
done

# The recordings. X is a package of two armed tracks and a render, and Y is its copy. The corpus has
# Q with no sidecar, only the audio of M, and all of O, whose session a probe edited. V has only a render.
fixture recordings
types='pcm raw opus aac ogg mov mp4 m4v'
mk a done "$old" "Recordings: my-mic.wav cached.raw $(printf 'named.%s ' $types)"
x="$r/a/probes/X.dirigible"
bytes 9000 "$x/Clips/take1-1-1.wav"; bytes 9000 "$x/Capture/take1-1-1.caf"; bytes 9000 "$x/Capture/take1-2-1.caf"; bytes 9000 "$x/Capture/take1-3-1.flac"
for n in take1-1-1.sidecar take1-2-1.sidecar take1.anchor; do echo "$n" > "$x/Capture/$n"; done
echo '<session/>' > "$x/session.xml"
bytes 7000 "$x/Clips/take1-1-1 RB.wav"; cp -R "$x" "$r/a/probes/Y.dirigible"
bytes 7000 "$r/a/my-mic.wav"; bytes 7000 "$r/a/export.wav"
for n in $types; do bytes 3000 "$r/a/named.$n"; bytes 3000 "$r/a/other.$n"; done
for n in .build ModuleCache module-cache; do bytes 3000 "$r/a/m/$n/cached.raw"; done
# Each .md and .tsv file at the top of the folder can name a recording, and a deeper file cannot.
for n in ledger plan deep; do bytes 3000 "$r/a/$n.wav"; done
printf '%sT10:00\t9\tledger.wav\n' "$old" >> "$r/a/decisions.tsv"
echo 'The voice is in plan.wav.' > "$r/a/plan.md"; echo deep.wav > "$r/a/logs/deep.md"
mkfifo "$x/Clips/take9-1-1.wav" "$x/Capture/take9.anchor"
q="$r/a/probes/Q.dirigible"
bytes 5000 "$q/Clips/take2-1-1.wav"; echo '<session q/>' > "$q/session.xml"
mkdir "$C/t" && cp -R "$q" "$C/t/Q.dirigible"; mkdir "$q/Capture" && echo q > "$q/Capture/take2-1-1.sidecar"
bytes 5300 "$r/a/M.dirigible/Clips/take6-1-1.wav"; echo '<session m/>' > "$r/a/M.dirigible/session.xml"
cp "$r/a/M.dirigible/Clips/take6-1-1.wav" "$C/t/z.wav"
o="$C/app-takes/b-run/O.dirigible"
bytes 5500 "$o/Clips/take3-1-1.wav"; echo '<session o/>' > "$o/session.xml"; cp -R "$o" "$r/a/probes/O.dirigible"
echo '<session o, edited/>' > "$r/a/probes/O.dirigible/session.xml"
v="$r/a/probes/V.dirigible"
bytes 6000 "$v/Clips/export.wav"; echo '<session v/>' > "$v/session.xml"
# W: a copy that a stop left has the name .part, so it is no copy of the take.
w="$r/a/probes/W.dirigible"
bytes 5200 "$w/Clips/take4-1-1.wav"; mkdir -p "$C/app-takes/a/probes/W.dirigible/Clips"
cp "$w/Clips/take4-1-1.wav" "$C/app-takes/a/probes/W.dirigible/Clips/take4-1-1.wav.part"
# N: a take in a folder of a package, with its own session.
bytes 5100 "$r/a/N.dirigible/old/Clips/take5-1-1.wav"; echo '<session n/>' > "$r/a/N.dirigible/old/session.xml"
( cd "$r/a" && find . -type f -exec shasum {} + | sort ) > "$t/sums"
run
[[ $code -eq 0 ]] || fail "recordings: exit $code: $(cat "$t/out")"
ok 'recordings: wrong count of kept files' said '(recordings kept: 19)'
K="$C/app-takes/a"
( cd "$T/a" && shasum -c ) < "$t/sums" > /dev/null 2>&1 || fail 'recordings: the folder in the trash is not whole'
P="$K/probes/X.dirigible"; [[ -e "$P" ]] || P="$K/probes/Y.dirigible" # they are equal, and find can meet Y first
for n in Clips/take1-1-1.wav Capture/take1-1-1.caf Capture/take1-2-1.caf Capture/take1-3-1.flac Capture/take1-1-1.sidecar Capture/take1-2-1.sidecar Capture/take1.anchor session.xml; do
  ok "recordings: X lost $n" cmp "$T/a/probes/X.dirigible/$n" "$P/$n"
done
[[ "$(find "$K" -name 'take1-?-1.*' ! -name '*.sidecar' | wc -l | tr -d ' ')" == 4 ]] || fail 'recordings: a take of X and Y is there two times'
for n in my-mic.wav ledger.wav plan.wav $(printf 'named.%s ' $types) probes/Q.dirigible/Clips/take2-1-1.wav probes/Q.dirigible/Capture/take2-1-1.sidecar probes/Q.dirigible/session.xml M.dirigible/Clips/take6-1-1.wav M.dirigible/session.xml probes/W.dirigible/Clips/take4-1-1.wav N.dirigible/old/Clips/take5-1-1.wav N.dirigible/old/session.xml; do
  ok "recordings: $n is not kept" cmp "$T/a/$n" "$K/$n"
done
for n in export.wav deep.wav m $(printf 'other.%s ' $types) probes/V.dirigible probes/O.dirigible; do ok "recordings: $n is kept, with no need" test ! -e "$K/$n"; done
[[ -z "$(find "$C" -name '*RB*' -o -name '*.part' -o -type p)" ]] || fail 'recordings: a render, a .part file, or a pipe is in the corpus'

# The text archive. The limits are 2 MB for .md and .tsv, and 200 KB for each other file.
fixture archive
mk a done "$old"
mkdir -p "$r/a/copy" "$r/a/eval/docs-a" "$r/a/.build" "$r/a/m/ModuleCache"
echo 'let old = 1' > "$r/a/copy/Old.swift"; echo 'let mine = 3' > "$r/a/copy/Mine.swift"
fill() { head -c "$1" /dev/zero | tr '\0' x > "$r/a/$2"; }
fill 2097152 most.md; fill 2097153 over.md; fill 204800 most.log; fill 204801 over.log
printf 'a\0b' > "$r/a/tool"; printf 'a\0b' > "$r/a/nul.md"
in_archive='probe.c rows.jsonl variant eval/docs-notes.md module-cache-notes.md'
for n in $in_archive .build/made.json eval/docs-a/D.md m/ModuleCache/x.txt in-git.txt; do echo "text of $n" > "$r/a/$n"; done
odd="$r/a/od	d
name.txt"
echo odd > "$odd"
run
[[ $code -eq 0 ]] || fail "archive: exit $code: $(cat "$t/out")"
for n in run.md decisions.tsv logs/a.log copy/Mine.swift most.md most.log nul.md in-git.txt $in_archive; do ok "archive: $n is out" packed a "$n"; done
for n in copy/Old.swift over.md over.log tool .build/made.json eval/docs-a/D.md m/ModuleCache/x.txt; do ok "archive: $n is in" unpacked a "$n"; done
mkdir "$t/x" && tar -xJf "$A/a.tar.xz" -C "$t/x"
[[ "$(cat "$t/x/a/od	d
name.txt")" == odd ]] || fail 'archive: a name with a tab and a line break is out'
[[ "$(git show "$(sed -n 's|^\([0-9a-f]*\) ./a/copy/Old.swift$|\1|p' "$t/x/a/in-git.txt")")" == 'let old = 1' ]] || fail 'archive: in-git.txt gives no file back'
[[ "$(tar -tJf "$A/a.tar.xz" | grep -c in-git.txt)" == 1 ]] || fail 'archive: in-git.txt is there two times'
[[ "$(ls "$A")" == a.tar.xz ]] || fail "archive: a file of a step stays: $(ls "$A")"

# The holdout files stay at their path, and the small folder is never due.
fixture holdouts
mk a done "$old"
mkdir -p "$r/a/eval" "$r/a/eval-2"
echo '## H1' > "$r/a/eval-2/keys.md"; echo s > "$r/a/eval/scores.tsv"; echo f > "$r/a/eval/holdout-fails.txt"; echo no > "$r/a/eval/answer.txt"
run
[[ "$(cd "$r/a" && find . -type f | sort | tr '\n' ' ')" == './decisions.tsv ./eval-2/keys.md ./eval/holdout-fails.txt ./eval/scores.tsv ./run.md ' ]] ||
  fail "holdouts: wrong files: $(find "$r/a" -type f)"
for n in eval-2/keys.md eval/scores.tsv eval/holdout-fails.txt; do ok "holdouts: $n changed" cmp "$T/a/$n" "$r/a/$n"; done
[[ "$(sed -n '2,$p' "$r/a/decisions.tsv")" == "${old}T08:00	0" ]] || fail 'holdouts: the start time of the run is gone'
ok 'holdouts: the status does not name the archive' grep -qx -- '- Status: done (in archive/a.tar.xz)' "$r/a/run.md"
ok 'holdouts: the output holds a key' silent H1
run
[[ $code -eq 0 && ! -s "$t/out" && -f "$r/a/eval-2/keys.md" ]] || fail "holdouts: the small folder is due: $(cat "$t/out")"

# A failed step keeps the folder whole, and the next call moves it.
fixture failures
mk a done "$old"; mk b done "$old"
bytes 8000 "$r/a/S.dirigible/Clips/take1-1-1.wav"
mkdir "$C/app-takes" && chmod 500 "$C/app-takes"
run
[[ $code -eq 1 ]] && stays a && said 'old run stays: a (a step failed)' || fail "failures: a copy fails: exit $code: $(cat "$t/out")"
ok 'failures: the next folder does not go' moved b
chmod 700 "$C/app-takes"
run
[[ $code -eq 0 ]] && moved a || fail "failures: the next call: exit $code: $(cat "$t/out")"
# A second folder with a name that moved before overwrites no recording, no archive, and no trash.
first="$(shasum < "$C/app-takes/a/S.dirigible/Clips/take1-1-1.wav")" text="$(shasum < "$A/b.tar.xz")"
mk a done "$old"; mk b done "$old"
bytes 8000 "$r/a/S.dirigible/Clips/take1-1-1.wav"
run
[[ $code -eq 1 && -f "$r/a/S.dirigible/Clips/take1-1-1.wav" ]] && said 'has other bytes' || fail "failures: a taken name in the corpus: exit $code: $(cat "$t/out")"
[[ "$(shasum < "$C/app-takes/a/S.dirigible/Clips/take1-1-1.wav")" == "$first" ]] || fail 'failures: a recording of the corpus was overwritten'
[[ -f "$T/b-2/logs/a.log" && -f "$T/b/logs/a.log" && -f "$A/b-2.tar.xz" && "$(shasum < "$A/b.tar.xz")" == "$text" ]] ||
  fail "failures: a taken name: $(ls "$T" "$A")"

# With no list of open files, or with the trash on another volume, nothing moves.
fixture tools
mk a done "$old"
stub="$t/bin"
mkdir "$stub"
printf '#!/bin/bash\nexit 1\n' > "$stub/lsof"
chmod +x "$stub/lsof"
run
[[ $code -eq 1 ]] && stays a && said 'lsof shows no open file' || fail "tools: an empty lsof: exit $code: $(cat "$t/out")"
rm "$stub/lsof"
printf '#!/bin/bash\ncase "$*" in "-f %%d "*trash*) echo 1 ;; *) exec /usr/bin/stat "$@" ;; esac\n' > "$stub/stat"
chmod +x "$stub/stat"
run
[[ $code -eq 1 ]] && stays a && said 'two volumes' || fail "tools: the trash on another volume: exit $code: $(cat "$t/out")"
rm "$stub/stat"
# A KILL right before and right after the move: mv is the stub that stops the script.
mkdir "$r/a/eval" && echo k > "$r/a/eval/keys.md"
cat > "$stub/mv" << 'EOF'
#!/bin/bash
case "$KILL_AT $*" in
  before*/runs/a\ */trash/*) kill -KILL "$PPID"; exit 1 ;;
  after*/runs/a\ */trash/*) /bin/mv "$@"; kill -KILL "$PPID"; exit ;;
esac
exec /bin/mv "$@"
EOF
chmod +x "$stub/mv"
KILL_AT=before run
[[ $code -ne 0 ]] && stays a && [[ -f "$r/a/eval/keys.md" ]] || fail "stop before the move: exit $code: $(ls "$r" "$T")"
KILL_AT=after run
[[ $code -ne 0 && -f "$T/a/eval/keys.md" && ! -e "$r/a" ]] || fail "stop after the move: exit $code: $(ls "$r" "$T")"
stub=""
run
[[ $code -eq 0 && "$(ls -A "$r")" == a && "$(ls -A "$r/a" | tr '\n' ' ')" == 'decisions.tsv eval run.md ' && "$(cat "$r/a/eval/keys.md")" == k ]] ||
  fail "the call after a stop: exit $code: $(find "$r")"

# Two calls at the same time: the second one does nothing.
fixture lock
mk a done "$old"
mkdir -p "$A"
( exec 9> "$A/.lock"; perl -MFcntl=:flock -e 'open(F, ">&=9"); flock(F, LOCK_EX)'; touch "$t/held"; exec sleep 3600 ) & holder=$!
for ((i = 0; i < 300; i++)); do [[ ! -e "$t/held" ]] || break; sleep 0.1; done
run
[[ $code -eq 0 ]] && stays a && said 'another call runs now' || fail "lock: exit $code: $(cat "$t/out")"
kill -KILL "$holder" && wait "$holder" 2> /dev/null
holder=""
run
[[ $code -eq 0 ]] && moved a || fail "lock: after a KILL of the holder: exit $code: $(cat "$t/out")"

[[ $failures -eq 0 ]] && echo "old-runs tests: all passed"
exit $((failures > 0))
