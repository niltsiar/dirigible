#!/bin/bash
# Check that check-waits.sh passes a tree with no raw `.wait(timeout:` in Tests/, and fails each
# tree with a raw wait and no allow entry, or with an allow entry that is not true. Check the count
# gate (a Swift file with more wall-clock lines than at the reference and over its cap in
# scripts/check-waits.counts; mode warn or fail) and the refusal of a rise of the isIntermittent, `"quarantine:`, or `.disabled(` lines in the
# Tests/ total, each in a git repo with a commit; the reference is HEAD, or the merge base with BASE. Check the refusal of a
# test file whose app has a default folder and no closeAsQuit(), and of a compare with the clock of now. Run by `make test-hooks`.
set -uo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE BASE
check="$(cd "$(dirname "$0")" && pwd)/check-waits.sh"
failures=0
tmp="$(mktemp -d)" || exit 1
shims="$(mktemp -d)"
trap 'rm -rf "$tmp" "$shims"' EXIT

# A new tree in $tmp with Tests/B, Sources/A, and an empty allow file.
tree() {
  rm -rf "$tmp"/* "$tmp/.git" && mkdir -p "$tmp/Sources/A" "$tmp/Tests/B" "$tmp/scripts" && : > "$tmp/scripts/check-waits.allow"
}
raw() { echo '        _ = hold.wait(timeout: .now() + 30)' > "$tmp/$1"; }
allow() { printf '%b' "$1" > "$tmp/scripts/check-waits.allow"; }

# expect pass <name> [<message>], or expect fail <name> <message>. A failure counts only with its
# message. A pass with a message prints it (a warning line); a pass with none prints nothing. $base is
# the BASE of the call. The exit status of the call is in $code. $feed is the standard input of the call.
expect() {
  local want="$1" name="$2" message="${3:-}" got output
  output="$(env BASE="${base:-}" "$check" "$tmp" 2>&1 >/dev/null <<<"${feed:-}")"
  code=$?
  [[ $code -eq 0 ]] && got=pass || got=fail
  if [[ "$got" == fail && "$want" == fail ]] && ! grep -qF "check-waits: $message" <<<"$output"; then
    got="fail without '$message'"
  elif [[ "$got" == pass && "$want" == pass && -z "$message" && -n "$output" ]]; then
    got="pass with output [$output]"
  elif [[ "$got" == pass && "$want" == pass && -n "$message" ]] && ! grep -qF "check-waits: $message" <<<"$output"; then
    got="pass without '$message' in [$output]"
  fi
  [[ "$got" == "$want" ]] || { echo "FAIL: expected $want, got $got: $name"; failures=$((failures + 1)); }
}

tree; echo 'let gate = Gate()' > "$tmp/Tests/B/b.swift"; expect pass 'a test with no raw wait'
tree; raw Tests/B/b.swift; expect fail 'a raw wait with no allow entry' 'Tests/B/b.swift:1: a raw .wait(timeout:'
tree; raw Sources/A/a.swift; expect pass 'a raw wait outside Tests/'
tree; raw Tests/B/b.txt; expect pass 'a file that is not Swift'
tree; raw Tests/B/b.swift; allow '# a comment\nTests/B/b.swift\tthe wait of the test\n'
expect pass 'a raw wait with an allow entry and a reason'
tree; raw Tests/B/b.swift; allow 'Tests/B/b.swift\t \n'
expect fail 'an allow entry with no reason' 'Tests/B/b.swift: an allow entry with no reason'
tree; raw Tests/B/b.swift; allow 'Tests/B/b.swift\n'
expect fail 'an allow entry with no tab' 'Tests/B/b.swift: an allow entry with no reason'
tree; echo 'let x = 1' > "$tmp/Tests/B/b.swift"; allow 'Tests/B/b.swift\tthe wait of the test\n'
expect fail 'an allow entry for a file with no raw wait' 'Tests/B/b.swift: an allow entry for a file with no raw wait'
tree; allow 'Tests/B/gone.swift\tthe wait of the test\n'
expect fail 'an allow entry for a missing file' 'Tests/B/gone.swift: an allow entry for a file with no raw wait'

quarantine() { printf '    withKnownIssue(%s, isIntermittent: true) {\n' "$1" > "$tmp/$2"; }
tree; quarantine '"quarantine: the stop misses"' Tests/B/b.swift
expect fail 'a quarantine marker with no FLAKE word' 'Tests/B/b.swift:1: a "quarantine: marker with no FLAKE word'
tree; quarantine '"quarantine: the stop misses, see backlog FLAKE LINE 40"' Tests/B/b.swift
expect pass 'a quarantine marker with a FLAKE word'
tree; quarantine '"quarantine: the stop misses"' Sources/A/a.swift; expect pass 'a quarantine marker outside Tests/'
tree; quarantine '"quarantine: the stop misses"' Tests/B/b.txt; expect pass 'a quarantine marker in a file that is not Swift'
tree; quarantine '"quarantine: the stop misses, FLAKEY"' Tests/B/b.swift
expect fail 'a word that only starts with FLAKE' 'Tests/B/b.swift:1: a "quarantine: marker with no FLAKE word'
tree; quarantine 'flake' Tests/B/b.swift
expect fail 'isIntermittent with no quarantine marker' 'Tests/B/b.swift: an isIntermittent: true with no "quarantine: marker that has a FLAKE word'
tree; quarantine 'flake' Tests/B/b.swift; echo '    "quarantine: the stop misses, see backlog FLAKE LINE 40"' >> "$tmp/Tests/B/b.swift"
expect pass 'isIntermittent with a quarantine marker on another line'
tree; quarantine 'flake' Sources/A/a.swift; expect pass 'isIntermittent outside Tests/'

start() { printf 'let app = AppDelegate(recordings: nil, defaultFolder: x)\n%s\n' "$1" > "$tmp/$2"; }
tree; start 'app.stop()' Tests/B/b.swift
expect fail 'an app with a default folder and no close' 'Tests/B/b.swift: an app with a default folder and no closeAsQuit()'
tree; start 'await app.closeAsQuit()' Tests/B/b.swift; expect pass 'an app with a default folder that closes as Quit'
tree; start 'extension StartWindowTests {' Tests/B/b.swift; expect pass 'a default folder in the start window suite'
tree; start 'app.stop()' Sources/A/a.swift; expect pass 'a default folder outside Tests/'

# A compare with the clock of now.
testline() { printf '        %s\n' "$1" > "$tmp/Tests/B/b.swift"; }
now='Tests/B/b.swift:1: a compare with the clock of now; compare with a time that the test holds'
for op in '<' '<=' '>' '>='; do
  for line in "#expect(clock.start $op .now)" "#expect(.now $op clock.start)"; do tree; testline "$line"; expect fail "$line" "$now"; done
done
for line in 'if last > .now() { return }' 'try #require(ContinuousClock.now > start)'; do tree; testline "$line"; expect fail "$line" "$now"; done
for read in ContinuousClock.now SuspendingClock.now clock.now 'Date()' Date.now 'DispatchTime.now()' 'hostNanos()'; do
  for line in "#expect(start <= $read)" "#expect($read > start, \"late\")"; do tree; testline "$line"; expect fail "$line" "$now"; done
done
for line in '#expect(clock.start > range.end)' '#expect(place > .nowhere)' 'while ContinuousClock.now < end {' 'while clock.now < end {' \
  '#expect(ContinuousClock.now - called >= .seconds(1), "the tap does not wait for the microphone")' '#expect(end - clock.now < limit)' \
  'await #expect(throws: StudioError.busy) { try await studio.revert(to: Backup(saved: Date())) }' '#expect(age(Date()) < limit)'; do
  tree; testline "$line"; expect pass "$line"
done
tree; raw Tests/B/b.swift; allow 'Tests/B/b.swift\tthe wait of the test\n'; expect pass 'a wait with a limit from now'
tree; echo '#expect(clock.start > .now)' > "$tmp/Sources/A/a.swift"; expect pass 'a compare with now outside Tests/'

# The count gate and the isIntermittent gate need git: repo [<counts file text>] makes a repo in $tmp
# with one commit: the folders of tree(), a counts file (default mode fail), Tests/B/b.swift with one
# wall-clock line, and Tests/B/i.swift with one isIntermittent line that has its FLAKE marker.
# g runs git there, with no config write.
sleepline='        try await Task.sleep(for: .seconds(1))'
flakeline() { printf '    withKnownIssue("quarantine: %s, FLAKE a", isIntermittent: true) {\n' "$1"; }
g() { git -C "$tmp" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
repo() {
  tree
  printf '%s\n' "${1:-mode fail}" > "$tmp/scripts/check-waits.counts"
  echo "$sleepline" > "$tmp/Tests/B/b.swift"
  flakeline x > "$tmp/Tests/B/i.swift"
  g init -q -b main && g add -A && g commit -q -m base
}
more() { echo "$sleepline" >> "$tmp/Tests/B/b.swift"; }
rise='wall-clock lines, 1 at HEAD; add Tests/B/b.swift<TAB>2<TAB><reason> to scripts/check-waits.counts'
repo; expect pass 'a repo with no change'
# With no BASE and no changed Swift file, a line on stdout says that the gate compared nothing. A
# changed or new Swift file, or a BASE, gives no such line.
nothing() { env BASE="$1" "$check" "$tmp" 2>&1 | grep -c 'no Swift file differs from HEAD'; }
[[ "$(nothing '')" == 1 ]] || { echo 'FAIL: a clean tree with no BASE: no line'; failures=$((failures + 1)); }
[[ "$(nothing main)" == 0 ]] || { echo 'FAIL: a clean tree with BASE: a line'; failures=$((failures + 1)); }
echo note > "$tmp/a.md"
[[ "$(nothing '')" == 1 ]] || { echo 'FAIL: a new doc with no BASE: no line'; failures=$((failures + 1)); }
# A commit hook has GIT_INDEX_FILE: it checks the commit, not a branch, so the line says nothing to it.
[[ "$(GIT_INDEX_FILE="$tmp/.git/index" nothing '')" == 0 ]] || { echo 'FAIL: a commit hook: a line'; failures=$((failures + 1)); }
echo 'let c = 1' > "$tmp/Tests/B/c.swift"
[[ "$(nothing '')" == 0 ]] || { echo 'FAIL: a new Swift file: a line'; failures=$((failures + 1)); }
repo; more; expect fail 'a new wall-clock line in a committed test file' "Tests/B/b.swift: 2 $rise"
repo; more; printf 'Tests/B/b.swift\t2\ta reason\n' >> "$tmp/scripts/check-waits.counts"
expect pass 'a rise with a cap line of the new count'
repo; more; printf 'Tests/B/b.swift\t1\ta reason\n' >> "$tmp/scripts/check-waits.counts"
expect fail 'a rise with a cap line one under the new count' "Tests/B/b.swift: 2 $rise"
repo; echo "$sleepline" > "$tmp/Tests/B/new.swift"
expect fail 'a new test file with a wall-clock line' 'Tests/B/new.swift: 1 wall-clock lines, 0 at HEAD; add Tests/B/new.swift<TAB>1<TAB><reason>'
repo; : > "$tmp/Tests/B/b.swift"; expect pass 'a removed wall-clock line'
repo; echo "$sleepline" > "$tmp/Sources/A/a.swift"
expect fail 'a new wall-clock line under Sources/' 'Sources/A/a.swift: 1 wall-clock lines, 0 at HEAD'
repo; echo "$sleepline" > "$tmp/Tests/B/b.txt"; expect pass 'a new line in a file that is not Swift'
repo; echo '// Task.sleep is slow' >> "$tmp/Tests/B/b.swift"; expect fail 'a comment line with Task.sleep' "Tests/B/b.swift: 2 $rise"
repo; echo 'let known = 1; let x = Task.slept' >> "$tmp/Tests/B/b.swift"; expect pass 'a line with known and Task.slept'
for term in 'Task.sleep' 'Thread.sleep' 'usleep(1)' 'ContinuousClock.now' 'DispatchTime.now' 'asyncAfter' 'makeTimerSource' 'Timer.scheduled' 'pace: .realTime'; do
  repo; echo "x $term" >> "$tmp/Tests/B/b.swift"; expect fail "the term $term" "Tests/B/b.swift: 2 $rise"
done
# The reference: HEAD with no BASE, else the merge base of BASE and HEAD.
repo; first="$(g rev-parse HEAD)"; more; g commit -q -am rise
base="$first"; expect fail 'BASE the first commit, the rise committed' "Tests/B/b.swift: 2 wall-clock lines, 1 at merge-base $first;"
base=; expect pass 'no BASE, HEAD holds the rise'
repo; g checkout -q -b side; : > "$tmp/Tests/B/b.swift"; g commit -q -am 'side drops the line'; side="$(g rev-parse HEAD)"; g checkout -q main
base="$side"; expect pass 'the tip of BASE drops a wall-clock line that the branch keeps'
repo; g checkout -q -b side; : > "$tmp/Tests/B/i.swift"; g commit -q -am 'side drops the line'; side="$(g rev-parse HEAD)"; g checkout -q main
base="$side"; expect pass 'the tip of BASE drops an isIntermittent line that the branch keeps'
repo; other="$(g commit-tree "$(g hash-object -t tree /dev/null)" -m other)"
base="$other"; expect fail 'BASE with no merge base' "no merge base of $other and HEAD"
[[ $code -eq 2 ]] || { echo "FAIL: no merge base: exit $code, want 2"; failures=$((failures + 1)); }
base=
tree; git -C "$tmp" init -q; echo "$sleepline" > "$tmp/Tests/B/b.swift"
expect fail 'no HEAD: the reference is the empty tree' 'Tests/B/b.swift: 1 wall-clock lines, 0 at the empty tree'
# The cap lines.
repo $'mode fail\nTests/B/b.swift\t1'; expect fail 'a cap line with no reason' 'Tests/B/b.swift: a cap line with no reason'
repo $'mode fail\nTests/B/b.swift\tmany\ta reason'; expect fail 'a cap that is no whole number' 'Tests/B/b.swift: the cap many is not a whole number'
stale='Tests/B/b.swift: the cap 3 is over its count 1; lower the cap to 1 or remove the line'
repo $'mode fail\nTests/B/b.swift\t3\ta reason'; expect fail 'a cap over the count of its file' "$stale"
repo $'mode warn\nTests/B/b.swift\t3\ta reason'; expect pass 'a stale cap in mode warn' "warning: $stale"
repo $'mode fail\nTests/B/b.swift\t1\ta reason'; expect pass 'a cap equal to the count of its file'
# The mode.
repo 'mode warn'; testline '#expect(clock.start > .now)'; expect fail 'a compare with now in mode warn' "$now"
repo 'mode warn'; more; expect pass 'a rise in mode warn' "warning: Tests/B/b.swift: 2 $rise"
repo $'# the format\n\nmode warn'; more; expect pass 'a comment and a blank line before the mode' "warning: Tests/B/b.swift: 2 $rise"
repo; rm "$tmp/scripts/check-waits.counts"; more; expect fail 'no counts file is mode fail' "Tests/B/b.swift: 2 $rise"
repo '# only a comment'; more; expect fail 'no mode line is mode fail' "Tests/B/b.swift: 2 $rise"
repo $'Tests/B/b.swift\t2\ta reason'; more; expect fail 'a cap line before any mode line is no cap' "Tests/B/b.swift: 2 $rise"
repo 'mode loud'; expect fail 'another mode word' 'scripts/check-waits.counts: the mode is warn or fail'
# A rise of the isIntermittent lines in the Tests/ total fails in each mode, with no cap. A move of a
# line (a rename, a split) keeps the total, so it passes.
intermittent='Tests/: 2 isIntermittent lines, 1 at HEAD; a flaky test moves to the real-time tier (flake-triage.md, Time box)'
repo; flakeline y >> "$tmp/Tests/B/i.swift"; expect fail 'a second isIntermittent line in mode fail' "$intermittent"
repo 'mode warn'; flakeline y >> "$tmp/Tests/B/i.swift"; expect fail 'a second isIntermittent line in mode warn' "$intermittent"
repo $'mode warn\nTests/B/i.swift\t9\ta reason'; flakeline y >> "$tmp/Tests/B/i.swift"; expect fail 'a second isIntermittent line with a cap' "$intermittent"
repo; flakeline z > "$tmp/Tests/B/j.swift"
expect fail 'a new file with an isIntermittent line' "$intermittent"
repo; : > "$tmp/Tests/B/i.swift"; expect pass 'a removed isIntermittent line'
repo; mv "$tmp/Tests/B/i.swift" "$tmp/Tests/B/k.swift"; expect pass 'a renamed file with an isIntermittent line'
repo; flakeline y >> "$tmp/Tests/B/i.swift"; g commit -q -am two
flakeline y > "$tmp/Tests/B/j.swift"; flakeline x > "$tmp/Tests/B/i.swift"; expect pass 'a file with 2 isIntermittent lines split in two files'
flakeline z >> "$tmp/Tests/B/j.swift"; expect fail 'a split that adds a line' 'Tests/: 3 isIntermittent lines, 2 at HEAD;'
repo; flakeline y > "$tmp/Tests/B/j.swift"; : > "$tmp/Tests/B/i.swift"; expect pass 'a line added in one file and removed in another'

# The shell-test gate reads each *.test.sh file: a background sleep under 3600 s or with a variable
# duration, and a Python sleep call count against the reference and the cap, and a line that formats a time of a second clock
# read fails with no count. Each case runs in mode fail and in mode warn. shtest <line>... writes
# scripts/a.test.sh. The second clock read line is built from two parts, so no line of this file
# holds both of its terms.
shtest() { printf '%s\n' "$@" > "$tmp/scripts/a.test.sh"; }
shrise='wall-clock lines, 0 at HEAD; add scripts/a.test.sh<TAB>1<TAB><reason> to scripts/check-waits.counts'
bg='sleep 60 &'
member='( sleep 60 > /dev/null 2>&1 & echo $! > "$tmp/lock-member" ) &'
longmember='( sleep 3600 > /dev/null 2>&1 & echo $! > "$tmp/lock-member" ) &'
varhold='hold() { ( sleep "$1"; rm -f "$tmp/lock" ) & }'
varbare='hold() { ( sleep $n; rm -f "$tmp/lock" ) & }'
varbrace='hold() { ( sleep "${t}"; rm -f "$tmp/lock" ) & }'
fake="printf '#!/bin/bash\\nsleep 30 &\\nwait\\n' > \"\$tmp/fake\""
hold="printf '%s\\n' '        time.sleep(3)'"
poll="printf '%s\\n' '            time.sleep(0.05)'"
clockhead='release_has "its run started $(date -r $(($(date +'
clocktail='%s) - 600)) +%H:%M)"'
statline='release_has "its run started $(date -r "$(stat -f %m "$meta")" +%H:%M)"'
clockmsg='scripts/a.test.sh:2: a time text from a second clock read (date +%s)'
for m in fail warn; do
  repo "mode $m"; shtest "$bg"; expect fail "a background sleep in a shell test, mode $m" "scripts/a.test.sh: 1 $shrise"
  repo "mode $m"; shtest "$member"; expect fail "a subshell member with a background sleep, mode $m" "scripts/a.test.sh: 1 $shrise"
  repo "mode $m"; shtest "$varhold"; expect fail "a background sleep with a quoted positional duration, mode $m" "scripts/a.test.sh: 1 $shrise"
  repo "mode $m"; shtest "$varbare"; expect fail "a background sleep with a bare variable duration, mode $m" "scripts/a.test.sh: 1 $shrise"
  repo "mode $m"; shtest "$varbrace"; expect fail "a background sleep with a braced variable duration, mode $m" "scripts/a.test.sh: 1 $shrise"
  repo "mode $m"; shtest 'sleep "$1"'; expect pass "a foreground sleep with a variable duration, mode $m"
  repo "mode $m"; shtest "$fake"; expect fail "a printf fake script with a background sleep, mode $m" "scripts/a.test.sh: 1 $shrise"
  repo "mode $m"; shtest "$hold"; expect fail "a Python sleep hold in a shell test, mode $m" "scripts/a.test.sh: 1 $shrise"
  repo "mode $m"; shtest "$poll"; expect fail "a Python sleep poll with no cap line, mode $m" "scripts/a.test.sh: 1 $shrise"
  repo "mode $m"; shtest "$bg" "$clockhead$clocktail"; expect fail "a second clock read for a time text, mode $m" "$clockmsg"
  repo "mode $m"$'\nscripts/a.test.sh\t1\ta reason'; shtest "$bg" "$clockhead$clocktail"
  expect fail "a second clock read with a cap line for its file, mode $m" "$clockmsg"
  repo "mode $m"$'\nscripts/a.test.sh\t1\ta reason'; shtest "$bg"; expect pass "a rise with a cap line of the new count, mode $m"
  repo "mode $m"$'\nscripts/a.test.sh\t1\ta reason'; shtest "$hold" "$poll"
  expect fail "a rise over its cap line, mode $m" 'scripts/a.test.sh: 2 wall-clock lines, 0 at HEAD; add scripts/a.test.sh<TAB>2<TAB><reason>'
  repo "mode $m"$'\nscripts/a.test.sh\t2\ta reason'; shtest "$hold"
  expect fail "a cap line over the count of a shell test, mode $m" 'scripts/a.test.sh: the cap 2 is over its count 1; lower the cap to 1 or remove the line'
  repo "mode $m"; shtest "$member"; g add -A; g commit -q -m member; shtest "$longmember"
  expect pass "a sleep of 3600 s in place of a sleep of 60 s, mode $m"
  repo "mode $m"; shtest "$hold"; g add -A; g commit -q -m hold; shtest "$poll"; expect pass "a poll in place of a hold, mode $m"
  repo "mode $m"; shtest 'sleep 1 && echo x'; expect pass "a sleep and a command with &&, mode $m"
  repo "mode $m"; shtest 'while :; do sleep 0.1; done'; expect pass "a sleep of a poll loop, mode $m"
  repo "mode $m"; shtest 'sleep 60 > /dev/null 2>&1'; expect pass "a sleep with a redirect and no ampersand, mode $m"
  repo "mode $m"; printf '%s\n' "$bg" > "$tmp/scripts/a.sh"; expect pass "a background sleep in a file that is no shell test, mode $m"
  repo "mode $m"; shtest "$statline"; expect pass "a time text from the stat time of a file, mode $m"
  repo "mode $m"; shtest 'start=$(date +%s)'; expect pass "a clock read with no time text, mode $m"
done

# The other quarantine forms are refused the same way, each marker by its own Tests/ total: a
# `"quarantine:` line with a FLAKE word and no isIntermittent, and a `.disabled(` line.
quarantined() { printf '    withKnownIssue("quarantine: %s, FLAKE a") {\n' "$1"; }
disabled() { printf '    @Test(.disabled("%s"))\n' "$1"; }
quarantine='Tests/: 2 "quarantine: lines, 1 at HEAD; a flaky test moves to the real-time tier (flake-triage.md, Time box)'
repo; quarantined y > "$tmp/Tests/B/j.swift"; expect fail 'a new "quarantine: line with a FLAKE word in mode fail' "$quarantine"
repo 'mode warn'; quarantined y > "$tmp/Tests/B/j.swift"; expect fail 'a new "quarantine: line with a FLAKE word in mode warn' "$quarantine"
repo; quarantined y >> "$tmp/Tests/B/i.swift"; expect fail 'a second "quarantine: line in the same file' "$quarantine"
disabledrise='Tests/: 1 .disabled( lines, 0 at HEAD; a new disabled test; move a flaky test to the real-time tier (flake-triage.md), or gate a test with .enabled(if:)'
repo; disabled slow > "$tmp/Tests/B/j.swift"; expect fail 'a new .disabled( line in mode fail' "$disabledrise"
repo 'mode warn'; disabled slow > "$tmp/Tests/B/j.swift"; expect fail 'a new .disabled( line in mode warn' "$disabledrise"
repo; disabled slow > "$tmp/Tests/B/j.swift"; printf '.disabled(' > "$tmp/Tests/B/j.txt"; expect fail 'a .disabled( line beside a file that is not Swift' "$disabledrise"
repo; disabled slow > "$tmp/Sources/A/a.swift"; expect pass 'a .disabled( line outside Tests/'
repo; disabled slow > "$tmp/Tests/B/j.txt"; expect pass 'a .disabled( line in a file that is not Swift'
repo; quarantined y > "$tmp/Tests/B/j.txt"; expect pass 'a "quarantine: line in a file that is not Swift'
repo; disabled slow > "$tmp/Tests/B/d.swift"; g add -A; g commit -q -m disabled
mv "$tmp/Tests/B/d.swift" "$tmp/Tests/B/e.swift"; expect pass 'a renamed file with a .disabled( line'
disabled other >> "$tmp/Tests/B/e.swift"; expect fail 'a second .disabled( line after the rename' 'Tests/: 2 .disabled( lines, 1 at HEAD;'
repo; quarantined y >> "$tmp/Tests/B/i.swift"; g commit -q -am two
quarantined y > "$tmp/Tests/B/j.swift"; flakeline x > "$tmp/Tests/B/i.swift"; expect pass 'a file with 2 "quarantine: lines split in two files'
repo; : > "$tmp/Tests/B/i.swift"; expect pass 'a removed "quarantine: line'
repo; disabled slow > "$tmp/Tests/B/d.swift"; g add -A; g commit -q -m disabled; : > "$tmp/Tests/B/d.swift"; expect pass 'a removed .disabled( line'
repo; g checkout -q -b side; disabled slow > "$tmp/Tests/B/d.swift"; g add -A; g commit -q -m 'side adds a .disabled( line'; side="$(g rev-parse HEAD)"; g checkout -q main
base="$side"; expect pass 'a BASE tip that adds a .disabled( line the branch lacks'
base="$(g rev-parse main)"; disabled slow > "$tmp/Tests/B/d.swift"; expect fail 'BASE the first commit, a .disabled( line in the work tree' "Tests/: 1 .disabled( lines, 0 at merge-base $base;"
base=

# The debug-only member gate: a Tests/ line that names `.<member>` outside `#if DEBUG` fails when
# Sources/ declares the member only in a debug branch. The debug-only member of a tree is `stats`.
stats='    var stats: Int { 1 }'
dbgsrc() { printf 'struct A {\n%s\n%s\n%s\n}\n' "$1" "$stats" "${2:-#endif}" > "$tmp/Sources/A/a.swift"; }
usage() { printf '%b' "$1" > "$tmp/Tests/B/b.swift"; }
use='let n = a.stats\n'
hit() { echo "Tests/B/b.swift:$1: .stats is declared only under #if DEBUG; put the test in #if DEBUG (tdd skill, Guardrails)"; }
tree; dbgsrc '#if DEBUG'; usage "$use"; expect fail 'a test that reads a debug-only member' "$(hit 1)"
tree; dbgsrc '#if DEBUG'; usage "#if DEBUG\n#else\n$use#endif\n"; expect fail 'a use in the #else branch of #if DEBUG' "$(hit 3)"
tree; printf 'struct A {\n#if !DEBUG\n    var other: Int { 0 }\n#else\n%s\n#endif\n}\n' "$stats" > "$tmp/Sources/A/a.swift"
usage "$use"; expect fail 'a member in the #else branch of #if !DEBUG' "$(hit 1)"
tree; dbgsrc '#if DEBUG && os(macOS)'; usage "$use"; expect fail 'a member in #if DEBUG && os(macOS)' "$(hit 1)"
tree; dbgsrc '#if DEBUG'; usage "#if DEBUG\n$use#endif\n"; expect pass 'a use inside #if DEBUG'
tree; dbgsrc '#if DEBUG'; usage "#if os(macOS)\n#if DEBUG\n$use#endif\n#endif\n"; expect pass 'a use inside #if DEBUG nested in another #if'
tree; dbgsrc '#if DEBUG'; usage "#if DEBUG\n#if os(macOS)\n$use#endif\n#endif\n"; expect pass 'a use inside another #if nested in #if DEBUG'
tree; dbgsrc '#if DEBUG'; usage "$use"; printf 'struct C {\n    var stats: Int = 0\n}\n' > "$tmp/Sources/A/c.swift"
expect pass 'a debug-only name that a release declaration also has'
tree; printf 'struct A {\n#if DEBUG\n    private var stats: Int { 1 }\n#endif\n}\n' > "$tmp/Sources/A/a.swift"; usage "$use"
expect pass 'a private debug member'
tree; printf 'struct A {\n#if DEBUG\n    func make() {\n        let stats = 1\n        _ = stats\n    }\n#endif\n}\n' > "$tmp/Sources/A/a.swift"; usage "$use"
expect pass 'a local let in a function body under #if DEBUG'
tree; dbgsrc '#if DEBUG'; usage '// a.stats is debug only\n'; expect pass 'a // line that names the member'
tree; dbgsrc '#if DEBUG'; usage 'let n = 1 // a.stats is debug only\n'; expect pass 'a trailing comment that names the member'
tree; dbgsrc '#if DEBUG'; usage 'let n = "a.stats"; let m = a.statsCount\n'; expect pass 'a string and a longer name'
tree; dbgsrc '#if DEBUG || TESTING'; usage "$use"; expect pass 'a member under #if DEBUG || TESTING'
# The scans read a file list only: with no file in a list they must not read standard input.
tree; echo 'let n = 1' > "$tmp/Sources/A/a.swift"; usage "$use"; feed=$'#if DEBUG\n    var stats: Int { 1 }\n#endif'
expect pass 'a tree with no #if DEBUG in Sources'
tree; dbgsrc '#if DEBUG'; usage 'let n = 1\n'; feed='let n = a.stats'; expect pass 'a test that names no debug-only member'
feed=
# The brace-kind pass: a class func is no type scope, and a regex literal holds no brace.
tree; printf 'struct A {\n#if DEBUG\n    class func make() {\n        let stats = 1\n        _ = stats\n    }\n#endif\n}\n' > "$tmp/Sources/A/a.swift"; usage "$use"
expect pass 'a local let in a class func body under #if DEBUG'
tree; dbgsrc '#if DEBUG'; usage "$use"
printf 'struct C {\n    func parse() {\n        let re = /\\{(\\d+)/\n        _ = re\n    }\n    var stats: Int = 0\n}\n' > "$tmp/Sources/A/c.swift"
expect pass 'a regex literal with an unbalanced brace before a release member'
# A brace on a line of its own takes its kind from the lines of its header.
tree; dbgsrc '#if DEBUG'; usage "$use"
printf 'struct C:\n    Hashable,\n    Sendable\n{\n    var stats: Int = 0\n}\n' > "$tmp/Sources/A/c.swift"
expect pass 'a release member of a type with a wrapped conformance list'
tree; dbgsrc '#if DEBUG'; usage "$use"
printf 'struct C:\n    Hashable,\n    Sendable\n    // the conformances of C\n{\n    var stats: Int = 0\n}\n' > "$tmp/Sources/A/c.swift"
expect pass 'a release member of a type with a comment line before its own-line brace'
tree; dbgsrc '#if DEBUG'; usage "$use"
printf 'struct C:\n    Hashable,\n    Sendable\n\n{\n    var stats: Int = 0\n}\n' > "$tmp/Sources/A/c.swift"
expect pass 'a release member of a type with a blank line before its own-line brace'
tree; dbgsrc '#if DEBUG'; usage "$use"
printf 'extension C\nwhere T: Hashable\n{\n    var stats: Int { 0 }\n}\n' > "$tmp/Sources/A/c.swift"
expect pass 'a release member of an extension with a wrapped where clause'
tree; printf 'struct A {\n#if DEBUG\n    func make(\n        a: Int,\n        b: Int\n    ) -> Int\n    {\n        let stats = 1\n        return stats\n    }\n#endif\n}\n' > "$tmp/Sources/A/a.swift"; usage "$use"
expect pass 'a local let in a func with a wrapped signature under #if DEBUG'
tree; printf 'struct A {\n#if DEBUG\n    struct Inner:\n        Hashable\n    {\n        var stats: Int = 0\n    }\n#endif\n}\n' > "$tmp/Sources/A/a.swift"; usage "$use"
expect fail 'a debug-only member of a type with a wrapped conformance list' "$(hit 1)"
# A pass that fails is no pass: a `git grep` status above 1 or an awk error stops the script. Status 1
# of `git grep` is "no match" and passes (the cases above).
realgit="$(command -v git)"
mkdir "$shims/awk" "$shims/git"
printf '#!/bin/sh\nexit 2\n' > "$shims/awk/awk"
printf '#!/bin/bash\nfor a; do [[ $a == grep ]] && exit 128; done\nexec "%s" "$@"\n' "$realgit" > "$shims/git/git"
chmod +x "$shims/awk/awk" "$shims/git/git"
tree; rm -r "$tmp/Tests"; expect pass 'a tree with no Tests folder'
tree; dbgsrc '#if DEBUG'; usage "$use"; PATH="$shims/awk:$PATH" expect fail 'a pass whose awk fails' 'awk failed with status 2'
tree; dbgsrc '#if DEBUG'; usage "$use"; PATH="$shims/git:$PATH" expect fail 'a pass whose git grep fails' 'git grep failed with status 128'
# The pick shim fails only the awk whose arguments hold $AWK_FAIL. Each failed pass exits 2.
mkdir "$shims/pick"
printf '#!/bin/bash\nfor a; do [[ $a == *"$AWK_FAIL"* ]] && exit 3; done\nexec "%s" "$@"\n' "$(command -v awk)" > "$shims/pick/awk"
chmod +x "$shims/pick/awk"
exit2() { [[ $code -eq 2 ]] || { echo "FAIL: $1: exit $code, want 2"; failures=$((failures + 1)); }; }
tree; dbgsrc '#if DEBUG'; usage "$use"
AWK_FAIL=want=dbg PATH="$shims/pick:$PATH" expect fail 'a debug pass whose awk fails' 'awk failed with status 3'; exit2 'a debug pass whose awk fails'
repo; more; AWK_FAIL='FILENAME == ARGV[1]' PATH="$shims/pick:$PATH" expect fail 'a rise pass whose awk fails' 'awk failed with status 3'
exit2 'a rise pass whose awk fails'
repo; AWK_FAIL=want=total PATH="$shims/pick:$PATH" expect fail 'a marker total whose awk fails' 'awk failed with status 3'
exit2 'a marker total whose awk fails'
tree; raw Tests/B/b.swift; allow 'Tests/B/b.swift\tthe wait of the test\n'; chmod 000 "$tmp/scripts/check-waits.allow"
expect fail 'an allow file that cannot be read' 'scripts/check-waits.allow cannot be read'; exit2 'an allow file that cannot be read'
# In a git work tree the gate runs only when a Swift file under Sources/ or Tests/ differs from the reference.
repo; dbgsrc '#if DEBUG'; usage "$use"; g add -A; g commit -q -m fault
mkdir -p "$tmp/docs"; echo note > "$tmp/docs/a.md"; expect pass 'a docs-only change on a tree that holds the fault'
echo 'let m = 1' >> "$tmp/Tests/B/b.swift"; expect fail 'a changed Tests file on a tree that holds the fault' "$(hit 1)"
# The use pass reads the changed Tests/ files only, unless a changed Sources/ file has DEBUG. Here
# Tests/B/b.swift holds an old use and is unchanged; hit() names its line.
clean='let n = 1\n'
repo; dbgsrc '#if DEBUG'; usage "$clean"; g add -A; g commit -q -m clean
echo 'let m = a.stats' >> "$tmp/Tests/B/b.swift"; expect fail 'a new use in a changed Tests file' "$(hit 2)"
repo; dbgsrc '#if DEBUG'; usage "$use"; g add -A; g commit -q -m fault
echo '// changed' >> "$tmp/Sources/A/a.swift"; expect fail 'an old use in an unchanged Tests file when a changed Sources file has DEBUG' "$(hit 1)"
repo; dbgsrc '#if DEBUG'; usage "$use"; g add -A; g commit -q -m fault
echo 'let k = 1' > "$tmp/Sources/A/c.swift"; expect pass 'an old use in an unchanged Tests file when a changed Sources file has no DEBUG'
repo; dbgsrc '#if DEBUG'; usage "$use"; g add -A; g commit -q -m fault
echo 'let m = 1' > "$tmp/Tests/B/c.swift"; expect pass 'a changed Tests file with no use beside an old use'
echo 'let m = a.stats' > "$tmp/Tests/B/c.swift"; expect fail 'a new untracked Tests file with a use' 'Tests/B/c.swift:1: .stats is declared only under #if DEBUG'
repo; dbgsrc '#if DEBUG'; usage "$use"; g add -A; g commit -q -m fault
mv "$tmp/Tests/B/b.swift" "$tmp/Tests/B/d.swift"; expect fail 'a renamed Tests file with a use' 'Tests/B/d.swift:1: .stats is declared only under #if DEBUG'
repo; dbgsrc '#if DEBUG'; usage "$use"; g add -A; g commit -q -m fault
rm "$tmp/Tests/B/b.swift"; expect pass 'a removed Tests file'
# A change of the gate script runs the gate on the whole tree.
repo; echo '#!/bin/bash' > "$tmp/scripts/check-waits.sh"; dbgsrc '#if DEBUG'; usage "$use"; g add -A; g commit -q -m fault
echo '# changed' >> "$tmp/scripts/check-waits.sh"; expect fail 'a change of only the gate script on a tree that holds the fault' "$(hit 1)"

[[ $failures -eq 0 ]] && echo "check-waits tests: all passed"
exit $((failures > 0))
