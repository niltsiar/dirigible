#!/bin/bash
# Run a lock-free hook test or check in a detached tree at a commit, so the shared tree keeps its
# files: a red step of a .test.sh change runs the new test on the scripts before the fix, and a lead
# check runs at the last commit of a group while the next agent works in the shared tree.
# Usage: scripts/at-commit.sh <ref> [<file>...] -- hooks <path>.test.sh...
#        scripts/at-commit.sh <ref> [<file>...] -- check <since-ref>
# Run it in a git work tree. Each <file> is a regular file of the caller work tree, named by its
# path from the top of that tree. The script copies it over the tree at <ref> (a symlink or a folder
# of the tree at <ref> gives way), with its mode, so the command reads the bytes of the caller. Each
# other file has its bytes at <ref>.
# The two verbs run these commands in the top of the new tree, each in a process group of its own,
# through env -u of BASE, FILTER, SINCE, MAKEFLAGS, MFLAGS, DIRIGIBLE_PUSH_CHECK,
# DIRIGIBLE_HOOKS_ALL, CHECK_STAMP, CHECK_PARTIAL, GIT_DIR, GIT_WORK_TREE, and GIT_INDEX_FILE:
#   hooks  scripts/with-lock.sh make test-hooks HOOK_TESTS=<the paths joined with commas>
#   check  SINCE=<since commit> scripts/check-changed.sh, then, when each word of its `targets:`
#          line is check-docs, check-fast, static, none, or a NAME=value word,
#          SINCE=<since commit> scripts/with-lock.sh make check-changed SINCE=<since commit>
# Any other verb exits 2. A check run whose `targets:` line has another target, or has no such
# line, exits 3 after it runs scripts/check-changed.sh: the build lock keys on the tree, so a Swift
# step in a detached tree counts as another building tree. Run that check in the shared tree.
# The commands are the scripts at <ref>, scripts/with-lock.sh included. That script keys its tree on
# the top of the detached tree. Each call has a new tree, so it counts no rerun of an exit 75. At an
# exit 75 of the command, this script prints one stderr line: after a second exit 75 of the same
# command, the lead runs the step as a detached step (scripts/detach.sh).
# The exit status is that of the last command, or 3 for a check that needs the shared tree (above).
# Each refusal of an argument exits 2 with one stderr line, before it makes a folder or a tree. A
# refusal comes from, in this order: a call outside a git work tree, no `--`, no ref or a ref that
# is no commit, a path that is empty, absolute, starts with -, has a `.`, `..`, or `.git` part (in
# any case), is no regular file of the caller tree (a symlink or a symlinked folder is none), or has
# a parent that is no folder at <ref>, then the verb and its words.
# The call folder is `mktemp -d` under ${TMPDIR:-/tmp}/dirigible-at-commit/ and holds the tree and
# the file `pid`: line 1 the pid of this script, line 2 its start time (ps lstart in the C locale and
# UTC, with no spaces), line 3 the process group of the command. A call removes only its own
# folder, also after TERM, INT, or HUP (exits 143, 130, and 129, after a TERM to the group of the
# command). A KILL leaves the folder. At its start, a call removes each folder whose script and group
# do not live, and each folder over 60 min old whose pid file is missing or has no pid line, then
# prunes the worktree list. A call writes each version of the pid file through pid.part and mv, so a
# sweep of another call never reads a partial file.
# scripts/at-commit.test.sh tests it.
set -uo pipefail
unset_vars=(BASE FILTER SINCE MAKEFLAGS MFLAGS DIRIGIBLE_PUSH_CHECK DIRIGIBLE_HOOKS_ALL CHECK_STAMP CHECK_PARTIAL GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE)
call="" top="" tree="" child=""

refuse() {
    echo "at-commit: $*" >&2
    exit 2
}
# The check needs the shared tree: exit 3, so no other outcome has this status.
needs_shared_tree() {
    echo "at-commit: $*" >&2
    exit 3
}
# The TERM goes to the process group of the command: a TERM to its leader alone leaves its children.
stop() {
    [[ -z "$child" ]] || { kill -TERM -- "-$child" 2> /dev/null; wait "$child" 2> /dev/null; child=""; }
    exit "$1"
}
# The folder of this call, and only that folder, goes at each exit. Each step ignores its failure.
cleanup() {
    local s=$?
    trap '' HUP INT TERM
    trap - EXIT
    [[ -z "$child" ]] || kill -TERM -- "-$child" 2> /dev/null
    if [[ -n "$call" ]]; then
        cd /
        git -C "$top" worktree remove --force "$tree" > /dev/null 2>&1
        rm -rf "$call"
        git -C "$top" worktree prune > /dev/null 2>&1
    fi
    exit "$s"
}
trap cleanup EXIT
trap 'stop 129' HUP
trap 'stop 130' INT
trap 'stop 143' TERM

top="$(git rev-parse --show-toplevel 2> /dev/null)" && [[ -n "$top" ]] ||
    refuse "not in a git work tree: run it in a work tree of the repository"
top="$(cd "$top" && pwd -P)" || exit 2

args=("$@")
dash=-1
for ((i = 0; i < ${#args[@]}; i++)); do
    [[ "${args[i]}" == -- ]] && { dash=$i; break; }
done
((dash >= 0)) || refuse "no -- word: use <ref> <file>... -- hooks <path>.test.sh... or <ref> [<file>...] -- check <since-ref>"
((dash >= 1)) || refuse "no ref before --"
ref="${args[0]}"
files=()
for ((i = 1; i < dash; i++)); do files+=("${args[i]}"); done
words=()
for ((i = dash + 1; i < ${#args[@]}; i++)); do words+=("${args[i]}"); done
[[ "$ref" != -* ]] || refuse "the ref '$ref' starts with -"
commit="$(git rev-parse --verify --quiet "$ref^{commit}" 2> /dev/null)" || refuse "the ref '$ref' is not a commit"

# shape <path>: prints the reason and fails when the path is none that a call may name.
shape() {
    local p="$1" lower part parts dir
    [[ -n "$p" ]] || { echo "is empty"; return 1; }
    [[ "$p" != /* ]] || { echo "is absolute"; return 1; }
    [[ "$p" != -* ]] || { echo "starts with -"; return 1; }
    lower="$(printf '%s' "$p" | tr '[:upper:]' '[:lower:]')"
    IFS=/ read -r -a parts <<< "$lower"
    for part in "${parts[@]}"; do
        case "$part" in
            "") echo "has an empty part"; return 1 ;;
            . | ..) echo "has a $part part"; return 1 ;;
            .git) echo "has a .git part"; return 1 ;;
        esac
    done
    dir="$p"
    while [[ "$dir" == */* ]]; do
        dir="${dir%/*}"
        case "$(git cat-file -t "$commit:$dir" 2> /dev/null)" in
            "" | tree) ;;
            *) echo "has a parent that is not a folder at $ref"; return 1 ;;
        esac
    done
    return 0
}

for p in ${files[@]+"${files[@]}"}; do
    why="$(shape "$p")" || refuse "the path '$p' $why"
    dir="$(dirname -- "$p")"
    want="$top"
    [[ "$dir" == . ]] || want="$top/$dir"
    real="$(cd "$top/$dir" 2> /dev/null && pwd -P)"
    [[ -f "$top/$p" && ! -L "$top/$p" && "$real" == "$want" ]] ||
        refuse "the path '$p' is not a regular file of the work tree (a symlink, or a symlinked folder, is none)"
done

((${#words[@]} > 0)) || refuse "no verb after --: use hooks or check"
verb="${words[0]}"
case "$verb" in
    hooks)
        ((${#words[@]} > 1)) || refuse "hooks needs at least one <path>.test.sh"
        csv=""
        for p in "${words[@]:1}"; do
            why="$(shape "$p")" || refuse "the hooks path '$p' $why"
            [[ "$p" != *[,[:space:]]* ]] || refuse "the hooks path '$p' has a comma or a space"
            [[ "$p" == *.test.sh ]] || refuse "the hooks path '$p' does not end in .test.sh"
            named=""
            for f in ${files[@]+"${files[@]}"}; do [[ "$f" == "$p" ]] && named=1; done
            [[ -n "$named" || "$(git cat-file -t "$commit:$p" 2> /dev/null)" == blob ]] ||
                refuse "the hooks path '$p' is neither a named file nor a file at $ref"
            csv+="${csv:+,}$p"
        done
        ;;
    check)
        ((${#words[@]} == 2)) || refuse "check needs one word: the since-ref"
        [[ "${words[1]}" != -* ]] || refuse "the since-ref '${words[1]}' starts with -"
        since="$(git rev-parse --verify --quiet "${words[1]}^{commit}" 2> /dev/null)" ||
            refuse "the since-ref '${words[1]}' is not a commit"
        ;;
    *) refuse "the verb '$verb' is not hooks or check" ;;
esac

# start_of <pid>: the start time of the process, empty when no process has the pid.
start_of() { LC_ALL=C TZ=UTC0 ps -o lstart= -p "$1" 2> /dev/null | tr -d ' '; }

base="${TMPDIR:-/tmp}"
base="${base%/}/dirigible-at-commit"
mkdir -p "$base" || refuse "cannot make $base"
# The sweep: the folder of a call whose script and command group do not live.
for f in "$base"/*/; do
    f="${f%/}"
    [[ -d "$f" ]] || continue
    pid="" st="" grp=""
    [[ -f "$f/pid" ]] && { read -r pid; read -r st; read -r grp; } < "$f/pid"
    if [[ "$pid" =~ ^[0-9]+$ ]]; then
        s="$(start_of "$pid")"
        [[ -n "$s" && "$s" == "$st" ]] && continue
        [[ "$grp" =~ ^[0-9]+$ ]] && kill -0 -- "-$grp" 2> /dev/null && continue
        rm -rf "$f"
    elif [[ -n "$(find "$f" -maxdepth 0 -mmin +60 2> /dev/null)" ]]; then
        rm -rf "$f"
    fi
done
git -C "$top" worktree prune > /dev/null 2>&1

call="$(mktemp -d "$base/call.XXXXXX")" || refuse "cannot make a call folder in $base"
self_start="$(start_of "$$")"
printf '%s\n%s\n' "$$" "$self_start" > "$call/pid.part" && mv -f "$call/pid.part" "$call/pid"
tree="$call/tree"
git -C "$top" worktree add --quiet --detach "$tree" "$commit" || { echo "at-commit: git worktree add failed" >&2; exit 1; }
for p in ${files[@]+"${files[@]}"}; do
    rm -rf "${tree:?}/$p"
    mkdir -p "$tree/$(dirname -- "$p")" && cp -p "$top/$p" "$tree/$p" || { echo "at-commit: cannot copy $p" >&2; exit 1; }
done
cd "$tree" || exit 1

# run_step <out> <command>...: runs the command through env -u in a group of its own and waits.
# <out> is a file for its stdout, or empty. The group is line 3 of the pid file. The fork runs with
# fd 2 on /dev/null, as scripts/with-lock.sh does, so a lost setpgid race prints nothing; fd 19
# holds the stderr of the caller.
run_step() {
    local out="$1" envs=() v s
    shift
    for v in "${unset_vars[@]}"; do envs+=(-u "$v"); done
    set -m
    if [[ -n "$out" ]]; then
        { env "${envs[@]}" "$@" > "$out" 2>&19 19>&- <&0 & } 19>&2 2> /dev/null
    else
        { env "${envs[@]}" "$@" 2>&19 19>&- <&0 & } 19>&2 2> /dev/null
    fi
    child=$!
    set +m
    printf '%s\n%s\n%s\n' "$$" "$self_start" "$child" > "$call/pid.part" && mv -f "$call/pid.part" "$call/pid"
    wait "$child"
    s=$?
    child=""
    return "$s"
}

status=0
case "$verb" in
    hooks)
        run_step "" scripts/with-lock.sh make test-hooks "HOOK_TESTS=$csv"
        status=$?
        ;;
    check)
        run_step "$call/check-changed.out" SINCE="$since" scripts/check-changed.sh
        status=$?
        cat "$call/check-changed.out"
        if ((status == 0)); then
            targets="$(sed -n 's/^targets: //p' "$call/check-changed.out" | head -n 1)"
            [[ -n "$targets" ]] || needs_shared_tree "scripts/check-changed.sh printed no targets line: run the check in the shared tree"
            for w in $targets; do
                case "$w" in
                    check-docs | check-fast | static | none | *=*) ;;
                    *) needs_shared_tree "the targets line has the target '$w', which needs the shared tree: run the check there" ;;
                esac
            done
            run_step "" SINCE="$since" scripts/with-lock.sh make check-changed "SINCE=$since"
            status=$?
        fi
        ;;
esac
if ((status == 75)); then
    echo "at-commit: exit 75: this call had a new tree, so with-lock.sh counts no rerun; after a second exit 75 of the same at-commit.sh command, run the step as a detached step (scripts/detach.sh)" >&2
fi
exit "$status"
