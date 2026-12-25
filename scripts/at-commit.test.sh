#!/bin/bash
# Check that scripts/at-commit.sh runs a lock-free command in a detached tree at a commit, in a
# call folder of its own. Cases (C1): the two verbs `hooks` and `check` run through stub
# scripts/with-lock.sh and scripts/check-changed.sh files at the ref; a named file has the bytes of
# the caller tree and each other file has its bytes at the ref; the call from a subfolder; the exit
# status of the command and the hand-back line at exit 75; TERM, INT, and HUP to the script alone end
# the whole process group of the command and remove the call folder; the caller tree does not
# change; the sweep removes the folder of a dead call and keeps the folder of a live call, also
# after a KILL of its script; two calls at one ref; the variables of the caller that the commands do
# not see; the targets of a check; the file mode; a folder or a symlink in the tree at the ref.
# Cases (C2): each refusal exits 2 with one stderr line that names its reason, makes no call folder
# and no worktree, and leaves a held call as it is.
# A wait is a poll with the limit $poll, so a regression fails its case and never hangs the test.
# Run by `make test-hooks`.
set -uo pipefail
script="$(cd "$(dirname "$0")" && pwd)/at-commit.sh"
failures=0
tmp="$(mktemp -d)" || exit 1
tmp="$(cd "$tmp" && pwd -P)" || exit 1
pids=()
# A held fixture that a failed case leaves is still a process: stop it.
cleanup() {
  local p
  for p in ${pids[@]+"${pids[@]}"}; do kill -KILL -- "$p" 2> /dev/null; done
  rm -rf "$tmp"
}
trap cleanup EXIT
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE BASE FILTER SINCE MAKEFLAGS MFLAGS DIRIGIBLE_PUSH_CHECK DIRIGIBLE_HOOKS_ALL CHECK_STAMP CHECK_PARTIAL STUB_CAT STUB_HOLD STUB_EXIT STUB_TARGETS STUB_NO_TARGETS STUB_CC_EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_CEILING_DIRECTORIES="$tmp"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }
is() { [[ "$2" == "$3" ]] || fail "$1: [$2], want [$3]"; }
has() { grep -qxF -- "$3" <<< "$2" || fail "$1: no line [$3] in [$2]"; }
lacks() { ! grep -qF -- "$3" <<< "$2" || fail "$1: found [$3] in [$2]"; }
poll=600
# The held fixture ends by itself after 30 s, so a wait for its end is shorter.
endpoll=150
# until_true <limit in tenths of a second> <command...>: 0 when the command passes in the limit.
until_true() {
  local n="$1"
  shift
  while ((n-- > 0)); do "$@" && return 0; sleep 0.1; done
  return 1
}
# A process that ended and that nobody has waited for is a zombie: it is no live process.
alive() {
  local s
  s="$(ps -o stat= -p "$1" 2> /dev/null)"
  [[ -n "$s" && "$s" != Z* ]]
}
dead() { ! alive "$1"; }

echo outside > "$tmp/outside.txt"
# mkrepo <dir>: a repo with commits A and B (the globals $A and $B). At A: f.txt is a, g.txt is ga, a
# folder f2, a symlink f3 to a file outside the repo, a file blob, t.test.sh, run.sh (mode 0644), and
# the stubs. The stub scripts/with-lock.sh prints what it gets and the held fixture runs when
# STUB_HOLD names a folder: child.sh has no exec, starts grand.sh, and writes both pids and a marker.
mkrepo() {
  local r="$1"
  git init -q "$r"
  (
    cd "$r" || exit 1
    mkdir scripts f2
    echo a > f.txt
    echo ga > g.txt
    echo x > f2/x.txt
    echo blobdata > blob
    ln -s "$tmp/outside.txt" f3
    printf '#!/bin/bash\n:\n' > t.test.sh
    printf '#!/bin/bash\n:\n' > run.sh
    cat > scripts/with-lock.sh << 'EOF'
#!/bin/bash
echo "with-lock: $*"
for v in BASE FILTER SINCE MAKEFLAGS MFLAGS DIRIGIBLE_PUSH_CHECK DIRIGIBLE_HOOKS_ALL CHECK_STAMP CHECK_PARTIAL GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE; do echo "var $v=[${!v-}]"; done
for f in ${STUB_CAT:-f.txt g.txt}; do echo "cat $f: $(cat "$f")"; done
echo "head $(git rev-parse HEAD)"
if [[ -x run.sh ]]; then echo "run.sh executable"; else echo "run.sh not executable"; fi
[[ -z ${STUB_HOLD:-} ]] || bash child.sh "$STUB_HOLD"
exit "${STUB_EXIT:-0}"
EOF
    cat > scripts/check-changed.sh << 'EOF'
#!/bin/bash
echo "check-changed SINCE=[${SINCE-}]"
[[ -n "${STUB_NO_TARGETS:-}" ]] || echo "targets: ${STUB_TARGETS-check-docs}"
exit "${STUB_CC_EXIT:-0}"
EOF
    cat > child.sh << 'EOF'
#!/bin/bash
bash grand.sh &
echo $! > "$1/grand.pid"
echo $$ > "$1/child.pid"
: > "$1/marker"
wait
EOF
    printf 'exec sleep 30\n' > grand.sh
    chmod +x scripts/with-lock.sh scripts/check-changed.sh
    git add -A
    git commit -q -m A
    echo b > f.txt
    echo gb > g.txt
    git commit -q -am B
  ) || return 1
  A="$(git -C "$r" rev-parse HEAD~1)" B="$(git -C "$r" rev-parse HEAD)"
}

# ac <args...>: runs at-commit.sh in $cwd (else the repo $rd) with TMPDIR $t. Sets rc, out, and err.
rc=0 out="" err=""
ac() {
  out="$(cd "${cwd:-$rd}" && TMPDIR="$t" "$script" "$@" 2> "$tmp/err")"
  rc=$?
  err="$(cat "$tmp/err")"
}
folders() { ls -1 "$1/dirigible-at-commit" 2> /dev/null; }
wt_count() { git -C "$rd" worktree list | wc -l | tr -d ' '; }
# No call folder and no extra worktree stays.
clean() {
  is "$1: call folder" "$(folders "$t")" ''
  is "$1: worktrees" "$(wt_count)" 1
}

# start_held <name> <args after the ref...>: starts a held call at $A in the background, with the
# signals at their defaults (a call that a non-interactive shell starts with & has INT ignored).
# It sets hpid, hh (the fixture folder), ht (its TMPDIR), hchild, and hgrand. Returns 1 when the
# fixture did not start.
hpid="" hh="" ht="" hchild="" hgrand=""
held_ready() { [[ -e "$hh/marker" ]] || dead "$hpid"; }
start_held() {
  local n="$1"
  shift
  hh="$tmp/hold-$n" ht="$tmp/t-$n"
  mkdir -p "$hh" "$ht"
  (
    cd "$rd" && export TMPDIR="$ht" STUB_HOLD="$hh" &&
      exec perl -e '$SIG{HUP} = $SIG{INT} = $SIG{TERM} = "DEFAULT"; exec @ARGV' "$script" "$A" "$@" > "$hh/out" 2> "$hh/err"
  ) &
  hpid=$!
  pids+=("$hpid")
  until_true "$poll" held_ready
  [[ -e "$hh/marker" ]] || { fail "held fixture of case $n did not start: $(cat "$hh/err" 2> /dev/null)"; return 1; }
  hchild="$(cat "$hh/child.pid")" hgrand="$(cat "$hh/grand.pid")"
  pids+=("$hchild" "$hgrand")
}
# end_held: stops a held call that lives (TERM to its script) and waits for it.
end_held() {
  kill -TERM "$hpid" 2> /dev/null
  wait "$hpid" 2> /dev/null
}

mkrepo "$tmp/r" || { fail 'the fixture repo'; exit 1; }
rd="$tmp/r"
A1="$A" B1="$B"
cd "$rd" || exit 1
echo w > f.txt
mkdir d
echo ee > d/e.txt
echo aa > a..b.txt
ln -s f.txt link.txt
ln -s d dl
rm blob
mkdir blob
echo bx > blob/x.txt

# C1 (a): a named file has the bytes of the caller tree, and each other file has its bytes at A.
t="$tmp/t-a"
mkdir -p "$t"
ac "$A" f.txt -- hooks t.test.sh
is 'C1 a: exit' "$rc" 0
has 'C1 a: command' "$out" 'with-lock: make test-hooks HOOK_TESTS=t.test.sh'
has 'C1 a: named file' "$out" 'cat f.txt: w'
has 'C1 a: other file' "$out" 'cat g.txt: ga'
has 'C1 a: commit' "$out" "head $A"
has 'C1 a: mode' "$out" 'run.sh not executable'
is 'C1 a: stderr' "$err" ''
clean 'C1 a'
# Two hook paths join with a comma.
cp t.test.sh x.test.sh
ac "$A" x.test.sh -- hooks t.test.sh x.test.sh
has 'C1 a: two hook paths' "$out" 'with-lock: make test-hooks HOOK_TESTS=t.test.sh,x.test.sh'
rm -f x.test.sh

# C1 (b): a check with no file runs the stub check-changed.sh with the since commit, then the recipe.
t="$tmp/t-b"
mkdir -p "$t"
ac "$A" -- check "$B"
is 'C1 b: exit' "$rc" 0
has 'C1 b: stub check-changed.sh gets SINCE' "$out" "check-changed SINCE=[$B]"
has 'C1 b: command' "$out" "with-lock: make check-changed SINCE=$B"
has 'C1 b: file at the ref' "$out" 'cat f.txt: a'
clean 'C1 b'

# C1 (c): two named files, the nested one into a folder that the ref lacks.
t="$tmp/t-c"
mkdir -p "$t"
STUB_CAT='f.txt d/e.txt' ac "$A" f.txt d/e.txt -- hooks t.test.sh
is 'C1 c: exit' "$rc" 0
has 'C1 c: first file' "$out" 'cat f.txt: w'
has 'C1 c: nested file' "$out" 'cat d/e.txt: ee'
clean 'C1 c'

# C1 (d): the status of the command, and the hand-back line at exit 75.
t="$tmp/t-d"
mkdir -p "$t"
STUB_EXIT=7 ac "$A" -- hooks t.test.sh
is 'C1 d: exit 7' "$rc" 7
is 'C1 d: no line at exit 7' "$err" ''
STUB_EXIT=75 ac "$A" -- hooks t.test.sh
is 'C1 d: exit 75' "$rc" 75
[[ -n "$err" && "$err" != *$'\n'* && "$err" == *'second exit 75'* && "$err" == *'detached step'* ]] ||
  fail "C1 d: exit 75 stderr [$err], want one line that names the hand-back after a second exit 75"
clean 'C1 d'

# C1 (e): TERM, INT, and HUP to the script alone end the whole group of the command.
signal_case() {
  local name="$1" sig="$2" want="$3"
  start_held "c1e-$name" -- hooks t.test.sh || return
  local folder
  folder="$(folders "$ht")"
  [[ -n "$folder" ]] || fail "C1 e $name: no call folder while the call runs"
  kill "-$sig" "$hpid"
  wait "$hpid"
  is "C1 e $name: exit" "$?" "$want"
  until_true "$endpoll" dead "$hchild" || fail "C1 e $name: the child lives"
  until_true "$endpoll" dead "$hgrand" || fail "C1 e $name: the grandchild lives"
  t="$ht"
  rd="$tmp/r"
  clean "C1 e $name"
}
signal_case term TERM 143
signal_case int INT 130
signal_case hup HUP 129

# C1 (f): the caller tree does not change: the bytes of each file and the status text.
snapshot() {
  (cd "$rd" && git status --porcelain && git rev-parse HEAD && find . -path ./.git -prune -o -type f -exec shasum {} + | sort -k2)
}
t="$tmp/t-f"
mkdir -p "$t"
before="$(snapshot)"
ac "$A" f.txt d/e.txt -- hooks t.test.sh
is 'C1 f: exit' "$rc" 0
is 'C1 f: caller tree' "$(snapshot)" "$before"
ac "$A" -- check "$B"
is 'C1 f: caller tree after a check' "$(snapshot)" "$before"

# C1 (g): the paths are from the top of the caller tree, also from a subfolder.
t="$tmp/t-g"
mkdir -p "$t"
cwd="$rd/d" ac "$A" f.txt -- hooks t.test.sh
is 'C1 g: exit' "$rc" 0
has 'C1 g: file from the top' "$out" 'cat f.txt: w'
clean 'C1 g'

# C1 (h): the sweep removes the folder of a dead call and a folder over 60 min with no pid file or an
# empty one, and keeps a new one. Near input: a young folder with an empty pid file (a call that
# writes its pid file now) stays, and so does the folder of a call that got a KILL while its group lives.
t="$tmp/t-h"
mkdir -p "$t/dirigible-at-commit/dead" "$t/dirigible-at-commit/old" "$t/dirigible-at-commit/new" "$t/dirigible-at-commit/young" "$t/dirigible-at-commit/oldempty" "$t/dirigible-at-commit/live" "$t/dirigible-at-commit/reused"
: > "$t/dirigible-at-commit/young/pid"
: > "$t/dirigible-at-commit/oldempty/pid"
git worktree add -q --detach "$t/dirigible-at-commit/dead/tree" "$A"
sh -c 'exit 0' &
dpid=$!
wait "$dpid"
printf '%s\nThu Jan  1 00:00:00 1970\n%s\n' "$dpid" "$dpid" > "$t/dirigible-at-commit/dead/pid"
touch -t 202001010000 "$t/dirigible-at-commit/old" "$t/dirigible-at-commit/oldempty"
# The pid of this test lives. In live/, its start time matches, so the folder stays at once. In
# reused/, the start time differs (the pid of a dead call that a new process took) and the group is
# dead, so the folder goes.
me_start="$(LC_ALL=C TZ=UTC0 ps -o lstart= -p "$$" | tr -d ' ')"
printf '%s\n%s\n' "$$" "$me_start" > "$t/dirigible-at-commit/live/pid"
printf '%s\nThu Jan  1 00:00:00 1970\n%s\n' "$$" "$dpid" > "$t/dirigible-at-commit/reused/pid"
ac "$A" -- hooks t.test.sh
is 'C1 h: exit' "$rc" 0
is 'C1 h: folders after the sweep (a live pid with its start time and a young folder with an empty pid file stay)' "$(folders "$t")" $'live\nnew\nyoung'
is 'C1 h: the stale tree' "$(wt_count)" 1
t="$tmp/t-h2"
mkdir -p "$t"
if start_held c1h -- hooks t.test.sh; then
  folder="$ht/dirigible-at-commit/$(folders "$ht")"
  group="$(sed -n 3p "$folder/pid")"
  kill -KILL "$hpid"
  { wait "$hpid"; } 2> /dev/null
  t="$ht"
  ac "$A" -- hooks t.test.sh
  is 'C1 h: exit after a KILL of the other call' "$rc" 0
  [[ -d "$folder/tree" ]] || fail 'C1 h: the folder of a call with a live group is gone'
  alive "$hgrand" || fail 'C1 h: the grandchild of the killed call does not live'
  kill -TERM -- "-$group" 2> /dev/null
  until_true "$endpoll" dead "$hgrand" || fail 'C1 h: the group of the killed call lives'
  ac "$A" -- hooks t.test.sh
  is 'C1 h: folders after the group ended' "$(folders "$t")" ''
  is 'C1 h: worktrees after the group ended' "$(wt_count)" 1
fi

# C1 (i): a second call at one ref runs while a held call runs, and the held call keeps everything.
t="$tmp/t-i"
mkdir -p "$t"
if start_held c1i -- hooks t.test.sh; then
  t="$ht"
  folder="$(folders "$t")"
  ac "$A" f.txt -- hooks t.test.sh
  is 'C1 i: exit' "$rc" 0
  has 'C1 i: file' "$out" 'cat f.txt: w'
  is 'C1 i: folder of the held call' "$(folders "$t")" "$folder"
  [[ -d "$t/dirigible-at-commit/$folder/tree" ]] || fail 'C1 i: the tree of the held call is gone'
  is 'C1 i: worktrees' "$(wt_count)" 2
  alive "$hchild" && alive "$hgrand" || fail 'C1 i: the held processes do not live'
  end_held
fi

# C1 (j): the variables of the caller that no command may read, the three git location variables
# included: they would point check-changed.sh at the caller tree. Near input: SINCE of a check.
t="$tmp/t-j"
mkdir -p "$t"
BASE=origin/main FILTER=x SINCE=x MAKEFLAGS=x MFLAGS=x DIRIGIBLE_PUSH_CHECK=1 DIRIGIBLE_HOOKS_ALL=1 CHECK_STAMP=ignore CHECK_PARTIAL=ignore \
  GIT_DIR="$rd/.git" GIT_WORK_TREE="$rd" GIT_INDEX_FILE="$rd/.git/index" ac "$A" -- hooks t.test.sh
is 'C1 j: exit' "$rc" 0
for v in BASE FILTER SINCE MAKEFLAGS MFLAGS DIRIGIBLE_PUSH_CHECK DIRIGIBLE_HOOKS_ALL CHECK_STAMP CHECK_PARTIAL GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE; do
  has "C1 j: $v of a hooks call" "$out" "var $v=[]"
done
BASE=origin/main FILTER=x SINCE=x MAKEFLAGS=x MFLAGS=x DIRIGIBLE_PUSH_CHECK=1 DIRIGIBLE_HOOKS_ALL=1 CHECK_STAMP=ignore CHECK_PARTIAL=ignore \
  GIT_DIR="$rd/.git" GIT_WORK_TREE="$rd" GIT_INDEX_FILE="$rd/.git/index" ac "$A" -- check "$B"
is 'C1 j: exit of a check' "$rc" 0
has 'C1 j: SINCE of a check' "$out" "var SINCE=[$B]"
for v in BASE FILTER MAKEFLAGS MFLAGS DIRIGIBLE_PUSH_CHECK DIRIGIBLE_HOOKS_ALL CHECK_STAMP CHECK_PARTIAL GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE; do
  has "C1 j: $v of a check" "$out" "var $v=[]"
done

# C1 (k): the targets of a check. A target outside the lock-free set exits 3 (an argument refusal
# exits 2, a red check 1) and names the target. A check run that prints no targets line exits 3 too.
t="$tmp/t-k"
mkdir -p "$t"
for tg in 'check-docs' 'check-fast HOOK_TESTS=a,b' 'static' 'none'; do
  STUB_TARGETS="$tg" ac "$A" -- check "$B"
  is "C1 k: exit for [$tg]" "$rc" 0
  has "C1 k: the recipe runs for [$tg]" "$out" "with-lock: make check-changed SINCE=$B"
done
for pair in 'test|test' 'check|check' 'check-fast test-app|test-app' 'check test-dmg|check'; do
  tg="${pair%|*}" bad="${pair#*|}"
  STUB_TARGETS="$tg" ac "$A" -- check "$B"
  is "C1 k: exit for [$tg]" "$rc" 3
  [[ -n "$err" && "$err" != *$'\n'* && "$err" == *"'$bad'"* ]] || fail "C1 k: stderr for [$tg] is [$err], want one line that names '$bad'"
  lacks "C1 k: no recipe for [$tg]" "$out" 'with-lock:'
  clean "C1 k [$tg]"
done
STUB_NO_TARGETS=1 ac "$A" -- check "$B"
is 'C1 k: exit for a check run with no targets line' "$rc" 3
[[ -n "$err" && "$err" != *$'\n'* && "$err" == *'no targets line'* ]] || fail "C1 k: stderr for no targets line is [$err], want one line that names it"
lacks 'C1 k: no recipe for a check run with no targets line' "$out" 'with-lock:'
clean 'C1 k: no targets line'
STUB_CC_EXIT=1 ac "$A" -- check "$B"
is 'C1 k: exit of a red check-changed.sh' "$rc" 1
lacks 'C1 k: no recipe after a red check-changed.sh' "$out" 'with-lock:'
clean 'C1 k: a red check-changed.sh'

# C1 (l): a named file keeps its mode.
t="$tmp/t-l"
mkdir -p "$t"
chmod 755 run.sh
STUB_CAT=f.txt ac "$A" run.sh -- hooks t.test.sh
chmod 644 run.sh
is 'C1 l: exit' "$rc" 0
has 'C1 l: mode' "$out" 'run.sh executable'

# C1 (m): a folder or a symlink at the ref gives way to the regular file, and the symlink target stays.
mkrepo "$tmp/r2" || fail 'the second fixture repo'
rd="$tmp/r2"
(cd "$rd" && rm -rf f2 f3 && echo c2 > f2 && echo c3 > f3)
t="$tmp/t-m"
mkdir -p "$t"
STUB_CAT='f2 f3' ac "$A" f2 f3 -- hooks t.test.sh
is 'C1 m: exit' "$rc" 0
has 'C1 m: the folder gave way' "$out" 'cat f2: c2'
has 'C1 m: the symlink gave way' "$out" 'cat f3: c3'
is 'C1 m: the file outside the tree' "$(cat "$tmp/outside.txt")" outside
clean 'C1 m'
rd="$tmp/r" A="$A1" B="$B1"

# C1 (e) near input of C2 (e): a name with two dots in one part is no .. part.
t="$tmp/t-e2"
mkdir -p "$t"
STUB_CAT='a..b.txt' ac "$A" a..b.txt -- hooks t.test.sh
is 'C2 e near input: exit' "$rc" 0
has 'C2 e near input: file' "$out" 'cat a..b.txt: aa'

# C2: each refusal exits 2 with one stderr line, makes no call folder and no worktree, runs no stub.
t="$tmp/t-refuse"
mkdir -p "$t"
refuse() {
  local n="$1" want="$2"
  shift 2
  ac "$@"
  is "C2 $n: exit" "$rc" 2
  is "C2 $n: stdout" "$out" ''
  [[ -n "$err" && "$err" != *$'\n'* && "$err" == *"$want"* ]] || fail "C2 $n: stderr [$err], want one line with [$want]"
  clean "C2 $n"
}
refuse a 'no --' "$A" f.txt
refuse b1 'no verb' "$A" --
refuse b2 "the verb 'make'" "$A" -- make test-hooks HOOK_TESTS=x
refuse b3 "the verb 'scripts/with-lock.sh'" "$A" -- scripts/with-lock.sh make test-hooks HOOK_TESTS=x
refuse b4 "the verb 'scripts/with-lock.sh'" "$A" -- scripts/with-lock.sh make check-changed
refuse b5 "the verb 'sh'" "$A" -- sh -c 'make; true'
refuse b6 "the verb 'env'" "$A" -- env -S 'make x'
refuse b7 "the verb 'scripts/probe.sh'" "$A" -- scripts/probe.sh d x
refuse c1 'no ref' -- hooks t.test.sh
refuse c2 "the ref 'no-such-ref' is not a commit" no-such-ref -- hooks t.test.sh
refuse c3 "is not a commit" 'HEAD^{tree}' -- hooks t.test.sh
refuse c4 'starts with -' -x -- hooks t.test.sh
refuse d1 "'nope.txt' is not a regular file" "$A" nope.txt -- hooks t.test.sh
refuse d2 "'d' is not a regular file" "$A" d -- hooks t.test.sh
refuse d3 "'link.txt' is not a regular file" "$A" link.txt -- hooks t.test.sh
refuse d4 "'dl/e.txt' is not a regular file" "$A" dl/e.txt -- hooks t.test.sh
refuse e1 'is empty' "$A" '' -- hooks t.test.sh
refuse e2 'is absolute' "$A" /etc/hosts -- hooks t.test.sh
refuse e3 'starts with -' "$A" -x -- hooks t.test.sh
refuse e4 'has a .. part' "$A" x/../f.txt -- hooks t.test.sh
refuse e5 'has a .git part' "$A" .git/config -- hooks t.test.sh
refuse e6 'has a .git part' "$A" .GIT/x -- hooks t.test.sh
refuse e7 'has a .git part' "$A" sub/.Git/x -- hooks t.test.sh
refuse e8 'a parent that is not a folder' "$A" blob/x.txt -- hooks t.test.sh
refuse f1 'at least one' "$A" -- hooks
refuse f2 'does not end in .test.sh' "$A" -- hooks t.sh
refuse f3 'neither a named file nor a file at' "$A" -- hooks other.test.sh
refuse f4 'check needs one' "$A" -- check
refuse f5 'check needs one' "$A" -- check "$B" "$B"
refuse f6 "the since-ref 'no-such-ref' is not a commit" "$A" -- check no-such-ref
refuse f7 'starts with -' "$A" -- check -x
refuse f8 'a comma or a space' "$A" -- hooks 'a,t.test.sh'
mkdir "$tmp/nogit"
cwd="$tmp/nogit" refuse g 'not in a git work tree' "$A" f.txt

# C2 (h): a refusal of each kind leaves the folder, the tree, the pid file, and the processes of a held call.
if start_held c2h -- hooks t.test.sh; then
  t="$ht"
  folder="$(folders "$t")"
  pidfile="$t/dirigible-at-commit/$folder/pid"
  lines="$(cat "$pidfile")"
  for kind in a b c d e f; do
    case "$kind" in
      a) ac "$A" f.txt ;;
      b) ac "$A" -- make x ;;
      c) ac -- hooks t.test.sh ;;
      d) ac "$A" nope.txt -- hooks t.test.sh ;;
      e) ac "$A" .git/config -- hooks t.test.sh ;;
      f) ac "$A" -- hooks ;;
    esac
    is "C2 h $kind: exit" "$rc" 2
  done
  is 'C2 h: folder' "$(folders "$t")" "$folder"
  [[ -d "$t/dirigible-at-commit/$folder/tree" ]] || fail 'C2 h: the tree is gone'
  is 'C2 h: pid file' "$(cat "$pidfile")" "$lines"
  alive "$hchild" && alive "$hgrand" || fail 'C2 h: the held processes do not live'
  end_held
fi

[[ $failures -eq 0 ]] && echo 'at-commit.test.sh: all cases pass'
exit $((failures > 0))
