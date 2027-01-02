#!/bin/bash
# Check proof-steps.sh in a small git repo with a fake with-lock.sh and a fake test run: each wrong exit, missing
# failure, early stop, and changed tree gives WRONG in the last line and a nonzero exit. A second repo has the real
# with-lock.sh: it runs no command in a tree that a proof script holds. Run by `make test-hooks`.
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
printf 'test-filter:\n\t@echo "bound [$(if $(filter command line,$(origin WAIT_LIMIT)),$(WAIT_LIMIT))]"; bash fake-tests.sh\n' > "$tree/Makefile"
# The fake run: the tests fit and other. fit fails when core.txt says so, and one time when the file ONCE is there.
# FAKE_LOG replaces the run with a failed one, and HOLD names a file: the run goes on when it is gone. As the real make, it takes WAIT_LIMIT only from the command line.
cat > "$tree/fake-tests.sh" <<'EOF'
touch "${HOLD:-/dev/null}"
while [[ -n "${HOLD:-}" && -e "$HOLD" ]]; do sleep 0.1; done
[[ -z "${FAKE_LOG:-}" ]] || { cat "$FAKE_LOG"; exit 1; }
echo '◇ Test run started.'
echo '✔ Test other() passed after 0.1 seconds.'
if grep -q long core.txt || rm "${ONCE:-/no/file}" 2> /dev/null; then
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

# The tip run of a chain: all green suites, one time, before the first slice file.
# chain <ID>...: a call of the script of $starter with these slice files; out and code hold the result.
starter="$tree"
chain() {
  local file files=()
  for file in "$@"; do files+=("$run/$file-locked.sh"); done
  rm -f "$run"/logs/S?-tip-green.log
  out="$("$starter/scripts/proof-steps.sh" "${files[@]}" 2>&1)"
  code=$?
}
cp "$run/patches/S1-red.patch" "$run/patches/S2-red.patch"
slice S1 "$green" "$red"
slice S2 "green 'OtherTests FitTests'" "$red"
chain S1 S2
[[ $code -eq 0 && "$(tail -1 <<<"$out")" == 'proof-steps: 2 files, 0 WRONG' && "$out" == *'S1-tip-green: exit 0, want zero: ok'*'S1-red: exit 2, want fails: ok'*'S2-red: exit 2, want fails: ok'* ]] ||
  fail "a chain with a good tip: exit $code: $out"
grep -qxF "WAIT_LIMIT=60 green 'FitTests OtherTests'" "$run/S1-tip-locked.sh" || fail "the suites of the tip run: $(cat "$run/S1-tip-locked.sh")"
after 'a chain with a good tip'
# A test that fails one time at the tip does not stop the chain. A run with a crash has no second run.
touch "$tmp/once"
ONCE="$tmp/once" chain S1 S2
[[ $code -eq 0 && "$out" == *'failed fit: WRONG'*'S1-tip-again-green: exit 0, want zero: ok'*'passed in a second run: fit'*'S1-green: exit 0'*'proof-steps: 2 files, 0 WRONG' ]] ||
  fail "a test that fails one time at the tip: exit $code: $out"
grep -qxF "WAIT_LIMIT=60 green 'fit'" "$run/S1-tip-again-locked.sh" || fail "the second run at the tip: $(cat "$run/S1-tip-again-locked.sh")"
after 'a test that fails one time at the tip'
head -2 "$tmp/two-runs.log" > "$tmp/crash.log"
FAKE_LOG="$tmp/crash.log" chain S1 S2
[[ $code -ne 0 && "$out" == *'these tests fail: aMainActorHold'* && "$out" != *S1-tip-again* ]] || fail "a crash at the tip: exit $code: $out"
# A suite that is gone at the tip: no test failed, and the test-filter: line gives its name.
echo 'test-filter: no test ID matches GoneTests' > "$tmp/gone.log"
FAKE_LOG="$tmp/gone.log" chain S1 S2
[[ $code -ne 0 && "$out" == *'no slice file ran: S1-tip at '*'test-filter: no test ID matches GoneTests'*'proof-steps: 2 files, 1 WRONG: S1-tip-locked.sh' ]] ||
  fail "a suite that is gone at the tip: exit $code: $out"
chain S1 S2 S1-tip
[[ $code -eq 0 && "$(tail -1 <<<"$out")" == 'proof-steps: 2 files, 0 WRONG' ]] || fail "a chain with the tip file of an earlier one: exit $code: $out"
chain S1-tip
[[ $code -eq 2 && "$out" == usage:* ]] || fail "only the tip file of an earlier chain: exit $code: $out"
# The bound of a green line goes to its own run, and the largest one of the files to the tip run.
slice S1 "WAIT_LIMIT=90 $green"
slice S2 "WAIT_LIMIT=300 green 'OtherTests'"
chain S1 S2
[[ $code -eq 0 && "$(grep -h bound "$run/logs/S1-tip-green.log" "$run/logs/S1-green.log" "$run/logs/S2-green.log" | paste -sd' ' -)" == 'bound [300] bound [90] bound [300]' ]] ||
  fail "a chain with a hang bound before a green: exit $code, $(grep -h bound "$run/logs/S1-tip-green.log" "$run/logs/S1-green.log" | paste -sd' ' -): $out"
slice S1 "$green" "$red"
slice S2 "green 'OtherTests FitTests'" "$red"
# A second chain with the same first file and more suites comes while the first one is in its tip run.
slice S3 "green 'OneMoreSuiteWithALongName'"
rm -f "$tmp/hold"
HOLD="$tmp/hold" "$tree/scripts/proof-steps.sh" "$run/S1-locked.sh" "$run/S2-locked.sh" > "$tmp/held.out" 2>&1 &
held=$!
await_hold
chain S1 S2 S3
[[ $code -eq 1 && "$out" == *'S1-tip-locked.sh holds this tree'* && "$(tail -1 <<<"$out")" == *' 1 WRONG: S1-tip-locked.sh' ]] || fail "a second chain of one run folder: exit $code: $out"
for ((i = 0; i < 600; i++)); do rm -f "$tmp/hold"; ! grep -q '^proof-steps: ' "$tmp/held.out" || break; sleep 0.1; done
wait $held
code=$?
[[ $code -eq 0 && "$(tail -1 "$tmp/held.out")" == 'proof-steps: 2 files, 0 WRONG' && "$(tail -1 "$run/logs/S1-tip-run.log")" == 'S1-tip at '*': 1 steps, 0 WRONG' ]] ||
  fail "a chain while a second one of its run folder starts: exit $code: $(cat "$tmp/held.out")"
after 'a second chain of one run folder'
# The script of another checkout starts the chain: each run is in the tree of the source lines.
starter="$tmp/other"
mkdir -p "$starter/scripts"
cp "$here/proof-steps.sh" "$starter/scripts/"
git init -q "$starter" && git -C "$starter" add . && git -C "$starter" commit -q -m other
chain S1 S2
[[ $code -eq 0 && "$out" == *"tip at $(g rev-parse work | cut -c1-9): 1 steps, 0 WRONG"*'proof-steps: 2 files, 0 WRONG' ]] || fail "a chain that another checkout starts: exit $code: $out"
starter="$tree"
after 'a chain that another checkout starts'
g checkout -q -b fault
echo long > "$tree/core.txt"
g commit -q -a -m fault
chain S1 S2
[[ $code -ne 0 && "$out" == *'S1-tip-again-green: exit 2'*'these tests fail: fit. No slice file ran. Fix the test'* && "$out" != *'S1-green'* && "$out" != *'S2-green'* ]] ||
  fail "a chain with a fault at the tip: exit $code: $out"
[[ "$(tail -1 <<<"$out")" == 'proof-steps: 2 files, 1 WRONG: S1-tip-locked.sh' ]] || fail "the last line of a chain with a fault at the tip: $out"
g checkout -q work
after 'a chain with a fault at the tip'
touch "$tree/stray"
chain S1 S2
rm "$tree/stray"
[[ $code -ne 0 && "$out" == *'no slice file ran: S1-tip at '*' 1 WRONG: S1-tip-stop'* && "$out" != *'Fix the test'* && "$(tail -1 <<<"$out")" == 'proof-steps: 2 files, 1 WRONG: S1-tip-locked.sh' ]] ||
  fail "a tip run that stops with no failed test: exit $code: $out"
chain S1
[[ $code -eq 0 && ! -e "$run/logs/S1-tip-green.log" ]] || fail "one file alone: exit $code: $out"
slice S3 'step check zero true'
chain S3 S3
[[ $code -eq 0 && ! -e "$run/logs/S3-tip-green.log" && "$(head -1 <<<"$out")" == *'no green line: S3-locked.sh S3-locked.sh' ]] || fail "files with no green line: exit $code: $out"
chain S1 S3
[[ $code -eq 0 && -e "$run/logs/S1-tip-green.log" && "$(head -1 <<<"$out")" == *'no green line: S3-locked.sh' ]] || fail "one file of a chain with no green line: exit $code: $out"
# refused_chain <name> <text> <file>...: exit 2 with the text, and no run.
refused_chain() {
  chain "${@:3}"
  [[ $code -eq 2 && "$out" == *"$2"* && "$out" != *' want '* ]] || fail "$1: exit $code, want 2 with '$2': $out"
}
commit="$(g rev-parse fault)" slice S2 "$green"
refused_chain 'a commit that is not in the tip' 'S2-locked.sh (' S1 S2
slice S2 'suites=FitTests' 'green "$suites"'
refused_chain 'a green line with a variable' 'S2-locked.sh has a green line' S1 S2
tree="$tmp/other" slice S2 "$green"
refused_chain 'files of two trees' "S2-locked.sh runs in $tmp/other" S1 S2
slice S2 "$green"
slice S1-tip 'step own zero true'
refused_chain 'a slice file with the name of the tip file' 'S1-tip-locked.sh is no file of a chain' S1 S2
grep -q '^step own' "$run/S1-tip-locked.sh" || fail "a slice file with the name of the tip file: $(cat "$run/S1-tip-locked.sh")"
rm "$run/S1-tip-locked.sh"
# After a KILL the tip is the branch of the mark, not the commit that the killed script left.
hold_s1
kill_s1
chain S1 S2
[[ $code -eq 0 && "$out" == *"tip at $(g rev-parse work | cut -c1-9): 1 steps, 0 WRONG"* ]] || fail "a chain after a KILL: exit $code: $out"
after 'a chain after a KILL'

# The real with-lock.sh, in a repo with a second worktree. The step of R1 makes a call and then runs until the file go.
real="$tmp/real" side="$tmp/side"
mkdir -p "$real/scripts"
cp "$here/proof-steps.sh" "$here/with-lock.sh" "$here/lock-words.sh" "$real/scripts/"
git init -q "$real"
git -C "$real" add . && git -C "$real" commit -q -m base && git -C "$real" worktree add -q "$side" 2> /dev/null
cat > "$run/R1-locked.sh" <<EOF
source '$real/scripts/proof-steps.sh' $(git -C "$real" rev-parse HEAD)
step own zero bash -c 'scripts/with-lock.sh touch "$tmp/up" && until [[ -e "$tmp/go" ]]; do sleep 0.1; done'
EOF
printf 'touch "%s"\n' "$tmp/ran" > "$tmp/touch.sh"
printf '#!/bin/bash\ntouch "%s"\nuntil [[ -e "%s" ]]; do sleep 0.1; done\n' "$tmp/up" "$tmp/go" > "$tmp/bench.sh"
chmod +x "$tmp/bench.sh"
export WITH_LOCK_RETRY=0.1
# call <tree> <word>...: one call in the tree; out and code hold the result.
call() {
  rm -f "$tmp/ran"
  out="$(cd "$1" && WITH_LOCK_MAX_WAIT=5 "$1/scripts/with-lock.sh" "${@:2}" 2>&1)"
  code=$?
}
# up <pid> <test>...: waits until the test passes, or the process <pid> ends.
up() { for ((i = 0; i < 300; i++)); do ! "${@:2}" && kill -0 "$1" 2> /dev/null || break; sleep 0.1; done; }
gone() { ! kill -0 "$1" 2> /dev/null; }
bash "$run/R1-locked.sh" > "$tmp/real.out" 2>&1 &
prover=$!
up $prover test -e "$tmp/up"
[[ -e "$tmp/up" ]] || fail "a call that the proof script started: $(cat "$tmp/real.out" "$run/logs/R1-own.log")"
call "$real" bash "$tmp/touch.sh"
[[ $code -eq 2 && ! -e "$tmp/ran" && "$out" == *"the proof script R1-locked.sh (pid $prover) holds $real "* ]] || fail "a build in the tree of a proof script: exit $code: $out"
WITH_LOCK_RUN_ONLY=1 call "$real" bash "$tmp/touch.sh"
[[ $code -eq 2 && ! -e "$tmp/ran" && "$out" == *"R1-locked.sh (pid $prover)"* ]] || fail "a lock-free call in the tree of a proof script: exit $code: $out"
call "$side" bash "$tmp/touch.sh"
[[ $code -eq 0 && -e "$tmp/ran" ]] || fail "a build in another tree: exit $code: $out"
call "$real" --builders
[[ $code -eq 0 && "$out" != *'proof script'* ]] || fail "--builders in the tree of a proof script: exit $code: $out"
call "$real" --long-holder
[[ $code -eq 1 && -z "$out" ]] || fail "--long-holder in the tree of a proof script: exit $code: $out"
touch "$tmp/go"
wait $prover
code=$?
[[ $code -eq 0 && "$(tail -1 "$tmp/real.out")" == *': 1 steps, 0 WRONG' ]] || fail "the proof script beside refused builds: exit $code: $(cat "$tmp/real.out")"

# mark <pid> <start time>: the mark of a proof script in the first tree.
mark() { printf '%s\n' "$1 $2 $run/R9-locked.sh" work '' > "$tmp/mark" && mv -f "$tmp/mark" "$real/.git/proof-steps.pid"; }
/usr/bin/true &
dead_pid=$!
wait $dead_pid
sleep 3600 &
owner=$!
for pid in $dead_pid $owner; do
  mark $pid 'Thu Jan  1 00:00:00 1970'
  call "$real" bash "$tmp/touch.sh"
  [[ $code -eq 0 && -e "$tmp/ran" ]] || fail "the mark of a dead pid or a reused pid ($pid of $dead_pid $owner): exit $code: $out"
done
stamp="$(LC_ALL=C TZ=UTC0 ps -o lstart= -p $owner)"
# lock_side: the second tree holds the lock until the file go. The command name makes a lock-free call wait too.
lock_side() {
  rm -f "$tmp/up" "$tmp/go" "$tmp/ran" "$real/.git/proof-steps.pid"
  (cd "$side" && exec scripts/with-lock.sh "$tmp/bench.sh") > "$tmp/side.out" 2>&1 &
  builder=$!
  up $builder test -e "$tmp/up"
}
# waits <retry> <run only>: a call in the first tree that waits for that lock.
waits() {
  (cd "$real" && exec env WITH_LOCK_TURN=1 WITH_LOCK_RETRY=$1 WITH_LOCK_RUN_ONLY=$2 scripts/with-lock.sh bash "$tmp/touch.sh") > "$tmp/waits.out" 2>&1 &
  waiter=$!
  up $waiter grep -q 'held by pid' "$tmp/waits.out"
}
# A call that has its turn waits for a live holder, and the mark comes: the call stops at its next poll.
lock_side
waits 0.1 0
turn="$real/.git/dirigible-build-turns/$waiter"
up $waiter test -e "$turn"
[[ -e "$turn" ]] || fail "a call that waits behind a build: no turn file: $(cat "$tmp/waits.out")"
mark $owner "$stamp"
up $waiter gone $waiter
gone $waiter || { fail 'a call that waits for the lock goes on waiting in the tree of a proof script'; kill $waiter; }
wait $waiter
code=$?
[[ $code -eq 2 && ! -e "$tmp/ran" && ! -e "$turn" && "$(cat "$tmp/waits.out")" == *"R9-locked.sh (pid $owner)"* ]] || fail "a call that waits when the proof script starts: exit $code: $(cat "$tmp/waits.out")"
gone $builder && fail "the holder ended before the call that waits for it: $(cat "$tmp/side.out")"
touch "$tmp/go"
wait $builder || fail "the holder beside a refused call: exit $?: $(cat "$tmp/side.out")"
# The mark comes and the holder ends inside one pause of the call: no poll sees the wait again, and the command does not run.
for run_only in 1 0; do
  lock_side
  waits 2 $run_only
  mark $owner "$stamp"
  touch "$tmp/go"
  wait $builder
  wait $waiter
  code=$?
  [[ $code -eq 2 && ! -e "$tmp/ran" && "$(cat "$tmp/waits.out")" == *"R9-locked.sh (pid $owner)"* ]] ||
    fail "a proof script starts in the last pause of a call (run only $run_only): exit $code: $(cat "$tmp/waits.out")"
done
kill $owner

[[ $failures -eq 0 ]] && echo 'proof-steps tests: all passed' || exit 1
