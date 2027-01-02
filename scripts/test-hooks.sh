#!/bin/bash
# Runs the hook and script tests of make test-hooks, and reuses a pass with the same input key.
# Usage: scripts/test-hooks.sh <test script>...
#        scripts/test-hooks.sh --stamped
#   Only the test-hooks recipe of the Makefile calls it, with the HOOK_TESTS list. An argument can
#   hold several tests joined with commas: scripts/check-changed.sh gives make one HOOK_TESTS word
#   for the tests of the changed paths, and make passes that word as one argument. Each part is a
#   test. A list of some of the tests gets no stamp. The whole list (that of the Makefile at HEAD,
#   or that of the Makefile in the work tree) runs only when one of these is set to 1:
#   DIRIGIBLE_PUSH_CHECK (the push check), DIRIGIBLE_FULL_SUITE (a person), or DIRIGIBLE_HOOKS_ALL
#   (scripts/check-changed.sh gives it to a local run that needs the whole list). Else the script
#   prints the reason and exits 1, before the key and the stamp reuse. Before the first test, the
#   script unsets BASE, FILTER, SINCE, READERS, CHECK_RISK, CHECK_STAMP, CHECK_PARTIAL, HOOK_TESTS,
#   MAKEFLAGS, MFLAGS, MAKELEVEL, GIT_DIR, GIT_INDEX_FILE, GIT_WORK_TREE, HOOK_JOBS, and each variable that
#   starts with WITH_LOCK_ or DIRIGIBLE_ (make and the caller put them in the environment of each
#   recipe), so no hook test reads the context of its caller. PATH and HOME stay, and so does
#   HOOK_CASES (below). A test that needs one of them sets it itself.
# --stamped (the only argument) asks whether a pass stamp matches the work tree, and runs no test. The
#   list is the HOOK_TESTS list of the Makefile in the work tree. The call needs no switch, skips the
#   job count, and computes the key and the reason of a run with the same code. It prints
#   "test-hooks: stamp <key>" and exits 0 for a match with no reason, else prints "test-hooks: no
#   stamp for <key>" or "test-hooks: no stamp (<reason>)" and exits 1. It writes no stamp.
# Jobs: while the caller holds the build lock (DIRIGIBLE_BUILD_LOCK equals the pid in the lock
#   folder of the git common dir), or runs the lock-free hooks pass of scripts/with-lock.sh
#   (DIRIGIBLE_HOOKS_PASS names a file of dirigible-lock-free/ in the git common dir whose line 3 is
#   hooks, and that pid runs with the start time of line 1, as file_live of with-lock.sh; a long
#   holder waits for that file), the script runs HOOK_JOBS tests at a time, else ncpu / 2 (at least
#   1). In the hooks pass, HOOK_JOBS is cut to ncpu / 2. Else it runs 1 test at a time, and a
#   HOOK_JOBS over 1 prints a line that says so: a lock-free call must not load the machine.
#   A HOOK_JOBS that is not a whole number of 1 or more exits 2, before the key.
#   The job count is no part of the key. Each job slot has its own clone of the key
#   commit, and each test runs in the process group of the script, with SIGINT at its default. The
#   script prints "test-hooks: start <test>" at the start of a test, and the output of each test
#   whole, in list order, after "test-hooks: <test> <passed|FAILED> in <s> s". The last line is
#   "test-hooks: <N> tests in <s> s, <J> jobs". TERM or INT prints "test-hooks: stopped while
#   <test> ran" and the last 20 lines of the log of each running test, and stops each of them.
# Parts: a test with `# Part: <label pattern>` lines in its header comment runs as one job for each
#   line, with the pattern in HOOK_CASES. The test itself must fail when a case block is in no part or
#   in two. The parts count as one test: the status line has the sum of their times, each part has the
#   line "test-hooks: part <k> of <n> <passed|FAILED> in <s> s: <pattern>" above its output, and the pass
#   is recorded when each part passed. With HOOK_CASES set, the test runs once.
# The key is the tree of the work tree with no Sources/, Tests/, docs/, README.md,
# Support/Resources/*.lproj/ (the app texts), or file of the name_only list, plus the names of the app
# text files and the name_only files, the existence of
# each floor path of scripts/check-changed.sh --floor, the sorted test list, the tool versions, and
# the date: a pass is good for one day. A file goes in name_only only when no hook test reads its
# content. With --stamped or DIRIGIBLE_PUSH_CHECK=1, the date is DIRIGIBLE_HOOKS_DATE
# (YYYY-MM-DD, else exit 2) when it is set, so a push check that
# crosses midnight keeps the date that scripts/check-changed.sh checked. The tests run `bash` as
# /bin/bash (a file first on their PATH), so the key holds no bash version. The tree is HEAD with the changes of a dirty
# tree and its untracked files that no ignore rule hides: git add -A on a copy of the real index
# makes it, so the real index stays as it is. The script computes the key once, before the tests.
# The tests run from a key tree: a clone with a commit of that tree checked out, in a temporary
# folder of the git common dir, with a sparse checkout of the key paths only, so a test that reads
# a path outside the key fails. Each floor file, app text file, and name_only file in it is empty: the
# key holds only its existence.
# The sparse checkout stays inside the clone: in a linked worktree it changes the shared config. A
# trap removes the folder at the exit and after INT or TERM. A hook test reads only the work tree
# of the key tree. The clone holds each object of the repo, so a read of an excluded path through
# git (for example git show HEAD:docs/x.md) is outside the key: a hook test must not do it.
# A pass appends "<key> <commit> <date>" to dirigible-hooks-stamp in the git common dir, and drops
# the lines older than the day before. The next run with the same key prints "test-hooks: reuse <key>" and runs
# no test. At the start, the script removes each key tree folder over one hour old.
# The file key is the key with no test list. A passed test appends "<file key> <test> <date>" to
# dirigible-hooks-files in the git common dir, and the write drops the lines of other days. A whole-list
# run with no stamp reason and no stamp for its key prints "test-hooks: reuse <test>" for each test
# with a line of its file key, and runs only the others. When they pass, it writes the stamp. A run
# of some of the tests records its passes and reuses none. A run with HOOK_CASES set or a make flag of
# -n, -t, -i, or -q records no pass, and a failed test records none.
# No reuse and no stamp: when the list is not the HOOK_TESTS list of the Makefile at HEAD, after a
# failed test, when the first word of MAKEFLAGS has -n, -t, -i, or -q (as scripts/check-stamp.sh),
# and when HOOK_CASES is set. After a failed test, the summary names each failed test and prints the
# last 40 lines of its output.
# HOOK_CASES=<label pattern> reaches the test, which runs only the case blocks that match (the
# headers of .claude/hooks/git-guardrails.test.sh and scripts/hook-cases.sh). One value reaches each
# selected test, so a filtered run names one test. With DIRIGIBLE_PUSH_CHECK=1 or
# DIRIGIBLE_HOOKS_ALL=1 the script prints a message that names HOOK_CASES and exits 1, before the
# key: a push check or a hooks pass runs every case, or fails. When the pattern does not match each
# guardrails-rules label, and the work tree differs from the merge base of HEAD and origin/main in
# .claude/hooks/git-guardrails.sh or scripts/lock-words.sh (the hook sources it), or there is no
# merge base, the script adds |guardrails-rules.* to the pattern and prints that it did.
# A test counts as failed when its output has a line that ends in ": command not found", also when
# it exits 0. The summary names the test and the first such line.
# scripts/test-hooks.test.sh tests it.
set -uo pipefail
stamped=no
if [[ ${1:-} == --stamped ]]; then
    [[ $# -eq 1 ]] || { echo "test-hooks: --stamped takes no other argument" >&2; exit 2; }
    stamped=yes
    shift
    # A query takes no job count: the lock and the job variables of the caller do not matter.
    unset HOOK_JOBS DIRIGIBLE_BUILD_LOCK DIRIGIBLE_HOOKS_PASS
fi
cd "$(git rev-parse --show-toplevel)" || exit 1
common="$(git rev-parse --path-format=absolute --git-common-dir)" || exit 1
stamp="$common/dirigible-hooks-stamp"
files="$common/dirigible-hooks-files"
sha="$(git rev-parse HEAD)" || exit 1
today="$(date +%F)"
if [[ -n ${DIRIGIBLE_HOOKS_DATE:-} && ( $stamped == yes || ${DIRIGIBLE_PUSH_CHECK:-} == 1 ) ]]; then
    [[ $DIRIGIBLE_HOOKS_DATE =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || {
        echo "test-hooks: DIRIGIBLE_HOOKS_DATE must be YYYY-MM-DD, not '$DIRIGIBLE_HOOKS_DATE'" >&2
        exit 2
    }
    today="$DIRIGIBLE_HOOKS_DATE"
fi
# A killed run (no trap) leaves its key tree: remove each one over one hour old, unless the pid in
# its pid file is alive.
while IFS= read -r old; do
    kill -0 "$(cat "$old/pid" 2>/dev/null)" 2>/dev/null || rm -rf "$old"
done < <(find "$common" -maxdepth 1 -type d -name 'dirigible-hooks-tree.*' -mmin +60)

# The job count. The variables are read here: the unset of the caller context below removes them.
if [[ -n ${HOOK_JOBS+x} && ! $HOOK_JOBS =~ ^[1-9][0-9]*$ ]]; then
    echo "test-hooks: HOOK_JOBS must be a whole number of 1 or more, not '$HOOK_JOBS'" >&2
    exit 2
fi
full_jobs=no pass_jobs=no
if [[ -n ${DIRIGIBLE_BUILD_LOCK:-} && "$(cat "$common/dirigible-build.lock/pid" 2>/dev/null)" == "$DIRIGIBLE_BUILD_LOCK" ]]; then
    full_jobs=yes
elif [[ ${DIRIGIBLE_HOOKS_PASS:-} =~ ^[0-9]+$ ]] && kill -0 "$DIRIGIBLE_HOOKS_PASS" 2>/dev/null; then
    pass_file="$common/dirigible-lock-free/$DIRIGIBLE_HOOKS_PASS"
    pass_start="$(LC_ALL=C TZ=UTC0 ps -o lstart= -p "$DIRIGIBLE_HOOKS_PASS" 2>/dev/null | sed 's/^ *//')"
    file_start="$(sed -n 1p "$pass_file" 2>/dev/null)"
    if [[ "$(sed -n 3p "$pass_file" 2>/dev/null)" == hooks && ( -z $pass_start || -z $file_start || $pass_start == "$file_start" ) ]]; then
        full_jobs=yes pass_jobs=yes
    fi
fi
njobs=1
if [[ $full_jobs == yes ]]; then
    [[ -z ${HOOK_JOBS+x} ]] || njobs=$HOOK_JOBS
    if [[ -z ${HOOK_JOBS+x} || $pass_jobs == yes ]]; then
        ncpu="$(sysctl -n hw.ncpu 2>/dev/null)"
        [[ $ncpu =~ ^[0-9]+$ ]] || { echo "test-hooks: sysctl -n hw.ncpu gave no number; set HOOK_JOBS" >&2; exit 1; }
        half=$((ncpu / 2))
        [[ $half -ge 1 ]] || half=1
        [[ -n ${HOOK_JOBS+x} && $njobs -le $half ]] || njobs=$half
    fi
elif [[ -n ${HOOK_JOBS+x} && $HOOK_JOBS -gt 1 ]]; then
    echo "test-hooks: HOOK_JOBS=$HOOK_JOBS needs the build lock; 1 job"
fi

if [[ $stamped == no && -n ${HOOK_CASES:-} && ( ${DIRIGIBLE_PUSH_CHECK:-} == 1 || ${DIRIGIBLE_HOOKS_ALL:-} == 1 ) ]]; then
    echo "test-hooks: HOOK_CASES is set, and a push check or a hooks pass runs every hook case. Unset HOOK_CASES." >&2
    exit 1
fi

# A narrow run must still run the case blocks that the hook change can break: the blocks that test
# the rules that use lock-words.sh. guardrails-rules-any stands for each of their labels: a pattern that
# matches it is left as it is.
if [[ $stamped == no && -n ${HOOK_CASES:-} ]]; then
    cases_pattern="^(${HOOK_CASES})\$"
    if ! [[ guardrails-rules-any =~ $cases_pattern ]]; then
        add_label=no
        if base_commit="$(git merge-base HEAD origin/main 2>/dev/null)"; then
            # No grep -q: it ends at the first match, and pipefail then gives the SIGPIPE status of git.
            { git diff --name-only "$base_commit" --; git ls-files --others --exclude-standard; } \
                | grep -xE '\.claude/hooks/git-guardrails\.sh|scripts/lock-words\.sh' > /dev/null && add_label=yes
        else
            add_label=yes
        fi
        if [[ $add_label == yes ]]; then
            HOOK_CASES="$HOOK_CASES|guardrails-rules.*"
            export HOOK_CASES
            echo "test-hooks: HOOK_CASES is now $HOOK_CASES: git-guardrails.sh or lock-words.sh changed, or HEAD has no merge base with origin/main"
        fi
    fi
fi

args=()
for a in "$@"; do
    IFS=, read -ra parts <<< "$a"
    args+=("${parts[@]}")
done
set -- ${args[@]+"${args[@]}"}

reason="" flags="${MAKEFLAGS:-}"
flags="${flags%% *}"
[[ $flags == *=* ]] && flags=""
hook_list() { awk '/^HOOK_TESTS *=/ { on = 1 } on { print; if (!/\\$/) exit }' \
    | sed 's/^HOOK_TESTS *=//; s/\\$//' | tr -s ' \t' '\n' | grep . | sort; }
listed="$(git show "$sha:Makefile" | hook_list)"
current="$(hook_list < Makefile)"
[[ $stamped == no ]] || set -- $current
given="$(printf '%s\n' "$@" | sort)"
whole=no
[[ $given == "$listed" ]] && whole=yes
if [[ $stamped == no && ( $given == "$listed" || $given == "$current" ) ]] \
    && [[ ${DIRIGIBLE_PUSH_CHECK:-} != 1 && ${DIRIGIBLE_FULL_SUITE:-} != 1 && ${DIRIGIBLE_HOOKS_ALL:-} != 1 ]]; then
    echo "test-hooks: the whole HOOK_TESTS list runs only in the push check. Run make check-changed: it runs the hook tests of the changed paths. A person who needs the whole list sets DIRIGIBLE_FULL_SUITE=1." >&2
    exit 1
fi
if [[ $flags == *[ntiq]* ]]; then reason="make ran with -n, -t, -i, or -q"
elif [[ $whole == no ]]; then reason="the list is not HOOK_TESTS of the Makefile"
elif [[ -n ${HOOK_CASES:-} ]]; then reason="HOOK_CASES is set"
fi

# Not in TMPDIR: probe.test.sh needs a repo outside /private/var/folders, where the probe.sh
# sandbox allows each write.
work="$(mktemp -d "$common/dirigible-hooks-tree.XXXXXX")" || exit 1
trap 'rm -rf "$work"' EXIT
echo $$ > "$work/pid"
trap 'exit 130' INT
trap 'exit 143' TERM
# git rev-parse --git-path returns GIT_INDEX_FILE when it is set, so read the path of the real
# index before the variable is set for the two commands that use the copy.
real_index="$(git rev-parse --path-format=absolute --git-path index)" || exit 1
cp "$real_index" "$work/index" || exit 1
tree="$(GIT_INDEX_FILE="$work/index" git add -A && GIT_INDEX_FILE="$work/index" git write-tree)" || exit 1

floor="$(scripts/check-changed.sh --floor)" || exit 1
name_only=(scripts/check-waits.counts scripts/check-waits.allow scripts/check-clip-paths.allow scripts/check-sizes.allow
    scripts/string-swap.suites scripts/test-shards.weights CONTEXT.md CODING_STANDARDS.md REVIEW.md)
key_tree="$({
    git ls-tree -r "$tree" | grep -vE $'\t(Sources/|Tests/|docs/|README\\.md$|Support/Resources/[^/]*\\.lproj/)' \
        | awk -F'\t' -v names=" ${name_only[*]} " '!index(names, " " $2 " ")'
    git ls-tree -r --name-only "$tree" -- Support/Resources | grep '\.lproj/'
    git ls-tree -r --name-only "$tree" -- "${name_only[@]}"
    for f in $floor; do
        if git cat-file -e "$tree:${f%/}" 2>/dev/null; then echo "$f yes"; else echo "$f no"; fi
    done
})"
key_list="$(printf '%s\n' "$@" | sort)"
key_tools="$({
    # Each tool that a hook test or the script under it runs. sw_vers covers the tools of macOS
    # (plutil, osascript, codesign, bc, awk), and xcodebuild those of Xcode (actool).
    for tool in 'swift --version' sw_vers 'xcodebuild -version' 'python3 --version' 'node --version' \
        'git --version' 'make --version' 'jq --version' 'perl --version' 'gh --version'; do
        echo "$tool: $($tool 2>&1 | head -2 | tr '\n' ' ')"
    done
    echo "$today"
})"
key="$(printf '%s\n%s\n%s\n' "$key_tree" "$key_list" "$key_tools" | shasum -a 256 | cut -c1-64)"
file_key="$(printf '%s\n%s\n' "$key_tree" "$key_tools" | shasum -a 256 | cut -c1-64)"
# The key holds the date. A push check also accepts a stamp of the day before (scripts/check-changed.sh), so the
# stamp write keeps that day. No call reads a test record of another day. Each write uses its own temporary file,
# so two passes never write one file.
write_stamp() {
    local oldest
    oldest="$(date -j -v-1d -f %F "$today" +%F 2>/dev/null || date -d "$today -1 day" +%F)"
    stamp_new="$(mktemp "$stamp.XXXXXX")" &&
        { awk -v oldest="$oldest" '$3 >= oldest' "$stamp" 2>/dev/null; echo "$key $sha $today"; } > "$stamp_new" && mv "$stamp_new" "$stamp"
    echo "test-hooks: wrote $key"
}
record_pass() {
    local line="$file_key $1 $today" files_new
    files_new="$(mktemp "$files.XXXXXX")" &&
        { grep " $today\$" "$files" 2>/dev/null | grep -vxF "$line"; echo "$line"; } > "$files_new" && mv "$files_new" "$files"
}
record=yes
[[ $flags == *[ntiq]* || -n ${HOOK_CASES:-} ]] && record=no
if [[ $stamped == yes ]]; then
    if [[ -n $reason ]]; then echo "test-hooks: no stamp ($reason)"; exit 1; fi
    if grep -q "^$key " "$stamp" 2>/dev/null; then echo "test-hooks: stamp $key"; exit 0; fi
    echo "test-hooks: no stamp for $key"
    exit 1
fi
if [[ -z $reason ]] && grep -q "^$key " "$stamp" 2>/dev/null; then
    echo "test-hooks: reuse $key"
    exit 0
fi
# The key and the stamp are read: remove the context of the caller before the clone and the tests.
unset BASE FILTER SINCE READERS PUSH_RUN PUSH_ONLY CHECK_RISK CHECK_STAMP CHECK_PARTIAL HOOK_TESTS MAKEFLAGS MFLAGS MAKELEVEL GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE HOOK_JOBS
for v in $(compgen -v WITH_LOCK_) $(compgen -v DIRIGIBLE_); do unset "$v"; done
# A commit of the key tree, so the checkout has a clean status.
keycommit="$(GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t \
    git commit-tree "$tree" -m key)" || exit 1
tests=()
for t in "$@"; do
    if [[ -z $reason ]] && grep -qxF "$file_key $t $today" "$files" 2>/dev/null; then
        echo "test-hooks: reuse $t"
    else
        tests+=("$t")
    fi
done
total=${#tests[@]}
if [[ $total -eq 0 ]]; then
    write_stamp
    echo "test-hooks: 0 tests in 0 s, $njobs jobs"
    exit 0
fi
echo "test-hooks: $total tests, $njobs jobs"
# The jobs, in list order: one for each test, or one for each part of a test. first_job has the first
# job of each test, and one more entry for the end.
job_name=() job_cases=() first_job=()
for t in "${tests[@]}"; do
    first_job+=("${#job_name[@]}")
    parts=()
    if [[ -z ${HOOK_CASES:-} ]]; then
        while IFS= read -r part; do parts+=("$part"); done < <(awk '!/^#/ { exit } sub(/^# Part: /, "")' <(git show "$tree:$t"))
    fi
    if [[ ${#parts[@]} -eq 0 ]]; then
        job_name+=("$t") job_cases+=("")
    else
        for i in "${!parts[@]}"; do job_name+=("$t, part $((i + 1)) of ${#parts[@]}") job_cases+=("${parts[i]}"); done
    fi
done
job_total=${#job_name[@]}
first_job+=("$job_total")
# One clone for each job slot, so two jobs that run at once never share a work tree or a git dir.
slots=$((njobs < job_total ? njobs : job_total))
[[ $slots -ge 1 ]] || slots=1
for s in $(seq "$slots"); do
    git clone -q --shared --no-checkout "$common" "$work/tree$s" \
        && git -C "$work/tree$s" sparse-checkout set --no-cone '/*' '!/Sources/' '!/Tests/' '!/docs/' '!/README.md' \
            $(sed 's|^|/|' <<< "$floor") \
        && git -C "$work/tree$s" checkout -q --detach "$keycommit" || exit 1
    # The key holds only the existence of a floor path, an app text, and a name_only file, so a test
    # that reads the content of one fails.
    (cd "$work/tree$s" && { find $floor -type f; find Support -path '*.lproj/*' -type f; git ls-files -- "${name_only[@]}"; } | while IFS= read -r f; do : > "$f"; done)
done
# A hook test calls bash by name, and the first bash on the PATH can be a newer one than the 3.2
# of macOS. The tests must run on /bin/bash.
# A file, not a link: the Claude Code Bash sandbox renames each link under the git common dir.
mkdir "$work/bin" && printf '#!/bin/sh\nexec /bin/bash "$@"\n' > "$work/bin/bash" && chmod +x "$work/bin/bash" || exit 1
export PATH="$work/bin:$PATH"
command -v perl > /dev/null || { echo "test-hooks: perl is missing; the runner needs it to start each test with SIGINT at its default" >&2; exit 1; }

# The output of each job goes to a file of its own, and the runner prints it whole in list order.
logs="$(mktemp -d)" || exit 1
trap 'rm -rf "$logs" "$work"' EXIT
# The free job slots: a finished job writes its slot number to this fifo, and the runner reads one
# to start the next test. The runner holds the fifo open for read and write, so a write never blocks.
mkfifo "$logs/slots" && exec 9<> "$logs/slots" || exit 1
pids=()
kill_tree() {
    local child
    for child in $(pgrep -P "$1" 2> /dev/null); do kill_tree "$child"; done
    kill -TERM "$1" 2> /dev/null
}
# launch <job index> <slot>: start one job in the clone of the slot, in the process group of the
# runner, so a TERM or a KILL to the group reaches it. A job that the shell starts in the
# background gets SIGINT ignored, and a test would inherit that: perl puts the default back.
launch() {
    local i=$1 slot=$2
    local t="${job_name[i]%%, part *}"
    echo "test-hooks: start ${job_name[i]}"
    : > "$logs/$i.log"
    (
        begin=$SECONDS status=0
        [[ -z ${job_cases[i]} ]] || export HOOK_CASES="${job_cases[i]}"
        cd "$work/tree$slot" \
            && perl -e '$SIG{INT} = $SIG{QUIT} = "DEFAULT"; exec @ARGV or die "exec $ARGV[0]: $!\n"' "$t" \
                > "$logs/$i.log" 2>&1 9>&- || status=$?
        echo $((SECONDS - begin)) > "$logs/$i.time.new" && mv "$logs/$i.time.new" "$logs/$i.time"
        echo "$status" > "$logs/$i.status.new" && mv "$logs/$i.status.new" "$logs/$i.status"
        echo "$slot" >&9
    ) &
    pids[i]=$!
}
# A signal: name each job that still runs, show the end of its log, and stop it.
stop() {
    trap '' INT TERM
    local i
    for ((i = 0; i < next; i++)); do
        [[ -e "$logs/$i.status" ]] && continue
        echo "test-hooks: stopped while ${job_name[i]} ran"
        tail -n 20 "$logs/$i.log"
        kill_tree "${pids[i]}"
    done
    exit "$1"
}
# print_test <test index>: the status line and the output of a test whose jobs ended. A job is red when
# its status is not 0 or its output has a command not found line.
failed=() names=()
print_test() {
    local t="${tests[$1]}" first=${first_job[$1]} end=${first_job[$1 + 1]} word=passed i s sum=0 words=()
    for ((i = first; i < end; i++)); do
        read -r s < "$logs/$i.time"
        sum=$((sum + s)) words[i]=passed
        if [[ "$(cat "$logs/$i.status")" != 0 ]] || grep -qE ': command not found$' "$logs/$i.log"; then
            failed+=("$i")
            words[i]=FAILED word=FAILED
        fi
    done
    if [[ $word == FAILED ]]; then names+=("$t"); elif [[ $record == yes ]]; then record_pass "$t"; fi
    echo "test-hooks: $t $word in $sum s"
    for ((i = first; i < end; i++)); do
        if [[ -n ${job_cases[i]} ]]; then
            echo "test-hooks: part $((i - first + 1)) of $((end - first)) ${words[i]} in $(cat "$logs/$i.time") s: ${job_cases[i]}"
        fi
        cat "$logs/$i.log"
    done
}
# test_ended <test index>: true when each job of the test has its status.
test_ended() {
    local i
    for ((i = first_job[$1]; i < first_job[$1 + 1]; i++)); do [[ -e "$logs/$i.status" ]] || return 1; done
}
next=0 printed=0
run_start=$SECONDS
for s in $(seq "$slots"); do echo "$s" >&9; done
signaled=0
trap 'signaled=130' INT
trap 'signaled=143' TERM
# A trap runs inside a read that waits, and the alarm of the limit of that read can cut the trap
# short: a trap only sets the variable, and the loop calls stop after each read. The limit of 1 s
# also bounds the time to see the signal.
while [[ $printed -lt $total ]]; do
    got=1
    read -r -t 1 -u 9 slot || got=0
    [[ $signaled -eq 0 ]] || stop "$signaled"
    if [[ $got -eq 1 && $next -lt $job_total ]]; then
        launch "$next" "$slot"
        next=$((next + 1))
    fi
    while [[ $printed -lt $total ]] && test_ended "$printed"; do
        print_test "$printed"
        printed=$((printed + 1))
    done
done
trap 'exit 130' INT
trap 'exit 143' TERM
time_line="test-hooks: $total tests in $((SECONDS - run_start)) s, $njobs jobs"
if [[ ${#failed[@]} -gt 0 ]]; then
    echo "test-hooks: ${#names[@]} of $total failed: ${names[*]}"
    for i in "${failed[@]}"; do
        line="$(grep -m1 -E ': command not found$' "$logs/$i.log" || true)"
        [[ -z $line ]] || echo "test-hooks: ${job_name[i]} printed a command not found line: $line"
        echo "test-hooks: the last 40 lines of ${job_name[i]}:"
        tail -n 40 "$logs/$i.log"
    done
    echo "$time_line"
    exit 1
fi
if [[ -n $reason ]]; then
    echo "test-hooks: no stamp ($reason)"
else
    write_stamp
fi
echo "$time_line"
