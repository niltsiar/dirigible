#!/bin/bash
# Print the change classes of the changed paths, the make targets that they need, and the risk.
# This script owns the path table and the risk floor (decision 0028). Docs name it, not the table.
# A change to a path of the shared guard list gives `risk: yes`, also a change of only comment lines, and keeps its class.
# In the git modes, the content of a change can also give the class: a change of only comment
# lines is class comments, and a Makefile change of only comment lines is class docs (comment_only).
# Usage: scripts/check-changed.sh               HEAD against the working tree and untracked files; the local targets
#        scripts/check-changed.sh <base>        also the commits since <base>; the targets before the push.
#          After a pass stamp S of <base> (check-stamp.sh read; its base can be an older commit of
#          <base>), it prints `stamp: delta <S>` first, and the targets of the paths changed since
#          S only; classes and risk stay those of <base>.
#          After a newer partial stamp P (run-checks.sh), it prints `stamp: partial <P>`, the targets
#          of the paths since P, and the word RERUN=<P>:fast:<names>+slow:<names> of the failed tests.
#          A partial line still needs the exact commit of <base>.
#          When each path since P is in Tests/ and short_check accepts them, check-fast, the suites of
#          those files (READERS), and their slow tests (PUSH_ONLY) replace check.
#          With class sources-risk (risk: yes) and no Sources/ or Tests/ path since P, it exits 1 with no targets line.
#          CHECK_PARTIAL=ignore: the targets with no partial stamp, and the word with each name.
#          CHECK_STAMP=ignore: no `stamp:` line, and the targets of each path since <base>. It still reads S, only to
#          drop a partial line that S superseded. A partial line that counts acts as CHECK_PARTIAL=ignore: the
#          sources-risk refusal holds, and the word keeps each name.
#        SINCE=<ref> scripts/check-changed.sh   the commits since <ref> and the working tree; the local
#          targets and the HOOK_TESTS word, for the group end of one agent. It reads and writes no stamp.
#          The lead records `git rev-parse HEAD` before it starts the agent. That commit is <ref>: the
#          parent of the first commit of the group. A <ref> that is the first commit drops its paths.
#          With a base too it exits 2. With no changed path it exits 1. Only git mode reads SINCE.
#        A bare run (no base, SINCE, or FILTER) with no changed path exits 3 with one stderr line and no
#          stdout when HEAD has commits past the merge base of origin/main: give SINCE=<merge base> or
#          BASE=<ref>. At or behind origin/main, or with no origin/main, it prints targets: none.
#          With a changed path and commits past origin/main, a bare run prints the targets of the
#          path and one stderr note: `check-changed: <n> commits past origin/main are not checked:
#          give SINCE=<merge base>`.
#        In the git modes, a file entry that left the floor= line since the fork point also exits 3 when a
#          split file of its name is not on the floor; the line names each such file.
#        scripts/check-changed.sh --paths [--push] <<<$'<path>\n<path>'   the paths from stdin only
#          With no path on stdin (also a closed stdin: detach.sh sets /dev/null) it exits 1 with one stderr line.
#        scripts/check-changed.sh --floor       print the risk floor paths only (no split file, not the
#          shared guard list)
#        scripts/check-changed.sh --wait-load <targets>   wait for a normal load and no test of another tree
#          (for a bench and a push check: no build or test of another tree); a bench at the cap exits 76
#        scripts/check-changed.sh --overlap <base>   information only, exit 0: name other work that changes a
#          Sources/ or Tests/ file of this branch: `overlap: <base>: <files>` for the commits of <base>
#          since the merge base, `overlap: worktree <branch>: <files>` for each other worktree (its
#          commits that HEAD and <base> lack, working tree, untracked files), `overlap: PR #<n>
#          (<branch>): <files>` for each open PR of gh
#          (--limit 200), or `overlap: none`. A gh that gives no answer in OVERLAP_GH_TIMEOUT seconds
#          (default 20) gives `overlap: gh: no answer`. It runs no git fetch and takes no git lock.
# The line `review: lead` or `review: panel (<reason>)` follows `risk:` in the --paths and base modes. It
# says whether the code gate is a lead review (deliver class table); review_line has the rules.
# `make check-changed [BASE=<base>]` runs the targets. It fails closed: a git error exits nonzero.
# With FILTER (test names, for the tdd loop of a slice), the local target test becomes
# test-filter, and the local target check becomes check-fast test-filter test-app (or static
# test-filter test-app, below). FILTER before the push exits 1: the push runs the full targets.
# A base run whose targets have check or check-fast prints the line `hooks: <command>` after `review:`:
# the hooks pass that the push check needs first. With BASE in the environment (the push check), the
# script runs scripts/test-hooks.sh --stamped; with no stamp of this tree it exits 1 at once, with no
# targets line and the command on stderr, and with a stamp it adds the word DIRIGIBLE_HOOKS_DATE=<date>
# to the targets (the date of the key; test-hooks.sh reads it, also after midnight). It asks for the
# stamp of today, then of the day before, so a pass from before midnight serves a push check that
# took the lock after it; the refusal names both dates. So a push check whose pass is missing stops
# after its lock wait, before any target.
# A local git run with no FILTER whose targets have test or check prints the three lines and exits 1:
# the full suite runs only in the push check. A local git run with FILTER whose targets have no
# test-filter prints the three lines and exits 1: it would run no test. A local git run (SINCE too)
# prints a fourth line `filter: <names>` when a changed Sources/ Swift path has tests: the suites that
# the test files of its stem declare or extend, with no suite whose tests each have a gate of any
# kind (default_filter; the gate forms are in swift-suites.sh). The refusal with no FILTER names
# them. A FILTER covers a name when one FILTER name is a substring of it; a FILTER that leaves out a
# name exits 3 with the full FILTER in the reason, so with-lock.sh exits before the build lock.
# With no changed path, FILTER gives the target test-filter and one stderr note. The mode --paths
# keeps the targets (a probe of the table).
# A git or --paths run that would exit 0 exits 3 when the tree of this script lacks a floor path. A
# direct call prints the class and risk lines first; a caller that captures the output (make, the
# land, the governance check) shows only the reason on stderr.
# A docs path gets check-docs.
# A changed path outside Sources/ and Tests/ that a code line of Tests/ names as a whole
# string-literal path (reader_scan) adds the suites of that test file in the word
# READERS=<a>,<b>, joined with commas as PUSH_RUN is; the test-filter recipe of the Makefile splits it
# and appends it to FILTER. The word comes after the FILTER rewrite, so a FILTER run keeps the reader
# suites, and a target test or check, which runs each suite, gets no word. A reader file with no suite
# adds test. test and test-filter skip AppBundleTests and DiskImageTests (skip_suites), so a reader
# suite AppBundleTests adds test-app (not beside check), and DiskImageTests adds test-dmg. A changed
# Support/Resources/<name>.lproj/<table>.strings adds each Tests file with a code line that names
# withStrings(, L10n.allCases, or AppLanguage.allCases, a changed key literal, or the L10n case of a changed key.
# A local run with check-fast (the form of check with FILTER too) adds the word HOOK_TESTS=<tests>:
# the tests of the changed paths from Makefile HOOK_TESTS, joined with commas, so make gets one
# word and scripts/test-hooks.sh splits it. A path of class tooling, bundle, or build needs a test:
# the entry itself, <name>.test.sh for <name>.sh or <name>.py, the guardrails test for
# .claude/hooks/*, .claude/settings.json, and .githooks/*, scripts/land.test.sh for
# .githooks/pre-push, each entry whose Runs list names the changed path, and each entry with no Runs
# list whose text names the basename of the changed path. The Runs list of an entry is the words of
# each `# Runs: <path>...` line in its header comment block (the lines before its first line that is
# not a comment): list each repo file that the test and the code that it tests run or read. A tooling or
# build path with no test gives the word DIRIGIBLE_HOOKS_ALL=1 in place of HOOK_TESTS:
# scripts/test-hooks.sh runs the whole list only with that word (or the switches of the push check
# and of a person). So do tests that are every entry of the list. A bundle path with no test, and a
# path of any other class (comments too), needs none. The check-docs gate runs scripts/check-docs.sh
# with no test, so scripts/check-docs.sh and scripts/check-docs-code.sh need only
# scripts/check-docs.test.sh, and the files that check-docs.sh calls (scripts/check-docs-drift.py,
# scripts/workflow-words.sh, and scripts/guide-html.swift) need it beside their own tests. When no
# path needs a hook test, check-fast becomes static: the gates of STATIC_GATES in the Makefile, with
# no hook test.
# The push never adds either word. SINCE is local, so it adds them.
set -euo pipefail
source "$(dirname "$0")/swift-suites.sh"

# The risk floor. A change to one of these paths prints `risk: yes`, unless the change is
# comment-only. A path that ends in / is a folder. A file <name>.swift also covers each split file
# <name>+<part>.swift in any folder of Sources/, so the list names no split file of a file that it
# holds. The last step of the script tests that each path exists in the tree of this script.
floor="Sources/DirigibleAudio/ Sources/DirigibleCore/SessionReader.swift Sources/DirigibleCore/SessionWriter.swift Sources/DirigibleCore/SessionXML.swift Sources/DirigibleCore/PackageLock.swift Sources/DirigibleCore/TranscriptStore.swift Sources/DirigibleCore/UnusedFiles.swift Sources/DirigibleCore/Backup.swift Sources/DirigibleCore/Session+Origin.swift Sources/DirigibleAudio/Import/PackageEditCore.swift Sources/DirigibleMCP/PruneWork.swift"
# Read before a cd: a relative $0 does not hold after it.
own_root="$(cd "$(dirname "$0")/.." && pwd)"
# The shared guard list: the guards that each session shares (the build lock script, its word
# lists, the hooks). A change to one gives `risk: yes`. A path that ends in / is a folder.
shared_guards="scripts/with-lock.sh scripts/lock-words.sh .claude/hooks/"
# The close and quit files of the Safety section that the floor does not hold: a change to one gets a
# panel review. check-changed.test.sh fails when git does not track one.
safety_paths="Sources/DirigibleApp/SessionWindow+Close.swift Sources/DirigibleApp/SessionWindow+Delegate.swift Sources/DirigibleApp/AppDelegate+Quit.swift Sources/DirigibleApp/AppDelegate.swift"

class_of() {
    local f stem
    for f in $floor; do
        case "$1" in "$f"*) [[ "$f" == */ || "$1" == "$f" ]] && { echo sources-risk; return; } ;; esac
        stem="${f##*/}"
        [[ -n "$stem" && "$1" == Sources/*/"${stem%.swift}"+*.swift ]] && { echo sources-risk; return; }
    done
    case "$1" in
        Makefile | Support/* | scripts/bundle.sh | scripts/sign-app.sh | scripts/guide-html.swift | scripts/dmg.sh | scripts/test-dmg.sh | scripts/icon.sh | \
            Tests/DirigibleTests/AppBundleTests.swift | Tests/DirigibleTests/DiskImageTests.swift) echo bundle ;;
        scripts/* | .claude/hooks/* | .claude/skills/*/scripts/* | .claude/workflows/* | .claude/settings.json | .githooks/* | .sourcekit-lsp/*) echo tooling ;;
        docs/* | README.md | AGENTS.md | CLAUDE.md | CODING_STANDARDS.md | REVIEW.md | .claude/skills/*.md | .claude/agents/*) echo docs ;;
        Tests/*) echo tests ;;
        Sources/*) echo sources ;;
        *) echo build ;;
    esac
}

# The Swift text with no blank line and no // line. A line with /* or */ stays: a block comment
# can end in a // line.
swift_code() { awk '{ t = $0; sub(/^[ \t]+/, "", t) } t == "" { next } t ~ /^\/\// && t !~ /\/\*|\*\// { next } { print }'; }

# The Makefile text with no blank line and no comment line that make skips: a line that starts
# with # after spaces (a tab makes a recipe line), with no $ and no \ at the end. A line after a
# line that ends in \ stays.
make_code() { awk '{ c = prev; prev = /\\$/ } !c && /^ *$/ { next } !c && /^ *#/ && !/\$/ && !/\\$/ { next } { print }'; }

# A change of only comment lines: the text at $from and the file on disk are equal after the
# filter of the file. A new, deleted, or untracked file is not. A file with a line that matches
# the guard keeps its path class.
comment_only() {
    local old filter guard
    [[ -n "$from" && -f "$1" ]] || return 1
    case "$1" in
        # ponytail: a // line in a multi-line string is text, so a file with """ keeps its path class.
        Sources/*.swift | Tests/*.swift) filter=swift_code guard='"""' ;;
        # A # line in a define body is value text.
        Makefile) filter=make_code guard='(^|[[:space:]])define([[:space:]]|$)' ;;
        *) return 1 ;;
    esac
    old="$(git show "$from:$1" 2>/dev/null)" || return 1
    ! grep -qE "$guard" <<<"$old" && ! grep -qE "$guard" "$1" || return 1
    [[ "$($filter <<<"$old")" == "$($filter <"$1")" ]]
}

# The targets of a class: the local column (push=0) or the before-the-push column (push=1).
targets_of() {
    case "$1:$push" in
        docs:*) echo check-docs ;;
        comments:* | tooling:*) echo check-fast ;;
        tests:0 | sources:0 | sources-risk:0) echo test ;;
        bundle:0 | build:0) echo check ;;
        tests:1 | sources:1 | sources-risk:1 | build:1) echo check ;;
        bundle:1) echo check test-dmg ;;
    esac
}

# A build or a test in another worktree makes timing tests fail (DLV-157). Before a target other
# than check-docs, check-fast, and static, wait until the 1-minute load is under CHECK_LOAD_MAX
# (default: the core count) and no swiftpm-testing-helper of another tree runs (its command line does not
# hold <root>/.build/). A bench (the target bench) and a push check (BASE in the environment: make
# check-changed BASE=<ref> and land.sh export it) also wait for a toolchain swift-build or
# swift-test, and for a test-hooks.sh, of another tree. The tree of a process is the git top level
# of its cwd, or the cwd when that is no git tree; a test-hooks.sh runs in a clone of its own, so
# its tree is the tree of the cwd of its parent (make). A slice check keeps the first rule only, so
# its lock wait, load wait, and tests fit in one 600 s Bash call. Read all each 10 s. After
# CHECK_LOAD_WAIT seconds (default 300, so the wait and the tests of a slice fit in one 600 s Bash
# call), run the tests anyway. The lines go to stderr. A bench at the cap gets no timed run (a
# timing under load has no verdict): it prints the stop text on stdout and returns 76.
# cwd_tree <pid>: the tree of the cwd of a process; nothing when the process or its folder is gone.
cwd_tree() {
    local cwd
    cwd="$(lsof -a -p "$1" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p' | head -n 1)"
    [[ -d "$cwd" ]] || return 0
    git -C "$cwd" rev-parse --show-toplevel 2>/dev/null || echo "$cwd"
}
# other_tree_process <root> <pgrep lines>: print "pid <pid>: <command>" (with " in <tree>" for a
# build or a hook run) for the first process that is not of the tree <root>.
other_tree_process() {
    local root="$1" line pid cmd word second tree
    while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        pid="${line%% *}" cmd="${line#* }" word="${cmd%% *}" second="${cmd#* }" second="${second%% *}"
        if [[ "$cmd" == *"/swiftpm-testing-helper "* ]]; then
            [[ "$cmd" == *"$root/.build/"* ]] || { echo "pid ${line/ /: }"; return 0; }
        elif [[ "$word" == */swift-build || "$word" == */swift-test ]]; then
            tree="$(cwd_tree "$pid")"
        elif [[ "$word" == *test-hooks.sh || ("$word" == */bash && "$second" == *test-hooks.sh) ]]; then
            tree="$(cwd_tree "$(ps -o ppid= -p "$pid" | tr -d ' ')")"
        else
            continue
        fi
        [[ -z "$tree" || "$tree" == "$root" ]] || { echo "pid ${line/ /: } in $tree"; return 0; }
    done <<<"$2"
    return 1
}
wait_load() {
    local rest=" " t max load other why stop root waited=0 limit="${CHECK_LOAD_WAIT:-300}" pattern='/swiftpm-testing-helper '
    for t in "$@"; do [[ $t == *=* ]] || rest+="$t "; done
    for t in check-docs check-fast static none; do rest="${rest// $t / }"; done
    [[ -n "${rest// /}" ]] || return 0
    max="${CHECK_LOAD_MAX:-$(sysctl -n hw.ncpu)}"
    root="$(git rev-parse --show-toplevel)"
    if [[ "$rest" == *" bench "* || -n "${BASE:-}" ]]; then pattern+='|/swift-(build|test)( |$)|test-hooks\.sh( |$)'; fi
    while :; do
        load="$(sysctl -n vm.loadavg | awk '{ print $2 }')"
        # pgrep exits 1 with no match, and other_tree_process prints nothing then.
        other="$(other_tree_process "$root" "$(pgrep -lf "$pattern" || true)" || true)"
        if [[ -n "$other" ]]; then
            # The command line names the tree of the helper, so a stale helper can be stopped.
            why="a test of another tree runs ($other)" stop="a test of another tree runs after $waited s ($other)"
        elif awk -v l="$load" -v m="$max" 'BEGIN { exit !(l < m) }'; then
            echo "check-changed: load $load, under $max: run the tests" >&2
            return 0
        else
            why="load $load, not under $max (CHECK_LOAD_MAX)" stop="load $load after $waited s, not under $max"
        fi
        if ((waited >= limit)); then
            if [[ "$rest" == *" bench "* ]]; then
                echo "check-changed: $stop: no timed run" >&2
                echo "$stop"
                return 76
            fi
            echo "check-changed: $stop: run the tests" >&2
            return 0
        fi
        echo "check-changed: $why: wait 10 s, up to $limit s (CHECK_LOAD_WAIT)" >&2
        sleep 10
        waited=$((waited + 10))
    done
}

# hook_list: the tests of Makefile HOOK_TESTS, one for each line.
hook_list() {
    awk '/^HOOK_TESTS *=/ { on = 1 } on { print; if (!/\\$/) exit }' "$(dirname "$0")/../Makefile" | sed 's/^HOOK_TESTS *=//; s/\\$//' | tr -s ' \t' '\n' | grep . || true
}

# nested_runs <root> <list>: one line "<listed test> <unlisted test>" for each call
# bash "<path>/<file>.test.sh" in a listed test whose <file> is a test of scripts/ or .claude/ that
# the list does not name (a test with no Makefile line of its own, run by a listed one). Whatever the
# path word is, the match takes the file name after its last slash: the word can hold quotes, as in
# $(dirname "$0"), and a variable, as in $here.
nested_runs() {
    local root="$1" list="$2" unlisted t n u
    unlisted="$(cd "$root" && { find scripts .claude -name '*.test.sh' -type f 2>/dev/null || true; } | { grep -vxFf <(echo "$list") || true; })"
    [[ -n "$unlisted" ]] || return 0
    for t in $list; do
        while IFS= read -r n; do
            for u in $unlisted; do
                if [[ "${u##*/}" == "$n" ]]; then echo "$t $u"; fi
            done
        done < <(cd "$root" && { grep -sF 'bash "' "$t" || true; } | { grep -oE '/[A-Za-z0-9_.-]+\.test\.sh"' || true; } | sed 's|^/||; s|"$||')
    done
}

# runs_words <file>: the Runs list of a hook test, one word for each line (see the usage block).
runs_words() {
    awk '!/^#/ { exit } sub(/^# Runs: /, "") { print }' "$1" 2> /dev/null | tr -s ' \t' '\n' | grep . || true
}

# hook_tests <paths>: the hook tests that the changed paths need, in the order of HOOK_TESTS and
# joined with commas. A test whose Runs list names a changed path is needed, and so is a test with no
# Runs list that names the basename of a changed path, and each listed test that runs, with
# bash "<path>/<file>.test.sh", an unlisted test that names it. It prints
# "all" when a path of class tooling or build has no test, and nothing when no path needs a hook test.
hook_tests() {
    local root list readers runs="" w nested p c t base hits all=" " out="" runner inner
    root="$(cd "$(dirname "$0")/.." && pwd)"
    list="$(hook_list)"
    # scripts/check-docs.test.sh names the files of its fixtures, so no basename match reads it; the
    # case below names the paths that it tests.
    readers=""
    for t in $(grep -vxF scripts/check-docs.test.sh <<<"$list" || true); do
        w="$(runs_words "$root/$t")"
        if [[ -n "$w" ]]; then runs+="$(sed "s|^|$t |" <<<"$w")"$'\n'; else readers+="$t "; fi
    done
    nested="$(nested_runs "$root" "$list")"
    while IFS= read -r p; do
        [[ -n "$p" ]] || continue
        if comment_only "$p"; then c=comments; else c="$(class_of "$p")"; fi
        [[ $c == tooling || $c == bundle || $c == build ]] || continue
        # scripts/check-docs.test.sh tests check-docs.sh and the scripts that it calls.
        case "$p" in
            scripts/check-docs.sh | scripts/check-docs-code.sh) all+="scripts/check-docs.test.sh "; continue ;;
            scripts/check-docs-drift.py | scripts/workflow-words.sh | scripts/guide-html.swift) all+="scripts/check-docs.test.sh " ;;
        esac
        hits=" "
        grep -qxF -- "$p" <<<"$list" && hits+="$p "
        case "$p" in *.sh | *.py) t="${p%.*}.test.sh"; grep -qxF -- "$t" <<<"$list" && hits+="$t " ;; esac
        case "$p" in .claude/hooks/* | .claude/settings.json | .githooks/*) hits+=".claude/hooks/git-guardrails.test.sh " ;; esac
        [[ $p == .githooks/pre-push ]] && hits+="scripts/land.test.sh "
        base="${p##*/}"
        while read -r t w; do [[ "$w" == "$p" ]] && hits+="$t "; done <<<"$runs"
        # A basename that no test names is no failure: grep exits 1 with no match. With no reader, grep
        # reads stdin, which is the rest of the path list, so stdin is /dev/null.
        while IFS= read -r t; do hits+="$t "; done < <(cd "$root" && grep -lsF -- "$base" $readers < /dev/null || true)
        while read -r runner inner; do
            [[ -n "$runner" ]] || continue
            grep -qsF -- "$base" "$root/$inner" && hits+="$runner "
        done <<<"$nested"
        if [[ "$hits" == " " ]]; then
            [[ $c == bundle ]] || { echo all; return 0; }
            continue
        fi
        all+="${hits# } "
    done <<<"$1"
    for t in $list; do [[ "$all" == *" $t "* ]] && out+=",$t"; done
    echo "${out#,}"
}

# The Sources/ and Tests/ paths of stdin, sorted and unique; the shared names of two such files.
ov_keep() { { grep -E '^(Sources|Tests)/' || true; } | sort -u; }
ov_shared() { comm -12 "$1" "$2" | paste -sd, - | sed 's/,/, /g'; }

# overlap <base>: see the usage block. Every read is local, except gh, which has a time limit. The
# result is information, so a failed read gives a line and never a failure.
overlap() {
    local base="${1:-}" timeout="${OVERLAP_GH_TIMEOUT:-20}" top cur mb shared line wt_path wt_name wt_head
    local gh_pid="" waited=0 notes="" lines="" wt_mb rec
    if (($# != 1)) || [[ -z "$base" ]]; then
        echo "usage: scripts/check-changed.sh --overlap <base> (information only; OVERLAP_GH_TIMEOUT seconds for gh)" >&2
        exit 2
    fi
    if [[ ! "$timeout" =~ ^[0-9]+$ ]]; then
        echo "check-changed: OVERLAP_GH_TIMEOUT=$timeout is not a whole number of seconds" >&2
        exit 2
    fi
    timeout=$((10#$timeout))
    cd "$(git rev-parse --show-toplevel)"
    top="$(pwd -P)"
    ovtmp="$(mktemp -d)"
    trap 'rm -rf "$ovtmp"' EXIT
    mb="$(git merge-base "$base" HEAD 2> /dev/null)" || mb=""
    if [[ -z "$mb" ]]; then
        echo "overlap: base $base not read"
        return 0
    fi
    { git diff --name-only --no-renames "$mb"; git ls-files --others --exclude-standard; } | ov_keep > "$ovtmp/mine"
    cur="$(git branch --show-current)"
    if command -v gh > /dev/null; then
        gh pr list --state open --limit 200 --json number,headRefName,files --jq '.[] | [.number, .headRefName] + [.files[].path] | @tsv' \
            > "$ovtmp/prs" 2> "$ovtmp/gh.err" < /dev/null &
        gh_pid=$!
    fi

    git diff --name-only --no-renames "$mb" "$base" | ov_keep > "$ovtmp/other"
    shared="$(ov_shared "$ovtmp/mine" "$ovtmp/other")"
    [[ -z "$shared" ]] || lines+="overlap: $base: $shared"$'\n'

    # One record for each worktree in the porcelain list; a blank line ends it.
    wt_path="" wt_name="" wt_head=""
    while IFS= read -r line; do
        case "$line" in
            "worktree "*) wt_path="${line#worktree }" ;;
            "HEAD "*) wt_head="${line#HEAD }" ;;
            "branch "*) wt_name="${line#branch refs/heads/}" ;;
            "")
                if [[ -n "$wt_path" && -n "$wt_head" && -d "$wt_path" && "$(cd "$wt_path" && pwd -P)" != "$top" ]]; then
                    [[ -n "$wt_name" ]] || wt_name="$(git rev-parse --short "$wt_head")"
                    wt_mb="$(git merge-base "$base" "$wt_head" 2> /dev/null)" || wt_mb=""
                    if [[ -n "$wt_mb" ]]; then
                        {
                            git log --format= --name-only --no-renames "$wt_head" ^HEAD ^"$base"
                            git --no-optional-locks -C "$wt_path" diff --name-only --no-renames HEAD
                            git --no-optional-locks -C "$wt_path" ls-files --others --exclude-standard
                        } 2> /dev/null | ov_keep > "$ovtmp/other" || true
                        shared="$(ov_shared "$ovtmp/mine" "$ovtmp/other")"
                        [[ -z "$shared" ]] || lines+="overlap: worktree $wt_name: $shared"$'\n'
                    fi
                fi
                wt_path="" wt_name="" wt_head=""
                ;;
        esac
    done < <(git worktree list --porcelain; echo)

    if [[ -z "$gh_pid" ]]; then
        notes+="overlap: open PRs not read (gh not found)"$'\n'
    else
        while kill -0 "$gh_pid" 2> /dev/null && ((waited < timeout * 10)); do
            sleep 0.1
            waited=$((waited + 1))
        done
        if kill -0 "$gh_pid" 2> /dev/null; then
            kill "$gh_pid" 2> /dev/null || true
            wait "$gh_pid" 2> /dev/null || true
            notes+="overlap: gh: no answer"$'\n'
        elif ! wait "$gh_pid"; then
            notes+="overlap: open PRs not read ($(head -n 1 "$ovtmp/gh.err"))"$'\n'
        else
            while IFS=$'\t' read -r -a rec; do
                [[ "${rec[1]:-}" != "$cur" ]] || continue
                printf '%s\n' "${rec[@]:2}" | ov_keep > "$ovtmp/other"
                shared="$(ov_shared "$ovtmp/mine" "$ovtmp/other")"
                [[ -z "$shared" ]] || lines+="overlap: PR #${rec[0]} (${rec[1]}): $shared"$'\n'
            done < "$ovtmp/prs"
        fi
    fi
    printf '%s' "${lines:-overlap: none$'\n'}" "$notes"
}

push=0 mode=git base="" from="" fork=""
case "${1:-}" in
    --floor) printf '%s\n' $floor; exit 0 ;;
    --wait-load) shift; wait_load "$@"; exit 0 ;;
    --overlap) shift; overlap "$@"; exit 0 ;;
    --paths)
        mode=stdin
        [[ "${2:-}" == --push ]] && push=1
        if (($# > push + 1)); then
            echo "usage: scripts/check-changed.sh --paths [--push] <<<\$'<path>\\n<path>' (the paths come from stdin)" >&2
            exit 2
        fi
        ;;
    "") ;;
    *) base="$1" push=1 ;;
esac

since_ref=""
[[ $mode == git ]] && since_ref="${SINCE:-}"
if [[ -n "$since_ref" && -n "$base" ]]; then
    echo "check-changed: SINCE=$since_ref and the base $base cannot both be set: SINCE is the local mode, a base is the push form" >&2
    exit 2
fi

if [[ -n "${FILTER:-}" && $push == 1 ]]; then
    echo "check-changed: FILTER is for the tdd loop of a slice; the push check runs with no FILTER" >&2
    exit 1
fi

if [[ $mode == stdin ]]; then
    paths="$(cat)"
else
    cd "$(git rev-parse --show-toplevel)"
    # --no-renames lists the old path of a move too, so a moved floor file stays risk: yes.
    committed=""
    [[ -n "$base" ]] && committed="$(git diff --name-only --no-renames "$base...HEAD")"
    [[ -n "$since_ref" ]] && committed="$(git diff --name-only --no-renames "$since_ref...HEAD")"
    worktree="$(git diff --name-only --no-renames HEAD)"
    untracked="$(git ls-files --others --exclude-standard)"
    paths="$committed"$'\n'"$worktree"$'\n'"$untracked"
    # The old side of the content check: the fork point of the branch, or HEAD.
    from=HEAD
    [[ -n "$base" ]] && from="$(git merge-base "$base" HEAD)"
    [[ -n "$since_ref" ]] && from="$(git merge-base "$since_ref" HEAD)"
    # A stamp changes $from below; the last step reads the old floor list here.
    fork="$from"
fi
paths="$(grep -v '^$' <<<"$paths" | sort -u || true)"
if [[ -z "$paths" && ( $mode == stdin || $push == 1 || -n "$since_ref" ) ]]; then
    if [[ $mode == stdin ]]; then
        echo "check-changed: no path on stdin: --paths reads its paths from stdin" >&2
    elif [[ -n "$since_ref" ]]; then
        echo "check-changed: no changed paths since $since_ref" >&2
    else
        echo "check-changed: no changed paths against $base" >&2
    fi
    exit 1
fi
# A bare git run (no base, SINCE, or FILTER) whose HEAD has commits past the merge base with
# origin/main checks none of those commits. With no changed path it would report targets: none, so
# it exits 3 (with-lock.sh passes status 3 through at once). With a changed path it prints one stderr
# note. A missing ref, or no common commit, goes on as before.
if [[ $mode == git && $push == 0 && -z "${FILTER:-}" && -z "$since_ref" ]]; then
    origin="$(git rev-parse --verify -q 'origin/main^{commit}' 2>/dev/null || true)"
    merge_base="" count=0
    [[ -z "$origin" ]] || merge_base="$(git merge-base "$origin" HEAD 2>/dev/null || true)"
    [[ -z "$merge_base" ]] || count="$(git rev-list --count "$origin..HEAD" 2>/dev/null || echo 0)"
    if ((count > 0)); then
        if [[ -z "$paths" ]]; then
            echo "check-changed: no changed path, and HEAD has commits past the merge base $merge_base of origin/main (count: $count): give SINCE=$merge_base or BASE=<ref>" >&2
            exit 3
        fi
        echo "check-changed: $count commits past origin/main are not checked: give SINCE=$merge_base" >&2
    fi
fi

# classify <paths>: sets found (the classes) and kept (the paths that keep their path class; the
# push rule for test-slow-push reads only them). comment_only reads the old side at $from.
classify() {
    local p c
    found=" " kept=""
    while IFS= read -r p; do
        [[ -n "$p" ]] || continue
        if comment_only "$p"; then
            c=comments
            [[ $p == Makefile ]] && c=docs
        else
            c="$(class_of "$p")" kept+="$p"$'\n'
        fi
        [[ "$found" == *" $c "* ]] || found+="$c "
    done <<<"$1"
}
classify "$paths"

# default_filter: the default FILTER names of the changed Sources/ Swift paths that keep their class.
# The stem is the file name with no .swift and no +<part>. The prefix is the longest run of whole
# CamelCase words at the start of the stem that starts the stem of a Swift file under Tests/. The
# names are the suites that those test files declare or extend (the parser of swift-suites.sh, with
# no suite whose tests each have a gate of any kind), less each name that a test target name (a folder
# under Tests/) holds: swift test --filter matches <target>.<suite>/<test>, so such a name runs the
# whole target. A name that holds a name of skip_suites drops too: test-filter.sh skips its tests.
default_filter() {
    local tests p stem k pre matched types="" suites t d names=""
    local -a words files
    [[ -d Tests ]] || return 0
    tests="$(find Tests -type f -name '*.swift' | sort)"
    while IFS= read -r p; do
        case "$p" in Sources/*.swift) ;; *) continue ;; esac
        stem="${p##*/}"
        stem="${stem%.swift}"
        stem="${stem%%+*}"
        read -r -a words <<<"$(sed -E 's/([a-z0-9])([A-Z])/\1 \2/g' <<<"$stem")"
        matched=""
        for ((k = ${#words[@]}; k >= 1; k--)); do
            pre="$(printf '%s' "${words[@]:0:k}")"
            matched="$(awk -v pre="$pre" '{ s = $0; sub(/.*\//, "", s); sub(/\.swift$/, "", s); sub(/\+.*/, "", s) } index(s, pre) == 1' <<<"$tests")"
            [[ -z $matched ]] || break
        done
        [[ -n $matched ]] || continue
        files=()
        while IFS= read -r t; do files+=("$t"); done <<<"$matched"
        types+="$(awk "$decl_awk $file_awk" "${files[@]}" | sed 's/^[DE] //')"$'\n'
    done <<<"$kept"
    [[ -n "${types//$'\n'/}" ]] || return 0
    suites="$(find Tests -type f -name '*.swift' -exec awk -v gated=skip "$decl_awk $suite_awk" {} + | sort -u)"
    while IFS= read -r t; do
        [[ -n $t ]] && grep -qxF -- "$t" <<<"$suites" || continue
        for d in $skip_suites; do
            [[ "$t" != *"$d"* ]] || continue 2
        done
        for d in Tests/*/; do
            d="${d%/}"
            [[ "${d#Tests/}" != *"$t"* ]] || continue 2
        done
        names+=" $t"
    done < <(sort -u <<<"$types")
    echo "${names# }"
}
default=""
[[ $mode != git || $push == 1 ]] || default="$(default_filter)"

classes="" risk=no
for c in docs comments tooling tests sources sources-risk bundle build; do
    [[ "$found" == *" $c "* ]] || continue
    classes+=" $c"
    [[ $c == sources-risk ]] && risk=yes
done
while IFS= read -r p; do
    for f in $shared_guards; do
        case "$p" in "$f"*) [[ "$f" == */ || "$p" == "$f" ]] && risk=yes ;; esac
    done
done <<<"$paths"

# review_line: `lead` or `panel (<reason>)`, with the first failed rule: risk, classes, workflow doc,
# safety, paths, binary, lines. A lead review needs risk: no, only the classes docs, comments, tests, and
# sources, no workflow doc, none of the four close and quit paths of the Safety section that the risk
# floor does not hold, 6 paths or fewer, and, with a base, no binary file and 200 changed lines or fewer
# (added plus deleted, from the merge base to the working tree, and the untracked files).
review_line() {
    local c p a d f n total=0 binary=no
    [[ $risk == no ]] || { echo "panel (risk)"; return; }
    for c in $classes; do
        case "$c" in docs | comments | tests | sources) ;; *) echo "panel (classes)"; return ;; esac
    done
    while IFS= read -r p; do
        case "$p" in
            AGENTS.md | CLAUDE.md | CODING_STANDARDS.md | .claude/skills/*.md | .claude/agents/* | docs/workflow/*) echo "panel (workflow doc)"; return ;;
        esac
    done <<<"$paths"
    while IFS= read -r p; do
        [[ " $safety_paths " != *" $p "* ]] || { echo "panel (safety)"; return; }
    done <<<"$paths"
    (($(grep -c . <<<"$paths" || true) <= 6)) || { echo "panel (paths)"; return; }
    if [[ -n "$from" ]]; then
        while IFS=$'\t' read -r a d f; do
            [[ -n "$f" ]] || continue
            if [[ "$a" == - ]]; then binary=yes; else total=$((total + a + d)); fi
        done < <(git diff --numstat --no-renames "$from")
        while IFS= read -r f; do
            [[ -n "$f" ]] || continue
            # git diff --no-index exits 1 when the files differ.
            n="$(git diff --no-index --numstat /dev/null "$f")" || [[ $? -eq 1 ]]
            read -r a d _ <<<"$n"
            if [[ "${a:-0}" == - ]]; then binary=yes; else total=$((total + ${a:-0} + ${d:-0})); fi
        done <<<"$untracked"
        [[ $binary == no ]] || { echo "panel (binary)"; return; }
        ((total <= 200)) || { echo "panel (lines)"; return; }
    fi
    echo lead
}
review=""
if [[ $mode == stdin || -n "$base" ]]; then review="$(review_line)"; fi

# The newest pass stamp S of this base, and the partial stamp line that run-checks.sh appends
# after a check whose only red targets were tests: '<P> <base commit> failed fast:<names>
# slow:<names>'. This script is its only reader. It takes the last line of this base whose P is
# HEAD or an ancestor of HEAD, and descends from S and is not S (or with no S).
pass="" partial="" delta=""
if [[ -n "$base" ]]; then
    stamp="$("$(dirname "$0")/check-stamp.sh" read "$base")" && pass="${stamp%% *}"
    base_commit="$(git rev-parse --verify "$base^{commit}")"
    partial_file="$(git rev-parse --path-format=absolute --git-common-dir)/dirigible-check-partial"
    [[ ! -s "$partial_file" ]] || while read -r p p_base _ p_fast p_slow; do
        [[ $p_base == "$base_commit" && $p != "$pass" ]] || continue
        git merge-base --is-ancestor "$p" HEAD 2>/dev/null || continue
        [[ -z $pass ]] || git merge-base --is-ancestor "$pass" "$p" || continue
        partial="$p" rerun_fast="${p_fast#fast:}" rerun_slow="${p_slow#slow:}"
        break
    done < <(tail -r "$partial_file")
fi
# With class sources-risk (risk: yes), a test that failed and passes with no change of Sources/ or Tests/ is a flake of
# a risk branch: refuse the rerun, also with CHECK_PARTIAL=ignore or CHECK_STAMP=ignore. A shared guard gives risk: yes only.
if [[ -n $partial ]]; then
    since="$(git diff --name-only --no-renames "$partial")"$'\n'"$untracked"
    if [[ "$found" == *" sources-risk "* ]] && ! grep -qE '^(Sources|Tests)/' <<<"$since"; then
        echo "check-changed: the tests ${rerun_fast//,/ } ${rerun_slow//,/ } failed in the check of $partial, and no Sources/ or Tests/ path changed since then on this sources-risk (risk: yes) branch: fix the test first (.claude/skills/tdd/references/flake-triage.md)" >&2
        exit 1
    fi
fi

# The delta: after a partial stamp P, only the paths changed since P (the working tree too) pick
# the targets, with the content against P; with CHECK_PARTIAL=ignore, or with no P, the paths
# changed since the pass stamp S; with CHECK_STAMP=ignore, each path since the base and no stamp line.
scan_paths="$paths"
if [[ -n $partial && "${CHECK_PARTIAL:-}" != ignore && "${CHECK_STAMP:-}" != ignore ]]; then
    from="$partial" delta=partial
    echo "stamp: partial $from"
    scan_paths="$since"
    classify "$scan_paths"
elif [[ -n $pass && "${CHECK_STAMP:-}" != ignore ]]; then
    from="$pass"
    echo "stamp: delta $from"
    scan_paths="$(git diff --name-only --no-renames "$from")"$'\n'"$untracked"
    classify "$scan_paths"
fi
wanted=" "
for c in $found; do
    for t in $(targets_of "$c"); do wanted+="$t "; done
done

# strings_readers <paths>: the Tests files that read a changed strings table
# (Support/Resources/<name>.lproj/<table>.strings), one for each line; the header has the match rule. A
# comment line (//, /*, or *) never matches. The changed keys are the keys that the diff of the table adds
# or removes, between $from (HEAD when it is empty) and the working tree.
strings_readers() {
    local tables keys cases k args
    tables="$(grep -E '^Support/Resources/[^/]+\.lproj/[^/]+\.strings$' <<<"$1" || true)"
    [[ -n $tables ]] || return 0
    keys="$({ while IFS= read -r k; do git diff -U0 "${from:-HEAD}" -- "$k" 2> /dev/null || true; done <<<"$tables"; } |
        sed -nE 's/^[-+]"([^"]+)"[[:space:]]*=.*/\1/p' | sort -u || true)"
    cases=""
    [[ -z $keys ]] || cases="$(KEYS="$keys" awk '
        BEGIN { n = split(ENVIRON["KEYS"], a, "\n"); for (i = 1; i <= n; i++) want[a[i]] = 1 }
        /^[ \t]*case [A-Za-z0-9_]+ *= *"/ { split($0, p, "\""); if (p[2] in want) { w = $2; sub(/=.*/, "", w); print w } }
        ' Sources/DirigibleApp/L10n.swift 2> /dev/null || true)"
    {
        grep -rE -e 'withStrings\(|L10n\.allCases|AppLanguage\.allCases' Tests || true
        if [[ -n $keys ]]; then
            args=()
            while IFS= read -r k; do args+=(-e "\"$k\""); done <<<"$keys"
            grep -rF "${args[@]}" Tests || true
        fi
        if [[ -n $cases ]]; then
            args=()
            while IFS= read -r k; do args+=(-e "$k"); done <<<"$cases"
            grep -rwF "${args[@]}" Tests || true
        fi
    } | awk '{ i = index($0, ":"); if (substr($0, i + 1) !~ /^[ \t]*(\/\/|\/\*|\*)/) print substr($0, 1, i - 1) }' | sort -u
}

# add_suites <suites>: adds each suite to reader_names, or sets reader_app or reader_dmg for a suite
# that test-filter skips.
add_suites() {
    local s d
    while IFS= read -r s; do
        d=""
        for d in $skip_suites; do
            [[ "$s" != *"$d"* ]] || break
            d=""
        done
        case "$d" in
            AppBundleTests) reader_app=yes ;;
            DiskImageTests) reader_dmg=yes ;;
            *) reader_names+=",$s" ;;
        esac
    done <<<"$1"
}

# reader_scan <paths>: the Swift tests that read a changed file of another class (docs/guide.md,
# scripts/version.sh); the header has the match rule. One pass over Tests/ (grep, then awk) finds
# the files. The suites of a file come from swift-suites.sh (the types with a @Test in it, gated
# tests of any kind left out), so a file that extends AppBundleTests is a reader of that suite whatever its name.
# It sets reader_names (the suites, joined with commas) and reader_test, reader_app, reader_dmg
# (yes or no), as the header says.
reader_scan() {
    local list bare strings files f s
    reader_names="" reader_test=no reader_app=no reader_dmg=no
    [[ -d Tests ]] || return 0
    list="$(grep -vE '^(Sources/|Tests/|$)' <<<"$1" || true)"
    [[ -n $list ]] || return 0
    # A path with no / and no . (Makefile) is a string of its own, so the grep names it.
    strings='"[^"]*[/.][^"]*"'
    bare="$({ grep -vE '[/.]' <<<"$list" || true; } | sed 's/[^A-Za-z0-9_-]/\\&/g' | paste -sd'|' -)"
    [[ -z $bare ]] || strings+="|\"($bare)\""
    files="$({ grep -rE -e "$strings" Tests || true; } | LIST="$list" awk '
        BEGIN { n = split(ENVIRON["LIST"], a, "\n"); for (i = 1; i <= n; i++) want[a[i]] = 1 }
        {
            i = index($0, ":")
            c = substr($0, i + 1)
            if (c ~ /^[ \t]*(\/\/|\/\*|\*)/) next
            n = split(c, f, "\"")
            for (k = 1; k < n; k++) {
                s = f[k]
                if (k > 1 && (s in want)) hit[substr($0, 1, i - 1)] = 1
                while ((j = index(s, "/")) > 0) { s = substr(s, j + 1); if (s in want) hit[substr($0, 1, i - 1)] = 1 }
            }
        }
        END { for (h in hit) print h }' | sort -u)"
    files="$(printf '%s\n%s\n' "$files" "$(strings_readers "$list")" | grep -v '^$' | sort -u || true)"
    while IFS= read -r f; do
        [[ -n $f ]] || continue
        s="$(awk -v gated=skip "$decl_awk $suite_awk" "$f" | sort -u)"
        if [[ -z $s ]]; then reader_test=yes; continue; fi
        add_suites "$s"
    done <<<"$files"
}
reader_scan "$scan_paths"

# tested <names> <files>: the names with a func in a file under Tests/ that is not in <files>.
tested() {
    local n left=""
    for n in ${1//,/ }; do
        [[ -z "$(grep -rlF --include='*.swift' "func $n(" Tests 2>/dev/null | grep -vxF -e "$2")" ]] || left+=",$n"
    done
    echo "${left#,}"
}

# short_check: true when the paths since P need only the tests of the changed files: each path is in
# Tests/, none has class bundle, and at least one changed file has a test to run. It calls add_suites
# for the suites of those files, and sets slow_files (the files with the slow gate) and run_files (each
# file with a test: all its tests run). The full check stays for a deleted file, a changed file that P
# has and that has no test (other test files can use it), a test that no suite name runs (loose_awk),
# and a file with a gate that is not the slow one. On a sources-risk branch, it also stays while a red
# name of P is in another file: a pass of that test alone would be a flake of a risk branch. Risk that
# the user accepted (decision 0028): a changed test can disturb a test of another file.
short_check() {
    local p s suites="" slow_gate='environment["DIRIGIBLE_SLOW_TESTS"]'
    slow_files="" run_files=""
    [[ $delta == partial && "$found" != *" bundle "* ]] || return 1
    ! grep -qvE '^(Tests/|$)' <<<"$scan_paths" || return 1
    while IFS= read -r p; do
        [[ -n $p ]] || continue
        [[ -f $p && -z "$(awk "$decl_awk $loose_awk" "$p")" ]] || return 1
        [[ -z "$(grep -E '\.(enabled|disabled)[[:space:]]*[({]' "$p" | grep -vF "$slow_gate")" ]] || return 1
        s="$(awk -v gated=skip "$decl_awk $suite_awk" "$p")"
        [[ -z $s ]] || suites+="$s"$'\n'
        if grep -qF "$slow_gate" "$p"; then
            slow_files+="$p"$'\n'
        elif [[ -z $s ]]; then
            ! git cat-file -e "$from:$p" 2>/dev/null || return 1
            continue
        fi
        run_files+="$p"$'\n'
    done <<<"$kept"
    [[ -n $run_files ]] || return 1
    [[ " $classes " != *" sources-risk "* || -z "$(tested "$rerun_fast,$rerun_slow" "$run_files")" ]] || return 1
    [[ -z $suites ]] || add_suites "${suites%$'\n'}"
}
short=no
if short_check; then short=yes wanted="${wanted/ check / check-fast }"; else slow_files="" run_files=""; fi
[[ $reader_test == no ]] || wanted+="test "
[[ $reader_dmg == no ]] || wanted+="test-dmg "
[[ $reader_app == no ]] || wanted+="test-app "

# Before the push, test-slow-push runs for risk, a changed slow test (a file with the gate of the
# Makefile), or a Makefile change (it owns the recipe). A push with Swift tests (check) also runs
# it when no slow run passed today on this clone: the recipe writes the date file. A changed file
# of PUSH_SKIP (the Makefile line) adds test-slow-push and the word PUSH_RUN=<names> (sorted, joined
# with commas) after the targets: the recipe then also runs the slow tests of those files. A changed
# path with a prefix of PUSH_TRIGGER (the Makefile line) adds its benches the same way. With no other
# reason for the slow tests, they run alone (PUSH_ONLY).
run="" only="$slow_files"
if [[ $short == yes ]]; then
    [[ -z $slow_files ]] || wanted+="test-slow-push "
elif [[ $push == 1 ]]; then
    slow=no benches=""
    skip="$(sed -n 's/^PUSH_SKIP = //p' "$(dirname "$0")/../Makefile")"
    triggers="$(sed -n 's/^PUSH_TRIGGER = //p' "$(dirname "$0")/../Makefile")"
    [[ "$found" == *" sources-risk "* ]] && slow=yes
    grep -qx Makefile <<<"$kept" && slow=yes
    root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
    while IFS= read -r p; do
        [[ $p == Tests/* ]] && grep -qF 'environment["DIRIGIBLE_SLOW_TESTS"]' "$root/$p" 2>/dev/null && slow=yes
        for n in $skip; do [[ $p == Tests/*/"$n.swift" ]] && slow=yes run+="$n"$'\n'; done
        for t in $triggers; do
            for n in $(tr ',' ' ' <<<"${t#*:}"); do
                [[ $p != "$n"* ]] || benches+="$(tr ',' '\n' <<<"${t%%:*}")"$'\n'
            done
        done
    done <<<"$kept"
    if [[ "$wanted" == *" check "* ]]; then
        date_file="$(git rev-parse --git-common-dir 2>/dev/null)/dirigible-slow-date" || date_file=/dev/null
        [[ "$(cat "$date_file" 2>/dev/null)" == "$(date +%F)" ]] || slow=yes
    fi
    if [[ $slow == yes ]]; then run+="$benches"; else only="$benches"; fi
    [[ $slow == no && -z $benches ]] || wanted+="test-slow-push "
fi

# check runs check-docs, check-fast, and test; check-fast runs check-docs. Drop what another target runs.
targets=""
for t in check-docs check-fast test check test-slow-push test-dmg test-app; do
    [[ "$wanted" == *" $t "* ]] || continue
    case "$t" in check-docs | check-fast | test | test-app) [[ "$wanted" == *" check "* ]] && continue ;; esac
    [[ $t == check-docs && "$wanted" == *" check-fast "* ]] && continue
    targets+=" $t"
done

[[ -n "$run" ]] && targets+=" PUSH_RUN=$(sort -u <<<"${run%$'\n'}" | paste -sd, -)"
[[ -z $only ]] || targets+=" PUSH_ONLY=$(sed -e '/^$/d' -e 's|.*/||' -e 's|\.swift$||' <<<"$only" | sort -u | paste -sd, -)"

# The word RERUN=<P>:fast:<names>+slow:<names> gives run-checks.sh the failed tests of P. The fast
# part drops beside check or test, which run each fast test. test-slow-push skips a PUSH_SKIP file
# that PUSH_RUN does not name, so the slow part stays. A name with no `func <name>(` under Tests/
# drops, and so does a name of a short check whose each such file runs in this check: a pass there is
# the fix of the test, and a pass of the word is a flake. CHECK_PARTIAL=ignore and CHECK_STAMP=ignore
# keep each name.
if [[ -n $partial && "${CHECK_PARTIAL:-}" != ignore && "${CHECK_STAMP:-}" != ignore ]]; then
    [[ " $targets " != *" check "* && " $targets " != *" test "* ]] || rerun_fast=""
    rerun_fast="$(tested "$rerun_fast" "$run_files")" rerun_slow="$(tested "$rerun_slow" "$run_files")"
fi
[[ -z $partial || -z "$rerun_fast$rerun_slow" ]] || targets+=" RERUN=$partial:fast:$rerun_fast+slow:$rerun_slow"
classes="${classes# }" targets="${targets# }"
needs_suite=no
[[ " $targets " == *" test "* || " $targets " == *" check "* ]] && needs_suite=yes
if [[ -n "${FILTER:-}" ]]; then
    targets="$(sed -E 's/(^| )check( |$)/\1check-fast test-filter test-app\2/; s/(^| )test( |$)/\1test-filter\2/' <<<"$targets")"
fi
# The reader suites run in test-filter, unless test or check already runs them. The decision comes
# after the FILTER rewrite, so a local FILTER run keeps the reader suites.
if [[ -n $reader_names && " $targets " != *" test "* && " $targets " != *" check "* ]]; then
    [[ " $targets " == *" test-filter "* ]] || targets+=" test-filter"
    targets+=" READERS=$(tr ',' '\n' <<<"${reader_names#,}" | sort -u | paste -sd, -)"
fi
# A local check-fast runs only the hook tests that the changed paths need. The FILTER rewrite makes
# check-fast of check, so this comes after it. The whole list runs only with a switch, which
# test-hooks.sh needs; with no hook test, check-fast is static.
if [[ $push == 0 && " $targets " == *" check-fast "* ]]; then
    hooks="$(hook_tests "$paths")"
    [[ "$hooks" != "$(hook_list | paste -sd, -)" ]] || hooks=all
    case "$hooks" in
        all) targets+=" DIRIGIBLE_HOOKS_ALL=1" ;;
        "") targets="$(sed -E 's/(^| )check-fast( |$)/\1static\2/' <<<"$targets")" ;;
        *) targets+=" HOOK_TESTS=$hooks" ;;
    esac
fi
# A local git run with FILTER and no changed path runs the named tests: no path needs another target.
if [[ $mode == git && $push == 0 && -n "${FILTER:-}" && -z "$paths" ]]; then
    targets=test-filter
    echo "check-changed: no changed path; FILTER runs only the named tests" >&2
fi
# The hooks pass guard (header). This is the one copy of the hooks pass command.
hooks_pass='WITH_LOCK_MAX_WAIT=0 scripts/with-lock.sh make test-hooks DIRIGIBLE_HOOKS_ALL=1'
hooks=""
if [[ $mode == git && -n "$base" && ( " $targets " == *" check "* || " $targets " == *" check-fast "* ) ]]; then
    hooks="$hooks_pass"
    if [[ -n "${BASE:-}" ]]; then
        today="$(date +%F)"
        yesterday="$(date -j -v-1d -f %F "$today" +%F 2>/dev/null || date -d "$today -1 day" +%F)" || exit 1
        stamped_on=""
        for date_word in "$today" "$yesterday"; do
            if DIRIGIBLE_HOOKS_DATE="$date_word" "$(dirname "$0")/test-hooks.sh" --stamped >&2; then
                stamped_on="$date_word"
                break
            fi
        done
        if [[ -n $stamped_on ]]; then
            targets+=" DIRIGIBLE_HOOKS_DATE=$stamped_on"
        else
            echo "check-changed: the push targets $targets run the whole hook list, and no hooks pass stamp of $today or $yesterday matches this tree. Run the hooks pass first, detached with scripts/detach.sh <log> <command> (AGENTS.md, Commands): $hooks_pass. After its exit 0, run this push check again." >&2
            exit 1
        fi
    fi
fi
echo "classes: ${classes:-none}"
echo "targets: ${targets:-none}"
echo "risk: $risk"
[[ -z $review ]] || echo "review: $review"
[[ -z $hooks ]] || echo "hooks: $hooks"
[[ -z $default ]] || echo "filter: $default"
if [[ $mode == git && $push == 0 && -z "${FILTER:-}" && $needs_suite == yes ]]; then
    if [[ -n "$since_ref" ]]; then
        echo "check-changed: the targets $targets run the full Swift suite. Run make check-changed SINCE=$since_ref FILTER='${default:-<name> <name>}' for the tests of the group. The full suite runs only in the push check. A bare make test refuses too." >&2
    else
        echo "check-changed: the targets $targets run the full Swift suite. A slice runs make check-changed FILTER='${default:-<name> <name>}'. The full suite runs only in the push check: make check-changed BASE=origin/main. A bare make test refuses too." >&2
    fi
    exit 1
fi
if [[ $mode == git && -n "${FILTER:-}" && " $targets " != *" test-filter "* ]]; then
    if [[ -n "$since_ref" ]]; then
        echo "check-changed: FILTER is set, but the targets $targets run no test. Run make test-filter FILTER='<name> <name>' for the tests, or run make check-changed SINCE=$since_ref with no FILTER for these targets." >&2
    else
        echo "check-changed: FILTER is set, but the targets $targets run no test. Run make test-filter FILTER='<name> <name>' for the tests, or run make check-changed with no FILTER for these targets." >&2
    fi
    exit 1
fi
# A FILTER covers a default name when one FILTER name is a substring of it. A FILTER that leaves out
# a default name exits 3: scripts/with-lock.sh passes status 3 through before the build lock.
if [[ -n $default && -n "${FILTER:-}" && " $targets " == *" test-filter "* ]]; then
    read -r -a given <<<"$FILTER"
    missing=""
    for n in $default; do
        for f in ${given[@]+"${given[@]}"}; do [[ "$n" != *"$f"* ]] || continue 2; done
        missing+=" $n"
    done
    if [[ -n $missing ]]; then
        full="${given[*]-}$missing"
        echo "check-changed: FILTER='$FILTER' runs no test of the default suites$missing (the filter: line: the suites of the changed sources). Run make check-changed${since_ref:+ SINCE=$since_ref} FILTER='${full# }'." >&2
        exit 3
    fi
fi
# The last step, so the lines above give the risk of a change that moves or deletes a floor file.
# Exit 3: for a local call (no BASE), scripts/with-lock.sh passes it on before the build lock.
# split_files <floor file>: the files of Sources/ with the name <stem>+<part>.swift, one for each line.
split_files() {
    local stem="${1##*/}"
    (cd "$own_root" && { find Sources -name "${stem%.swift}+*.swift" 2>/dev/null || true; } | sort)
}
stale="" split=""
for f in $floor; do
    [[ -e "$own_root/$f" ]] && continue
    stale+=" $f"
    stem="${f##*/}"
    # A file of the same name keeps the stem, so its split files stay on the floor.
    [[ -n $stem && -z "$(cd "$own_root" && { find Sources -name "$stem" 2>/dev/null || true; })" ]] || continue
    while IFS= read -r p; do [[ -z $p ]] || split+=" $p"; done <<<"$(split_files "$f")"
done
if [[ -n $stale ]]; then
    [[ -z $split ]] || split=" These split files are not on the floor now:$split. Add each to floor=, or rename it, in the same commit."
    echo "check-changed: the risk floor names a path that does not exist:$stale. Change floor= in scripts/check-changed.sh in the same commit as the move or the delete.$split" >&2
    exit 3
fi
# A list edit must not take split files off the floor with no line: compare with the list at $fork.
old_floor=""
if [[ -n $fork ]]; then
    while IFS= read -r line; do
        [[ $line == 'floor="'* ]] || continue
        old_floor="${line#floor=\"}"
        old_floor="${old_floor%\"}"
        break
    done < <(git show "$fork:scripts/check-changed.sh" 2>/dev/null || true)
fi
dropped=""
for f in $old_floor; do
    [[ $f != */ && " $floor " != *" $f "* ]] || continue
    while IFS= read -r p; do
        [[ -z $p || "$(class_of "$p")" == sources-risk ]] || dropped+=" $p"
    done <<<"$(split_files "$f")"
done
if [[ -n $dropped ]]; then
    echo "check-changed: an entry left floor= in scripts/check-changed.sh, and these split files are not on the floor now:$dropped. Add each to floor=, or rename it, in the same commit." >&2
    exit 3
fi
