#!/bin/bash
# Run only the tests of a slice: process 1 skips the app bundle, disk image, and CLI tests, with
# one --filter for each name. Process 2 runs the CLI tests of a name that a file under
# Tests/DirigibleCLITests/ has, in its own process, as the CLI shard of make test.
# Process 1 also skips the suites of scripts/string-swap.suites: the string swap of `withStrings`
# changes the lookup of the whole process. Process 3 runs them with --no-parallel, as the swap shard
# of make test, for each name that matches a test ID that the files of those suites give: a type line
# or a func of the type, as <module>.<type>/<func>(. Its filter is '^(?=.*(<name>))(<suites>)(/|$)'.
# Processes 2 and 3 run also when process 1 fails, as in make test. It fails closed: it exits with the
# first nonzero swift status, and with 1 when no process ran a test. swift test exits 0 when a
# filter matches no test, so the script reads the two no-test strings of mutate.py; one string
# alone means that tests ran. Each process runs through scripts/swift-test.sh, so a process
# that ends with exit 0 and no report line fails.
# A name can match no test while the other names run tests. When a name shows in no started line
# of the test output ("◇ Test <name>(" with --exact; else "◇ Test" or "◇ Suite" with the name in
# the text), the script makes one `swift test list --skip-build` call. It exits 1 with
# "test-filter: no test ID matches <names>" for each name that no listed ID matches: process 1
# takes the IDs that it does not skip, process 2 the CLI IDs of a name that a CLI file has, and
# process 3 the IDs of the swap suites for a name that it runs.
# A list exit 75 gives exit 75. Any other list failure gives exit 1 and "test list failed".
# A skipped line ("➜ Test <fn>(<labels>) skipped." or "skipped: "<comment>"") also makes the list
# call. A name whose matched IDs each name a skipped test and no started test ran no test: exit 1
# with "test-filter: only skipped tests match <names>" and a hint that names DIRIGIBLE_SLOW_TESTS=1.
# The lines name no suite, so a skipped test and a started test of one function name in two suites
# count as started.
# A refused name that is the file name of a Swift file under Tests/ with no type of that name, and
# whose extension blocks extend a suite, also gets a line "test-filter: <path> declares no suite
# <name>; it extends <suite>: give FILTER the suite name <suite>" for each such suite (with --exact:
# "run the suite name <suite> without --exact"). A suite is a
# type with a @Test in a top-level block under Tests/ (its declaration or an extension). The hint
# reads the source files and runs no swift call.
# With --exact, each name is the whole name of a Swift Testing test: the filter is '/<name>\(' with
# the regex characters escaped, so a name that is a prefix of another test name runs only its own
# test. The CLI process then takes a name that a CLI test file has as 'func <name>('. With
# --no-parallel, processes 1 and 2 get --no-parallel (a rerun of slow tests, scripts/run-checks.sh).
# With --skip-build, each swift call gets --skip-build --disable-xctest (a mutant that its build
# command built already), and the Swift Testing no-test string alone means that no test ran.
# The hang bound of each wait in the tests: the swift calls get DIRIGIBLE_WAIT_LIMIT from the
# WAIT_LIMIT of the make command line (the Makefile drops one from the environment) or of this
# script's environment (whole seconds from 1 to 1500, else exit 2 before any swift call), 600 s
# for no value. The script prints "test-filter: hang bound <n> s". The default is at least twice the
# worst wait that the flake monitor reports for a filter run, and under the hold.
# The bound times the test processes in series, plus hang_margin (scripts/lock-words.sh), must fit
# under the time that the hold has left, so a hang fails at its bound before the hold ends the call.
# A caller that holds the lock (DIRIGIBLE_BUILD_LOCK) runs all its processes (1 to 3: process 1, the
# CLI process, the swap process) under one hold: the time left is the maxhold of the lock minus the
# age of its pid file. A call with no such lock has a hold for each swift call, WITH_LOCK_MAX_HOLD
# else 1800 s, and one process in series. A hold of 0 is no limit. A bound over the time left exits
# 2 before any swift call and names the largest WAIT_LIMIT that fits. With --fit-bound, a bound that
# does not fit is lowered to the largest that fits, and exit 2 comes only when that is under the
# default bound (scripts/run-checks.sh reruns with it). A red step whose wait the old code never
# ends gives a few times the green wait. An exported DIRIGIBLE_WAIT_LIMIT does not reach the tests.
# Usage: scripts/test-filter.sh [--exact] [--no-parallel] [--skip-build] [--fit-bound] <name>...
#        make test-filter FILTER='<name> <name>' [WAIT_LIMIT=<seconds>]
# scripts/test-filter.test.sh tests it.
set -euo pipefail
exact=0 serial=0 built=0 lower=0
while [[ "${1:-}" =~ ^--(exact|no-parallel|skip-build|fit-bound)$ ]]; do
    case "$1" in --exact) exact=1 ;; --no-parallel) serial=1 ;; --fit-bound) lower=1 ;; *) built=1 ;; esac
    shift
done
[[ $# -gt 0 ]] || { echo "usage: scripts/test-filter.sh [--exact] [--no-parallel] [--skip-build] [--fit-bound] <test or suite name>..." >&2; exit 2; }
default_bound=600
bound="${WAIT_LIMIT:-$default_bound}"
[[ "$bound" =~ ^[1-9][0-9]{0,3}$ && $bound -le 1500 ]] || { echo "test-filter: WAIT_LIMIT must be whole seconds from 1 to 1500: $bound" >&2; exit 2; }
cd "$(dirname "$0")/.."
source scripts/lock-words.sh
# hold: the max hold that one process can have; left: the seconds of it that remain at the start.
hold="${WITH_LOCK_MAX_HOLD:-1800}" nested=0
left="$hold"
if [[ -n "${DIRIGIBLE_BUILD_LOCK:-}" ]]; then
    lock="$(git rev-parse --path-format=absolute --git-common-dir)/dirigible-build.lock"
    if [[ "$(cat "$lock/pid" 2>/dev/null)" == "$DIRIGIBLE_BUILD_LOCK" ]]; then
        hold="$(cat "$lock/maxhold" 2>/dev/null || echo "$hold")"
        nested=1
        [[ ! "$hold" =~ ^[1-9][0-9]*$ ]] || left=$((hold - ($(date +%s) - $(stat -f %m "$lock/pid"))))
    fi
fi
out="$(mktemp)" started="$(mktemp)" skipped="$(mktemp)"
trap 'rm -f "$out" "$started" "$skipped"' EXIT
# decl_awk, suite_awk, and file_awk: the parser of the suites of the Swift test files; skip_suites.
source scripts/swift-suites.sh
suites=""
# hint_suite <name>: prints the hint lines of a refused name to stderr.
hint_suite() {
    local name="$1" file kinds s shown=""
    while IFS= read -r file; do
        kinds="$(awk "$decl_awk $file_awk" "$file")"
        ! grep -qxF -- "D $name" <<<"$kinds" || continue
        [[ -n $suites ]] || suites="$(find Tests -type f -name '*.swift' -exec awk "$decl_awk $suite_awk" {} + | sort -u)"
        while IFS= read -r s; do
            ! grep -qxF -- "$s" <<<"$shown" || continue
            grep -qxF -- "$s" <<<"$suites" || continue
            shown+="$s"$'\n'
            if [[ $exact -eq 1 ]]; then
                echo "test-filter: $file declares no suite $name; it extends $s: run the suite name $s without --exact" >&2
            else
                echo "test-filter: $file declares no suite $name; it extends $s: give FILTER the suite name $s" >&2
            fi
        done < <(sed -n 's/^E //p' <<<"$kinds")
    done < <(find Tests -type f -name "$name.swift" 2>/dev/null | sort)
}

ran=0 status=0
# run <swift test arguments>: keeps the first nonzero swift status; sets ran when tests ran, and
# adds the started lines of the test output to $started and the full names of its skipped tests
# to $skipped.
run() {
    local code=0
    scripts/swift-test.sh "$@" 2>&1 | tee "$out" || code=$?
    grep -E '^◇ (Test|Suite) .* started\.$' "$out" | grep -vxF '◇ Test run started.' >> "$started" || true
    sed -nE 's/^➜ Test ([^ ]+) skipped(\.|: ".*)$/\1/p' "$out" >> "$skipped"
    [[ $status -ne 0 ]] || status=$code
    { [[ $built -eq 1 ]] || grep -qF 'No matching test cases were run' "$out"; } && grep -qF 'Test run with 0 tests' "$out" || ran=1
}

# The swap suites (scripts/string-swap.suites, <module>.<suite> lines) as one regex, and the test IDs
# that their files give: each type line and each func of a type, as <module>.<type>/<func>(.
swap_rx="" swap_ids=""
if [[ -f scripts/string-swap.suites ]]; then
    swaps="$(grep -vE '^(#|$)' scripts/string-swap.suites || true)"
    swap_rx="$(sed 's/[][\.*^$+?(){}|/]/\\&/g' <<<"$swaps" | paste -sd'|' -)"
fi
if [[ -n $swap_rx ]]; then
    dirs=()
    for m in $(cut -d. -f1 <<<"$swaps" | sort -u); do [[ ! -d "Tests/$m" ]] || dirs+=("Tests/$m"); done
    [[ ${#dirs[@]} -eq 0 ]] || swap_ids="$(find "${dirs[@]}" -type f -name '*.swift' -exec awk "$decl_awk"'
        FNR == 1 { m = FILENAME; sub(/^Tests\//, "", m); sub(/\/.*/, "", m); cur = "" }
        { d = decl($0); if (d != "") { cur = m "." d; print cur } else if ($0 ~ /^\}/) cur = "" }
        cur != "" && match($0, /func [A-Za-z_][A-Za-z0-9_]*\(/) { print cur "/" substr($0, RSTART + 5, RLENGTH - 5) }' {} + |
        grep -E "^($swap_rx)(/|\$)" || true)"
fi
p1=() p2=() p3=()
for s in $skip_suites; do p1+=(--skip "$s"); done
p1+=(--skip DirigibleCLITests)
[[ -z $swap_rx ]] || p1+=(--skip "^($swap_rx)(/|\$)")
names=("$@") rx=() inCLI=() inSwap=()
for name in "$@"; do
    cli=0 swap=0
    if [[ $exact -eq 1 ]]; then
        r="/$(sed 's/[][\.*^$+?(){}|/]/\\&/g' <<<"$name")\\("
        grep -rqF -- "func $name(" Tests/DirigibleCLITests 2>/dev/null && { p2+=(--filter "DirigibleCLITests.*$r"); cli=1; }
    else
        r="$name"
        grep -rqF -- "$name" Tests/DirigibleCLITests 2>/dev/null && { p2+=(--filter "DirigibleCLITests.*$name"); cli=1; }
    fi
    p1+=(--filter "$r")
    if [[ -n $swap_ids ]] && grep -Eq -- "$r" <<<"$swap_ids" 2>/dev/null; then
        p3+=(--filter "^(?=.*($r))($swap_rx)(/|\$)")
        swap=1
    fi
    rx+=("$r") inCLI+=("$cli") inSwap+=("$swap")
done
[[ ${#p3[@]} -eq 0 ]] || p3+=(--no-parallel)
[[ $serial -eq 0 ]] || { p1+=(--no-parallel); [[ ${#p2[@]} -eq 0 ]] || p2+=(--no-parallel); }
if [[ $built -eq 1 ]]; then
    p1+=(--skip-build --disable-xctest)
    [[ ${#p2[@]} -eq 0 ]] || p2+=(--skip-build --disable-xctest)
    [[ ${#p3[@]} -eq 0 ]] || p3+=(--skip-build --disable-xctest)
fi
# The bound times the processes in series, and the margin, must fit under the time left (header).
procs=1
[[ $nested -eq 0 ]] || procs=$((1 + (${#p2[@]} > 0) + (${#p3[@]} > 0)))
if [[ "$hold" =~ ^[1-9][0-9]*$ && $((bound * procs + hang_margin)) -gt $left ]]; then
    largest=0
    [[ $left -le $hang_margin ]] || largest=$(((left - hang_margin) / procs))
    if [[ $lower -eq 1 && $largest -ge $default_bound ]]; then
        echo "test-filter: hang bound $largest s (lowered from $bound s to fit the hold)" >&2
        bound=$largest
        lowered=1
    else
        fit="the largest WAIT_LIMIT that fits is $largest"
        [[ $largest -ge 1 ]] || fit="no WAIT_LIMIT fits"
        if [[ $nested -eq 1 ]]; then
            echo "test-filter: WAIT_LIMIT $bound with $procs test process(es) in series and a margin of $hang_margin s pass the $left s that the hold has left; $fit" >&2
        else
            echo "test-filter: WAIT_LIMIT $bound and a margin of $hang_margin s pass the hold of $hold s; $fit" >&2
        fi
        exit 2
    fi
fi
[[ -n "${lowered:-}" ]] || echo "test-filter: hang bound $bound s" >&2
export DIRIGIBLE_WAIT_LIMIT="$bound"
run "${p1[@]}"
[[ ${#p2[@]} -eq 0 ]] || run "${p2[@]}"
[[ ${#p3[@]} -eq 0 ]] || run "${p3[@]}"
[[ $status -eq 0 ]] || exit $status
[[ $ran -eq 1 ]] || {
    echo "test-filter: no test matched $*" >&2
    for name in "${names[@]}"; do hint_suite "$name"; done
    exit 1
}

# A name that shows in no started line gets the list check. The text of the started lines is kept
# in a variable and read with a here-string: grep -q on a pipe can end the writer early.
shown="$(sed -E 's/^◇ (Test|Suite) (.*) started\.$/\2/' "$started")"
unseen=()
for i in "${!names[@]}"; do
    if [[ $exact -eq 1 ]]; then
        grep -Eq -- "^◇ Test ${rx[$i]#/}" "$started" || unseen+=("$i")
    else
        grep -qF -- "${names[$i]}" <<<"$shown" || unseen+=("$i")
    fi
done
[[ ${#unseen[@]} -gt 0 || -s "$skipped" ]] || exit 0
list_args=(test list --skip-build)
[[ $built -eq 0 ]] || list_args+=(--disable-xctest)
list_code=0
listing="$(scripts/with-lock.sh swift "${list_args[@]}")" || list_code=$?
[[ $list_code -ne 75 ]] || exit 75
[[ $list_code -eq 0 ]] || { echo "test-filter: test list failed (exit $list_code)" >&2; exit 1; }
ids="$(grep -E '^[A-Za-z_][A-Za-z0-9_]*\.[^[:space:]]+$' <<<"$listing" || true)"
p1_ids="$(grep -vE 'AppBundleTests|DiskImageTests|DirigibleCLITests' <<<"$ids" || true)"
cli_ids="$(grep -E 'DirigibleCLITests' <<<"$ids" || true)"
listed_swap_ids=""
if [[ -n $swap_rx ]]; then
    listed_swap_ids="$(grep -E "^($swap_rx)(/|\$)" <<<"$p1_ids" || true)"
    p1_ids="$(grep -vE "^($swap_rx)(/|\$)" <<<"$p1_ids" || true)"
fi
missing=()
for i in ${unseen[@]+"${unseen[@]}"}; do
    grep -Eq -- "${rx[$i]}" <<<"$p1_ids" && continue
    [[ ${inCLI[$i]} -eq 1 ]] && grep -Eq -- "DirigibleCLITests.*${rx[$i]}" <<<"$cli_ids" && continue
    [[ ${inSwap[$i]} -eq 1 ]] && grep -Eq -- "${rx[$i]}" <<<"$listed_swap_ids" && continue
    missing+=("${names[$i]}")
done
# A test is its full name: the part of its ID after the last / (after the module with no /).
only=()
if [[ -s "$skipped" ]]; then
    ran_tests="$(sed -nE 's/^◇ Test ([^ ]+) started\.$/\1/p' "$started")"
    for i in "${!names[@]}"; do
        matched="$(grep -E -- "${rx[$i]}" <<<"$p1_ids" || true)"
        [[ ${inCLI[$i]} -eq 0 ]] || matched+=$'\n'"$(grep -E -- "DirigibleCLITests.*${rx[$i]}" <<<"$cli_ids" || true)"
        [[ ${inSwap[$i]} -eq 0 ]] || matched+=$'\n'"$(grep -E -- "${rx[$i]}" <<<"$listed_swap_ids" || true)"
        tests="$(awk 'NF { if (/\//) sub(/.*\//, ""); else sub(/^[^.]*\./, ""); print }' <<<"$matched")"
        [[ -n $tests ]] && ! grep -qvxFf "$skipped" <<<"$tests" &&
            ! grep -qxFf <(printf '%s\n' "$ran_tests") <<<"$tests" && only+=("${names[$i]}")
    done
fi
if [[ ${#missing[@]} -gt 0 ]]; then
    echo "test-filter: no test ID matches ${missing[*]}" >&2
    for name in "${missing[@]}"; do hint_suite "$name"; done
fi
if [[ ${#only[@]} -gt 0 ]]; then
    echo "test-filter: only skipped tests match ${only[*]}" >&2
    echo "test-filter: a slow test skips unless DIRIGIBLE_SLOW_TESTS=1 is set; a skipped line with a comment gives the reason" >&2
fi
[[ ${#missing[@]} -eq 0 && ${#only[@]} -eq 0 ]] || exit 1
