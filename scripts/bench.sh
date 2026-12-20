#!/bin/bash
# Runs the slow tests that match a filter in an optimized build (-c release, no DEBUG).
# `swift test -c release` in this package runs the @main of an executable target, not the tests.
# So the script copies the package to .build/bench, makes each executable target a library,
# removes its @main, and runs the tests in that copy. Tests that start the `dirigible` binary
# do not work in the copy. It writes a copy file only when its rewrite changes, so a bench at an
# unchanged commit builds no module again.
# The script holds the build lock (with-lock.sh) for the build and the timed run. Under the hold of
# a caller (bench-pairs.sh, or an outer with-lock.sh call), it runs at once.
# A copy is cold when it has no release test bundle, or no built stamp (.bench-built at the top of
# the copy), or when it differs from the source. A dry run of the rsync that lists a file to copy
# or delete, or a rewrite of Package.swift or of an @main file that differs from its copy file,
# means a difference. Each run removes the stamp before its rsync and writes it after a build that
# exits 0, so a copy that a failed build left is cold. A cold build is a lead step (AGENTS.md,
# Commands): unless WITH_LOCK_MAX_WAIT is 0, the script exits 75, before its lock wait, its bench
# line, and any build, with a line that hands the bench to the lead (make bench: exit 2, Error 75).
# Usage: scripts/bench.sh [--trace <file> [--under <frame>]] <name> [<name>...], for example
#        scripts/bench.sh LaneRenderBenchmark
# The names, also with spaces in one argument (make bench FILTER='<name> <name>'), join into one
# --filter '<name>|<name>'. A test run whose output has both no-test strings of test-filter.sh
# ran no test: the script exits 1. After a timed run it also runs `bench-pairs.sh --lines` on its
# own output and exits 1, naming each line, when a time line has no form that --compare reads.
# A run is void, with a `bench: void: <reason>` line and exit 76, when the load wait ends at its cap
# (check-changed.sh --wait-load bench exits 76: no test runs). A timed run that passed, or that
# failed with budget issues only (exit 1, a report line, no `Exited with unexpected signal` line,
# no XCTest failure line, and each `✘ Test` issue line has `budget →`), is also void when the load
# after it is not under CHECK_LOAD_MAX (default: the core count). A crash, a run with no report
# line, another exit, or another failed expectation keeps its status. Exit 75 stays the lock wait,
# and the refusal of a cold copy.
# With --trace <file>, xctrace records a Time Profiler trace of the test run into <file> (a new
# path), through scripts/test-helper.sh, and stops it after BENCH_TRACE_LIMIT (default 10m), so a
# held dialog cannot hold the lock with no end. The trace adds sampling cost: it is not a timing
# verdict, so a failed test (a bench miss) still gives the trace, and the xctrace status does not
# count. The run fails when the output has no "Test run with" line of 1 test or more (a dyld
# failure, a crash, or the time limit), or when the trace has no time-profile table. Else the
# script exports the table to <file>.xml and writes the top leaf frames (scripts/trace-top.py)
# to <file>.top.txt. With --under <frame>, the list counts only the samples under that frame: the
# @inline(never) function of the timed span (NavigationKeyBenchmark.timedSpan), so the fixture
# build and the untimed steps do not count. xctrace finds no Time Profiler template inside
# scripts/probe.sh.
set -euo pipefail
: "${1:?usage: scripts/bench.sh [--trace <file> [--under <frame>]] <name> [<name>...]}"
root="$(cd "$(dirname "$0")/.." && pwd)"
copy="$root/.build/bench"
bundle="$copy/.build/$(uname -m)-apple-macosx/release/DirigiblePackageTests.xctest/Contents/MacOS/DirigiblePackageTests"
built="$copy/.bench-built"
cold() {
    echo "bench: cold build: $copy $1, and a cold build is a lead step: an agent hands this bench back as one bash file, and the lead runs it detached (AGENTS.md, Commands); do not run it again: hand it to the lead" >&2
    exit 75
}
# rsync leaves Package.swift and each @main file to put below: a new mtime or inode of a copy file
# makes the build compile its module again.
mains=()
while IFS= read -r file; do mains+=("$file"); done < <(cd "$root" && grep -rl '^@main$' Sources || true)
excludes=(--exclude .build)
for file in ${mains[@]+"${mains[@]}"}; do excludes+=(--exclude "/$file"); done
package_sed=(-e 's/\.executableTarget(/.target(/' -e '/\.executable(name:/d')
main_sed=(-e 's/^@main$//')
if [[ "${WITH_LOCK_MAX_WAIT:-}" != 0 ]]; then
    [[ -e "$bundle" ]] || cold "has no release build"
    [[ -e "$built" ]] || cold "has no built stamp (a build that did not finish)"
    plan="$(rsync -a --delete --dry-run --itemize-changes "${excludes[@]}" "$root/Package.resolved" "$root/Sources" "$root/Tests" "$copy/")"
    change="$(grep -m1 -E '^(>f|\*deleting)' <<<"$plan" || true)"
    [[ -z "$change" ]] || cold "differs from the source (rsync: $change)"
    sed "${package_sed[@]}" "$root/Package.swift" | cmp -s - "$copy/Package.swift" || cold "differs from the source (Package.swift)"
    for file in ${mains[@]+"${mains[@]}"}; do
        sed "${main_sed[@]}" "$root/$file" | cmp -s - "$copy/$file" || cold "differs from the source ($file)"
    done
fi
# with-lock.sh runs this script again with the marker, and the marker stops a second wrap.
[[ "${DIRIGIBLE_LOCKED_SCRIPT:-}" == "$0" ]] || DIRIGIBLE_LOCKED_SCRIPT="$0" exec "$(dirname "$0")/with-lock.sh" "$0" "$@"
trace="" under=()
if [[ "$1" == --trace ]]; then
    : "${3:?usage: scripts/bench.sh --trace <file> [--under <frame>] <name> [<name>...]}"
    # The test step runs in the copy, so a relative path becomes absolute here.
    trace="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"
    # The export writes the two derived files after the full run, so each must be new too.
    for file in "$trace" "$trace.xml" "$trace.top.txt"; do
        [[ ! -e "$file" ]] || { echo "bench: the trace exists: $file" >&2; exit 2; }
    done
    shift 2
    if [[ "$1" == --under ]]; then
        : "${3:?usage: scripts/bench.sh --trace <file> [--under <frame>] <name> [<name>...]}"
        under=(--under "$2")
        shift 2
    fi
fi
read -ra names <<< "$*"
filter="$(IFS='|'; echo "${names[*]}")"
# The cost review of reflect (cost.sh) counts a repeat by the commit and the filter of this line.
# A trace ends the line with "trace", so a trace and a timed bench of one commit are no repeat.
# Only a change in a bench input makes the tree dirty (bench-pairs.sh checks the same paths).
tree=clean
[[ -z "$(git -C "$root" status --porcelain -- Sources Tests Package.swift Package.resolved scripts/bench.sh)" ]] || tree=dirty
echo "bench: commit $(git -C "$root" rev-parse HEAD) tree $tree filter $filter${trace:+ trace}"
mkdir -p "$copy/.build"
# A .build cloned from another checkout holds PCH files with the module cache path of that
# checkout, and the build fails. The stamp holds the copy path of the last build.
stamp="$copy/.build/dirigible-bench-root"
if [[ "$(cat "$stamp" 2>/dev/null)" != "$copy" ]]; then
    find "$copy/.build" -name '*.pch' -delete
    find "$copy/.build" -type d -name ModuleCache -prune -exec rm -rf {} +
    echo "$copy" > "$stamp"
fi
rm -f "$built"
rsync -a --delete "${excludes[@]}" "$root/Package.resolved" "$root/Sources" "$root/Tests" "$copy/"
# put <file> <sed argument>...: the copy file gets the rewrite of the source file only when it differs.
put() {
    local file="$1"
    shift
    mkdir -p "$(dirname "$copy/$file")"
    sed "$@" "$root/$file" > "$copy/$file.bench-new"
    if cmp -s "$copy/$file.bench-new" "$copy/$file"; then rm "$copy/$file.bench-new"; else mv "$copy/$file.bench-new" "$copy/$file"; fi
}
put Package.swift "${package_sed[@]}"
for file in ${mains[@]+"${mains[@]}"}; do put "$file" "${main_sed[@]}"; done
cd "$copy"
# A kill leaves the temp folder of the test process that it ended. The sweep runs before the load
# wait, so its removals are in neither the wait nor the timed run.
"$root/scripts/sweep-test-temp.sh"
swift build -c release -Xswiftc -enable-testing --build-tests
: > "$built"
# Another tree that builds or tests slows the timed run (DLV-157): wait for no build or test of
# another tree and a load under the core count (the build above just raised the load, so a lower
# maximum waits the full cap). A wait that ends at its cap, or an end load not under that maximum,
# makes the run void: no verdict, exit 76.
wait=0
stop="$("$root/scripts/check-changed.sh" --wait-load bench)" || wait=$?
if [[ $wait -eq 76 ]]; then
    echo "bench: void: $stop; no timed run" >&2
    exit 76
fi
[[ $wait -eq 0 ]] || exit "$wait"
load() { sysctl -n vm.loadavg | awk '{ print $2 }'; }
echo "bench: load $(load)"
out="$(mktemp)"
trap 'rm -f "$out"' EXIT
code=0
if [[ -z "$trace" ]]; then
    DIRIGIBLE_SLOW_TESTS=1 swift test -c release -Xswiftc -enable-testing --skip-build --no-parallel --filter "$filter" 2>&1 |
        tee "$out" || code=$?
else
    xcrun xctrace record --template 'Time Profiler' --no-prompt --time-limit "${BENCH_TRACE_LIMIT:-10m}" \
        --output "$trace" --env DIRIGIBLE_SLOW_TESTS=1 --target-stdout - --launch -- "$root/scripts/test-helper.sh" \
        --test-bundle-path "$bundle" --testing-library swift-testing --no-parallel --filter "$filter" 2>&1 |
        tee "$out" || true
fi
end="$(load)"
echo "bench: load $end"
if grep -qF 'No matching test cases were run' "$out" && grep -qF 'Test run with 0 tests' "$out"; then
    echo "bench: no test matched the filter $filter" >&2
    exit 1
fi
# A trace is no timing. A timed run must print only time lines that the pairs compare reads: a form
# that it cannot read gives NO VERDICT in Phase 7 (bench-pairs.sh --lines names each such line).
if [[ -z "$trace" ]]; then
    "$root/scripts/bench-pairs.sh" --lines "$out" || exit 1
    max="${CHECK_LOAD_MAX:-$(sysctl -n hw.ncpu)}"
    # A budget miss: exit 1, a report line, no crash line and no XCTest failure line, and each issue
    # line has `budget →` after `(` or `.` (the test of budget_miss in bench-pairs.sh). Only these
    # two `error:` forms count: a real miss can print other `error:` text (a module cache warning).
    miss=0
    issues="$(grep -E '^✘ Test .+ recorded an issue' "$out" || true)"
    if [[ $code -eq 1 && -n "$issues" ]] && grep -qE 'Test run with [1-9]' "$out" &&
        ! grep -qE 'Exited with unexpected signal|: error: -\[' "$out" &&
        ! grep -vqE '[(.]budget →' <<<"$issues"; then
        miss=1
    fi
    if [[ $code -eq 0 || $miss -eq 1 ]] && ! awk -v l="$end" -v m="$max" 'BEGIN { exit !(l < m) }'; then
        echo "bench: void: load $end after the timed run, not under $max" >&2
        exit 76
    fi
    exit "$code"
fi
grep -qE 'Test run with [1-9]' "$out" ||
    { echo "bench: the traced run printed no Test run with line of 1 test or more (a dyld failure, a crash, or the time limit)" >&2; exit 1; }
# A grep -q on a pipe can stop xcrun with SIGPIPE, so the table list is read first.
toc="$(xcrun xctrace export --input "$trace" --toc)"
grep -qF 'schema="time-profile"' <<<"$toc" || { echo "bench: the trace $trace has no time-profile table" >&2; exit 1; }
xcrun xctrace export --input "$trace" --xpath '/trace-toc/run[@number="1"]/data/table[@schema="time-profile"]' --output "$trace.xml"
"$root/scripts/trace-top.py" ${under[@]+"${under[@]}"} "$trace.xml" | tee "$trace.top.txt"
echo "bench: the trace is $trace, its top leaf frames are in $trace.top.txt"
