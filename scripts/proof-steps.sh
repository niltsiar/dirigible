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
# files that are WRONG. scripts/proof-steps.test.sh tests it.
set -euo pipefail

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    [[ $# -gt 0 ]] || { echo "usage: scripts/proof-steps.sh <slice file>..." >&2; exit 2; }
    for file; do
        grep -q '^source .*/proof-steps\.sh' "$file" || { echo "proof-steps: $file does not source scripts/proof-steps.sh" >&2; exit 2; }
    done
    count=0 names=""
    for file; do
        bash "$file" || { count=$((count + 1)); names+=" ${file##*/}"; }
    done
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
    step green zero scripts/with-lock.sh make test-filter FILTER="$1"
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
