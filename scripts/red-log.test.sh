#!/bin/bash
# Check red-log.py on short logs in the forms of `swift test`: each fault has its exit 1 and its line, a good red or
# control log has exit 0, and a log with no Swift Testing run has exit 2. Run by `make test-hooks`.
set -uo pipefail
tool="$(cd "$(dirname "$0")" && pwd)/red-log.py"
failures=0
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
# compare <name> <exit> <text of the output> <plan> <log>...
compare() {
  local name="$1" want="$2" text="$3" plan="$4" out code
  shift 4
  out="$(cd "$tmp" && python3 "$tool" "$@" <<<"$plan" 2>&1)"
  code=$?
  [[ $code -eq $want && "$out" == *"$text"* ]] || { echo "FAIL: $name: exit $code, want $want with '$text': $out"; failures=$((failures + 1)); }
}
start='◇ Test run started.'
fail_end='✘ Test run with 3 tests in 1 suite failed after 0.1 seconds with 2 issues.'
pass_end='✔ Test run with 3 tests in 1 suite passed after 0.1 seconds.'
cat > "$tmp/red.log" <<EOF
[12/12] Linking DirigiblePackageTests
$start
◇ Test fits(cover:) started.
✘ Test fits(cover:) recorded an issue with 1 argument cover → 100 ..< 103 at FitTests.swift:20:5: Expectation failed: (length → 4) == 3
↳ the gap stays
✘ Test fits(cover:) recorded an issue with 1 argument cover → 107 ..< 110 at FitTests.swift:20:5: Expectation failed: (length → 9) == 3
✘ Test fits(cover:) with 2 test cases failed after 0.1 seconds with 2 issues.
✔ Test other() passed after 0.1 seconds.
$fail_end
$start
✘ Test third() recorded an issue at FitTests.swift:31:5: Issue recorded
✘ Test third() failed after 0.1 seconds with 1 issue.
$fail_end
EOF
printf '%s\n' "$start" '✔ Test fits(cover:) with 2 test cases passed after 0.1 seconds.' "$pass_end" > "$tmp/green.log"
printf '%s\n' "$start" '✘ Test fits(cover:) recorded an issue with 1 argument cover → 107 ..< 110 at FitTests.swift:20:5: Expectation failed' "$fail_end" > "$tmp/same.log"
printf '%s\n' "$start" '✔ Test other() passed after 0.1 seconds.' "$pass_end" > "$tmp/without.log"
printf '%s\n' '[3/9] Compiling Core' '/tree/Sources/Core/A.swift:7:3: error: cannot find x in scope' 'error: fatalError' > "$tmp/compile.log"
{ cat "$tmp/compile.log"; echo '/tree/Sources/Core/B.swift:9:1: error: missing return'; } > "$tmp/compile-2.log"
printf '%s\n' "$start" '◇ Test fits(cover:) started.' '◇ Test other() started.' '✔ Test other() passed after 0.1 seconds.' \
  'Core/A.swift:7: Fatal error: Index out of range' > "$tmp/crash.log"
printf '%s\n' "$start" '✔ Test run with 0 tests in 0 suites passed after 0.1 seconds.' > "$tmp/empty.log"
printf '%s\n' 'FAIL: case 3: exit 1' 'Sources/App/App.swift:7:3: error: a value' 'test-hooks: scripts/x.test.sh failed' > "$tmp/script.log"

plan=$'fits cover → 100..<103\n\nfits the gap stays\nfits cover → 107 ..< 110'
compare 'each planned failure, a text on a later line, and spaces that do not count' 0 'ok, 3 planned' "$plan" red.log green.log
compare 'a failure that no line plans' 0 'not planned: third' "$plan" red.log
compare 'a name with no text stands for each failure' 0 'ok, 1 planned' fits red.log green.log
compare 'a planned failure that the log does not have' 1 'red.log does not have the planned failure: fits length → 5' $'fits\nfits length → 5' red.log
compare 'a planned test that passed' 1 'does not have the planned failure: other' other red.log
compare 'the same failure in the green log' 1 'same.log also has the planned failure: fits cover → 107' 'fits cover → 107' red.log same.log
compare 'a planned test that the green log lacks' 1 'without.log has no pass of fits' fits red.log without.log
compare 'a green log that did not end' 1 'crash.log: crash' fits red.log crash.log
compare 'a compile error' 1 'compile error: /tree/Sources/Core/A.swift:7:3: error: cannot find x in scope' fits compile.log
compare 'a compile error that the plan names' 0 'ok, 1 planned' 'compile-error cannot find x in scope' compile.log green.log
compare 'another compile error' 1 'compile error: /tree/Sources/Core/A.swift:7:3: error: cannot find x in scope' 'compile-error cannot find y' compile.log
compare 'two planned compile errors' 0 'ok, 2 planned' $'compile-error cannot find x\ncompile-error missing return' compile-2.log
compare 'two planned compile errors, and the log has the first' 1 'compile.log has no compile error: missing return' \
  $'compile-error cannot find x\ncompile-error missing return' compile.log
compare 'a compile error with no text' 2 'a compile-error line needs a text' $'compile-error cannot find x\ncompile-error' compile.log
for mixed in $'compile-error cannot find x\nfits' $'fits\ncompile-error cannot find x'; do
  compare 'a compile error beside a test failure' 2 'compile errors or test failures, not both' "$mixed" compile.log
done
compare 'a planned compile error in a log with a test run' 1 'red.log has no compile error: cannot find x' 'compile-error cannot find x' red.log
compare 'a crash that is not planned' 1 'crash.log: crash, with no end of: fits' 'fits length → 4' crash.log
out="$(cd "$tmp" && python3 "$tool" crash.log <<<$'fits length → 4\nother')"
[[ "$out" == 'red-log: crash.log: crash, with no end of: fits' ]] || { echo "FAIL: one line for a crash: $out"; failures=$((failures + 1)); }
compare 'a planned crash' 0 'ok, 1 planned' 'fits crash' crash.log
compare 'a planned crash of a test that ended' 1 'crash.log: crash' 'other crash' crash.log
compare 'a planned crash in a log that ended' 1 'does not have the planned failure: fits crash' 'fits crash' red.log
compare 'a run of no test' 1 'no test ran' fits empty.log
compare 'the log of a script test' 2 'no Swift Testing run in this log' fits script.log
compare 'no plan' 2 'no planned failure' '' red.log
compare 'no log file' 2 'nolog.log' fits nolog.log
compare 'no argument' 2 'use: scripts/red-log.py' fits
[[ $failures -eq 0 ]] && echo 'red-log tests: all passed' || exit 1
