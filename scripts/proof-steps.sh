#!/bin/bash
# Run the proofs of a slice. The last line gives the count and the names of the steps with a wrong result (WRONG), and
# the exit is then not 0. An early stop is WRONG too.
# A slice file <run folder>/<slice>-locked.sh holds only data, and it runs in the tree of this script at <commit>:
#   source <worktree>/scripts/proof-steps.sh <commit>
#   green '<suite> <suite>'
#   broken red '<suite>' <<'PLAN'
#   <test name> <text of one planned failure, as scripts/red-log.py reads it>
#   PLAN
# Each green, broken, and step starts its line: a file that ran another count of steps than it has such lines is WRONG.
# green                     the tests of a filter pass. It comes first: each planned failure must pass in its log.
#                           WAIT_LIMIT=<s> before it gives the hang bound of its waits, else the one of test-filter.sh.
# broken <name> <filter>    the same with patches/<slice>-<name>.patch on. The tests fail as the plan on stdin says.
#                           The patch of a red is the code before the slice: git diff <commit> <commit>^ -- Sources
#                           WAIT_LIMIT=<s> before it gives the hang bound of its waits, else 60 s.
# step <name> zero <command>...           another command, with scripts/with-lock.sh before it when it builds.
# step <name> fails '<text>' <command>... a command that must fail, with this text in its log. The red of a script test:
#                                         step red fails '<text>' scripts/at-commit.sh <commit>^ <test> -- hooks <test>
# The output goes to logs/<slice>-<name>.log, and the result lines to stdout and logs/<slice>-status.txt.
# The tree must be clean. At the end it is on its branch again, unless it has a change that no step owns. After a KILL,
# the next good run puts it there: the mark file in the git folder holds the script, the branch, and the patch that is on.
# For the files of more slices: scripts/proof-steps.sh <slice file>... It runs each file, and its last line names the
# files that are WRONG. With two files or more it first runs the suites of all green lines one time at the tip of the
# branch, as the slice file <first slice>-tip-locked.sh beside the first file, with the largest WAIT_LIMIT of these lines,
# else 60. It names the files with no green line: that run leaves them out. The tests that fail there run one more time, as
# <first slice>-tip-again. When they fail again, or the run had a crash, no other file runs, and the last line counts the
# tip file as one WRONG file. A file that a chain made is no slice file, so a call with *-locked.sh leaves it out.
# The tree is the one of the source lines, the same in each file. Each commit must be in the tip, and each source line and
# green line must be plain text, else the exit is 2 before any run. scripts/proof-steps.test.sh tests it.
set -euo pipefail

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    made='# A chain of proof-steps.sh made this file.' files=()
    for file; do
        grep -q '^source .*/proof-steps\.sh' "$file" || { echo "proof-steps: $file does not source scripts/proof-steps.sh" >&2; exit 2; }
        grep -qxF "$made" "$file" || files+=("$file")
    done
    [[ ${#files[@]} -gt 0 ]] || { echo "usage: scripts/proof-steps.sh <slice file>..." >&2; exit 2; }
    set -- "${files[@]}"
    refuse() { echo "proof-steps: $1" >&2; exit 2; }
    # tip_run <slice> <suites>: runs the suites at the tip as the file of that slice. It sets log to the output and failed
    # to the names of the failed tests. Another chain can run these files now, so a whole file takes the place of each.
    tip_run() {
        local file="$run/$1-locked.sh" code=0
        log="$run/logs/$1-run.log"
        [[ ! -e "$file" ]] || grep -qxF "$made" "$file" || refuse "$file is no file of a chain, and the tip run needs its name"
        mkdir -p "$run/logs"
        printf '%s\n' '#!/bin/bash' "$made" "source '$tree/scripts/proof-steps.sh' $tip" "WAIT_LIMIT=${limit:-60} green '$2'" > "$file.$$"
        mv -f "$file.$$" "$file"
        bash "$file" | tee "$log.$$" || code=1
        mv -f "$log.$$" "$log"
        failed="$(sed -n "s/^$1-green: .*, failed \(.*\): WRONG\$/\1/p" "$log")"
        return $code
    }
    count=0 names="" suites=""
    if [[ $# -gt 1 ]]; then
        run="$(cd "$(dirname "$1")" && pwd)" tree="" tip=HEAD limit="" bare=""
        from="^source +['\"]?(.+)/scripts/proof-steps\.sh['\"]? +([^ ]+) *\$"
        plain="^(WAIT_LIMIT=([1-9][0-9]*) )?green +['\"]?([A-Za-z0-9_./ ]+)['\"]? *\$"
        for file; do
            [[ "$(grep -m1 '^source .*/proof-steps\.sh' "$file")" =~ $from ]] || refuse "$file has a source line with no plain tree and commit"
            commit="${BASH_REMATCH[2]}"
            own="$(cd "${BASH_REMATCH[1]}" 2> /dev/null && pwd -P)" || refuse "$file names a tree that is not there: ${BASH_REMATCH[1]}"
            if [[ -z "$tree" ]]; then
                tree="$own"
                # After a KILL of an earlier script the tree is detached, and line 2 of the mark has its branch.
                mark="$(git -C "$tree" rev-parse --absolute-git-dir)/proof-steps.pid"
                git -C "$tree" symbolic-ref -q HEAD > /dev/null || [[ ! -f "$mark" ]] || tip="$(sed -n 2p "$mark")"
                tip="$(git -C "$tree" rev-parse --verify "$tip^{commit}")" || refuse "no commit at the tip of the branch"
            fi
            [[ "$own" == "$tree" ]] || refuse "$file runs in $own, and ${1##*/} in $tree"
            git -C "$tree" merge-base --is-ancestor "$commit" "$tip" 2> /dev/null || refuse "the commit of $file ($commit) is not in the tip ${tip:0:9}"
            greens="$(grep -E '^(WAIT_LIMIT=[^ ]+ )?green ' "$file")" || { bare+=" ${file##*/}"; continue; }
            while IFS= read -r line; do
                [[ "$line" =~ $plain ]] || refuse "$file has a green line with no plain suite names: $line"
                [[ "${BASH_REMATCH[2]:-0}" -le "${limit:-0}" ]] || limit="${BASH_REMATCH[2]}"
                for suite in ${BASH_REMATCH[3]}; do
                    [[ " $suites " == *" $suite "* ]] || suites+="${suites:+ }$suite"
                done
            done <<<"$greens"
        done
        [[ -z "$bare" ]] || echo "proof-steps: the tip run leaves out the files with no green line:$bare"
    fi
    if [[ -n "$suites" ]]; then
        first="$(basename "$1" -locked.sh)-tip"
        tests="$run/logs/$first-green.log"
        if tip_run "$first" "$suites"; then
            :
        # A crash ends a run before its other tests, so only a run that came to its end gets a second one.
        elif once="$failed" && [[ -n "$once" && "$(grep -c '^◇ Test run started' "$tests")" == "$(grep -cE '^(✔|✘) Test run with' "$tests")" ]] &&
            tip_run "$first-again" "$once"; then
            echo "proof-steps: these tests failed one time at the tip ${tip:0:9} and passed in a second run: $once"
        else
            count=1 names=" $first-locked.sh" failed="${failed:-$once}"
            if [[ -n "$failed" ]]; then
                echo "proof-steps: at the tip ${tip:0:9} these tests fail: $failed. No slice file ran. Fix the test, or run one file alone to leave the tip run out"
            else
                echo "proof-steps: the tip run did not pass, and no slice file ran: $(tail -1 "$log")"
                ! grep -q "^$first-green: " "$log" || grep '^test-filter: ' "$tests" || :
            fi
        fi
    fi
    if [[ $count -eq 0 ]]; then
        for file; do
            bash "$file" || { count=$((count + 1)); names+=" ${file##*/}"; }
        done
    fi
    echo "proof-steps: $# files, $count WRONG${names:+:$names}"
    [[ $count -eq 0 ]]
    exit
fi

slice="$(basename "$0" -locked.sh)"
run="$(cd "$(dirname "$0")" && pwd)"
file="$run/$(basename "$0")"
cd "$(dirname "${BASH_SOURCE[0]}")/.."
mkdir -p "$run/logs"
status=/dev/null
hold="$(git rev-parse --absolute-git-dir)/proof-steps.pid"
commit="$1" back="" held="" moved="" patch="" left="" current="" steps=0 count=0 names=""

say() { echo "$1" | tee -a "$status"; }
wrong() { count=$((count + 1)); names+=" $1"; }
stop() { say "$slice: $1"; exit 1; }
clean() { [[ "$(git rev-parse HEAD)" == "$commit" && -z "$(git status --porcelain)" ]]; }
here() { git symbolic-ref -q --short HEAD || git rev-parse HEAD; }
# The start time tells a live script from another process with its old pid.
started() { LC_ALL=C TZ=UTC0 ps -o lstart= -p "$1" 2> /dev/null; }
# A second script can read the mark at each moment, so a whole file takes its place.
mark() {
    printf '%s\n' "$$ $(started $$) $0" "$back" "${patch:-$left}" > "$hold.$$"
    "$@" "$hold.$$" "$hold"
}
unpatch() {
    [[ -z "$patch" ]] || { git apply -R "$patch" && patch="" && mark mv -f; }
}

finish() {
    local code=$? listed ran="$steps"
    set +e
    unpatch
    if [[ -n "$moved" ]]; then
        if clean; then
            git checkout -q "$back" || code=1
        else
            say "$slice: the tree changed during the run, and it stays as it is: $(git rev-parse --short HEAD) $(git status --porcelain | head -5)"
            [[ $code -ne 0 ]] || code=1
        fi
    fi
    # A tree that is not on its branch keeps the mark, so the next run knows the branch.
    [[ -z "$held" || "$(here)" != "$back" ]] || rm -f "$hold"
    rm -f "$hold.$$"
    listed="$(grep -cE '^(WAIT_LIMIT=[^ ]+ )?(green|broken|step) ' "$file")"
    if [[ $code -ne 0 ]]; then
        current="${current:-$slice-stop}"
        say "$current: exit $code before its end: WRONG"
        wrong "$current"
    elif [[ $steps -ne $listed ]]; then
        wrong step-count
    elif [[ $steps -eq 0 ]]; then
        wrong no-step
    fi
    [[ $steps -eq $listed ]] || ran="$steps of $listed"
    say "$slice at ${commit:0:9}: $ran steps, $count WRONG${names:+:$names}"
    # A bare exit in this trap gives the status from before the trap.
    [[ $count -eq 0 ]] || exit 1
}
trap finish EXIT
trap 'exit 143' TERM INT HUP

back="$(here)" owner="" branch=""
if ! mark ln 2> /dev/null; then
    { read -r owner; read -r branch; read -r left; } < "$hold" || true
    pid="${owner%% *}"
    [[ "$owner" != "$pid $(started "$pid") "* ]] || stop "${owner##*/} holds this tree (pid $pid)"
    git symbolic-ref -q HEAD > /dev/null || back="${branch:-$back}"
    mark mv -f
fi
held=1
status="$run/logs/$slice-status.txt"
: > "$status"
[[ -z "$(git status --porcelain)" ]] ||
    stop "the tree is not clean: $(git status --porcelain | head -5)${left:+; a stopped run left $left on}"
left=""
commit="$(git rev-parse --verify "$1^{commit}")"
moved=1
git checkout -q --detach "$commit"

step() {
    local name="$slice-$1" want="$2" text="" code=0 result=ok note="" compared=0
    local log="$run/logs/$name.log"
    shift 2
    case "$want" in
        zero) ;;
        fails)
            text="$1"
            shift
            [[ "$text" == *[![:space:]]* ]] || stop "$name has no planned text" ;;
        *) stop "$name: the wanted result is zero or fails, not $want" ;;
    esac
    [[ -n "$patch" ]] || clean || stop "the tree changed before $name"
    current="$name"
    "$@" < /dev/null > "$log" 2>&1 || code=$?
    if [[ $want == zero ]]; then
        if [[ $code -ne 0 ]]; then
            result=WRONG
            note="$(LC_ALL=C sed -nE 's/^✘ Test "?([^("]+).* recorded an issue.*/\1/p' "$log" | sort -u | tr '\n' ' ')"
            note="${note:+, failed ${note% }}"
        fi
    elif [[ -n "$patch" ]]; then
        python3 scripts/red-log.py "$log" "$passed" <<<"$text" 2>&1 | tee -a "$status" || compared=$?
        [[ $compared -eq 0 ]] || note=", red-log exit $compared"
    elif [[ "$(< "$log")" != *"$text"* ]]; then
        note=", the log does not have the planned text"
    fi
    [[ $want == zero || ( $code -ne 0 && -z "$note" ) ]] || result=WRONG
    steps=$((steps + 1))
    [[ $result == ok ]] || wrong "$name"
    say "$name: exit $code, want $want$note: $result"
    current=""
}

passed=""
green() {
    local before=$count
    step green zero scripts/with-lock.sh make ${WAIT_LIMIT:+WAIT_LIMIT="$WAIT_LIMIT"} test-filter FILTER="$1"
    [[ $count -gt $before ]] || passed="$run/logs/$slice-green.log"
}

broken() {
    local plan
    plan="$(cat)"
    [[ -n "$passed" ]] || stop "$slice-$1 needs a green that passed before it"
    [[ -n "$plan" ]] || stop "$slice-$1 has no planned failure on stdin"
    clean || stop "the tree changed before $slice-$1"
    patch="$run/patches/$slice-$1.patch"
    mark mv -f
    git apply "$patch" || { patch=""; stop "the patch of $slice-$1 does not apply"; }
    step "$1" fails "$plan" scripts/with-lock.sh make WAIT_LIMIT="${WAIT_LIMIT:-60}" test-filter FILTER="$2"
    unpatch
}
