#!/bin/bash
# Check that bench.sh clears the PCH files and the module caches of its copy when the copy was
# built under another root (a .build cloned from another checkout), and keeps them when the root
# is the same. Check that the names join into one filter, that a run with no test exits 1, that a
# bare bench.sh takes the build lock of its repo, and that the benches of one bench-pairs.sh run
# share one hold. Check that a second bench keeps each unchanged file of the copy (inode and mtime)
# and that the copy follows an edit, a new file, and a deleted file of an @main source. Check that
# a high load voids a run (exit 76) and ends a pairs set. Check that a cold copy builds only in the
# lead form (WITH_LOCK_MAX_WAIT=0): another call exits 75, and make bench exits 2 with Error 75,
# before any build. A copy is cold with no release test bundle, with no built stamp, or when it
# differs from the source (a file to copy or delete, a changed Package.swift or @main file). A fake
# swift, a fake sysctl, and a stub check-changed.sh stand in for the build, the load, and the load wait.
# Run by scripts/bench-pairs.test.sh, which make test-hooks runs.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
failures=0
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
# The staged scripts run sweep-test-temp.sh: each case sweeps folders of this test, not the real ones.
export SWEEP_USER_TEMP="$tmp/user-temp" SWEEP_SHORT_TEMP="$tmp/short-temp"
mkdir -p "$SWEEP_USER_TEMP" "$SWEEP_SHORT_TEMP"
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE
# The fixture copy is cold (the fake swift builds no test bundle): the lead form lets bench.sh build it.
export WITH_LOCK_MAX_WAIT=0
# On a loaded machine, the short holds of this test add up to two building trees of the cap.
export WITH_LOCK_NO_CAP=1
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }

root="$tmp/root" cache="$tmp/root/.build/bench/.build"
mkdir -p "$root/scripts" "$root/Sources/App" "$root/Tests/T" "$tmp/bin"
cp "$here/bench.sh" "$here/bench-pairs.sh" "$here/sweep-test-temp.sh" "$here/with-lock.sh" "$here/lock-words.sh" "$root/scripts/"
# The stub load wait logs each call in wait.log. The call number FAKE_VOID_AT gives the bench void
# of check-changed.sh: the stop text on stdout and exit 76.
cat > "$root/scripts/check-changed.sh" <<'EOF'
#!/bin/bash
echo "$*" >> "$FAKE_DIR/wait.log"
[[ "$(wc -l < "$FAKE_DIR/wait.log" | tr -d ' ')" != "${FAKE_VOID_AT:-0}" ]] ||
    { echo 'load 9.00 after 300 s, not under 8'; exit 76; }
exit 0
EOF
# The fake sysctl gives the 1-minute load FAKE_LOAD (default 1.00) and 8 cores.
cat > "$tmp/bin/sysctl" <<'EOF'
#!/bin/bash
case "$*" in
    '-n vm.loadavg') echo "{ ${FAKE_LOAD:-1.00} 1.00 1.00 }" ;;
    '-n hw.ncpu') echo 8 ;;
    *) exec /usr/sbin/sysctl "$@" ;;
esac
EOF
chmod +x "$tmp/bin/sysctl"
unset CHECK_LOAD_MAX
# The fake swift logs its arguments in args.log, and the hold value that it gets and the pid file of
# the lock of the repo in lock.log. With FAKE_NONE=1, its test run prints the two no-test strings
# of test-filter.sh. With FAKE_BUILD_FAIL=1, its build call exits 1.
export FAKE_PID_FILE="$root/.git/dirigible-build.lock/pid" FAKE_DIR="$tmp" FAKE_NONE=""
cat > "$tmp/bin/swift" <<'EOF'
#!/bin/bash
echo "$*" >> "$FAKE_DIR/args.log"
[[ "$1" != build || -z "${FAKE_BUILD_FAIL:-}" ]] || exit 1
[[ "$1" != test || -z "${SWEEP_USER_TEMP:-}" ]] || ls "$SWEEP_USER_TEMP" > "$FAKE_DIR/seen-roots.log"
[[ -z "${FAKE_MOVE:-}" ]] || git -C "$FAKE_MOVE" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q --allow-empty -m moved
echo "${DIRIGIBLE_BUILD_LOCK:-none} $(cat "$FAKE_PID_FILE" 2>/dev/null || echo free)" >> "$FAKE_DIR/lock.log"
if [[ "$1" == test && -n "$FAKE_NONE" ]]; then
    echo 'No matching test cases were run'
    echo 'Test run with 0 tests passed after 0.001 seconds.' >&2
else
    [[ -z "${FAKE_UNREAD:-}" ]] || printf '◇ Suite XBenchmark started.\nXBenchmark wobble %s seconds\n' "$FAKE_UNREAD"
    echo "XBenchmark a: p50 0.001 seconds, p95 0.001 seconds"
    if [[ "$1" == test && -n "${FAKE_FAIL:-}" ]]; then
        budget='✘ Test t() recorded an issue at X.swift:1:1: Expectation failed: (value → 0.01 seconds) <= (budget → 0.008 seconds)'
        case "$FAKE_FAIL" in
            budget | signal* | status2) echo "$budget" ;;
            mixed) echo "$budget"; echo '✘ Test t() recorded an issue at X.swift:2:1: Expectation failed: (count → 3) == 4' ;;
            crash) echo "$budget"; exit 139 ;;
            xctest) echo '/x/Tests/T/XTests.swift:12: error: -[TTests.XTests testA] : XCTAssertTrue failed'; echo "$budget" ;;
        esac
        echo "Test run with 1 test failed"
        case "$FAKE_FAIL" in
            signal*) echo 'error: Exited with unexpected signal code 11'; exit "${FAKE_FAIL#signal}" ;;
            status2) exit 2 ;;
        esac
        exit 1
    fi
    echo "Test run with 1 test passed"
fi
EOF
chmod +x "$root/scripts/check-changed.sh" "$tmp/bin/swift"
printf '.executableTarget(name: "App")\n' > "$root/Package.swift"
printf '{}\n' > "$root/Package.resolved"
printf '@main\nstruct App {}\n' > "$root/Sources/App/main.swift"
printf 'x\n' > "$root/Tests/T/t.swift"
# The bench copy stays out of git, so each bench log says tree clean, as bench-pairs.sh needs.
printf '.build/\n' > "$root/.gitignore"
cp "$here/../Makefile" "$root/"
git -C "$root" init -q && git -C "$root" add -A &&
    git -C "$root" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m base
# The main side of a pair run: a worktree of the same repo (one build lock) on another commit.
git -C "$root" worktree add -q --detach "$tmp/main" &&
    git -C "$tmp/main" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q --allow-empty -m main

# seed: a PCH file and a module cache in the copy, as a build leaves them.
seed() { mkdir -p "$cache/x/release/ModuleCache" && touch "$cache/x/release/a.pch" "$cache/x/release/ModuleCache/m"; }
run() { PATH="$tmp/bin:$PATH" "$root/scripts/bench.sh" X > "$tmp/out" 2>&1 || fail "$1: bench.sh failed: $(cat "$tmp/out")"; }

seed
run "no stamp"
[[ ! -e "$cache/x/release/a.pch" && ! -e "$cache/x/release/ModuleCache" ]] || fail "no stamp: the cache stays"
[[ "$(cat "$cache/dirigible-bench-root" 2>/dev/null)" == "$root/.build/bench" ]] || fail "no stamp: the stamp is not the copy path"

seed
run "the same root"
[[ -e "$cache/x/release/a.pch" && -e "$cache/x/release/ModuleCache/m" ]] || fail "the same root: the cache is gone"

echo /other/root/.build/bench > "$cache/dirigible-bench-root"
run "another root"
[[ ! -e "$cache/x/release/a.pch" && ! -e "$cache/x/release/ModuleCache" ]] || fail "another root: the cache stays"

# A second bench keeps each rewritten copy file as it is (inode and mtime): a new mtime makes the
# build compile the module again. The copy still follows an edit, a new file, and a deleted file.
copy="$root/.build/bench"
touch -t 202601010000 "$copy/Package.swift" "$copy/Sources/App/main.swift"
before="$(stat -f '%i %m' "$copy/Package.swift" "$copy/Sources/App/main.swift")"
run "copy: second bench"
after="$(stat -f '%i %m' "$copy/Package.swift" "$copy/Sources/App/main.swift")"
[[ "$before" == "$after" ]] || fail "copy: a second bench rewrote the copy: [$before] then [$after]"
[[ "$(cat "$copy/Package.swift")" == '.target(name: "App")' && "$(head -1 "$copy/Sources/App/main.swift")" == '' ]] ||
    fail "copy: no rewrite: $(cat "$copy/Package.swift") / $(head -1 "$copy/Sources/App/main.swift")"
printf '@main\nstruct App { let v = 2 }\n' > "$root/Sources/App/main.swift"
run "copy: an edit"
[[ "$(sed -n 2p "$copy/Sources/App/main.swift")" == 'struct App { let v = 2 }' ]] ||
    fail "an edit of an @main file is not in the copy: $(cat "$copy/Sources/App/main.swift")"
mkdir -p "$root/Sources/Cli" && printf '@main\nstruct C {}\n' > "$root/Sources/Cli/c.swift"
run "copy: a new file"
[[ "$(head -1 "$copy/Sources/Cli/c.swift")" == '' && "$(sed -n 2p "$copy/Sources/Cli/c.swift")" == 'struct C {}' ]] ||
    fail "a new @main file is not in the copy, rewritten: $(cat "$copy/Sources/Cli/c.swift" 2>&1)"
rm "$root/Sources/Cli/c.swift"
run "copy: a deleted file"
[[ ! -e "$copy/Sources/Cli/c.swift" ]] || fail "the deleted @main file stays in the copy"
rm -rf "$root/Sources/Cli" && git -C "$root" checkout -q -- Sources

# Names in one argument (make bench FILTER='A B') or in several join into one filter.
for names in "A B" "A  B"; do
    : > "$tmp/args.log"
    PATH="$tmp/bin:$PATH" "$root/scripts/bench.sh" $names > "$tmp/out" 2>&1 || fail "names '$names': bench.sh failed: $(cat "$tmp/out")"
    grep -q -- '--filter A|B$' "$tmp/args.log" || fail "names '$names': no joined filter: $(cat "$tmp/args.log")"
done
: > "$tmp/args.log"
PATH="$tmp/bin:$PATH" "$root/scripts/bench.sh" "A B" > "$tmp/out" 2>&1 || fail "one argument: bench.sh failed: $(cat "$tmp/out")"
grep -q -- '--filter A|B$' "$tmp/args.log" || fail "one argument 'A B': no joined filter: $(cat "$tmp/args.log")"

# A test run with both no-test strings ran no test: exit 1, with a line that names the filter.
FAKE_NONE=1 PATH="$tmp/bin:$PATH" "$root/scripts/bench.sh" NoSuchBench > "$tmp/out" 2>&1
code=$?
[[ $code -eq 1 && "$(cat "$tmp/out")" == *'bench: no test matched the filter NoSuchBench'* ]] ||
    fail "no test: exit $code: $(cat "$tmp/out")"

# A timed run whose output has a time line that bench-pairs.sh --compare reads in no form exits 1
# and names the line; a trace run is no timing, so it does not check the lines.
FAKE_UNREAD=0.5 PATH="$tmp/bin:$PATH" "$root/scripts/bench.sh" X > "$tmp/out" 2>&1
code=$?
[[ $code -eq 1 && "$(tail -1 "$tmp/out")" == 'bench: no pairs form: XBenchmark wobble 0.5 seconds' ]] ||
    fail "an unread time line: exit $code: $(cat "$tmp/out")"
PATH="$tmp/bin:$PATH" "$root/scripts/bench.sh" X > "$tmp/out" 2>&1 || fail "read time lines: bench.sh failed: $(cat "$tmp/out")"

# A timed run whose end load is not under the max (CHECK_LOAD_MAX, else the core count) is void:
# exit 76 and the void line. Near case: 7.99 keeps the status of the run.
FAKE_LOAD=8.00 CHECK_LOAD_MAX=8 PATH="$tmp/bin:$PATH" "$root/scripts/bench.sh" X > "$tmp/out" 2>&1
code=$?
[[ $code -eq 76 && "$(tail -1 "$tmp/out")" == 'bench: void: load 8.00 after the timed run, not under 8' ]] ||
    fail "end load 8.00: exit $code: $(cat "$tmp/out")"
FAKE_LOAD=7.99 CHECK_LOAD_MAX=8 PATH="$tmp/bin:$PATH" "$root/scripts/bench.sh" X > "$tmp/out" 2>&1
code=$?
[[ $code -eq 0 && "$(cat "$tmp/out")" != *'bench: void'* ]] || fail "end load 7.99: exit $code: $(cat "$tmp/out")"
# A failed timed run whose only failed issues are budget misses is void at a high end load, as a
# passed run is: the load can cause the miss. A run with no budget issue, with another failed
# expectation (also an XCTest failure), with no report line, with a crash line beside the report
# (exit 139 or 1), or with a status other than 1, and a budget miss at a low end load, keep the status.
FAKE_FAIL=budget FAKE_LOAD=8.00 CHECK_LOAD_MAX=8 PATH="$tmp/bin:$PATH" "$root/scripts/bench.sh" X > "$tmp/out" 2>&1
code=$?
[[ $code -eq 76 && "$(tail -1 "$tmp/out")" == 'bench: void: load 8.00 after the timed run, not under 8' ]] ||
    fail "budget miss at end load 8.00: exit $code: $(cat "$tmp/out")"
for kept in 1:8.00:1 mixed:8.00:1 crash:8.00:139 budget:7.99:1 signal139:8.00:139 signal1:8.00:1 xctest:8.00:1 status2:8.00:2; do
    IFS=: read -r how at want <<< "$kept"
    FAKE_FAIL=$how FAKE_LOAD=$at CHECK_LOAD_MAX=8 PATH="$tmp/bin:$PATH" "$root/scripts/bench.sh" X > "$tmp/out" 2>&1
    code=$?
    [[ $code -eq $want && "$(cat "$tmp/out")" != *'bench: void'* ]] || fail "failed run $how at end load $at: exit $code: $(cat "$tmp/out")"
done
FAKE_LOAD=8.00 PATH="$tmp/bin:$PATH" "$root/scripts/bench.sh" X > "$tmp/out" 2>&1
code=$?
[[ $code -eq 76 && "$(tail -1 "$tmp/out")" == 'bench: void: load 8.00 after the timed run, not under 8' ]] ||
    fail "end load 8.00 with the core count: exit $code: $(cat "$tmp/out")"
# A void of the load wait (exit 76) runs no swift test and exits 76 with the stop text.
: > "$tmp/wait.log"; : > "$tmp/args.log"
FAKE_VOID_AT=1 PATH="$tmp/bin:$PATH" "$root/scripts/bench.sh" X > "$tmp/out" 2>&1
code=$?
[[ $code -eq 76 && "$(cat "$tmp/out")" == *'bench: void: load 9.00 after 300 s, not under 8; no timed run'* ]] ||
    fail "a void of the load wait: exit $code: $(cat "$tmp/out")"
grep -q '^test ' "$tmp/args.log" && fail "a void of the load wait: swift test ran: $(cat "$tmp/args.log")"

# A bare bench.sh takes the lock of its repo: each swift call gets the value in the pid file.
: > "$tmp/lock.log"
run "lock"
[[ "$(grep -cE '^([0-9]+) \1$' "$tmp/lock.log")" -eq 2 ]] || fail "lock: swift ran with no hold of the lock: $(cat "$tmp/lock.log")"

# One bench-pairs.sh run (an A/A pair and one main/branch pair) holds the lock once: its four
# benches get one value, and it is in the pid file. Its out folder is in .build/, which git ignores.
: > "$tmp/lock.log"
PATH="$tmp/bin:$PATH" "$root/scripts/bench-pairs.sh" "$tmp/main" X 1 "$root/.build/pairs" > "$tmp/out" 2>&1 ||
    fail "pairs: bench-pairs.sh failed: $(cat "$tmp/out")"
grep -vqE '^([0-9]+) \1$' "$tmp/lock.log" && fail "pairs: a bench ran with no hold of the lock: $(cat "$tmp/lock.log")"
[[ "$(sort -u "$tmp/lock.log" | wc -l | tr -d ' ')" -eq 1 && "$(wc -l < "$tmp/lock.log" | tr -d ' ')" -eq 8 ]] ||
    fail "pairs: the benches did not share one hold: $(cat "$tmp/lock.log")"
# Each run writes its start and end load from the two bench: load lines of its log.
[[ "$(grep -cE '^(aa-1|aa-2|main-1|branch-1) [0-9:]{8} start 1.00 end 1.00$' "$root/.build/pairs/load.txt")" == 4 ]] ||
    fail "pairs: the load lines: $(cat "$root/.build/pairs/load.txt")"

# The first void run ends the set: no later bench runs, load.txt holds its void line, and the
# compare names the void, not a missing log. void_pairs <run> <void at> <want stop text> [env...]
voids=0
void_pairs() {
    voids=$((voids + 1))
    local run="$1" at="$2" stop="$3" dir="$root/.build/pairs-void-$voids" want="" n=0 r
    shift 3
    for r in aa-1 aa-2 main-1; do want+=" $r.log" n=$((n + 1)); [[ $r != "$run" ]] || break; done
    : > "$tmp/wait.log"; : > "$tmp/args.log"
    out="$(env "$@" FAKE_VOID_AT="$at" PATH="$tmp/bin:$PATH" "$root/scripts/bench-pairs.sh" "$tmp/main" X 1 "$dir" 2>&1)"
    code=$?
    [[ $code -eq 1 && "$out" == *"NO VERDICT: $run is void ($stop)"* && "$out" != *'no complete'* ]] ||
        fail "void at $run: exit $code: $out"
    grep -qxF "$run: the bench is void: bench: void: $stop" "$dir/load.txt" 2>/dev/null || fail "void at $run: load.txt: $(cat "$dir/load.txt" 2>&1)"
    [[ "$(cd "$dir" && ls *.log | paste -sd' ' -)" == "${want# }" ]] || fail "void at $run: logs [$(ls "$dir" | xargs)], want [${want# }]"
    [[ "$(wc -l < "$tmp/wait.log" | tr -d ' ')" == "$n" ]] || fail "void at $run: load waits: $(cat "$tmp/wait.log")"
}
void_pairs aa-1 1 'load 9.00 after 300 s, not under 8; no timed run'
void_pairs aa-2 2 'load 9.00 after 300 s, not under 8; no timed run'
void_pairs main-1 3 'load 9.00 after 300 s, not under 8; no timed run'
[[ "$(grep -c '^test ' "$tmp/args.log")" == 2 ]] || fail "void at main-1: swift test calls: $(cat "$tmp/args.log")"
void_pairs aa-1 0 'load 8.00 after the timed run, not under 8' FAKE_LOAD=8.00 CHECK_LOAD_MAX=8
void_pairs aa-1 0 'load 8.00 after the timed run, not under 8' FAKE_LOAD=8.00 CHECK_LOAD_MAX=8 FAKE_FAIL=budget

# A pair run checks its provenance at the start, not only at --compare. A change in a bench input
# of a tree refuses the run with exit 2 before a bench; an untracked doc is not a bench input, so
# its tree stays clean; a HEAD that moves during the run stops the run before the next bench.
echo '// x' >> "$tmp/main/Sources/App/main.swift"
: > "$tmp/args.log"
out="$(PATH="$tmp/bin:$PATH" "$root/scripts/bench-pairs.sh" "$tmp/main" X 1 "$root/.build/pairs-dirty" 2>&1)"
code=$?
[[ $code -eq 2 && "$out" == *'has a change in the bench inputs'* ]] || fail "a changed bench input: exit $code: $out"
[[ ! -s "$tmp/args.log" && ! -e "$root/.build/pairs-dirty" ]] || fail 'a changed bench input: a bench ran or the folder was made'
git -C "$tmp/main" checkout -q -- Sources
echo note > "$root/notes.md"
run "an untracked doc"
grep -q '^bench: commit [0-9a-f]* tree clean filter X$' "$tmp/out" || fail "an untracked doc made the tree dirty: $(head -1 "$tmp/out")"
out="$(FAKE_MOVE="$tmp/main" PATH="$tmp/bin:$PATH" "$root/scripts/bench-pairs.sh" "$tmp/main" X 1 "$root/.build/pairs-moved" 2>&1)"
code=$?
[[ $code -eq 1 && "$out" == *'moved during the run'* ]] || fail "a moved HEAD: exit $code: $out"
[[ -e "$root/.build/pairs-moved/aa-1.log" && ! -e "$root/.build/pairs-moved/aa-2.log" ]] || fail "a moved HEAD: the run did not stop after aa-1: $(ls "$root/.build/pairs-moved" 2>/dev/null | xargs)"

# --trace <file>: the run step is an xctrace record of the bundle through scripts/test-helper.sh,
# with no swift test. The fake xcrun logs its arguments in xcrun.log. Its record prints the report
# line of FAKE_TESTS tests (FAKE_NONE: the two no-test strings) and exits FAKE_RECORD_EXIT; its
# --toc lists a time-profile table unless FAKE_NO_TABLE is set; its table export writes two samples:
# the leaf Leaf under the frame Span, and the leaf Setup.
cp "$here/trace-top.py" "$root/scripts/"
printf '#!/bin/bash\nexit 0\n' > "$root/scripts/test-helper.sh"
chmod +x "$root/scripts/test-helper.sh"
cat > "$tmp/bin/xcrun" <<'EOF'
#!/bin/bash
echo "$*" >> "$FAKE_DIR/xcrun.log"
output=""
for ((i = 1; i < $#; i++)); do [[ "${!i}" == --output ]] && { j=$((i + 1)); output="${!j}"; }; done
case "$2 $*" in
record*)
    mkdir "$output" || exit 9
    if [[ -n "$FAKE_NONE" ]]; then
        echo 'No matching test cases were run'
        echo 'Test run with 0 tests passed after 0.001 seconds.'
    else
        [[ -z "${FAKE_UNREAD:-}" ]] || printf '◇ Suite XBenchmark started.\nXBenchmark wobble %s seconds\n' "$FAKE_UNREAD"
        echo "Test run with ${FAKE_TESTS:-1} test passed"
    fi
    exit "${FAKE_RECORD_EXIT:-0}" ;;
*--toc*) [[ -n "${FAKE_NO_TABLE:-}" ]] && echo '<table schema="cpu-profile"/>' || echo '<table schema="time-profile"/>' ;;
export*) echo '<trace-query-result><node><row><backtrace id="1"><frame id="2" name="Leaf"/><frame id="3" name="Span"/></backtrace></row><row><backtrace id="4"><frame id="5" name="Setup"/></backtrace></row></node></trace-query-result>' > "$output" ;;
esac
EOF
chmod +x "$tmp/bin/xcrun"
mkdir -p "$tmp/logs"
# trace <name> <file> <names...>: run bench.sh --trace from $tmp (so the file can be relative).
trace() {
    local file="$2"
    shift 2
    rm -rf "$tmp/logs/"* && : > "$tmp/xcrun.log" && : > "$tmp/args.log"
    (cd "$tmp" && PATH="$tmp/bin:$PATH" "$root/scripts/bench.sh" --trace "$file" "$@") > "$tmp/out" 2>&1
    code=$?
}
bundle="$root/.build/bench/.build/$(uname -m)-apple-macosx/release/DirigiblePackageTests.xctest/Contents/MacOS/DirigiblePackageTests"
want="xctrace record --template Time Profiler --no-prompt --time-limit 10m --output $tmp/logs/a.trace"
want+=" --env DIRIGIBLE_SLOW_TESTS=1 --target-stdout - --launch -- $root/scripts/test-helper.sh"
want+=" --test-bundle-path $bundle --testing-library swift-testing --no-parallel --filter A|B"
trace pass logs/a.trace A B
[[ $code -eq 0 ]] || fail "trace: exit $code: $(cat "$tmp/out")"
[[ "$(head -1 "$tmp/xcrun.log")" == "$want" ]] || fail "trace: the record call: $(head -1 "$tmp/xcrun.log")"
grep -q '^test ' "$tmp/args.log" && fail "trace: swift test ran: $(cat "$tmp/args.log")"
# The provenance line names the trace, so the cost review of reflect does not count it as a repeat
# of a timed bench of the same commit and filter.
grep -qE '^bench: commit [0-9a-f]+ tree clean filter A\|B trace$' "$tmp/out" || fail "trace: the provenance line: $(head -1 "$tmp/out")"
[[ "$(cat "$tmp/logs/a.trace.top.txt" 2>&1)" == $'Leaf 1 50.0%\nSetup 1 50.0%' ]] || fail "trace: the top frames: $(cat "$tmp/logs/a.trace.top.txt" 2>&1)"
# --under <name>: the same record call, and the top list counts only the samples under <name>.
trace under logs/a.trace --under Span A B
[[ $code -eq 0 && "$(head -1 "$tmp/xcrun.log")" == "$want" ]] || fail "trace --under: exit $code, the record call: $(head -1 "$tmp/xcrun.log") $(cat "$tmp/out")"
[[ "$(cat "$tmp/logs/a.trace.top.txt" 2>&1)" == 'Leaf 1 100.0%' ]] || fail "trace --under: the top frames: $(cat "$tmp/logs/a.trace.top.txt" 2>&1)"
FAKE_UNREAD=0.5 trace unread logs/a.trace A
[[ $code -eq 0 && "$(cat "$tmp/out")" != *'no pairs form'* ]] || fail "trace with an unread time line: exit $code: $(cat "$tmp/out")"
# A bench miss fails the test, and xctrace then exits nonzero: the trace is still the result.
FAKE_RECORD_EXIT=54 trace miss logs/a.trace A
[[ $code -eq 0 && -s "$tmp/logs/a.trace.top.txt" ]] || fail "trace of a failed test: exit $code: $(cat "$tmp/out")"
FAKE_TESTS=0 trace zero logs/a.trace A
[[ $code -eq 1 && "$(cat "$tmp/out")" == *'bench: the traced run printed no Test run with line of 1 test or more'* ]] ||
    fail "trace with 0 tests: exit $code: $(cat "$tmp/out")"
grep -q 'export' "$tmp/xcrun.log" && fail "trace with 0 tests: an export ran"
FAKE_NONE=1 trace none logs/a.trace NoSuchBench
[[ $code -eq 1 && "$(cat "$tmp/out")" == *'bench: no test matched the filter NoSuchBench'* ]] || fail "trace with no test: exit $code: $(cat "$tmp/out")"
FAKE_NO_TABLE=1 trace table logs/a.trace A
[[ $code -eq 1 && "$(cat "$tmp/out")" == *'has no time-profile table'* && ! -e "$tmp/logs/a.trace.xml" ]] ||
    fail "trace with no table: exit $code: $(cat "$tmp/out")"
# A trace that exists is refused before the build: the script does not delete it.
rm -rf "$tmp/logs/"* && mkdir "$tmp/logs/a.trace" && : > "$tmp/args.log"
(cd "$tmp" && PATH="$tmp/bin:$PATH" "$root/scripts/bench.sh" --trace logs/a.trace A) > "$tmp/out" 2>&1
code=$?
[[ $code -eq 2 && "$(cat "$tmp/out")" == *'bench: the trace exists'* && -d "$tmp/logs/a.trace" && ! -s "$tmp/args.log" ]] ||
    fail "an existing trace: exit $code: $(cat "$tmp/out")"
# A derived file of an earlier trace is refused before the build too: else the export fails after
# the full traced run.
for derived in a.trace.xml a.trace.top.txt; do
    rm -rf "$tmp/logs/"* && : > "$tmp/logs/$derived" && : > "$tmp/args.log"
    (cd "$tmp" && PATH="$tmp/bin:$PATH" "$root/scripts/bench.sh" --trace logs/a.trace A) > "$tmp/out" 2>&1
    code=$?
    [[ $code -eq 2 && "$(cat "$tmp/out")" == *"bench: the trace exists: $tmp/logs/$derived"* && ! -s "$tmp/args.log" ]] ||
        fail "an existing $derived: exit $code: $(cat "$tmp/out")"
done
# A call with no --trace calls no xcrun.
: > "$tmp/xcrun.log"
run "no trace"
[[ ! -s "$tmp/xcrun.log" ]] || fail "no trace: xcrun ran: $(cat "$tmp/xcrun.log")"

# The timed run sweeps the temp folders of dead test processes first: when the fake swift test
# call runs, the dead root is gone and the root of a live process stays.
/bin/sleep 0 &
dead=$!
wait "$dead"
mkdir -p "$tmp/sweep-user/DirigibleTestRun-$dead" "$tmp/sweep-user/DirigibleTestRun-$$" "$tmp/sweep-short"
SWEEP_USER_TEMP="$tmp/sweep-user" SWEEP_SHORT_TEMP="$tmp/sweep-short" run "sweep"
[[ "$(cat "$tmp/seen-roots.log" 2>&1)" == "DirigibleTestRun-$$" ]] ||
    fail "sweep: the swift test call saw: $(cat "$tmp/seen-roots.log" 2>&1)"

# A cold copy (no release test bundle) builds only in the lead form, WITH_LOCK_MAX_WAIT=0: another
# call exits 75 before its bench line, its build, and (bare) its lock wait. Each refusal case
# clears the variable, as the export at the top and the push check set it. make bench exits 2.
bare() { WITH_LOCK_MAX_WAIT=0 PATH="$tmp/bin:$PATH" "$root/scripts/bench.sh" X > "$tmp/out" 2>&1; }
ordinary() { env -u WITH_LOCK_MAX_WAIT "$@" PATH="$tmp/bin:$PATH" "$root/scripts/with-lock.sh" "$root/scripts/bench.sh" X > "$tmp/out" 2>&1; }
rm -rf "$copy/.build" && : > "$tmp/args.log"
ordinary
code=$?
[[ $code -eq 75 && "$(cat "$tmp/out")" == *'bench: cold build:'* ]] || fail "cold, ordinary: exit $code: $(cat "$tmp/out")"
grep -q '^build ' "$tmp/args.log" && fail "cold, ordinary: swift build ran"
grep -q '^bench: commit' "$tmp/out" && fail "cold, ordinary: the bench line came before the refusal"
[[ ! -e "$copy/.build/dirigible-bench-root" ]] || fail "cold, ordinary: the stamp step ran"
for limit in WITH_LOCK_MAX_WAIT=1 WITH_LOCK_MAX_HOLD=0; do
    ordinary "$limit"
    code=$?
    [[ $code -eq 75 && "$(cat "$tmp/out")" == *'bench: cold build:'* ]] || fail "cold, $limit: exit $code: $(cat "$tmp/out")"
done
env -u WITH_LOCK_MAX_WAIT PATH="$tmp/bin:$PATH" "$root/scripts/bench.sh" X > "$tmp/out" 2>&1
code=$?
[[ $code -eq 75 && "$(cat "$tmp/out")" == *'bench: cold build:'* ]] || fail "cold, bare with no WITH_LOCK_MAX_WAIT: exit $code: $(cat "$tmp/out")"
# The refusal on stderr hands the bench to the lead, who runs it detached.
env -u WITH_LOCK_MAX_WAIT PATH="$tmp/bin:$PATH" "$root/scripts/bench.sh" X > /dev/null 2> "$tmp/err"
code=$?
[[ $code -eq 75 && "$(cat "$tmp/err")" == *'the lead runs it detached'* ]] ||
    fail "cold, bare: the refusal names the detached lead step: exit $code: $(cat "$tmp/err")"
(cd "$root" && env -u WITH_LOCK_MAX_WAIT PATH="$tmp/bin:$PATH" scripts/with-lock.sh make bench FILTER=X) > "$tmp/out" 2>&1
code=$?
[[ $code -eq 2 && "$(cat "$tmp/out")" == *'Error 75'* && "$(cat "$tmp/out")" == *'do not run it again: hand it to the lead'* ]] ||
    fail "cold, make bench: exit $code: $(cat "$tmp/out")"
# A bare cold call beside a holder of the lock refuses before the lock wait: no with-lock line.
# The holder starts with no fd 3: a cat that holds the write end of its own fifo gets no end of file.
mkfifo "$tmp/hold"
exec 3<>"$tmp/hold"
env -u WITH_LOCK_MAX_WAIT "$root/scripts/with-lock.sh" cat "$tmp/hold" > "$tmp/holder.out" 2>&1 3>&- &
holder=$!
held=""
for _ in $(seq 100); do
    [[ -s "$root/.git/dirigible-build.lock/pid" ]] && held=1 && break
    /bin/sleep 0.1
done
[[ -n "$held" ]] || fail "cold, bare beside a lock holder: the holder never took the lock"
env -u WITH_LOCK_MAX_WAIT WITH_LOCK_RETRY=1 PATH="$tmp/bin:$PATH" "$root/scripts/bench.sh" X > "$tmp/out" 2>&1 &
bench=$!
/bin/sleep 2
echo release >&3
exec 3>&-
for _ in $(seq 100); do
    kill -0 "$holder" 2>/dev/null || break
    /bin/sleep 0.1
done
if kill -0 "$holder" 2>/dev/null; then
    fail "cold, bare beside a lock holder: the holder is alive 10 s after the release"
    kill -TERM "$holder"
fi
wait "$holder"
wait "$bench"
code=$?
[[ $code -eq 75 && "$(cat "$tmp/out")" != *'with-lock:'* ]] || fail "cold, bare beside a lock holder: exit $code: $(cat "$tmp/out")"
ordinary WITH_LOCK_MAX_WAIT=0
code=$?
[[ $code -eq 0 ]] || fail "cold, WITH_LOCK_MAX_WAIT=0: exit $code: $(cat "$tmp/out")"
bare
code=$?
[[ $code -eq 0 ]] || fail "cold, bare with WITH_LOCK_MAX_WAIT=0: exit $code: $(cat "$tmp/out")"
mkdir -p "$(dirname "$bundle")" && : > "$bundle"
ordinary
code=$?
[[ $code -eq 0 ]] || fail "warm, ordinary: exit $code: $(cat "$tmp/out")"

# A warm copy (a release test bundle) is cold in the agent form when it differs from the source: a
# file to copy or delete, a changed Package.swift or @main file, or no built stamp (an earlier build
# did not finish). Each cold case exits 75 with the cold line and no build. The lead form, a copy
# that matches, and a file outside the copy inputs build and exit 0. A case edits one input, then
# resync builds in the lead form so the next case starts from a warm copy.
agent() { : > "$tmp/args.log"; ordinary; code=$?; }
resync() { : > "$tmp/args.log"; bare || fail "$1: the lead build failed: $(cat "$tmp/out")"; }
refused() {
    [[ $code -eq 75 && "$(cat "$tmp/out")" == *'bench: cold build:'* ]] || fail "$1: exit $code: $(cat "$tmp/out")"
    grep -q '^build ' "$tmp/args.log" && fail "$1: swift build ran"
}
built() {
    [[ $code -eq 0 ]] || fail "$1: exit $code: $(cat "$tmp/out")"
    grep -q '^build ' "$tmp/args.log" || fail "$1: no build ran"
}
lib="$root/Sources/App/lib.swift"
printf 'let a = 1\n' > "$lib"
printf 'y\n' > "$root/Tests/T/u.swift"
resync "C7 setup"
[[ -e "$copy/.bench-built" ]] || fail "C7 setup: a lead build wrote no built stamp"
printf 'let a = 22\n' > "$lib"
agent
refused "C7 (a) an edited Sources file"
resync "C7 (a)"
rm "$root/Tests/T/u.swift"
agent
refused "C7 (b) a deleted Tests file"
resync "C7 (b)"
printf 'z\n' > "$root/Tests/T/v.swift"
agent
refused "C7 (c) a new Tests file"
resync "C7 (c)"
printf '@main\nstruct App { let v = 3 }\n' > "$root/Sources/App/main.swift"
agent
refused "C7 (d) an edited @main file"
resync "C7 (d)"
printf '.executableTarget(name: "App", path: "Sources/App")\n' > "$root/Package.swift"
agent
refused "C7 (e) an edited Package.swift"
resync "C7 (e)"
# A lead build that fails after its rsync leaves a synced copy with its old bundle and no stamp.
printf 'let a = 333\n' > "$lib"
FAKE_BUILD_FAIL=1 bare
code=$?
[[ $code -ne 0 && ! -e "$copy/.bench-built" ]] || fail "C7 (e2) a failed lead build: exit $code, the stamp stays"
agent
refused "C7 (e2) a synced copy with no stamp"
resync "C7 (e2)"
[[ -e "$copy/.bench-built" ]] || fail "C7 (e2) a lead build wrote no built stamp"
agent
built "C7 (f) an unchanged warm copy"
printf 'let a = 4444\n' > "$lib"
: > "$tmp/args.log"
bare
code=$?
built "C7 (g) an edited Sources file in the lead form"
mkdir -p "$root/docs" && echo x > "$root/docs/x.md"
agent
built "C7 (h) a changed file outside the copy inputs"
rm -rf "$root/docs" "$lib" "$root/Tests/T/v.swift"
git -C "$root" checkout -q -- Package.swift Sources Tests
# A pair run is a lead step: it exports the lead form, so a bare call builds both cold copies.
rm -rf "$copy/.build" "$tmp/main/.build/bench/.build"
env -u WITH_LOCK_MAX_WAIT PATH="$tmp/bin:$PATH" "$root/scripts/bench-pairs.sh" "$tmp/main" X 1 "$root/.build/pairs-cold" > "$tmp/out" 2>&1
code=$?
refused="$(cat "$root/.build/pairs-cold"/*.log 2>/dev/null | grep -c 'bench: cold build:')"
[[ $code -eq 0 && "$refused" -eq 0 ]] || fail "cold pairs, bare with no WITH_LOCK_MAX_WAIT: exit $code, $refused refused benches: $(cat "$tmp/out")"

[[ $failures -eq 0 ]] && echo "bench tests: all passed"
exit $((failures > 0))
