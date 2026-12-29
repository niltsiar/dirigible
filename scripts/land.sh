#!/bin/bash
# Land the run branch through a pull request (deliver Phase 9).
# Usage: scripts/land.sh <title> <body-file> [<decisions.tsv time>]
# It refuses a body that scripts/pr-terms.sh flags (run-internal IDs or commit hashes), and a body
# that lost a number of logs/pr-draft.md of its folder (pr-terms.sh --lost), before the fetch.
# It refuses a working tree with changes, because the checks build the working tree and the
# push sends only the commits. It rebases on origin/main (on a conflict, it aborts the rebase and
# stops), runs check-governance.sh with the run folder of the body file, and with `risk: yes` from
# check-changed.sh it needs the mutation pass row in the decisions.tsv of that folder: phase 7, a
# decision that starts with "mutation pass", and a log under controls/ (a red log, a slice row, or
# a pass measure row is not the pass). The newest pass row must not be older than the
# author minute of the last Sources/ commit of the branch; a commit of other paths does not count.
# shortcut: an amended Sources/ commit keeps its author time, and a change in the minute of the
# pass row passes; read the commit time or the tree of the pass when a run hits one of them.
# The third argument names the row that says why no pass applies. Then
# it runs the checks. It reads the pass stamp of check-stamp.sh before the rebase, because the
# rebase rewrites each commit. After the rebase, it runs no check when the tree of the stamp
# commit is the tree of HEAD, else the targets of the files that differ between them, after the
# load wait of check-changed.sh. The targets are those of `check-changed.sh --paths --push` on
# the files, which add the tests that read a changed file (its header). With no
# stamp, it runs `make check-changed BASE=origin/main`, except when the reason is `base moved`
# (the stamp has an older base, or the file has no line of this branch): then it runs no check,
# prints `stamp: none (base moved)` and the line `push check: cd <worktree> && scripts/detach.sh
# <run folder>/logs/push-check.log scripts/with-lock.sh make check-changed BASE=origin/main`, and
# exits 4 with nothing pushed. When `check-changed.sh origin/main` prints a `hooks:` line, the line
# `hooks pass: cd <worktree> && scripts/detach.sh <run folder>/logs/hooks-pass.log <command>` comes
# first, and the lead runs the push check only after the exit 0 of that pass (the push check refuses
# with no hooks pass stamp). The branch stays rebased, so the lead runs those lines as their own
# detached steps (the push check stamps the rebased HEAD), then runs land.sh again with the
# same arguments; the second call reads that stamp before its rebase and reuses it, or runs the
# delta when origin/main moved again.
# The delta runs through run-checks.sh with the risk of origin/main. A land that stops keeps its stamp commit in the file
# dirigible-land-stamp-<branch with / as -> of the common git dir, until the merge. It prints the
# stamp line.
# After the rebase and the governance check, check-commits.sh refuses a commit of the branch that a
# tool made (author, committer, or Co-Authored-By trailer) or that holds a secret (gitleaks), also
# when the stamp is reused. Then it prints each file of another open run (a folder of
# .scratchpads/runs beside the git common dir whose run.md has `- Status: open`) that cites
# <path>:<line> of a path that the land changes, so that run can check its cites, as
# "land.sh: open run <name>: <file> cites <path>:<line>, and this land changes <path>"; this never
# changes the exit status. Limits: only the path is tested, not whether the land changed the cited line; a
# cite that holds a space is not found.
# Before the push, it writes one flake row (phase 7) for each dirigible-flakes line of
# run-checks.sh whose commit is an ancestor of HEAD before or after the rebase, and removes those
# lines. It pushes nothing when HEAD or the working tree changed after the rebase. Then it pushes the
# commit that the checks tested, by its hash, creates the pull request,
# refuses the merge when origin/main moved after the checks, merges that commit with a rebase (GitHub
# refuses another head), and prints the PR URL and the commit range on main. A commit that came after
# the push stays off main, and the last line of the land gives its hash.
# It appends the done row of the run to the run log with scripts/wiki.py (a warning on stderr, not a failure, when the write is refused). A failed merge
# call is tried again, 3 calls in all, after LAND_MERGE_WAIT seconds (default 10); before each call it checks origin/main again, and a state
# read of the PR that says MERGED ends the loop. A retry that finds origin/main not an ancestor of
# the pushed commit reads the state again: MERGED (GitHub finished the merge during the wait) ends the loop with
# the range of the first attempt; any other state stops with the moved text. After the third failure the message names this
# script, to run again with the same arguments. Then it updates main: in this worktree, or with a
# fast-forward in the worktree that holds main when its status is clean; with changes there, it
# prints the command. It stops at the first failure and never force-pushes.
# A second call resumes a land that stopped after the PR was made. It lists the PRs of the branch
# name (gh pr list --head, newest first; a name that an earlier run used lists that PR too) and
# takes the OPEN PR, else a closed or merged PR whose head is HEAD or an ancestor of HEAD. A PR
# with another head is of an earlier run and is ignored. With an OPEN PR, the call stops with
# `origin/main moved` when origin/main is not an ancestor of the pushed head; else it runs every
# step as a first call does (rebase, governance, checks, push), runs gh pr edit with the title and
# the body file in place of gh pr create, and goes on to the merge. With an OPEN PR it reads the
# state by URL when that check fails, and right before the push, because a merge can finish
# meanwhile: MERGED with the head HEAD runs the tail below with no push (the merge deleted the
# remote branch, and a push makes it again); MERGED with another head stops. A MERGED PR whose head
# is HEAD runs only the tail: no check, no push; it prints the PR URL and the range (merge
# commit~commit count..merge commit), removes the stamp file, and updates main. A CLOSED PR whose
# head is HEAD stops the call; so does a PR whose head is an ancestor of HEAD but not HEAD (a commit
# after the push), with no change. A failed lookup stops it with the gh text. gh pr edit, gh pr
# merge, and gh pr view select the PR by the URL that the lookup or gh pr create gave, because a
# reused branch name can select the PR of an earlier run.
# scripts/land.test.sh tests it.
set -euo pipefail

die() { echo "land.sh: $1" >&2; exit 1; }
moved="origin/main moved after the checks, so they did not test the merge; land again from a fresh branch"
# The fields of one PR for `gh pr list` and `gh pr view`: state, url, head, merge commit or -, commit count.
pr_fields='[.state,.url,.headRefOid,(.mergeCommit.oid // "-"),(.commits|length)]|@tsv'
# write_done_row <url> <range>: append `| <run> | <goal> | done | <url> (<range>) |` to the run log.
# The goal is the `- Goal:` line of run.md. A failure warns and returns 0: the merge is done.
write_done_row() {
    local goal row err
    goal="$(sed -n 's/^- Goal: *//p' "$run/run.md" 2>/dev/null | head -n 1 | tr '|' '/' || true)"
    [[ -n "$goal" ]] || { echo "land.sh: warning: the done row is not written: $run/run.md has no '- Goal:' line" >&2; return 0; }
    row="$(mktemp "$(git rev-parse --git-dir)/land-done-row.XXXXXX")"
    printf '| %s | %s | done | %s (%s) |\n' "$(basename "$run")" "$goal" "$1" "$2" > "$row"
    if ! err="$("$here/wiki.py" log --from "$row" 2>&1)"; then
        echo "land.sh: warning: the done row is not written: $err" >&2
        rm -f "$row"
    fi
}

# The tail of a land, when the PR is merged: finish_land <url> <old> [<new>] drops the kept stamp,
# prints the commit range on main (new is origin/main by default), writes the done row, and updates main.
finish_land() {
    rm -f "$stamp_file"
    git fetch --prune origin
    local range="$2..${3:-$(git rev-parse origin/main)}"
    echo "range: $range"
    write_done_row "$1" "$range"
    # git switch main fails while another worktree holds main (often the main checkout). This
    # worktree is on the run branch, so a worktree on main is another one.
    holder="$(git worktree list --porcelain | awk '/^worktree /{ w = substr($0, 10) } $0 == "branch refs/heads/main" { print w }')"
    if [[ -n "$holder" && -z "$(git -C "$holder" status --porcelain)" ]]; then
        if git -C "$holder" merge -q --ff-only origin/main; then
            echo "land.sh: main is checked out in $holder; fast-forwarded it"
        else
            echo "land.sh: the merge is done, but the fast-forward of main in $holder failed; run git -C $holder merge --ff-only origin/main"
        fi
    elif [[ -n "$holder" ]]; then
        echo "land.sh: main is checked out in $holder, which has changes; fast-forward it there with git merge --ff-only origin/main"
    else
        git switch main
        git pull --ff-only origin main
    fi
}

# finish_if_merged <url>: when the PR is merged, the land is done: it prints the tail and exits 0,
# or stops when the PR head is not HEAD (a commit came after the push). Another state, or a failed
# read, returns.
finish_if_merged() {
    local s h m n
    IFS=$'\t' read -r s _ h m n < <(gh pr view "$1" --json state,url,headRefOid,mergeCommit,commits --jq "$pr_fields" 2>/dev/null) || return 0
    [[ "$s" == MERGED ]] || return 0
    [[ "$h" == "$(git rev-parse HEAD)" ]] ||
        die "the branch has commits after the head of the pull request $1 (MERGED); land them from a fresh branch"
    git fetch origin
    echo "pr: $1"
    finish_land "$1" "$(git rev-parse "$m~$n")" "$m"
    exit 0
}

# open_run_cites: prints the line of the header once for each *.md file (depth 1) of an open run
# and each cite in it whose path is a changed path, or its end after a /. The last path of the line
# is the first changed path (in git order) that the cite matches.
open_run_cites() {
    local runs changed self d f
    runs="$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/.scratchpads/runs"
    changed="$(git diff --name-only --no-renames origin/main HEAD)"
    self="$(cd "$run" && pwd -P)"
    for d in "$runs"/*/; do
        [[ -d "$d" ]] || continue
        d="$(cd "$d" && pwd -P)"
        [[ "$d" != "$self" ]] && grep -qE '^- Status: open( |$)' "$d/run.md" 2>/dev/null || continue
        for f in "$d"/*.md; do
            [[ -f "$f" ]] || continue
            awk -v head="land.sh: open run ${d##*/}: ${f##*/} cites " '
                NR == FNR { if (NF) { changed[$0] = 1; list[++n] = $0 } next }
                seen[$0]++ { next }
                {
                    p = $0; sub(/:[0-9]+$/, "", p)
                    hit = (p in changed) ? p : ""
                    for (i = 1; hit == "" && i <= n; i++) {
                        c = list[i]
                        if (length(c) > length(p) && substr(c, length(c) - length(p)) == "/" p) hit = c
                    }
                    if (hit != "") print head $0 ", and this land changes " hit
                }' <(printf '%s\n' "$changed") <(grep -oE '[A-Za-z0-9_./+-]+:[0-9]+' "$f")
        done
    done
}

[[ $# -eq 2 || $# -eq 3 ]] || { echo "usage: scripts/land.sh <title> <body-file> [<decisions.tsv time>]" >&2; exit 2; }
title="$1" body="$2" why="${3:-}"
[[ -f "$body" ]] || die "no body file $body; write it with the pr skill first"
[[ "$body" == /* ]] || body="$PWD/$body"
here="$(cd "$(dirname "$0")" && pwd)" run="$(dirname "$body")"
cd "$(git rev-parse --show-toplevel)"
branch="$(git branch --show-current)"
[[ -n "$branch" ]] || die "HEAD is detached; switch to the run branch"
[[ "$branch" != main ]] || die "refuses to run on main; switch to the run branch"
# The body check comes before the fetch: pr-terms.sh resolves the hashes in this clone.
code=0
"$here/pr-terms.sh" "$body" >&2 || code=$?
[[ $code -ne 1 ]] || die "the body has run-internal IDs or commit hashes (listed above); revise it with the writing-for-humans skill"
[[ $code -eq 0 ]] || die "pr-terms.sh failed (exit $code)"
draft="$run/logs/pr-draft.md"
if [[ -f "$draft" ]]; then
    "$here/pr-terms.sh" --lost "$draft" "$body" >&2 || code=$?
    [[ $code -ne 1 ]] || die "the body lost numbers of $draft (listed above); restore them in the body, or correct $draft when its number is wrong"
    [[ $code -eq 0 ]] || die "pr-terms.sh --lost failed (exit $code)"
fi

[[ -z "$(git status --porcelain)" ]] ||
    die "the working tree has changes that the push does not send; commit them or move them out of the repo"
stamp_file="$(git rev-parse --path-format=absolute --git-common-dir)/dirigible-land-stamp-${branch//\//-}"
# A second land of a branch can find its PR. The lookup lists every PR of the branch name, newest
# first, because a name that an earlier run used also lists the PR of that run. The land takes the
# OPEN PR, else the newest closed or merged PR whose head is HEAD or an ancestor of HEAD.
prs="$(gh pr list --head "$branch" --state all --json state,url,headRefOid,mergeCommit,commits \
    --jq ".[]|$pr_fields")" ||
    die "gh pr list failed (the gh text is above); nothing is changed"
head_oid="$(git rev-parse HEAD)"
pr_state=none pr_url="" pr_head="" pr_mc="" pr_count="" pr_equal=no
while IFS=$'\t' read -r s u h m n; do
    [[ -n "$s" ]] || continue
    if [[ "$s" == OPEN ]]; then
        pr_state=$s pr_url=$u pr_head=$h
        break
    fi
    [[ "$pr_state" == none ]] || continue
    if [[ "$h" == "$head_oid" ]]; then
        eq=yes
    elif git merge-base --is-ancestor "$h" HEAD 2>/dev/null; then
        eq=no
    else
        continue
    fi
    pr_state=$s pr_url=$u pr_head=$h pr_mc=$m pr_count=$n pr_equal=$eq
done <<<"$prs"
case "$pr_state:$pr_equal" in
    CLOSED:yes) die "the pull request $pr_url is closed, not merged; reopen it, or land from a fresh branch" ;;
    MERGED:no|CLOSED:no) die "the branch has commits after the head of the pull request $pr_url ($pr_state); land them from a fresh branch" ;;
    MERGED:yes)
        # The merge went through after an error: only the tail is left. mergeCommit~commits is the old end.
        git fetch origin
        echo "pr: $pr_url"
        finish_land "$pr_url" "$(git rev-parse "$pr_mc~$pr_count")" "$pr_mc"
        exit 0 ;;
esac
git fetch origin
# A resume after origin/main moved past the pushed head cannot push without a force-push. A merge
# that finished after the lookup moves it too, and then the land is done.
if [[ "$pr_state" == OPEN ]] && ! git merge-base --is-ancestor origin/main "$pr_head" 2>/dev/null; then
    finish_if_merged "$pr_url"
    die "$moved"
fi
before="$(git rev-parse HEAD)"
# The pass stamp is read before the rebase, when HEAD is the commit that the push check stamped or
# a descendant of it: the rebase rewrites each commit, so no stamp commit is an ancestor of the new
# HEAD. A stop after the rebase keeps the rebased branch, so the stamp commit goes to a file of the
# common git dir; a later land of the branch reads it when this read finds no line.
stamp_commit=""
if stamp="$("$here/check-stamp.sh" read origin/main)"; then
    stamp_commit="${stamp%% *}"
elif [[ -s "$stamp_file" ]]; then
    kept="$(cat "$stamp_file")"
    if git cat-file -e "$kept^{commit}" 2>/dev/null && kept_line="$("$here/check-stamp.sh" read origin/main "$kept")"; then
        stamp_commit="${kept_line%% *}"
    fi
fi
[[ -z "$stamp_commit" ]] || echo "$stamp_commit" > "$stamp_file"
if ! git rebase origin/main; then
    git rebase --abort
    die "the rebase on origin/main stopped on a conflict; the rebase is aborted, so the branch is as before; resolve the conflict with a rebase on a fresh branch"
fi
# The checks test this commit, and only this commit is pushed and merged.
checked="$(git rev-parse HEAD)"
# GOVERNANCE_LAND: the taken-item check runs also when the run has no reflect row.
GOVERNANCE_LAND=1 "$here/check-governance.sh" origin/main "$run" || die "the governance check failed; nothing is pushed"
"$here/check-commits.sh" origin/main || die "check-commits.sh failed; nothing is pushed"
open_run_cites || true
out="$("$here/check-changed.sh" origin/main)" || die "check-changed.sh origin/main failed; nothing is pushed"
risk="$(sed -n 's/^risk: //p' <<<"$out")"
if [[ "$risk" == yes ]]; then
    log="$run/decisions.tsv"
    [[ -f "$log" ]] || die "risk: yes and no decisions.tsv in $run"
    if [[ -n "$why" ]]; then
        awk -F'\t' -v t="$why" '$1 == t { f = 1 } END { exit !f }' "$log" || die "no row $why in $log"
    else
        pass="$(awk -F'\t' '$2 == "7" && $3 ~ /^mutation pass/ && $5 ~ /controls\// && $1 > t { t = $1 } END { print t }' "$log")"
        [[ -n "$pass" ]] ||
            die "risk: yes, and $log has no mutation pass row (phase 7, a decision that starts with \"mutation pass\", a log under controls/); run the pass of mutation-controls.md, or pass the time of the row that says why no pass applies"
        # The rebase keeps the author dates; the row time is local, so the date is too.
        last="$(git log -1 --format=%ad --date=format-local:%FT%R origin/main..HEAD -- Sources)"
        [[ "$pass" > "$last" || "$pass" == "$last" ]] ||
            die "risk: yes, and the last mutation pass row of $log ($pass) is older than the last Sources/ commit ($last); run one new mutant for each guard that the fix touched, or pass the time of the phase 7 row that says the fix touches no guard"
    fi
fi
# The delta is the tree diff from the stamp commit to HEAD, so the stamp commit need not be an
# ancestor of HEAD. --no-renames lists the old path of a move too, as check-changed.sh does.
if [[ -n "$stamp_commit" ]]; then
    commit="$stamp_commit"
    delta="$(git diff --name-only --no-renames "$commit" HEAD)"
    if [[ -z "$delta" ]]; then
        echo "stamp: reuse $commit"
    else
        out="$("$here/check-changed.sh" --paths --push <<<"$delta")" || die "check-changed.sh failed on the delta after $commit; nothing is pushed"
        targets="$(sed -n 's/^targets: //p' <<<"$out")"
        [[ -n "$targets" ]] || die "check-changed.sh gave no targets for the delta after $commit; nothing is pushed"
        echo "stamp: delta $targets"
        BASE=origin/main CHECK_RISK="$risk" "$here/run-checks.sh" $targets || die "the checks failed; nothing is pushed"
    fi
else
    echo "stamp: none ($stamp)"
    if [[ "$stamp" == 'base moved' ]]; then
        top="$(git rev-parse --show-toplevel)"
        logs="$(cd "$run" && pwd)/logs"
        hooks="$(sed -n 's/^hooks: //p' <<<"$out")"
        first=""
        if [[ -n "$hooks" ]]; then
            echo "hooks pass: cd $top && scripts/detach.sh $logs/hooks-pass.log $hooks"
            first="Run the hooks pass first, as its own detached step, and the push check after its exit 0. "
        fi
        echo "push check: cd $top && scripts/detach.sh $logs/push-check.log scripts/with-lock.sh make check-changed BASE=origin/main"
        echo "land.sh: no pass stamp has the base of origin/main. ${first}Run each command above as its own step (AGENTS.md, Commands), then run land.sh again with the same arguments. Nothing is pushed." >&2
        exit 4
    fi
    make check-changed BASE=origin/main || die "the checks failed; nothing is pushed"
fi
# A test that passed only on a rerun of run-checks.sh gets a flake row (flake-triage.md). The file
# is renamed first, so a line that another worktree appends meanwhile goes to a new file and stays.
# Until the loop ends, a stop (a failed row, an error, INT, or TERM) puts the renamed copy back.
# The copy of another land.sh is not taken: it puts back its own copy.
flakes="$(git rev-parse --path-format=absolute --git-common-dir)/dirigible-flakes"
if [[ -s "$flakes" ]]; then
    taken="$flakes.$$" keep="$(mktemp)" row="$(mktemp)"
    restore() { [[ ! -e "$taken" ]] || { cat "$taken" >> "$flakes"; rm -f "$taken"; }; }
    trap restore EXIT
    trap 'restore; exit 130' INT
    trap 'restore; exit 143' TERM
    mv "$flakes" "$taken"
    while read -r commit name _ load; do
        if git merge-base --is-ancestor "$commit" "$before" 2>/dev/null || git merge-base --is-ancestor "$commit" HEAD 2>/dev/null; then
            printf '7\nflake: %s passed only on a rerun of the push check, load %s at the end of the check\n%s\n%s\nflake\n' "$name" "$load" \
                "run-checks.sh reran the failed test, and flake-triage.md still applies to it" \
                "dirigible-flakes line of commit $commit" > "$row"
            "$here/../.claude/skills/deliver/scripts/log-decision.sh" "$run" --from "$row" ||
                die "no flake row for $name; nothing is pushed"
        else
            echo "$commit $name load $load" >> "$keep"
        fi
    done < "$taken"
    cat "$keep" >> "$flakes"
    rm -f "$taken" "$keep" "$row"
fi
# A merge during the checks deletes the remote branch, and a push would make it again.
[[ "$pr_state" != OPEN ]] || finish_if_merged "$pr_url"
dirty="$(git status --porcelain)"
[[ "$(git rev-parse HEAD)" == "$checked" && -z "$dirty" ]] ||
    die "HEAD or the working tree changed during the checks, so they did not test it; commit the change or move it out of the repo, then run scripts/land.sh again; nothing is pushed"
git push origin "$checked:refs/heads/$branch"
# git push -u sets no upstream for a hash. The land does not need the upstream, so a failure stops nothing.
git branch --set-upstream-to="origin/$branch" "$branch" || true
if [[ "$pr_state" == OPEN ]]; then
    url="$pr_url"
    gh pr edit "$url" --title "$title" --body-file "$body"
else
    url="$(gh pr create --base main --head "$branch" --title "$title" --body-file "$body")"
fi
echo "pr: $url"
# The merge can fail at GitHub, or finish behind an error. Each attempt follows an ancestry check,
# so GitHub never rebases the PR on a main that the checks did not test. A failed state read is
# unknown. The stamp file stays until the tail, so a later call resumes.
# tip is the last known head of the branch. The merge can delete the local branch, so the loop reads
# it before each merge call, and a failed read keeps the value.
attempt=1 tip="$checked"
while :; do
    git fetch origin
    if ! git merge-base --is-ancestor origin/main "$checked"; then
        # A merge that GitHub finished during the wait puts rebased copies of the commits on
        # origin/main. Then `old` of the first attempt is the start of the range.
        state=unknown
        ((attempt == 1)) || state="$(gh pr view "$url" --json state --jq .state)" || state=unknown
        [[ "$state" == MERGED ]] || die "$moved"
        break
    fi
    old="$(git rev-parse origin/main)"
    now="$(git rev-parse -q --verify "refs/heads/$branch")" && tip="$now"
    gh pr merge "$url" --rebase --delete-branch --match-head-commit "$checked" && break
    state="$(gh pr view "$url" --json state --jq .state)" || state=unknown
    [[ "$state" != MERGED ]] || break
    ((attempt < 3)) ||
        die "gh pr merge failed 3 times; the PR $url is not merged or its state is unknown; run scripts/land.sh again with the same arguments to resume at the merge"
    attempt=$((attempt + 1))
    sleep "${LAND_MERGE_WAIT:-10}"
done
now="$(git rev-parse -q --verify "refs/heads/$branch")" && tip="$now"
# The exit trap makes this the last line of the land, also when the update of main fails.
[[ "$tip" == "$checked" ]] ||
    trap 'echo "land.sh: $branch moved to $tip after the push; that commit is not on main, so land it from a fresh branch"' EXIT
finish_land "$url" "$old"
