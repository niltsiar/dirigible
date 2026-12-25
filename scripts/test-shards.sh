#!/bin/bash
# Run all tests except AppBundleTests and DiskImageTests (make test) in shards at the same time
# after one build. One process holds the main actor of its tests, so the main-actor suites of
# DirigibleTests wait in one queue; shards give each its own main thread. On 4 cores: 600 s in two
# processes in sequence; shards of 330 s in 4 processes, and 385 s with 3 failed waits in 3.
# Steps: swift build --build-tests; --list-tests of the bundle; the tests split by their key (the
# ID up to the first slash: a suite, or a free function) over the shards that TEST_SHARDS leaves
# after the CLI shard and the swap shard (at least 1), with
# the largest keys first into the shard with the least seconds (scripts/test-shards.weights: the
# seconds of each suite alone; after a big test change, run each module with test-helper.sh
# --no-parallel and add the "passed after <s> seconds" of each test into its suite line); the CLI
# tests in a shard of their own, because their fixture I/O slows the main actor of the other
# tests (in one process, the stall tripped the 60 s DeviceEventTests watchdog in 3 of 40 runs). The
# suites of scripts/string-swap.suites run in shard swap with --no-parallel, one process of the
# count of TEST_SHARDS when the list has such a suite: the string swap of `withStrings` changes the
# lookup of the whole process.
# Each other shard but the CLI shard runs in batches: one process after the other, each with the
# suites of at most TEST_BATCH_LIMIT seconds of weight (default 150; a heavier suite is alone). Swift
# Testing starts all tests of a process at once, and the queue of its thread pool is first in, first
# out, so the CPU work of all test bodies comes before the first test end. In one process, that was
# 800 to 2360 s for 1460 s of weight, and each poll and timer of a test waited through it.
# A batch runs the bundle through scripts/test-helper.sh with --filter '^(<keys>)(/|$)'.
# For each batch, the script prints "test-shards: shard <n> batch <b> of <m>: first end <s> s,
# highest of the first 10 ends <s> s, <t> tests": the times that Swift Testing prints for these test
# ends. A highest value over half the hang bound fails the run with "over the end bound". One end is
# not enough: an early one can hide the delay of all the others, and a burst ends in any order.
# Each shard log is .build/test-shards/shard-<n>.log, and each batch of the shard appends to it. The
# script prints each log whole, in shard order, after all shards end, so scripts/run-checks.sh reads
# each failed-test line. A batch that crashes, exits 0 with no report line, runs fewer tests than it
# listed, or matches no test prints "test-shards: shard <n>: the test process ended before its
# report" (with the batch, when the shard has two or more). The later batches still run, and
# run-checks.sh reruns nothing, because a lost test is never a flake. A shard with a failed test and
# a full report is a normal failure. Each shard writes journals to the empty folder .build/test-shards/default-logs
# (DIRIGIBLE_LOG_FOLDER): a test that starts a front end passes its own folder, so a file there
# fails the run with "test-shards: a test wrote a journal to the default log folder: <names>"
# (decision 0059). Each shard also gets DIRIGIBLE_FAVORITES at .build/test-shards/default-favorites/Favorites.dirigible,
# a path that no run creates: a test that opens the store of the app passes its own path, so a
# file there fails the run with "test-shards: a test wrote the default Favorites store: <path>"
# (decision 0081). The last line is "test-shards: <run> of <listed> tests in <s> s". The exit is 0
# only when each shard passed.
# The script holds the build lock (with-lock.sh) once for the build, the list, and the shards.
# INT, TERM, or an exit stops each shard process that still runs, and kills each process that lived
# below it (a CLI child of a test) when the signal came. A shard that its limit ends gets the same
# kill. A shard that crashes by itself leaves its children alive: no process group holds them. On
# INT (exit 130) or TERM (exit 143), it prints the tail of each shard that still ran.
# The list step and each shard have a limit of L seconds: TEST_SHARD_LIMIT (whole seconds, 0 for
# none), else max(2400, 1.5 x the largest of the last 10 push-check holds of
# dirigible-build-holds.log in the git common dir: the lines whose command has check-changed and
# BASE=, with no fifth column limit, and whose hold x 1.5 is over 2400 s: a shorter hold (a refused
# call, a red gate, a docs-only push check) takes no place of the 10. The largest, because a check
# after a red one can run only a few suites (check-changed.sh, short_check)). The script prints
# "test-shards: each shard has a limit of <L> s" before the build. A step past L gets TERM, then KILL 10 s later, only while its pid is a
# live child of this script. Each process below it that lives when the step ends then gets KILL.
# L is the limit of the whole shard: a batch gets the time that is left, and no batch starts after L.
# A shard past L prints "test-shards: shard <n>: the test process ended before its report (over its
# limit of <L> s)", and the run fails after the other shards end. A list past L prints
# "test-shards: the test list: the test process ended before its report (over its limit of <L> s)",
# starts no shard, and exits 1. run-checks.sh reruns nothing after
# either line. A limit also creates <lock>/shard-limit, so with-lock.sh writes the column limit
# on the hold line: a push check that a limit ended is no base of L. After the "over its limit"
# line, the summary prints each WAIT line of that shard log as "test-shards: shard <n>: <line>":
# a wait open for 60 s writes one, so a hang that a limit ends still names its wait. A wait on the
# main actor polls on it, so while the main thread is blocked it writes no WAIT line, and the
# summary prints none for its shard.
# Each shard gets DIRIGIBLE_WAIT_LIMIT=1500, the hang bound of each wait in the tests: at least twice
# the worst wait that passed in a full-suite shard under load, as the flake monitor reports it. L
# must be at least the bound plus hang_margin (scripts/lock-words.sh): a smaller value exits 2
# before the build. So a hang that starts in the first L - bound - hang_margin seconds of a shard
# fails with its test name and message before L.
# .build/test-shards/steps.log gets one line for each step event: "<ISO time> list start", "list end", "list limit", "shard
# <n> start", "shard <n> batch <b> start", "shard <n> batch <b> end", "shard <n> end", "shard <n>
# limit". After a hang, the last step that started names it.
# The full suite runs only in the push check. A call without DIRIGIBLE_PUSH_CHECK=1 (run-checks.sh
# sets it for a run with BASE) or DIRIGIBLE_FULL_SUITE=1 (a person sets it) prints the reason and
# exits 1, before the build. make test and make check reach this script. An outer
# with-lock.sh call still waits for the lock first.
# Usage: [TEST_SHARDS=<processes, the CLI shard and the swap shard in the count; default: the physical cores>]
#        [TEST_SHARD_LIMIT=<seconds>] [TEST_BATCH_LIMIT=<seconds>] scripts/test-shards.sh
# scripts/test-shards.test.sh tests it.
set -uo pipefail
if [[ "${DIRIGIBLE_PUSH_CHECK:-}" != 1 && "${DIRIGIBLE_FULL_SUITE:-}" != 1 ]]; then
    echo "test-shards: the full suite runs only in the push check: make check-changed BASE=origin/main. A slice runs make check-changed FILTER='<name> <name>'. A person who needs the full suite sets DIRIGIBLE_FULL_SUITE=1." >&2
    exit 1
fi
# with-lock.sh runs this script again with the marker, and the marker stops a second wrap.
[[ "${DIRIGIBLE_LOCKED_SCRIPT:-}" == "$0" ]] || DIRIGIBLE_LOCKED_SCRIPT="$0" exec "$(dirname "$0")/with-lock.sh" "$0" "$@"
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root" || exit 1
# The count of test processes, the CLI shard and the swap shard in it: one for each physical core.
# More processes than cores starve the main actor of each one.
total="${TEST_SHARDS:-$(sysctl -n hw.physicalcpu 2>/dev/null || echo 4)}"
[[ "$total" =~ ^[1-9][0-9]*$ ]] || { echo "test-shards: TEST_SHARDS must be a count: $total" >&2; exit 2; }
source scripts/lock-words.sh
bound=1500
helper="$root/scripts/test-helper.sh"
bundle="$root/.build/debug/DirigiblePackageTests.xctest/Contents/MacOS/DirigiblePackageTests"
logs="$root/.build/test-shards"
steps="$logs/steps.log"
common="$(git -C "$root" rev-parse --path-format=absolute --git-common-dir)" || { echo "test-shards: no git folder" >&2; exit 2; }
lock="$common/dirigible-build.lock"
start=$SECONDS

# The limit L of each step (header).
limit="${TEST_SHARD_LIMIT:-}"
if [[ -z "$limit" ]]; then
    limit="$(awk -F'\t' -v min=2400 '$3 ~ /check-changed/ && $3 ~ /BASE=/ && $5 != "limit" && $2 * 1.5 > min { h[n++ % 10] = $2 } END { for (i in h) if (h[i] > s + 0) s = h[i]; s *= 1.5; s = (s > int(s)) ? int(s) + 1 : s; print (s < min) ? min : s }' "$common/dirigible-build-holds.log" 2>/dev/null)"
    limit="${limit:-2400}"
fi
[[ "$limit" =~ ^[0-9]+$ ]] || { echo "test-shards: TEST_SHARD_LIMIT must be whole seconds, or 0 for no limit: $limit" >&2; exit 2; }
limit=$((10#$limit))
floor=$((bound + hang_margin))
if [[ $limit -gt 0 && $limit -lt $floor ]]; then
    echo "test-shards: TEST_SHARD_LIMIT $limit is under the hang bound of $bound s plus a margin of $hang_margin s; give 0 or at least $floor" >&2
    exit 2
fi
batch_limit="${TEST_BATCH_LIMIT:-150}"
[[ "$batch_limit" =~ ^[1-9][0-9]*$ ]] || { echo "test-shards: TEST_BATCH_LIMIT must be whole seconds, at least 1: $batch_limit" >&2; exit 2; }
end_bound=$((bound / 2))
if [[ $limit -gt 0 ]]; then echo "test-shards: each shard has a limit of $limit s"; else echo "test-shards: no shard limit (TEST_SHARD_LIMIT=0)"; fi

swift build --build-tests || { echo "test-shards: the build failed" >&2; exit 1; }
mkdir -p "$logs"
rm -f "$logs"/shard-*.log "$logs"/limit-* "$logs"/left-*
: > "$steps"
guard="$logs/default-logs"
rm -rf "$guard" && mkdir "$guard" || { echo "test-shards: no folder $guard" >&2; exit 1; }
export DIRIGIBLE_LOG_FOLDER="$guard"
favorites_guard="$logs/default-favorites"
rm -rf "$favorites_guard" || { echo "test-shards: no clean $favorites_guard" >&2; exit 1; }
export DIRIGIBLE_FAVORITES="$favorites_guard/Favorites.dirigible"
list="$logs/list.txt"
step_log() { echo "$(date +%FT%T) $*" >> "$steps"; }
# live_child <pid>: succeeds while the pid is a child of this script and no zombie (a shard that
# ended waits for its turn in the wait loop below).
live_child() {
    local out
    out="$(ps -o ppid=,stat= -p "$1" 2>/dev/null)" || return 1
    set -- $out
    [[ "${1:-}" == "$$" && "${2:-Z}" != Z* ]]
}
# descendants <pid>: each process below the pid, one line each: "<pid> <start time>". The start time
# tells a process from a later one with the same pid.
descendants() {
    local c
    for c in $(pgrep -P "$1" 2>/dev/null); do
        echo "$c $(ps -o lstart= -p "$c" 2>/dev/null)"
        descendants "$c"
    done
}
# reap <lines of descendants>: KILL each process of the lines that still lives. A test process that
# a signal ends does not end its CLI children, and they would run on after the shard.
reap() {
    local line
    while IFS= read -r line; do
        [[ -n "$line" && "$(ps -o lstart= -p "${line%% *}" 2>/dev/null)" == "${line#* }" ]] || continue
        kill -KILL "${line%% *}" 2>/dev/null
    done <<<"$1"
}
watchers=()
# watch <pid> <step> [<end>]: a poll watcher, in the form of the one in with-lock.sh. It ends with its step
# or with this script. At L, or at the epoch second <end> (the L of a shard, for each of its batches), it acts only on a live child: it writes the marker, the line of
# steps.log, and the lock file, sends TERM, and sends KILL 10 s later. It first writes the processes
# below the step to the file left-<step>: this script kills those that live when the step ends.
watch() {
    [[ $limit -gt 0 ]] || return 0
    (
        end=${3:-$(($(date +%s) + limit))}
        while kill -0 "$1" 2>/dev/null && kill -0 $$ 2>/dev/null && [[ $(date +%s) -lt $end ]]; do /bin/sleep 1; done
        kill -0 $$ 2>/dev/null && live_child "$1" || exit 0
        : > "$logs/limit-${2// /-}"
        echo "$(date +%FT%T) $2 limit" >> "$steps"
        [[ "$(cat "$lock/pid" 2>/dev/null)" != "${DIRIGIBLE_BUILD_LOCK:-none}" ]] || : > "$lock/shard-limit"
        descendants "$1" > "$logs/left-${2// /-}"
        kill -TERM "$1"
        /bin/sleep 10
        ! live_child "$1" || kill -KILL "$1"
    ) > /dev/null 2>&1 &
    watchers+=($!)
}
pids=() names=()
stop() {
    local p left=""
    # A shard that ended gave its number back: signal a pid only while it is still a child of this shell.
    for p in ${pids[@]+"${pids[@]}"}; do
        [[ "$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')" != "$$" ]] || { left+="$(descendants "$p")"$'\n'; kill -TERM "$p" 2>/dev/null; }
    done
    for p in ${pids[@]+"${pids[@]}"}; do wait "$p" 2>/dev/null; done
    reap "$left"
    for p in ${watchers[@]+"${watchers[@]}"}; do ! live_child "$p" || kill "$p" 2>/dev/null; done
}
interrupted() {
    trap - INT TERM
    local i running=()
    for i in ${pids[@]+"${!pids[@]}"}; do kill -0 "${pids[$i]}" 2>/dev/null && running+=("${names[$i]}"); done
    stop
    local s
    for s in ${running[@]+"${running[@]}"}; do
        echo "test-shards: shard $s stopped; the end of its log:"
        if [[ $s == list ]]; then tail -n 20 "$list"; else tail -n 20 "$logs/shard-$s.log"; fi
    done
    exit "$1"
}
trap 'interrupted 130' INT
trap 'interrupted 143' TERM
trap stop EXIT

step_log list start
"$helper" --test-bundle-path "$bundle" --testing-library swift-testing --list-tests > "$list" &
listpid=$!
pids+=($listpid) names+=(list)
watch $listpid list
wait $listpid
code=$?
step_log list end
reap "$(cat "$logs/left-list" 2>/dev/null)"
pids=() names=()
if [[ -e "$logs/limit-list" ]]; then
    echo "test-shards: the test list: the test process ended before its report (over its limit of $limit s)" >&2
    exit 1
fi
[[ $code -eq 0 ]] || { echo "test-shards: the test list failed" >&2; cat "$list" >&2; exit 1; }
grep -vE '^DirigibleTests\.(AppBundleTests|DiskImageTests)/' "$list" | grep -E '^[A-Za-z0-9_]+\.' > "$logs/ids.txt"
[[ -s "$logs/ids.txt" ]] || { echo "test-shards: the list has no test" >&2; exit 1; }
# The CLI shard and, when the list has a swap suite, the swap shard are two of the processes.
swap_keys="$(cut -d/ -f1 "$logs/ids.txt" | sort -u | grep -cxFf <(grep -vE '^(#|$)' "$root/scripts/string-swap.suites" 2>/dev/null) || true)"
n=$((total - 1 - (swap_keys > 0 ? 1 : 0)))
[[ $n -ge 1 ]] || n=1

# The shards: "<shard> <batch> <test count> <key>" lines, with the CLI key alone in shard cli and the keys of
# scripts/string-swap.suites in shard swap. The weight of a key is its seconds alone in
# scripts/test-shards.weights, else 0.5 s for each test. Each key of a big shard, the heaviest first,
# goes into the lightest batch of the shard, or into a new one when it does not fit there. The first
# count of batches is the load over the batch limit, so the suites with a wrong weight spread.
weights="$root/scripts/test-shards.weights"
cut -d/ -f1 "$logs/ids.txt" | sort | uniq -c | awk -v file="$weights" '
    BEGIN { while ((getline line < file) > 0) { split(line, f, "\t"); w[f[1]] = f[2] } }
    { print ($2 in w) ? w[$2] : $1 * 0.5, $1, $2 }' | sort -k1,1nr -k3,3 | awk -v n="$n" -v file="$root/scripts/string-swap.suites" '
    BEGIN { while ((getline line < file) > 0) if (line !~ /^(#|$)/) swap[line] = 1 }
    $3 ~ /^DirigibleCLITests\./ { cli += $2; next }
    $3 in swap { print "swap", $1, $2, $3; next }
    { b = 1; for (i = 2; i <= n; i++) if (load[i] < load[b]) b = i; load[b] += $1; print b, $1, $2, $3 }
    END { if (cli) print "cli", 0, cli, "DirigibleCLITests\\." }' | awk -v limit="$batch_limit" '
    { shard[NR] = $1; weight[NR] = $2; rest[NR] = $3 " " $4; load[$1] += $2 }
    END {
        for (i = 1; i <= NR; i++) {
            s = shard[i]; b = 1
            if (s != "cli" && s != "swap") {
                if (!(s in n)) { n[s] = int(load[s] / limit); if (n[s] * limit < load[s]) n[s]++ }
                for (j = 2; j <= n[s]; j++) if (sum[s, j] < sum[s, b]) b = j
                if (sum[s, b] > 0 && sum[s, b] + weight[i] > limit) b = ++n[s]
                sum[s, b] += weight[i]
            }
            print s, b, rest[i]
        }
    }' > "$logs/shards.txt"

# A stale weights file: the keys with no weight (no CLI key: its shard has no split) and the weight
# keys with no test, on one line.
stale=""
if [[ -f "$weights" ]]; then
    keys="$(cut -d/ -f1 "$logs/ids.txt" | grep -v '^DirigibleCLITests\.' | sort -u)"
    known="$(cut -f1 "$weights" | sort -u)"
    missing="$(comm -23 <(echo "$keys") <(echo "$known") | paste -sd' ' -)"
    gone="$(comm -13 <(echo "$keys") <(echo "$known") | paste -sd' ' -)"
    [[ -z "$missing$gone" ]] || stale="test-shards: stale weights: no weight: ${missing:-none}; no test: ${gone:-none}"
fi

batch=() last=() from=() deadline=() closed=()
listed=0 total=0 failed=0 messages=()
# start_batch <index> <batch>: starts the test process of one batch of the shard names[index], as a
# child of this shell. It appends to the shard log, and from[index] is the size of the log before it.
start_batch() {
    local i="$1" s="${names[$1]}" b="$2" keys filter serial=()
    local log="$logs/shard-$s.log"
    # The key of a CLI shard is already a regex; each other key is escaped.
    keys="$(awk -v s="$s" -v b="$b" '$1 == s && $2 == b { k = $4; if (s != "cli") gsub(/[][\\.*^$+?(){}|\/]/, "\\\\&", k); printf "%s%s", sep, k; sep = "|" }' "$logs/shards.txt")"
    filter="^($keys)(/|\$)"
    [[ "$s" != cli ]] || filter="^($keys)"
    [[ "$s" != swap ]] || serial=(--no-parallel)
    : >> "$log"
    batch[$i]=$b from[$i]=$(($(wc -c < "$log")))
    step_log "shard $s batch $b start"
    DIRIGIBLE_WAIT_LIMIT="$bound" "$helper" --test-bundle-path "$bundle" --testing-library swift-testing --filter "$filter" ${serial[@]+"${serial[@]}"} >> "$log" 2>&1 &
    pids[$i]=$!
    watch "${pids[$i]}" "shard $s" "${deadline[$i]}"
}
# close_batch <index>: waits for the batch that runs, reads its part of the shard log, and starts the
# next batch of the shard. After the last batch, or a batch past the shard limit, the shard is closed.
close_batch() {
    local i="$1" s="${names[$1]}" b="${batch[$1]}" code want got lost="" where="" rest count first highest line
    local part="$logs/part.txt"
    wait "${pids[$i]}"
    code=$?
    step_log "shard $s batch $b end"
    reap "$(cat "$logs/left-shard-$s" 2>/dev/null)"
    tail -c "+$((from[i] + 1))" "$logs/shard-$s.log" > "$part"
    [[ ${last[$i]} -eq 1 ]] || where=", batch $b of ${last[$i]}"
    want="$(awk -v s="$s" -v b="$b" '$1 == s && $2 == b { t += $3 } END { print t + 0 }' "$logs/shards.txt")"
    # Swift Testing writes " in <n> suites" (also "in 0 suites" for free functions); the part is optional.
    got="$(sed -nE 's/.*Test run with ([0-9]+) tests?( in [0-9]+ suites?)? (passed|failed) .*/\1/p' "$part" | tail -n 1)"
    listed=$((listed + want)) total=$((total + ${got:-0}))
    read -r count first highest < <(awk '/^(✔|✘) Test .* (passed|failed) after [0-9.]+ seconds/ && !/Test run with/ {
        if (++n > 10) next
        sub(/.* after /, ""); if (n == 1) first = $1; if ($1 + 0 > highest + 0 || n == 1) highest = $1 } END { print n + 0, first, highest }' "$part")
    if [[ $count -gt 0 ]]; then
        messages+=("test-shards: shard $s batch $b of ${last[$i]}: first end $first s, highest of the first 10 ends $highest s, $want tests")
        if awk -v t="$highest" -v m="$end_bound" 'BEGIN { exit !(t > m) }'; then
            messages+=("test-shards: shard $s batch $b: one of the first 10 test ends came after $highest s, over the end bound of $end_bound s")
            failed=1
        fi
    fi
    if [[ -e "$logs/limit-shard-$s" ]]; then lost="over its limit of $limit s"
    elif [[ -z "$got" ]]; then lost="no report line, exit $code"
    elif [[ "$got" -eq 0 ]]; then lost="no test matched, exit $code"
    elif [[ "$got" -ne "$want" ]]; then
        messages+=("test-shards: shard $s ran $got of $want tests$where")
        lost="$got of $want tests"
    elif [[ $code -ne 0 ]] && ! grep -qE '^✘ Test .* failed after' "$part"; then lost="exit $code with no failed test"
    fi
    if [[ -n "$lost" ]]; then
        messages+=("test-shards: shard $s: the test process ended before its report ($lost$where)")
        if [[ -e "$logs/limit-shard-$s" ]]; then
            while IFS= read -r line; do messages+=("test-shards: shard $s: $line"); done \
                < <(grep -E '(^| )WAIT [A-Za-z.]+ [0-9.]+ s ' "$part")
        fi
    fi
    [[ -z "$lost" && $code -eq 0 ]] || failed=1
    if [[ $b -lt ${last[$i]} && ! -e "$logs/limit-shard-$s" ]]; then
        start_batch "$i" $((b + 1))
        return
    fi
    closed[$i]=1
    step_log "shard $s end"
    rest="$(awk -v s="$s" -v b="$b" '$1 == s && $2 > b { t += $3 } END { print t + 0 }' "$logs/shards.txt")"
    [[ $rest -eq 0 ]] || messages+=("test-shards: shard $s: $rest tests of the later batches did not start")
    listed=$((listed + rest))
}

for s in $(cut -d' ' -f1 "$logs/shards.txt" | awk '!seen[$0]++'); do
    i=${#names[@]}
    names+=("$s")
    last[$i]="$(awk -v s="$s" '$1 == s && $2 > m { m = $2 } END { print m }' "$logs/shards.txt")"
    deadline[$i]=$(($(date +%s) + limit))
    step_log "shard $s start"
    start_batch "$i" 1
done
# Look once a second for a process that ended, and wait for it at once: a later process can reuse its
# pid, and bash 3.2 then loses the exit status. bash 3.2 has no wait -n.
more=1
while [[ -n $more ]]; do
    more=""
    for i in "${!names[@]}"; do
        [[ -z "${closed[$i]:-}" ]] || continue
        more=1
        live_child "${pids[$i]}" || close_batch "$i"
    done
    [[ -z $more ]] || /bin/sleep 1
done
pids=()
trap - INT TERM
written="$(ls -A "$guard" | paste -sd' ' -)"
if [[ -n "$written" ]]; then
    messages+=("test-shards: a test wrote a journal to the default log folder: $written")
    failed=1
fi

if [[ -e "$favorites_guard" ]]; then
    messages+=("test-shards: a test wrote the default Favorites store: $DIRIGIBLE_FAVORITES")
    failed=1
fi

for s in "${names[@]}"; do
    echo "test-shards: shard $s ($logs/shard-$s.log)"
    cat "$logs/shard-$s.log"
done
for m in ${messages[@]+"${messages[@]}"}; do echo "$m"; done
[[ -z "$stale" ]] || echo "$stale"
echo "test-shards: $total of $listed tests in $((SECONDS - start)) s"
exit "$failed"
