#!/bin/bash
# Check teardown-run.sh: the scope, the merged and clean worktree, the scratch move, the file rules
# (delete, trash, keep), and the last two steps (the trash sweep and old-runs.sh). Each case uses a
# temporary main checkout, a bare remote, and a run worktree. No call can reach another checkout:
# GIT_CEILING_DIRECTORIES stops the repo search at the temporary folder, and td_setup checks it.
# Run by `make test-hooks`.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
failures=0
tmp="$(mktemp -d)" || exit 1
tmp="$(cd "$tmp" && pwd -P)" || exit 1
trap 'chmod -R u+rwx "$tmp" 2> /dev/null; rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_COMMON_DIR
export GIT_CEILING_DIRECTORIES="$tmp" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
# old-runs.sh reads the open files of the whole machine: a short list saves about 0.6 s a call.
mkdir "$tmp/bin" && printf '#!/bin/bash\necho n/dev/null\n' > "$tmp/bin/lsof" && chmod +x "$tmp/bin/lsof"
export PATH="$tmp/bin:$PATH"

# teardown-run.sh: remove the worktree of a landed run and free the heavy files of its folder.
# td_setup <name> builds a main checkout with .scratchpads/runs/r, a bare origin, and the worktree
# $t/wt on chore/x, a branch with no commit past origin/main (merged). td runs the script from
# the main checkout, or from $td_dir.
td_setup() {
  t="$tmp/td-$1"
  rm -rf "$t"
  mkdir -p "$t"
  git init -q -b main "$t/main"
  [[ "$(git -C "$t/main" rev-parse --path-format=absolute --git-common-dir)" == "$t/main/.git" ]] || { echo "FAIL: the fixture has no repo of its own"; exit 1; }
  printf '.scratchpads/\nbuild/\n' > "$t/main/.gitignore"
  mkdir -p "$t/main/scripts"
  printf '#!/bin/bash\necho "$*" >> "%s/verify-copy.calls"\nexit "${STUB_EXIT:-0}"\n' "$t" > "$t/main/scripts/verify-copy.sh"
  chmod +x "$t/main/scripts/verify-copy.sh"
  git -C "$t/main" add .gitignore scripts && git -C "$t/main" commit -q -m base
  git init -q --bare -b main "$t/origin.git"
  git -C "$t/main" remote add origin "$t/origin.git"
  git -C "$t/main" push -q origin main
  git -C "$t/main" worktree add -q -b chore/x "$t/wt"
  run="$t/main/.scratchpads/runs/r"
  mkdir -p "$run/logs"
  printf '# Run r\n\n- Status: done\n- Branch: chore/x\n' > "$run/run.md"
}
td() {
  (cd "${td_dir:-$t/main}" && "${td_script:-$here/teardown-run.sh}" "$@") > "$t/out" 2>&1
  code=$?
}
mk() { mkdir -p "$(dirname "$1")" && dd if=/dev/zero of="$1" bs=1048576 count="${2:-6}" 2> /dev/null; }
ago() { date -v-"$1"d +%F 2> /dev/null || date -d "$1 days ago" +%F; }

td_setup clean
td "$run"
[[ $code -eq 0 ]] || fail "teardown, merged and clean: exit $code: $(cat "$t/out")"
[[ ! -d "$t/wt" ]] && ! git -C "$t/main" worktree list | grep -q '/td-clean/wt' || fail 'teardown, merged and clean: the worktree stays'
for pattern in '^free before: [0-9]+ KiB$' '^free after: [0-9]+ KiB$' '^worktree removed: .*/td-clean/wt$' '^trash folder: ' '^moved: 0 items, 0 KiB$' '^deleted: 0 items, 0 KiB$'; do
  grep -qE "$pattern" "$t/out" || fail "teardown, merged and clean: no line [$pattern]: $(cat "$t/out")"
done
[[ ! -e "$t/verify-copy.calls" ]] || fail "teardown with no build/verify ran verify-copy.sh"

# A worktree with build/verify gets `verify-copy.sh stop` before it goes, so the copy ID folders in
# ~/Library do not stay. A stop that fails does not hold the teardown back.
td_setup verify
mkdir -p "$t/wt/build/verify"
td "$run"
[[ $code -eq 0 && "$(cat "$t/verify-copy.calls" 2> /dev/null)" == stop && ! -d "$t/wt" ]] || fail "teardown with build/verify: exit $code, calls [$(cat "$t/verify-copy.calls" 2> /dev/null)]: $(cat "$t/out")"
td_setup verify-fails
mkdir -p "$t/wt/build/verify"
STUB_EXIT=1 td "$run"
[[ $code -eq 0 && "$(cat "$t/verify-copy.calls" 2> /dev/null)" == stop && ! -d "$t/wt" ]] || fail "teardown with a failing stop: exit $code: $(cat "$t/out")"
grep -q 'verify-copy.sh stop' "$t/out" || fail "teardown with a failing stop: no message: $(cat "$t/out")"

# A refusal removes nothing: the worktree and a 6 MB file of the run folder stay.
td_refused() { # <name> <exit> <text of the message>
  [[ $code -eq $2 ]] || fail "teardown, $1: exit $code, want $2: $(cat "$t/out")"
  grep -qF -- "$3" "$t/out" || fail "teardown, $1: no [$3]: $(cat "$t/out")"
  [[ -d "$t/wt" && -f "$run/trace.bin" ]] || fail "teardown, $1: something was removed"
}
td_setup dirty
mk "$run/trace.bin"
echo y > "$t/wt/untracked.txt"
td "$run"
td_refused 'an untracked file' 1 'has changes'
td_setup changed
mk "$run/trace.bin"
echo y >> "$t/wt/.gitignore"
td "$run"
td_refused 'a changed tracked file' 1 'has changes'
td_setup unmerged
mk "$run/trace.bin"
echo y > "$t/wt/y.txt" && git -C "$t/wt" add y.txt && git -C "$t/wt" commit -q -m y
td "$run"
td_refused 'a commit that origin/main lacks' 1 'origin/main'
td_setup cherry
mk "$run/trace.bin"
echo y > "$t/wt/y.txt" && git -C "$t/wt" add y.txt && git -C "$t/wt" commit -q -m y
mkdir "$t/bin"
printf '#!/bin/bash\n[[ " $* " != *" cherry "* ]] || exit 128\nexec "%s" "$@"\n' "$(command -v git)" > "$t/bin/git"
chmod +x "$t/bin/git"
PATH="$t/bin:$PATH" td "$run"
td_refused 'a git cherry that fails' 2 'git cherry origin/main chore/x failed'
td_setup cwd
mk "$run/trace.bin"
td_dir="$t/wt" td "$run"
td_refused 'a working directory in the worktree' 2 'working directory'
td_setup notdone
mk "$run/trace.bin"
printf '# Run r\n\n- Status: open\n- Branch: chore/x\n' > "$run/run.md"
td "$run"
td_refused 'a run that is not done' 2 'Status: done'
printf '# Run r\n\n- Status: open (the first landing is done)\n- Branch: chore/x\n' > "$run/run.md"
td "$run"
td_refused 'an open run with done in its text' 2 'Status: done'
td_setup scope
mk "$run/trace.bin"
mkdir -p "$t/main/.scratchpads/corpus/x" "$t/main/.scratchpads/tester-2026-10-21"
for arg in .scratchpads/corpus/x .scratchpads/tester-2026-10-21 .scratchpads/runs .scratchpads/runs/r/..; do
  td "$arg"
  td_refused "the folder $arg" 2 'direct child'
done

# The ignored files of the worktree scratch move to worktree-scratch/ of the run folder. A path
# that is there already stops the call: both files and the worktree stay.
td_setup scratch
mkdir -p "$t/wt/.scratchpads/p"
head -c 1024 /dev/zero > "$t/wt/.scratchpads/p/x.txt"
mkdir -p "$run/worktree-scratch/p"
echo old > "$run/worktree-scratch/p/x.txt"
td "$run"
[[ $code -eq 1 && -d "$t/wt" && -s "$t/wt/.scratchpads/p/x.txt" && "$(cat "$run/worktree-scratch/p/x.txt")" == old ]] ||
  fail "teardown, scratch path there already: exit $code: $(cat "$t/out")"
rm "$run/worktree-scratch/p/x.txt"
td "$run"
[[ $code -eq 0 && ! -d "$t/wt" && "$(wc -c < "$run/worktree-scratch/p/x.txt" | tr -d ' ')" == 1024 ]] ||
  fail "teardown, scratch move: exit $code: $(cat "$t/out")"
# With the worktree gone, the file step runs; with the ref gone too, the call exits 2 and names the branch.
td_setup gone
git -C "$t/main" worktree remove "$t/wt"
mk "$run/trace.bin"
td "$run"
[[ $code -eq 0 && ! -e "$run/trace.bin" ]] || fail "teardown, worktree gone: exit $code: $(cat "$t/out")"
td_setup noref
git -C "$t/main" worktree remove "$t/wt" && git -C "$t/main" branch -q -D chore/x
mk "$run/trace.bin"
td "$run"
[[ $code -eq 2 && -f "$run/trace.bin" ]] && grep -qF 'chore/x' "$t/out" || fail "teardown, no branch ref: exit $code: $(cat "$t/out")"

# A finished run is done, dropped, or closed, with any text after the word. A dropped or closed run
# with no branch has no worktree step. With commits that origin/main lacks, it keeps its worktree and
# its branch, and the file step goes on.
td_state() { # <name> <status> <branch line, or nothing>: a run with a trace.bin of 6 MB
  td_setup "$1"
  mk "$run/trace.bin"
  printf '# Run r\n\n- Status: %s\n%s\n' "$2" "$3" > "$run/run.md"
}
td_state done-text 'done (PR 7, all green)' '- Branch: chore/x'
td "$run"
[[ $code -eq 0 && ! -d "$t/wt" && ! -e "$run/trace.bin" ]] || fail "teardown, done with text: exit $code: $(cat "$t/out")"
td_state dropped-merged 'dropped (no gain)' '- Branch: chore/x'
td "$run"
[[ $code -eq 0 && ! -d "$t/wt" && ! -e "$run/trace.bin" ]] || fail "teardown, dropped with no commit of its own: exit $code: $(cat "$t/out")"
td_state dropped-noref dropped '- Branch: chore/x'
git -C "$t/main" worktree remove "$t/wt" && git -C "$t/main" branch -q -D chore/x
td "$run"
[[ $code -eq 0 && ! -e "$run/trace.bin" ]] || fail "teardown, dropped with no branch ref: exit $code: $(cat "$t/out")"
td_state closed-noline closed ''
td "$run"
[[ $code -eq 0 && -d "$t/wt" && ! -e "$run/trace.bin" ]] || fail "teardown, closed with no branch line: exit $code: $(cat "$t/out")"
td_state done-noline done ''
td "$run"
td_refused 'done with no branch line' 2 'Branch:'
td_state dropped-ahead 'dropped (no gain)' '- Branch: chore/x'
echo y > "$t/wt/y.txt" && git -C "$t/wt" add y.txt && git -C "$t/wt" commit -q -m y
tip="$(git -C "$t/wt" rev-parse HEAD)"
td "$run"
[[ $code -eq 0 && -d "$t/wt" && "$(git -C "$t/main" rev-parse chore/x)" == "$tip" && ! -e "$run/trace.bin" ]] ||
  fail "teardown, dropped with a commit that origin/main lacks: exit $code: $(cat "$t/out")"
grep -qxF "worktree kept: $t/wt (commits of chore/x that origin/main lacks: 1)" "$t/out" || fail "teardown, dropped with a commit: no line: $(cat "$t/out")"
mk "$run/trace.bin"
git -C "$t/main" worktree remove "$t/wt"
td "$run"
[[ $code -eq 0 && "$(git -C "$t/main" rev-parse chore/x)" == "$tip" && ! -e "$run/trace.bin" ]] && grep -qxF 'branch kept: chore/x (commits that origin/main lacks: 1)' "$t/out" ||
  fail "teardown, dropped with a commit and no worktree: exit $code: $(cat "$t/out")"

# A DMG step detaches the run worktree at the tagged commit, so the branch has no worktree and
# git worktree list shows a detached one. The teardown removes it when run.md names its path as a
# whole token and its HEAD is the end of a `range <a>..<b>` or the commit of a `tag <name> on <commit>`
# that run.md records and an ancestor of origin/main. It keeps a detached or an attached worktree that a live holder or waiter
# (with-lock.sh --builders) or an open run names, prints `worktree kept: <path> (<reason>)`, and
# goes on to the file step.
td_detach_setup() { # td_detach_setup <name>: no worktree on chore/x; $base, $landed, and the detached $dmg at $landed
  td_setup "$1"
  git -C "$t/main" worktree remove "$t/wt"
  base="$(git -C "$t/main" rev-parse HEAD)"
  git -C "$t/main" commit -q --allow-empty -m landed
  landed="$(git -C "$t/main" rev-parse HEAD)"
  git -C "$t/main" push -q origin main
  git -C "$t/main" worktree add -q --detach "$t/dmg" "$landed"
  dmg="$(cd "$t/dmg" && pwd -P)"
  mk "$run/trace.bin"
}
td_landed() { # td_landed <landed text>: run.md of a done run with that Landed line
  printf '# Run r\n\n- Status: done\n- Branch: chore/x\n- Landed: %s\n' "$1" > "$run/run.md"
}
td_open_run() { # td_open_run <status line> <text>: a second run folder with that run.md
  mkdir -p "$t/main/.scratchpads/runs/o"
  printf '# Run o\n\n%s\n- Worktree: %s\n' "$1" "$2" > "$t/main/.scratchpads/runs/o/run.md"
}
td_kept() { # td_kept <name> <worktree path> <text in the reason>: the worktree stays and the file step ran
  [[ $code -eq 0 ]] || fail "teardown, $1: exit $code: $(cat "$t/out")"
  grep -F "worktree kept: $2 (" "$t/out" | grep -qF "$3" || fail "teardown, $1: no kept line with [$3]: $(cat "$t/out")"
  [[ -d "$2" ]] && git -C "$t/main" worktree list | grep -qF "$2" || fail "teardown, $1: the worktree is gone"
  [[ ! -e "$run/trace.bin" ]] || fail "teardown, $1: the file step did not run"
  ! grep -q '^worktree removed:' "$t/out" || fail "teardown, $1: a removed line: $(cat "$t/out")"
}

td_detach_setup detached-range
td_landed "PR 7, range ${base:0:9}..${landed:0:9}; the DMG was built in $dmg."
td "$run"
[[ $code -eq 0 ]] || fail "teardown, a detached worktree at the range end: exit $code: $(cat "$t/out")"
grep -qxF "worktree removed: $dmg" "$t/out" || fail "teardown, a detached worktree at the range end: no removed line: $(cat "$t/out")"
[[ ! -d "$dmg" ]] && ! git -C "$t/main" worktree list | grep -qF "$dmg" || fail 'teardown, a detached worktree at the range end: the worktree stays'
[[ ! -e "$run/trace.bin" ]] || fail 'teardown, a detached worktree at the range end: the file step did not run'

td_detach_setup detached-tag
td_landed "PR 7, tag v1.2 on ${landed:0:8}, built in $dmg."
td "$run"
grep -qxF "worktree removed: $dmg" "$t/out" && [[ $code -eq 0 && ! -d "$dmg" ]] || fail "teardown, a detached worktree at the tag commit: exit $code: $(cat "$t/out")"

td_detach_setup detached-other
td_landed "PR 7, range ${base:0:9}..${landed:0:9}; the DMG was built in $dmg."
git -C "$dmg" checkout -q --detach "$base"
td "$run"
td_kept 'a detached worktree at another commit' "$dmg" 'HEAD'

td_detach_setup detached-unlanded
git -C "$dmg" commit -q --allow-empty -m unlanded
unlanded="$(git -C "$dmg" rev-parse HEAD)"
td_landed "PR 7, range ${base:0:9}..${unlanded:0:9}; the DMG was built in $dmg."
td "$run"
td_kept 'run.md records a commit that is not on origin/main' "$dmg" 'not on origin/main'

td_detach_setup detached-near
td_landed "PR 7, range ${base:0:9}..${landed:0:9}; the DMG was built in $dmg-old."
td "$run"
[[ $code -eq 0 && -d "$dmg" && ! -e "$run/trace.bin" ]] && grep -qxF 'worktree removed: none (gone already)' "$t/out" ||
  fail "teardown, a detached worktree that run.md does not name: exit $code: $(cat "$t/out")"
! grep -q 'worktree kept:' "$t/out" || fail "teardown, a detached worktree that run.md does not name: a kept line: $(cat "$t/out")"

td_detach_setup detached-open
td_landed "PR 7, range ${base:0:9}..${landed:0:9}; the DMG was built in $dmg."
td_open_run '- Status: open' "$dmg"
td "$run"
td_kept 'a done run and an open run name the same path' "$dmg" 'open run'
td_detach_setup detached-open-waits
td_landed "PR 7, range ${base:0:9}..${landed:0:9}; the DMG was built in $dmg."
td_open_run '- Status: open (waits)' "$dmg."
td "$run"
td_kept 'an open run with a waits line, the path before a period' "$dmg" 'open run'
td_detach_setup detached-open-slash
td_landed "PR 7, range ${base:0:9}..${landed:0:9}; the DMG was built in $dmg."
td_open_run '- Status: open' "$dmg/"
td "$run"
td_kept 'an open run names the path with a trailing slash' "$dmg" 'open run'
td_detach_setup detached-open-home
td_landed "PR 7, range ${base:0:9}..${landed:0:9}; the DMG was built in $dmg."
td_open_run '- Status: open' "~/${dmg##*/}"
HOME="${dmg%/*}" td "$run"
td_kept 'an open run names the path from ~' "$dmg" 'open run'
td_detach_setup detached-slash
td_landed "PR 7, range ${base:0:9}..${landed:0:9}; the DMG was built in $dmg/."
td "$run"
grep -qxF "worktree removed: $dmg" "$t/out" && [[ $code -eq 0 && ! -d "$dmg" ]] || fail "teardown, run.md names its detached worktree with a trailing slash: exit $code: $(cat "$t/out")"

td_detach_setup attached-open
git -C "$t/main" worktree add -q "$t/wt" chore/x
wtp="$(cd "$t/wt" && pwd -P)"
td_landed "PR 7, range ${base:0:9}..${landed:0:9}."
td_open_run '- Status: open' "$wtp"
td "$run"
td_kept 'an attached worktree that an open run names' "$wtp" 'open run'

# A live holder or waiter: the stub with-lock.sh next to a copy of the script lists the tree.
td_detach_setup detached-live
td_landed "PR 7, range ${base:0:9}..${landed:0:9}; the DMG was built in $dmg."
cp "$here/teardown-run.sh" "$t/main/scripts/teardown-run.sh"
printf '#!/bin/bash\necho "$WITH_LOCK_BUILDERS_MIN $*" >> "%s/builders.calls"\necho "%s"\n' "$t" "$dmg" > "$t/main/scripts/with-lock.sh"
chmod +x "$t/main/scripts/with-lock.sh"
td_script="$t/main/scripts/teardown-run.sh" td "$run"
td_kept 'a detached worktree that a live holder has' "$dmg" 'builds'
[[ "$(cat "$t/builders.calls")" == '0 --builders' ]] || fail "teardown, a live holder: calls [$(cat "$t/builders.calls")]"

td_detach_setup detached-two
git -C "$t/main" worktree add -q --detach "$t/dmg2" "$landed"
dmg2="$(cd "$t/dmg2" && pwd -P)"
td_landed "PR 7, range ${base:0:9}..${landed:0:9}; the DMGs were built in $dmg and $dmg2."
td "$run"
[[ $code -eq 2 && -d "$dmg" && -d "$dmg2" && -f "$run/trace.bin" ]] && grep -qF "$dmg" "$t/out" && grep -qF "$dmg2" "$t/out" ||
  fail "teardown, two named detached worktrees at the landed commit: exit $code: $(cat "$t/out")"

# The file rules. Each branch has an input on each side of it.
# Only build output (*.app, .build/, *.dmg) is deleted: any other candidate, an unnamed raw audio
# file of 5 MB (.f32, .opus) included, moves to the trash.
td_setup files
today="$(date +%F)"
trash="$t/main/.scratchpads/trash/$today/r"
printf '# Run r\n\n- Status: done\n- Branch: chore/x\n\nKept: named.wav, kept/K.dirigible, eval/Dirigible.app, named-dir/.\n' > "$run/run.md"
for f in decisions.tsv analysis.md plan.md review-plan-1.md pr.md; do yes x | head -c 6291456 > "$run/$f"; done
mk "$run/logs/big.wav"
mk "$run/verify/copy/pkg.bin"; mk "$run/probes/p1/out.bin"; mk "$run/trace.bin"
mk "$run/Dirigible.app/bin"; mk "$run/eval/Dirigible.app/bin"; mk "$run/a.dmg"; mk "$run/.build/x/o.bin"
mk "$run/take.wav"; mk "$run/take.caf"; mk "$run/take.pcm"; mk "$run/small.wav" 1; mk "$run/screen.mov" 1; mk "$run/verify/live-1/long.wav"
mkdir -p "$run/shots/Ep.dirigible/Clips"
printf '<s>Clips/a.wav</s>\n' > "$run/shots/Ep.dirigible/session.xml"
mk "$run/shots/Ep.dirigible/Clips/a.wav" 1; mk "$run/shots/Ep.dirigible/Clips/b.wav" 1
mk "$run/voice.f32" 5; mk "$run/take.opus" 5; mk "$run/named.wav"; mk "$run/set/clip.wav"; printf 'clip.wav\n' > "$run/set/manifest.tsv"
mk "$run/took/b.wav" 1; printf '<s>Clips/b.wav</s>\n' > "$run/took/session.xml"
mk "$run/kept/K.dirigible/session.xml" 1
mk "$run/named-dir/big.bin"; mk "$run/named-dir/t.wav" 1; mk "$run/small.bin" 1
mkdir -p "$t/main/.scratchpads/corpus" && mk "$t/main/.scratchpads/corpus/c.wav" 1
ln -s "$t/main/.scratchpads/corpus/c.wav" "$run/link.wav"
td "$run"
[[ $code -eq 0 ]] || fail "teardown, files: exit $code: $(cat "$t/out")"
for gone in verify/copy/pkg.bin probes/p1/out.bin trace.bin voice.f32 take.opus Dirigible.app eval/Dirigible.app a.dmg .build take.wav take.caf take.pcm small.wav screen.mov verify/live-1/long.wav shots/Ep.dirigible; do
  [[ ! -e "$run/$gone" ]] || fail "teardown, files: $gone stays"
done
for deleted in Dirigible.app eval/Dirigible.app a.dmg .build; do
  [[ ! -e "$trash/$deleted" ]] || fail "teardown, files: $deleted is in the trash, not deleted"
done
for moved in verify/copy/pkg.bin probes/p1/out.bin trace.bin voice.f32 take.opus take.wav take.caf take.pcm small.wav screen.mov verify/live-1/long.wav shots/Ep.dirigible/session.xml shots/Ep.dirigible/Clips/a.wav shots/Ep.dirigible/Clips/b.wav; do
  [[ -f "$trash/$moved" ]] || fail "teardown, files: $moved is not in the trash"
  grep -qF "$moved" "$t/out" || [[ "$moved" == shots/Ep.dirigible/* ]] || fail "teardown, files: the output names no moved path $moved"
done
for kept in run.md decisions.tsv analysis.md plan.md review-plan-1.md pr.md logs/big.wav named.wav set/clip.wav took/b.wav kept/K.dirigible/session.xml named-dir/big.bin named-dir/t.wav small.bin; do
  [[ -f "$run/$kept" ]] || fail "teardown, files: $kept is gone"
done
[[ -L "$run/link.wav" && -f "$t/main/.scratchpads/corpus/c.wav" ]] || fail 'teardown, files: the link or its target is gone'
grep -qE '^moved: 12 items, ' "$t/out" && grep -qE '^deleted: 4 items, ' "$t/out" || fail "teardown, files: wrong counts: $(cat "$t/out")"
# A second teardown with the same run name and file name: the name gets -2, the first file stays.
echo second > "$run/take.wav"
td "$run"
[[ $code -eq 0 && "$(wc -c < "$trash/take.wav" | tr -d ' ')" == 6291456 && "$(cat "$trash/take-2.wav")" == second ]] ||
  fail "teardown, a second take.wav: exit $code: $(cat "$t/out")"
# A module cache of a compiler is build output, named or not, also outside probes/. Its .pcm files are
# no audio, and a .pcm file outside it is.
td_setup caches
printf '# Run r\n\n- Status: done\n- Branch: chore/x\n\nSee probes/p1/module-cache.\n' > "$run/run.md"
mk "$run/probes/p1/module-cache/A/Swift-1.pcm" 1; mk "$run/work/ModuleCache/B.pcm" 1; mk "$run/work/ModuleCache.noindex/C.pcm" 1
mk "$run/work/voice.pcm" 1
td "$run"
[[ $code -eq 0 ]] || fail "teardown, module caches: exit $code: $(cat "$t/out")"
for deleted in probes/p1/module-cache work/ModuleCache work/ModuleCache.noindex; do
  [[ ! -e "$run/$deleted" && ! -e "$t/main/.scratchpads/trash/$today/r/$deleted" ]] || fail "teardown, module caches: $deleted is not deleted"
  grep -qxF "deleted: $deleted" "$t/out" || fail "teardown, module caches: no line for $deleted: $(cat "$t/out")"
done
[[ ! -e "$run/work/voice.pcm" && -f "$t/main/.scratchpads/trash/$today/r/work/voice.pcm" ]] || fail 'teardown, module caches: voice.pcm is not in the trash'
# A package with a take that the app recorded stays, also when no text names it. A package with only
# renders goes.
td_setup takes
for f in A.dirigible/Clips/take1-1-1.wav probes/B.dirigible/Capture/take12-2-1.caf C.dirigible/Backups/D.dirigible/Clips/take1-1-1.wav; do mk "$run/$f" 1; done
mk "$run/R.dirigible/Clips/take1-1-1 RB.wav" 1; mk "$run/S.dirigible/take1-1-1.wav" 1
td "$run"
[[ $code -eq 0 ]] || fail "teardown, takes: exit $code: $(cat "$t/out")"
for kept in A.dirigible/Clips/take1-1-1.wav probes/B.dirigible/Capture/take12-2-1.caf C.dirigible/Backups/D.dirigible/Clips/take1-1-1.wav; do
  [[ -f "$run/$kept" ]] || fail "teardown, takes: $kept went"
  grep -qF "stays: ${kept%%.dirigible/*}.dirigible (" "$t/out" || fail "teardown, takes: no line for $kept: $(cat "$t/out")"
done
for gone in R.dirigible S.dirigible; do
  [[ ! -e "$run/$gone" && -d "$t/main/.scratchpads/trash/$today/r/$gone" ]] || fail "teardown, takes: $gone is not in the trash"
done
# TEARDOWN_MIN_MB moves the size line.
td_setup minmb
mk "$run/two.bin" 2
(cd "$t/main" && TEARDOWN_MIN_MB=1 "$here/teardown-run.sh" "$run") > "$t/out" 2>&1
[[ ! -e "$run/two.bin" && -f "$t/main/.scratchpads/trash/$today/r/two.bin" ]] || fail 'teardown, TEARDOWN_MIN_MB=1: a 2 MB file stays or is not in the trash'

# The name check reads the text files once: the named items of a big run folder stay, the run takes
# seconds, and the grep calls of the script do not grow with the candidates. td_names <name> <count>:
# <count> files in probes/copy/sub/ and a notes.md of 40000 lines (3.5 MB) that names the even-numbered
# ones, each on many lines, so the output of a grep for one name is over a pipe buffer. The optional
# third argument is the printf form of the file names; notes.md names the files in the same form.
td_names() {
  local i form="${3:-take-%03d.bin}"
  td_setup "$1"
  mkdir -p "$run/probes/copy/sub"
  for ((i = 1; i <= $2; i++)); do printf x > "$run/probes/copy/sub/$(printf "$form" "$i")"; done
  awk -v n="$2" -v f="$form" 'BEGIN { for (k = 0; k < 40000; k++) printf "line %d names " f " and then some more words of the notes here, text text\n", k, (k % (n / 2)) * 2 + 2 }' > "$run/notes.md"
  mkdir -p "$t/shim"
  printf '#!/bin/bash\necho x >> "%s/grep.calls"\nexec %s "$@"\n' "$t" "$(command -v grep)" > "$t/shim/grep"
  chmod +x "$t/shim/grep"
}
td_names names20 20
PATH="$t/shim:$PATH" td "$run"
[[ $code -eq 0 ]] || fail "teardown, 20 candidates: exit $code: $(cat "$t/out")"
calls20="$(wc -l < "$t/grep.calls" | tr -d ' ')"
td_names names200 200
start=$SECONDS
PATH="$t/shim:$PATH" td "$run"
took=$((SECONDS - start))
[[ $code -eq 0 ]] || fail "teardown, 200 candidates: exit $code: $(cat "$t/out")"
[[ $took -lt 20 ]] || fail "teardown, 200 candidates and a 3.5 MB notes.md: $took s, want under 20 s"
named_moved=0 other_stay=0
for ((i = 1; i <= 200; i++)); do
  name="$(printf 'take-%03d.bin' "$i")"
  if ((i % 2 == 0)); then
    [[ -f "$run/probes/copy/sub/$name" ]] || named_moved=$((named_moved + 1))
  else
    [[ ! -e "$run/probes/copy/sub/$name" && -f "$t/main/.scratchpads/trash/$(date +%F)/r/probes/copy/sub/$name" ]] || other_stay=$((other_stay + 1))
  fi
done
[[ $named_moved -eq 0 ]] || fail "teardown, 200 candidates: $named_moved of the 100 named files moved to the trash"
[[ $other_stay -eq 0 ]] || fail "teardown, 200 candidates: $other_stay of the 100 other files did not move to the trash"
[[ "$(wc -l < "$t/grep.calls" | tr -d ' ')" == "$calls20" ]] || fail "teardown: $calls20 grep calls with 20 candidates, $(wc -l < "$t/grep.calls" | tr -d ' ') with 200"
# A name with a + (a byte outside the letters, digits, and _ . / -) gets the same one-pass check. The
# old check read the whole text again for each such name: about 100 CPU s for 400 of them. ulimit -t
# bounds the CPU time of each process, so a load of the machine does not move the limit.
td_names plus400 400 'take+%03d.bin'
(cd "$t/main" && ulimit -t 15 && "$here/teardown-run.sh" "$run") > "$t/out" 2>&1
code=$?
[[ $code -eq 0 ]] || fail "teardown, 400 candidates with + in the name: exit $code: $(tail -n 3 "$t/out")"
named_moved=0 other_stay=0
for ((i = 1; i <= 400; i++)); do
  name="$(printf 'take+%03d.bin' "$i")"
  if ((i % 2 == 0)); then
    [[ -f "$run/probes/copy/sub/$name" ]] || named_moved=$((named_moved + 1))
  else
    [[ ! -e "$run/probes/copy/sub/$name" && -f "$t/main/.scratchpads/trash/$(date +%F)/r/probes/copy/sub/$name" ]] || other_stay=$((other_stay + 1))
  fi
done
[[ $named_moved -eq 0 ]] || fail "teardown, 400 candidates with + in the name: $named_moved of the 200 named files moved to the trash"
[[ $other_stay -eq 0 ]] || fail "teardown, 400 candidates with + in the name: $other_stay of the 200 other files did not move to the trash"
# The Named rule for names with other bytes. A file in probes/ itself has no folder that the text
# could name in its place. Each file has a near text that does not name it.
td_setup namebytes
mkdir -p "$run/probes/x"
for f in x/Marks+Ripple.swift x/Gesture+Marquee.swift p:q-r.bin 'a b.bin'; do printf x > "$run/probes/$f"; done
printf '# Run r\n\n- Status: done\n- Branch: chore/x\n\nsee Marks+Ripple.swift and Gesture+Marquee.swiftx and xGesture+Marquee.swift here, and probes/p:q-r.bin and (probes/a b.bin).\n' > "$run/run.md"
td "$run"
[[ $code -eq 0 ]] || fail "teardown, names with + : - and a space: exit $code: $(cat "$t/out")"
for kept in probes/x/Marks+Ripple.swift probes/p:q-r.bin 'probes/a b.bin'; do
  [[ -f "$run/$kept" ]] || fail "teardown, a named file with + : - or a space: $kept moved to the trash"
done
[[ ! -e "$run/probes/x/Gesture+Marquee.swift" && -f "$t/main/.scratchpads/trash/$(date +%F)/r/probes/x/Gesture+Marquee.swift" ]] ||
  fail 'teardown, Gesture+Marquee.swift with only .swiftx and xGesture in the text: it stays'
# A name with a two-byte letter: the byte split of the token check keeps the file that the text
# names as a whole token, and moves the file whose text has a letter before the name.
td_setup utf8names
grab="grabaci$(printf '\xc3\xb3')n"
mkdir -p "$run/probes"
printf x > "$run/probes/$grab-1.f32"; printf x > "$run/probes/$grab-2.f32"
printf '# Run r\n\n- Status: done\n- Branch: chore/x\n\nsee %s-1.f32 and x%s-2.f32 here.\n' "$grab" "$grab" > "$run/run.md"
td "$run"
[[ $code -eq 0 ]] || fail "teardown, names with a two-byte letter: exit $code: $(cat "$t/out")"
[[ -f "$run/probes/$grab-1.f32" ]] || fail 'teardown, a named file with a two-byte letter moved to the trash'
[[ ! -e "$run/probes/$grab-2.f32" && -f "$t/main/.scratchpads/trash/$(date +%F)/r/probes/$grab-2.f32" ]] ||
  fail 'teardown, a file with a two-byte letter and a letter before its name in the text: it stays'
# The extension rule is not case-sensitive, the *.app and .build rules are: a Foo.App folder and a
# .Build folder are walked, not deleted, and C.WAV is audio.
td_setup nocase
mk "$run/probes/Foo.App/a.wav" 1; mk "$run/probes/.Build/b.wav" 1; mk "$run/probes/C.WAV" 1
td "$run"
[[ $code -eq 0 ]] || fail "teardown, Foo.App, .Build, C.WAV: exit $code: $(cat "$t/out")"
for moved in probes/Foo.App/a.wav probes/.Build/b.wav probes/C.WAV; do
  [[ ! -e "$run/$moved" && -f "$t/main/.scratchpads/trash/$today/r/$moved" ]] || fail "teardown, $moved is not in the trash"
done
[[ -d "$run/probes/Foo.App" && -d "$run/probes/.Build" ]] || fail 'teardown: a Foo.App or .Build folder was deleted'
grep -qE '^moved: 3 items, ' "$t/out" && grep -qE '^deleted: 0 items, 0 KiB$' "$t/out" || fail "teardown, Foo.App, .Build, C.WAV: wrong counts: $(cat "$t/out")"

# The sweep deletes the date folders of the trash that are more than 14 days old, with their
# read-only folders, and keeps the others. A file that also has a link elsewhere keeps its mode. Each teardown runs it, then old-runs.sh, and a failure of one fails no teardown.
td_sweep_setup() { # <name>: the trash folders, and a run folder q that ended 40 days ago
  td_setup "$1"
  trash_root="$t/main/.scratchpads/trash"
  mkdir -p "$trash_root/$(ago 15)/r" "$trash_root/$(ago 14)/r" "$trash_root/notes" "$t/main/.scratchpads/runs/q"
  mkdir "$trash_root/$(ago 15)/r/read-only"
  echo x > "$trash_root/$(ago 15)/r/f"
  echo x > "$t/linked" && chmod 444 "$t/linked" && ln "$t/linked" "$trash_root/$(ago 15)/r/read-only/f"
  chmod 555 "$trash_root/$(ago 15)/r/read-only"
  printf -- '- Status: done\n' > "$t/main/.scratchpads/runs/q/run.md"
  printf 'time\n%sT10:00\n' "$(ago 40)" > "$t/main/.scratchpads/runs/q/decisions.tsv"
}
td_swept() { # <name>: only the folder of 15 days ago is gone
  [[ $code -eq 0 && ! -e "$trash_root/$(ago 15)" && -d "$trash_root/$(ago 14)" && -d "$trash_root/notes" ]] || fail "teardown, $1: exit $code: $(cat "$t/out")"
  [[ "$(stat -f %Lp "$t/linked")" == 444 ]] || fail "teardown, $1: the mode of a file outside the trash changed"
  grep -qF "sweep: $(ago 15)" "$t/out" || fail "teardown, $1: no sweep line: $(cat "$t/out")"
}
td_sweep_setup sweep
td --sweep-trash
td_swept --sweep-trash
grep -qE '^free before: [0-9]+ KiB$' "$t/out" && grep -qE '^free after: [0-9]+ KiB$' "$t/out" || fail "teardown, --sweep-trash: wrong output: $(cat "$t/out")"
[[ -d "$t/main/.scratchpads/runs/q" ]] || fail 'teardown, --sweep-trash: an old run went'
td_sweep_setup last-steps
td "$run"
td_swept 'the sweep'
[[ ! -e "$t/main/.scratchpads/runs/q" && -f "$trash_root/$today/q/run.md" && -f "$run/run.md" ]] || fail "teardown, the old run: $(cat "$t/out")"
grep -qF "old run: q -> trash/$today/q" "$t/out" || fail "teardown, the old run: no line: $(cat "$t/out")"
# The last step can move the run of the teardown itself.
td_sweep_setup own-run
cp "$t/main/.scratchpads/runs/q/decisions.tsv" "$run"
td "$run"
[[ $code -eq 0 && ! -e "$run" ]] && grep -qE '^free after: [0-9]+ KiB$' "$t/out" || fail "teardown, a run that goes itself: exit $code: $(cat "$t/out")"
# A sweep that fails, then an old-runs.sh that fails.
td_sweep_setup sweep-fails
chflags uchg "$trash_root/$(ago 15)/r/f"
td "$run"
chflags nouchg "$trash_root/$(ago 15)/r/f"
[[ $code -eq 0 && ! -d "$t/wt" ]] && grep -q '^teardown-run: the trash sweep failed' "$t/out" || fail "teardown, a sweep that fails: exit $code: $(cat "$t/out")"
[[ ! -e "$t/main/.scratchpads/runs/q" ]] || fail 'teardown, a sweep that fails: old-runs.sh did not run'
td_sweep_setup old-runs-fails
cp "$here/teardown-run.sh" "$here/with-lock.sh" "$here/lock-words.sh" "$t/main/scripts/"
printf '#!/bin/bash\nexit 1\n' > "$t/main/scripts/old-runs.sh"
chmod +x "$t/main/scripts/old-runs.sh"
td_script="$t/main/scripts/teardown-run.sh" td "$run"
[[ $code -eq 0 && ! -d "$t/wt" ]] && grep -q '^teardown-run: old-runs.sh failed' "$t/out" || fail "teardown, an old-runs.sh that fails: exit $code: $(cat "$t/out")"

[[ $failures -eq 0 ]] && echo "teardown tests: all passed"
exit $((failures > 0))
