#!/bin/bash
# Check proof-steps.sh in a small git repo with a fake with-lock.sh and a fake test run: each wrong exit, missing
# failure, early stop, and changed tree gives WRONG in the last line and a nonzero exit. Run by `make test-hooks`.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
failures=0
tmp="$(mktemp -d)" || exit 1
tmp="$(cd "$tmp" && pwd -P)" || exit 1
trap 'rm -rf "$tmp"' EXIT
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE MAKEFLAGS MFLAGS FAKE_LOG HOLD
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }

tree="$tmp/tree" run="$tmp/run"
mkdir -p "$tree/scripts" "$run/patches"
cp "$here/proof-steps.sh" "$here/red-log.py" "$tree/scripts/"
printf '#!/bin/bash\nexec "$@"\n' > "$tree/scripts/with-lock.sh"
chmod +x "$tree/scripts/with-lock.sh"
printf 'test-filter:\n\t@echo "bound [$(WAIT_LIMIT)]"; bash fake-tests.sh\n' > "$tree/Makefile"
# The fake run: the tests fit and other. fit fails when core.txt says so. FAKE_LOG replaces the run with a failed one,
# and HOLD names a file: the run goes on when it is gone.
cat > "$tree/fake-tests.sh" <<'EOF'
touch "${HOLD:-/dev/null}"
while [[ -n "${HOLD:-}" && -e "$HOLD" ]]; do sleep 0.1; done
[[ -z "${FAKE_LOG:-}" ]] || { cat "$FAKE_LOG"; exit 1; }
echo '◇ Test run started.'
echo '✔ Test other() passed after 0.1 seconds.'
if grep -q long core.txt; then
  echo '✘ Test fit() recorded an issue at FitTests.swift:20:5: Expectation failed: (length → 9) == 3'
  echo '✘ Test run with 2 tests in 1 suite failed after 0.1 seconds with 1 issue.'
  exit 1
fi
echo '✔ Test fit() passed after 0.1 seconds.'
echo '✔ Test run with 2 tests in 1 suite passed after 0.1 seconds.'
EOF
echo old > "$tree/core.txt"
git init -q "$tree"
g() { git -C "$tree" "$@"; }
g checkout -q -b work
g add . && g commit -q -m old
echo short > "$tree/core.txt"
g commit -q -a -m slice
commit="$(g rev-parse HEAD)"
echo long > "$tree/core.txt"
g diff > "$run/patches/S1-red.patch"
echo shorter > "$tree/core.txt"
g diff > "$run/patches/S1-same.patch"
echo next > "$tree/core.txt"
g commit -q -a -m next
sed 's/^-short/-none/' "$run/patches/S1-red.patch" > "$run/patches/S1-stale.patch"

# slice <ID> <line>...: a slice file with the lines after its source line.
slice() {
  local file="$run/$1-locked.sh"
  shift
  { echo '#!/bin/bash'; echo "source '$tree/scripts/proof-steps.sh' $commit"; printf '%s\n' "$@"; } > "$file"
}
# after <name>: the tree is clean on its branch, and no script holds it.
after() {
  [[ "$(g symbolic-ref --short HEAD 2>&1)" == work && -z "$(g status --porcelain)" && ! -e "$tree/.git/proof-steps.pid" ]] ||
    fail "$1: the tree is at $(g rev-parse --abbrev-ref HEAD) with [$(g status --porcelain)]"
}
# proves <name> <exit> <last line> <text of the output> <line>...: S1 with these lines.
proves() {
  local name="$1" want="$2" last="$3" text="$4" out code
  shift 4
  slice S1 "$@"
  out="$(cd / && bash "$run/S1-locked.sh" 2>&1)"
  code=$?
  [[ $code -eq $want && "$(tail -1 <<<"$out")" == "S1 at ${commit:0:9}: $last" && "$out" == *"$text"* ]] ||
    fail "$name: exit $code, want $want with '$last' and '$text': $out"
  after "$name"
}
green="green 'FitTests'" red="broken red 'FitTests' <<<'fit length → 9'"
refusal="step refusal fails 'is refused' bash -c 'echo it is refused; exit 1'"

proves 'a green, a red, and a step that fails as planned' 0 '3 steps, 0 WRONG' 'S1-red: exit 2, want fails: ok' \
  "$green" "$red" "$refusal"
[[ "$(cat "$run/logs/S1-status.txt")" == *$'\nS1-refusal: exit 1, want fails: ok\nS1 at '* && -s "$run/logs/S1-red.log" ]] ||
  fail "the status file and the log: $(cat "$run/logs/S1-status.txt")"
grep -qxF 'bound [60]' "$run/logs/S1-red.log" || fail "the hang bound of a red: $(head -1 "$run/logs/S1-red.log")"
proves 'a red with its own hang bound' 0 '2 steps, 0 WRONG' '' "$green" "WAIT_LIMIT=300 $red"
grep -qxF 'bound [300]' "$run/logs/S1-red.log" || fail "the given hang bound of a red: $(head -1 "$run/logs/S1-red.log")"
proves 'the steps run at the commit of the slice' 0 '1 steps, 0 WRONG' '' 'step content zero grep -qx short core.txt'
proves 'a zero step that fails' 1 '2 steps, 1 WRONG: S1-check' 'S1-check: exit 1, want zero: WRONG' 'step check zero false' "$green"
proves 'a step that must fail and exits 0' 1 '1 steps, 1 WRONG: S1-check' 'S1-check: exit 0, want fails: WRONG' "step check fails refused echo refused"
# A command that was refused (64, 75), killed (124, 137), or not started (2, 126, 127, 128).
for code in 2 64 75 124 126 127 128 137; do
  proves "a step with exit $code and no planned text" 1 '1 steps, 1 WRONG: S1-check' \
    "S1-check: exit $code, want fails, the log does not have the planned text: WRONG" "step check fails 'is refused' bash -c 'echo it was; exit $code'"
done
proves 'a control that breaks no test' 1 '2 steps, 1 WRONG: S1-same' 'S1-same: exit 0, want fails, red-log exit 1: WRONG' \
  "$green" "broken same 'FitTests' <<<'fit length → 9'"
proves 'a planned failure that is not in the log' 1 '2 steps, 1 WRONG: S1-red' 'does not have the planned failure: fit length → 5' \
  "$green" "broken red 'FitTests' <<<'fit length → 5'"
proves 'two wrong steps' 1 '2 steps, 2 WRONG: S1-a S1-b' '' 'step a zero false' 'step b fails x true'

# The cut logs of two real green runs. Each test of the slice passed, and a test of another suite failed.
cat > "$tmp/one-run.log" <<'EOF'
◇ Test run started.
✔ Test aSwapToTheReadingThatPlaysChangesNothing() passed after 0.077 seconds.
✔ Test run with 49 tests in 9 suites passed after 2.079 seconds.
◇ Test run started.
✘ Test eachCommandExampleParses() recorded an issue at AgentManualCommandTests.swift:29:29: Expectation failed: (Self → AgentManualCommandTests).parses(line → "dirigible reading use <package> <passage> <number>")
✘ Test run with 61 tests in 9 suites failed after 17.065 seconds with 1 issue.
EOF
cat > "$tmp/two-runs.log" <<'EOF'
◇ Test run started.
✘ Test aMainActorHoldDuringTheStartUnwindKeepsTheHealthyWriterOnTime(late:) recorded an issue with 1 argument late → false at StartLimitTests+Hold.swift:56:29: Expectation failed: (unfinished → ["mic"]).isEmpty → false
✘ Test run with 75 tests in 6 suites failed after 38.670 seconds with 4 issues.
◇ Test run started.
✘ Test theCoreFitsTheClientLimit() recorded an issue at AgentManualTests.swift:19:9: Expectation failed
✘ Test eachCommandExampleParses() recorded an issue at AgentManualCommandTests.swift:29:29: Expectation failed
✔ Test onlyATakeOverARangeHasAPreRollByDefault() passed after 1.621 seconds.
✔ Test aWrongRangeExits64(options:reason:) with 5 test cases passed after 2.435 seconds.
✘ Test run with 30 tests in 5 suites failed after 8.394 seconds with 2 issues.
EOF
FAKE_LOG="$tmp/one-run.log" proves 'a real green run with one failed test' 1 '1 steps, 1 WRONG: S1-green' \
  'S1-green: exit 2, want zero, failed eachCommandExampleParses: WRONG' "$green"
FAKE_LOG="$tmp/two-runs.log" proves 'a real green run with two failed processes' 1 '1 steps, 1 WRONG: S1-green' \
  'failed aMainActorHoldDuringTheStartUnwindKeepsTheHealthyWriterOnTime eachCommandExampleParses theCoreFitsTheClientLimit: WRONG' "$green"

# An early stop.
proves 'no step' 1 '0 steps, 1 WRONG: no-step' '' ':'
proves 'an exit of 0 before the last step' 1 '1 of 2 steps, 1 WRONG: step-count' '' "$green" 'exit 0' "$red"
proves 'an exit of 0 before the only step' 1 '0 of 1 steps, 1 WRONG: step-count' '' 'exit 0' "$green"
proves 'an exit of 0 before a red with a hang bound' 1 '1 of 2 steps, 1 WRONG: step-count' '' "$green" 'exit 0' "WAIT_LIMIT=300 $red"
proves 'an exit of 1 before the last step' 1 '1 of 2 steps, 1 WRONG: S1-stop' 'S1-stop: exit 1' "$green" 'exit 1' "$red"
proves 'a step in a subshell' 1 '1 of 2 steps, 1 WRONG: step-count' 'S1-check: exit 1, want zero: WRONG' "$green" 'step check zero false | cat'
proves 'a red with no green' 1 '0 of 1 steps, 1 WRONG: S1-stop' 'S1-red needs a green that passed before it' "$red"
proves 'a red before its green' 1 '0 of 2 steps, 1 WRONG: S1-stop' 'S1-red needs a green that passed before it' "$red" "$green"
FAKE_LOG="$tmp/one-run.log" proves 'a red after a green that failed' 1 '1 of 2 steps, 2 WRONG: S1-green S1-stop' \
  'S1-red needs a green that passed before it' "$green" "$red"
proves 'a patch that does not apply' 1 '1 of 3 steps, 1 WRONG: S1-stop' 'patch' "$green" "broken stale 'FitTests' <<<fit" "$red"
proves 'a red with no plan' 1 '1 of 2 steps, 1 WRONG: S1-stop' 'no planned failure' "$green" "broken red 'FitTests' < /dev/null"
proves 'a wanted result that is no word' 1 '0 of 1 steps, 1 WRONG: S1-stop' 'the wanted result is zero or fails, not nonzero' 'step check nonzero false'
for text in "''" "' '"; do
  proves "the planned text $text" 1 '0 of 1 steps, 1 WRONG: S1-stop' 'S1-check has no planned text' "step check fails $text false"
done

# The tree.
slice S1 'step stray zero touch stray' "$green"
out="$(bash "$run/S1-locked.sh" 2>&1)"
code=$?
[[ $code -ne 0 && "$out" == *'the tree changed before S1-green'*'?? stray'*'1 of 2 steps, 1 WRONG: S1-stop' && -e "$tree/stray" ]] ||
  fail "a file that a step leaves: exit $code: $out"
slice S1 "$green"
out="$(bash "$run/S1-locked.sh" 2>&1)"
code=$?
[[ $code -ne 0 && "$out" == *'not clean'*'0 of 1 steps, 1 WRONG: S1-stop' && "$(g rev-parse HEAD)" == "$commit" ]] || fail "a tree that is not clean: exit $code: $out"
rm "$tree/stray"
g checkout -q work

# A second script in the tree, and a stop by TERM to the process group, as detach.sh gives it.
slice S1 "$green" "$red"
slice S2 "$green"
await_hold() { for ((i = 0; i < 300; i++)); do [[ ! -e "$tmp/hold" ]] || break; sleep 0.1; done; }
# hold_s1: S1 in a process group of its own, in its first test run until the file hold is gone.
hold_s1() {
  rm -f "$tmp/hold"
  set -m
  HOLD="$tmp/hold" bash "$run/S1-locked.sh" > "$tmp/held.out" 2>&1 &
  held=$!
  set +m
  await_hold
}
kill_s1() {
  kill -KILL -- "-$held"
  wait "$held" 2> /dev/null
}
hold_s1
echo kept > "$run/logs/S2-status.txt"
out="$(bash "$run/S2-locked.sh" 2>&1)"
code=$?
[[ "$(cat "$run/logs/S2-status.txt")" == kept ]] || fail 'a refused script emptied a status file'
[[ $code -ne 0 && "$out" == *"S1-locked.sh holds this tree"*'0 of 1 steps, 1 WRONG: S2-stop' ]] || fail "a second script: exit $code: $out"
[[ "$(g rev-parse HEAD)" == "$commit" ]] || fail 'the second script moved the tree of the first one'
kill -TERM -- "-$held"
wait "$held"
code=$?
[[ $code -ne 0 && "$(cat "$tmp/held.out")" == *'S1-green: exit 143 before its end: WRONG'*'0 of 2 steps, 1 WRONG: S1-green' ]] || fail "TERM: exit $code: $(cat "$tmp/held.out")"
after 'TERM'

# A KILL during the green, and then during the red: the next good run ends on the branch of the killed one.
slice S1 "$green" "$red"
hold_s1
kill_s1
[[ "$(g rev-parse --abbrev-ref HEAD)" == HEAD ]] || fail 'the killed run left the tree on its branch: the case proves nothing'
proves 'a run after a KILL in the green' 0 '1 steps, 0 WRONG' '' "$green"
slice S1 "$green" "$red"
hold_s1
rm "$tmp/hold"
await_hold
kill_s1
out="$(bash "$run/S1-locked.sh" 2>&1)"
code=$?
[[ $code -ne 0 && "$out" == *'not clean'*"a stopped run left $run/patches/S1-red.patch on"*'1 WRONG: S1-stop' && "$(g diff)" == *+long* ]] ||
  fail "a patch that a KILL left: exit $code: $out"
g apply -R "$run/patches/S1-red.patch"
proves 'a run after the patch of a KILL is off' 0 '1 steps, 0 WRONG' '' "$green"
# A tree that a person put on a branch after the KILL stays on that branch.
slice S1 "$green"
hold_s1
kill_s1
g checkout -q -b other
bash "$run/S1-locked.sh" > "$tmp/held.out" 2>&1
[[ "$(g symbolic-ref --short HEAD 2>&1)" == other ]] || fail "a tree on another branch after a KILL: $(cat "$tmp/held.out")"
g checkout -q work

# More files in one call.
slice S1 "$green"
slice S2 'step check zero false'
slice S3 "$green"
out="$("$tree/scripts/proof-steps.sh" "$run/S1-locked.sh" "$run/S2-locked.sh" "$run/S3-locked.sh" 2>&1)"
code=$?
[[ $code -eq 1 && "$(tail -1 <<<"$out")" == 'proof-steps: 3 files, 1 WRONG: S2-locked.sh' && "$out" == *"S3 at ${commit:0:9}: 1 steps, 0 WRONG"* ]] ||
  fail "a chain with a WRONG file: exit $code: $out"
out="$("$tree/scripts/proof-steps.sh" "$run/S1-locked.sh" "$run/S3-locked.sh" 2>&1)"
code=$?
[[ $code -eq 0 && "$(tail -1 <<<"$out")" == 'proof-steps: 2 files, 0 WRONG' ]] || fail "a good chain: exit $code: $out"
printf '#!/bin/bash\nfalse\ncat /dev/null\n' > "$run/S4-locked.sh"
out="$("$tree/scripts/proof-steps.sh" "$run/S1-locked.sh" "$run/S4-locked.sh" 2>&1)"
code=$?
[[ $code -eq 2 && "$out" == *'S4-locked.sh does not source'* && "$out" != *'S1 at'* ]] || fail "a file with no helper: exit $code: $out"

[[ $failures -eq 0 ]] && echo 'proof-steps tests: all passed' || exit 1
