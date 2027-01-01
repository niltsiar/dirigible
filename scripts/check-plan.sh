#!/bin/bash
# Check the Unknowns table of analysis.md and the plan.md of a run folder before the plan gate
# (deliver Phase 3). check-governance.sh runs it again before the land.
# Usage: scripts/check-plan.sh <run folder>
# - analysis.md has a `## Unknowns` table. Each row has an answer and a row cell with a
#   decisions.tsv time (YYYY-MM-DDTHH:MM). A row with the resolver `split` has a child row (a row
#   whose parent is its id). The columns are id, parent, question, resolver, answer, and row;
#   the script finds them by the header names. A bar in a cell is written as \|.
# - plan.md has an `Agents:` line, and each ### heading in its `## Slices` section (a suffix such
#   as `## Slices (serial)` is allowed) has a `- Check:` line. Each research-<name>.md of the run
#   folder has docs/research/<name>.md in plan.md, so the plan routes the findings before the
#   build (check-governance.sh checks the copy at the land). A bare research.md is refused: the land check reads only research-<name>.md.
# - Each item (a line that starts with `- ` or `<n>. `) of a plan.md section whose heading starts
#   with `## Plan gate changes` or `## Plan gate <n> changes` has a `Criteria:` field: the
#   criterion IDs that the change moves, separated by commas (an ID is capitals, digits, and an
#   optional lower-case suffix: C3b), or `none`. From the start of Phase 4 (a phase 4 row in
#   decisions.tsv, or CHECK_PLAN_AT_PHASE4=1, which log-decision.sh sets before each phase 4 row),
#   each ID needs a decisions.tsv row whose decision starts with `criterion change` and names the
#   ID as a whole word. log-decision.sh runs this check before the first phase 4 row, so each
#   plan gate change gets its row while a fix is still possible; a later row is for a change that
#   came after Phase 4 started (the code gate).
# - With CHECK_PLAN_AT_PHASE4=1 only, the plan gate is closed: the run folder has a
#   review-plan-<n>.md file, and a phase 3 row follows the last phase 2 row. The land check has no
#   such variable, so a run with phase 4 rows and no review-plan file passes it.
#   CHECK_PLAN_GATE_CLOSE=1 (log-decision.sh, for the phase 3 row that closes the plan gate, and for
#   each phase 3 row once the last round file has a `## Fix check` heading) counts that pending
#   row, so the phase 3 row test passes; the review-plan-<n>.md test stays.
# - With CHECK_PLAN_AT_PHASE4=1 only, when a round file review-plan-<n>.md (a per-lens name is none)
#   has a numbered item under `## Act on`, the round file with the highest number has a `## Fix check`
#   heading (lead-judgment.md, Fix check). A run whose first decisions.tsv row is older than the rule needs none.
#   A run whose first row is at or after fixline_cutoff also needs, in that section, a `- <round>.<item>`
#   line for each numbered Act on item of each round file. Each line has the parts, and a plan gate item
#   that changes a criterion has the control, that lead-judgment.md, Fix check names.
# - With CHECK_PLAN_AT_PHASE7=1 only (log-decision.sh sets it before a phase 7 row), the
#   `## Fix check` of the review-diff-<n>.md file with the highest number has a line with the whole
#   word <round>.<item> for each numbered item under `## Act on` of each review-diff-<n>.md file
#   (lead-judgment.md, Fix check). A run whose first decisions.tsv row is older than the rule needs none.
#   From fixline_cutoff, each `- <round>.<item>` line there has the parts that lead-judgment.md, Fix check
#   names, and each deferred control of the last review-plan-<n>.md and review-diff-<n>.md has its file in the run folder.
#   A run with several landings has a table in plan.md with the columns Landing, Branch, Lands, and Slices (the
#   Slices cell as in the feat/ rule below). The present landing is the row whose Branch is the branch of the last
#   `- Branch:` line of run.md. A deferred control, a deferred revert, and a grader value (below, also at the land)
#   whose slices only later rows name are not needed yet. The slices of a grader are those that list its
#   criterion and hold it in a `- Graders:` line. A slice that no row names is needed, and so is each slice when no
#   row names the branch. CHECK_PLAN_AT_PHASE7=again (log-decision.sh, for each phase 7 row after the first one)
#   exits 0 when the table has fewer than two rows. CHECK_PLAN_LATER=1 (log-decision.sh, screen check) prints the
#   slices that only later rows name, and exits 0.
# - From proof_cutoff, the Fix check line of an Act on item whose Invariant starts with each or every has
#   the covers part, and a code gate line needs the `- <round>.<item>` form (lead-judgment.md, Fix check).
#   So does the line of an Act on item whose tag (its first parenthesis) has the word demonstrated, with the
#   revert part and its red log (lead-judgment.md, Fix check).
# - From proof_cutoff, a Plan gate changes item with a Criteria ID starts with the name of a real Act on item of
#   its round, or with Fold <r>.<k>, and each Fold item has its Fix check line with the parts of a plan gate item
#   that changes a criterion (deliver SKILL.md, Phase 3, and lead-judgment.md, Fix check).
# - With CHECK_PLAN_AT_PHASE4=1 and CHECK_PLAN_COMMITTED=<slice IDs> (log-decision.sh sets it for a phase 4 row
#   in the commit form, <slice> committed), each deferred control `control: <file> after <slice>` of the last
#   review-plan-<n>.md, for those slices only, has its file in the run folder.
# - With CHECK_PLAN_FIX_CHECK=1 (log-decision.sh sets it for a phase 6 row that reports a fix check),
#   the same Fix check line and parts rule runs, with the same cutoffs, but not the deferred control
#   files and not the quote rule below. CHECK_PLAN_FIX_ITEMS (words <round>.<item>, separated by
#   spaces) limits the lines and the parts to those items; empty means each item.
# - When analysis-gate.md exists (log-decision.sh copies analysis.md to it at the first phase 4 row)
#   and the run has a phase 4 row (or CHECK_PLAN_AT_PHASE4=1), each criterion line of its
#   `## Acceptance criteria` section whose line differs in analysis.md, or is gone, needs a
#   decisions.tsv row after the first phase 4 row whose decision starts with `criterion change` and
#   names the ID as a whole word. A run with phase 4 rows and no analysis-gate.md needs none.
# - With CHECK_PLAN_AT_PHASE7=1 only, when run.md and a phase 6 row exist: a fix commit (a commit of
#   origin/main..<the branch of the last `- Branch:` line of run.md> whose author time is at or after the
#   minute of the first phase 6 row) that removes a double-quoted text of a criterion line of analysis.md,
#   when no fix commit adds a line that holds the text, needs a decisions.tsv row from the first phase 6
#   row on whose decision starts with `criterion change` and names the ID as a whole word. A text that is
#   empty, or that starts or ends with a space, is a fragment of a nested quote and is skipped. A branch
#   that git does not know fails. A run whose first decisions.tsv row is older than quote_cutoff needs none.
#   The same holds for the pattern of each backticked rg grader of a criterion line (the grader reader of
#   the graders rule below), when the first decisions.tsv row is at or after graders_cutoff: a fix commit
#   that removes a line that the pattern matches, from a file that the command names (each file when it
#   names none), needs the row when no fix commit adds such a line to such a file. The words of the first
#   rg command up to a word that starts with |, ;, &, <, or > are its patterns (-e values, else the first
#   word that is no flag) and its files, folders, and globs. rg itself matches the lines of the commits,
#   without their - or + marker, with the flags -F (also in a bundle such as -Fc, and --fixed-strings), -i,
#   -s, -S, -w, -x, and -P of the grader: a grader with -F matches a literal, one without -F a regex of
#   the Rust dialect (\d, \b, (?i)). A pattern that rg cannot read matches nothing. rg must be on the PATH.
# - Each numbered item under `## Act on` of a review-*.md file has an `Invariant` and a `Siblings`
#   field (lead-judgment.md), and the section has no item in another form. So does each `## Consider`
#   bullet whose text has a `(nit` tag and `taken` (not `not taken`). A nit tagged
#   `no behavior change` needs no field. A review file older than the rule is not checked; one
#   older than the nit rule needs no field for a nit. A Siblings field whose first word is none, n/a,
#   no, or nothing needs `grepped` or an `rg` or `grep` word in its value (the text after its colon,
#   up to the next Invariant, Siblings, or Fix field; the first non-empty next line when the colon ends
#   its line); a review file older than
#   none_cutoff keeps a bare none.
# - Each numbered item under `## Act on` of a review-diff-<n>.md file of a run whose first decisions.tsv
#   row is at or after graders_cutoff also has a `Criteria` field: the IDs of the criteria whose value
#   the fix moves, or none, as the `Criteria:` field of a plan gate change. A `Criteria:` in backticks
#   is a mention of the field, not the field. A nit tagged
#   `no behavior change` needs none. With CHECK_PLAN_AT_PHASE7=1, each ID needs a decisions.tsv row
#   from the first phase 6 row on whose decision starts with `criterion change` and names the ID as a
#   whole word. CHECK_PLAN_CRITERIA_ITEMS (words <round>.<item>, or `all`; log-decision.sh sets it for a
#   code gate close row, a fix check row, and a gate-fix row) runs that row check for those items only.
#   In each mode, a run whose first row is at or after crit_id_cutoff needs each ID to be a criterion ID
#   of analysis.md, or an ID that a criterion change row removes (`C5 dropped`, or a row that names C5
#   before its colon with `new none`; removed, deleted, and gone count as dropped). An ID
#   is a whole word of capitals, digits, and an optional lower-case suffix outside a parenthesis and
#   outside double quotes, so a note or a quoted case text names no ID. A review-plan-<n>.md file and a run with no decisions.tsv row are not checked.
# - Before the first phase 4 row only: each Swift path under Sources/ or Tests/ of a slice `- Check:`
#   line that has the check-sizes.sh limit minus 20 lines or more at origin/main, and that
#   scripts/check-sizes.allow at origin/main does not list, needs a `- Split:` line in that slice
#   that names the file name and either a target .swift file or scripts/check-sizes.allow with a
#   reason. A path that is not on origin/main is new and passes. A run whose first decisions.tsv
#   row is older than the rule is not checked.
# - Each record file `docs/decisions/<n>-<name>.md` that plan.md names, and that is not on
#   origin/main, is a record that the plan makes (also when the run has written it in the work
#   tree). Its number needs an entry "<n> <title> (run <run folder>" on the `Decision numbers`
#   line that `scripts/wiki.py numbers` prints (`scripts/wiki.py reserve --from <file>` adds an
#   entry from a file that the Write tool made), so two parallel runs cannot take one number.
#   With no wiki the check fails: wiki.py names the path, `scripts/wiki.py init`, and
#   DIRIGIBLE_WIKI. Another record with that number in the work tree or on origin/main fails. A
#   cited number with no record file path does not count. A run whose first phase 3 row is older
#   than the rule is not checked.
# - plan.md names each criterion ID of the `## Acceptance criteria` section of analysis.md (up to
#   the next `## ` heading). An ID is the first token of an item line (`- `, `<n>. `) or of a table
#   row, after any `**`: capitals, digits, and an optional lower-case suffix. The sections of plan.md
#   `## Slices`, `## Criteria map` (each may have a suffix after a space), and `## Plan gate changes`
#   or `## Plan gate <n> changes` name it as a whole word, or in a range `C2 to C5` or `C2-C5` of
#   the same prefix (each end may have a suffix: `C4a to C4d`). A run whose first decisions.tsv row
#   is older than the rule is not checked.
# - A table row of plan.md whose Branch (or Branch and worktree) cell starts with `feat/` and whose
#   Lands cell starts with `none` has no Sources/ word in the `- Check:` lines of its slices:
#   scripts/tag-release.sh needs an F-ID (check-governance.sh refuses it at the land). The Slices cell
#   lists slice IDs or a range `L2-S1 to L2-S3`, with backticks dropped; a colon after the ID of a
#   `###` heading is dropped, and the `## Slices` heading may have a suffix. With no Slices column the
#   rule reads each `- Check:` line of the plan. A run whose first decisions.tsv row is older than the rule is not checked.
# - A step of plan.md is no bare bash run of a hook test, which git-guardrails.sh blocks outside
#   .scratchpads/. A step line starts with `- Check:`, `- Red:`, `- Green:`, or `- First test:` (a
#   parenthesis may come before the colon), or has a span that holds a > and is a step, a span after run,
#   runs, or Run (a colon may follow), or a span before fails, fail, exits, exit, passes, pass, or with. A
#   `- Inputs:` line is data. Each backticked span of a step line that starts with a shell word of the
#   code form of agent-guard.sh (the same regex) and <path>.test.sh (NAME=value words may come first), with
#   a path that has no < or > and is not under .scratchpads/, is a step. A span passes when no, not, or
#   never comes before it in its clause (a clause starts after ". ", ;, :, ,, (, or ), or at the line
#   start). A run whose first decisions.tsv row is older than bare_test_cutoff is not checked.
# - A round file review-plan-<n>.md or review-diff-<n>.md has no `## ` heading that starts with an
#   item ID (`## G1:`, `## R2 (`, `## 3.`), also next to `## Act on`, and no `## Fix check` without
#   a `## Act on` heading: each finding is a numbered item under `## Act on` or another verdict
#   section. A round file older than the rule is not checked; a per-lens file is none.
# - A criterion line of the `## Acceptance criteria` section of analysis.md (an item or a table row
#   with an ID) that names a bench (`make bench` or a word that ends in Benchmark) and a time budget
#   in one sentence has a statistic word (p50, p90, p95, p99, median, max; not a part of a name
#   such as WITH_LOCK_MAX_HOLD): a bench time with no statistic cannot be graded. A time budget is
#   under, at most, budget, or takes before a number with ms or s, or a number with ms or s before
#   "or less"; a table row is one sentence, so a compare with main, a fixture length, and a
#   tolerance are no budget. The rule reads the current line only, so a criterion change that drops
#   the bench or the budget passes. A run whose first decisions.tsv row is older than
#   bench_stat_cutoff is not checked.
# - A criterion line of the `## Acceptance criteria` section of analysis.md (its indented lines
#   count) has each backticked rg grader copied whole to the `- Graders:` line of a slice that lists
#   the ID. A grader is a span that starts with `rg ` and has a word after it that does not start
#   with `-`; it ends at the next backtick outside a quoted argument, so a pattern with backticks in
#   quotes stays whole. A slice lists an ID in its `###` heading or a `- Criteria:` line, alone or in
#   a range (`C2 to C5`, `C2-C5`). The `## Criteria map` does not list. A criterion writes a case
#   input in double quotes, so it is no grader. A run whose first decisions.tsv row is older than
#   graders_cutoff is not checked. No check proves that a slice runs its graders.
# - Before the first phase 4 row only (so a later hooks pass log cannot fail the land of a gated plan):
#   the slices of an Agents group, one slice too, cost no more than COMMIT_MIN x 30 s (half the commit
#   hand-off), where COMMIT_MIN is the value of the line `COMMIT_MIN = <n>` of .claude/hooks/agent-clock.sh
#   of this script's tree. A group is `<name> = <slice IDs>`; it ends at `(`, at `;`, at a period followed
#   by a space or the line end, or at the next `<name> =`. A range `S1 to S3` holds each `###` slice from
#   the first to the last ID in heading order. A line with no group that names two or more `###` slice IDs
#   is refused, with a message that asks for the `<name> = <slice IDs>` form, whatever the seconds; a
#   line with fewer than two IDs has no group. The cost of a slice (unit_cost) is the red and green runs:
#   2 x the seconds of each `.test.sh` path of the `$'...'` of its `- Check:` line, plus 2 x S when a path
#   is under Sources/ or Tests/ or is a Support/Resources/<name>.lproj/<table>.strings table (its check
#   runs the reader suites of check-changed.sh), plus V when a path is under Sources/DirigibleApp/ (the app build and the
#   verify copy of the on-screen check). The seconds of a test are the "test-hooks: <test> passed in <s> s"
#   line of the newest (by mtime) logs/hooks-pass.log of a sibling run folder (the folder of the run itself
#   is none). S is the p90 of the hold seconds of the `make test-filter` lines, and V of the `make app` and
#   `scripts/verify-copy.sh` lines, of the build holds log (CHECK_PLAN_HOLDS_LOG, else
#   dirigible-build-holds.log of the git common dir) that started in the 7 days before now. A part with no
#   such time counts 0 s and prints the note "no hold time for <kind>" or "no hook time for <test>"; the
#   check does not fail for it. A slice section with the line `- Locked: <run>/<slice>-locked.sh (red,
#   green)` hands the red and green runs to the lead: its 2 x terms count 0 s, V stays. A name that ends
#   in `-locked.sh` anywhere else changes no cost. A run whose first decisions.tsv row is older than
#   cost_cutoff is not checked.
# - From fixers_cutoff, while decisions.tsv has no phase 7 row and CHECK_PLAN_AT_PHASE7 is unset, each
#   review-diff-<n>.md file with a fix item has the line `Fixers: <name> = <IDs>[; <name> = <IDs>]...`. A fix item
#   is a numbered item under `## Act on` (ID <n>.<k>) or a line `- Fold <r>.<k>` under `## Consider` (ID Fold <r>.<k>);
#   a line under another section, `## Fix check` too, is none. A range of IDs is no form. Each fix item is in one
#   group, each ID is a fix item, and each listed item has a `Check:` line with a `$'...'` path list, as the Check
#   line of a slice. A group costs no more than an Agents group, by unit_cost: a line `Locked: <run>/<id>-locked.sh
#   (red, green)` in an item zeroes its 2 x terms, and `Locked: lead` zeroes nothing. A file is not checked when a
#   phase 6 row after the row `code gate round <n> verdict` starts `gate fix` or `code gate <m> fix`. A run with no
#   decisions.tsv row, or whose first row is older than fixers_cutoff, is not checked.
# - A review-diff-<n>.md file with the line `review: lead <commit>` needs the line `review: lead` in
#   review-plan-1.md, and `scripts/check-changed.sh origin/main`, run at <commit> in a detached worktree of the
#   run tree, must print `review: lead`. <commit> is the commit that the code gate reviewed, so a later commit
#   (the Phase 7 states, screenshots) does not change the verdict. A lead line with no commit, or with a commit
#   that the run tree lacks, fails. The run tree is the worktree of the branch of the last `- Branch:` line of
#   run.md, so the rule reads the run diff from any caller tree. It fails with no such tree and with no
#   changed path there. It runs in each mode.
# - A backticked rg grader of a criterion line (its indented lines count) that has a count flag (-c, --count,
#   or a short bundle with c, such as -Uc) and a parenthesized text right after its closing backtick with
#   `head <value>` (and maybe `base <value>`) is run. A value is `no match`, a count, or `<n> or more`.
#   The count is the sum of the last :-field of each output line of rg --no-config, run with the words of the
#   grader as arguments (no shell) in the run tree. A path word that the run tree lacks counts as no match, so
#   the other paths keep their counts; the run folder is read when no path word is in the run tree. With no
#   worktree of the branch, a grader fails when no path word is in the run folder. A pattern
#   that is no regex (rg exit 2) gives a note and no failure. Only an allow-list of option words runs (-c, --count, -U, --multiline, -i, -F, -w, -P,
#   --, -e with its pattern, and bundles of c, U, i, F, w, P), and a path word has no leading / and no .. part:
#   rg runs a program through --pre and --hostname-bin. Another grader gets a note and is not run, and so does
#   a grader with a pipe after rg: its value is that of the piped command. Head mode
#   (CHECK_PLAN_AT_PHASE7=1, or no variable and a phase 7 row in decisions.tsv, the land check) refuses a count
#   that is not the head value. Span mode (CHECK_PLAN_AT_PHASE4=1) runs only a grader with a base value, and
#   refuses a count that is neither the base value, nor the head value, nor between them (for `or more`: below
#   the base value). A run whose first decisions.tsv row is older than counts_cutoff is not checked.
# It prints each failure and exits 1. scripts/check-plan.test.sh tests it.
set -euo pipefail
[[ $# -eq 1 ]] || { echo "usage: scripts/check-plan.sh <run folder>" >&2; exit 2; }
run="${1%/}"
fail=0
say() { echo "check-plan: $1" >&2; fail=1; }
# Each awk program reads bytes: length, substr, match, and gsub then count one unit, and an awk in a UTF-8 locale
# cannot stop on half a character ("towc: multibyte conversion failure"), which a process substitution hides.
awk() { LC_ALL=C command awk "$@"; }

# Local time at which the rule for the Fix check line parts was written, before its commit (YYYY-MM-DDTHH:MM,
# as decisions.tsv writes it): a run whose first row is older needs none of them.
fixline_cutoff=2026-11-02T04:58
# The same for the rule that a Fix check line proves its claim with a named part (the covers part).
proof_cutoff=2026-12-16T18:26
# The same for the rule on a fix commit that removes a quoted criterion text.
quote_cutoff=2026-11-03T00:00
# The same for the rule that a bench criterion with a time value names a statistic word.
bench_stat_cutoff=2026-11-18T21:30
# The same for the rule that a slice copies the rg graders of its criteria to a - Graders: line, for the
# rg graders of the phase 7 quote rule, and for the Criteria: field of a code gate Act on item.
graders_cutoff=2026-11-19T00:00
# The same for the rule that an Agents group, one slice too, stays under half the commit hand-off by the cost of its red and green runs.
cost_cutoff=2026-12-20T18:21
# The same for the rule that each code gate verdict with a fix item has a Fixers line whose groups stay under half the commit hand-off.
fixers_cutoff=2026-12-20T18:31
# The same for the rule that runs the rg -c graders of analysis.md that state a head value.
counts_cutoff=2026-12-04T17:00
# The same for the rule that a Criteria: ID of a code gate Act on item is a criterion ID of analysis.md.
crit_id_cutoff=2026-12-06T07:30
# The same for the rule that a plan.md step is no bare bash run of a hook test.
bare_test_cutoff=2026-12-06T08:01

# run_branch: the branch of the last `- Branch:` line of run.md, or nothing.
run_branch() { grep '^- Branch:' "$run/run.md" 2>/dev/null | tail -n 1 | sed -E 's/^- Branch: *//; s/[ ,].*$//; s/`//g' || true; }
landings=0 later=""
# hold_p90 <regex>: the p90 (nearest rank) of the hold seconds of the build holds log lines that started in the
# 7 days before now and whose command matches <regex>. It prints nothing for no such line or no log.
hold_p90() {
    local log="${CHECK_PLAN_HOLDS_LOG:-}" since
    if [[ -z "$log" ]]; then
        log="$(git -C "$(dirname "$0")" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
        [[ -z "$log" ]] || log+=/dirigible-build-holds.log
    fi
    [[ -f "$log" ]] || return 0
    since="$(date -r $(($(date +%s) - 7 * 86400)) +%FT%T)"
    awk -F'\t' -v since="$since" -v re="$1" '$1 >= since && $2 ~ /^[0-9]+$/ && $3 ~ re { print $2 }' "$log" | sort -n |
        awk '{ a[NR] = $1 } END { if (NR) print a[int((9 * NR + 9) / 10)] }'
}
# unit_cost <unit text> <paths joined by |> <label>: sets unit_secs to the seconds that the red and green runs
# of one unit (a slice) take, and notes each part with no time. The unit text has a line `Locked: <file>-locked.sh
# (red, green)`, with an optional `- ` before it, when the lead runs the red and green steps: the 2 x terms are 0.
# The p90 of a hold kind is read once for the run, in this shell, so its note shows once.
hold_s="" hold_v="" hold_s_read="" hold_v_read="" commit_min="" agents_abs="" agents_logs=()
unit_cost() {
    local text="$1" paths="$2" label="$3" line path seen=" " hook_secs
    local locked=0 src=0 app=0 tests_secs=0 locked_re='^[[:space:]]*(- )?Locked: [^[:space:]]*-locked[.]sh \(red, green\)'
    local -a plist
    while IFS= read -r line; do
        if [[ "$line" =~ $locked_re ]]; then locked=1; fi
    done <<<"$text"
    IFS='|' read -ra plist <<<"$paths"
    ((${#plist[@]})) || plist=("")
    for path in "${plist[@]}"; do
        if [[ "$path" == Sources/* || "$path" == Tests/* || "$path" == Support/Resources/*.lproj/*.strings ]]; then src=1; fi
        if [[ "$path" == Sources/DirigibleApp/* ]]; then app=1; fi
        [[ "$path" == *.test.sh && "$seen" != *" $path "* ]] || continue
        seen+="$path "
        ((locked == 0)) || continue
        hook_secs=""
        if ((${#agents_logs[@]})); then
            hook_secs="$(awk -v p="test-hooks: $path passed in " 'index($0, p) == 1 { s = substr($0, length(p) + 1); if (s ~ /^[0-9]+ s$/) { sub(/ s$/, "", s); print s + 0; exit } }' "${agents_logs[@]}" </dev/null || true)"
        fi
        if [[ -z "$hook_secs" ]]; then
            echo "check-plan: no hook time for $path ($label)" >&2
            hook_secs=0
        fi
        tests_secs=$((tests_secs + hook_secs))
    done
    unit_secs=$((2 * tests_secs))
    if ((src && !locked)); then
        if [[ -z "$hold_s_read" ]]; then
            hold_s="$(hold_p90 '^make test-filter( |$)')" hold_s_read=1
            [[ -n "$hold_s" ]] || { echo "check-plan: no hold time for make test-filter" >&2; hold_s=0; }
        fi
        unit_secs=$((unit_secs + 2 * hold_s))
    fi
    if ((app)); then
        if [[ -z "$hold_v_read" ]]; then
            hold_v="$(hold_p90 '^(make app|scripts/verify-copy[.]sh)( |$)')" hold_v_read=1
            [[ -n "$hold_v" ]] || { echo "check-plan: no hold time for make app" >&2; hold_v=0; }
        fi
        unit_secs=$((unit_secs + hold_v))
    fi
}
# sibling_logs: fills agents_logs once with the hooks pass logs of the sibling run folders, newest first.
sibling_logs() {
    [[ -z "$agents_abs" ]] || return 0
    agents_abs="$(cd "$run" && pwd)"
    while IFS= read -r agents_log; do
        agents_logs+=("$agents_log")
    done < <(ls -t "${agents_abs%/*}"/*/logs/hooks-pass.log 2>/dev/null | grep -vxF "$agents_abs/logs/hooks-pass.log")
}
# read_commit_min: sets commit_min once from the COMMIT_MIN line of agent-clock.sh of this script's tree, or leaves it empty.
read_commit_min() {
    [[ -n "$commit_min" ]] ||
        commit_min="$(sed -n 's/^COMMIT_MIN = \([0-9][0-9]*\)$/\1/p' "$root/.claude/hooks/agent-clock.sh" 2>/dev/null | head -1 || true)"
}
# fixers_check <review-diff-<round>.md file> <round>: refuses a fix item with no group or in two groups, an ID that
# is no fix item, a listed item with no Check path list, and a Fixers group over half the commit hand-off.
# The awk prints "M<TAB>message" for a refusal, "G<TAB>name<TAB>IDs joined by |" for a group, "C<TAB>ID<TAB>paths"
# (joined by |) for an item with a Check path list, and "L<TAB>ID<TAB>line" for each Locked line of an item.
fixers_check() {
    local name="${1##*/}" in kind a b id gids idlist detail total gpaths glocked
    local -a gitems
    in="$(awk -v round="$2" -v name="$name" '
        function trim(s) { sub(/^[[:space:]]+/, "", s); sub(/[[:space:]]+$/, "", s); return s }
        function item(i) { id = i; if (!(id in isfix)) { isfix[id] = 1; order[++ni] = id } }
        /^## / { sec = ($0 ~ /^## Act on/) ? "act" : ($0 ~ /^## Consider/) ? "consider" : ""; id = ""; next }
        !fixers && /^(- )?Fixers:/ { fixers = 1; body = $0; sub(/^(- )?Fixers:[[:space:]]*/, "", body); next }
        sec == "act" && /^[0-9]+\. / { k = $0; sub(/\..*/, "", k); item(round "." (k + 0)); next }
        sec == "consider" && /^- Fold [0-9]+\.[0-9]+/ { match($0, /Fold [0-9]+\.[0-9]+/); item(substr($0, RSTART, RLENGTH)); next }
        sec == "consider" && /^[-*] / && !/^- (Check|Locked):/ { id = ""; next }
        id == "" { next }
        /^[[:space:]]*(- )?Locked:/ { print "L\t" id "\t" $0 }
        /^[[:space:]]*(- )?Check:/ {
            s = $0; p = ""
            while (match(s, /\$\047[^\047]*\047/)) {
                q = substr(s, RSTART + 2, RLENGTH - 3); gsub(/\\n/, "|", q)
                if (q != "") p = p (p == "" ? "" : "|") q
                s = substr(s, RSTART + RLENGTH)
            }
            if (p != "") { has[id] = 1; print "C\t" id "\t" p }
        }
        END {
            if (!ni) exit
            if (!fixers) {
                print "M\t" name " has a fix item and no Fixers line; write one line: Fixers: <name> = <IDs>[; <name> = <IDs>] (an ID is <round>.<item> of ## Act on, or Fold <round>.<item> of ## Consider)"
                exit
            }
            ng = split(body, seg, ";")
            for (g = 1; g <= ng; g++) {
                if (!match(seg[g], /^[[:space:]]*[A-Za-z0-9_-]+ = /)) continue
                gname = seg[g]; sub(/ = .*$/, "", gname); gname = trim(gname)
                rest = substr(seg[g], RSTART + RLENGTH); gids = ""
                while (match(rest, /(Fold[[:space:]]+)?[0-9]+\.[0-9]+/)) {
                    tok = substr(rest, RSTART, RLENGTH); gsub(/[[:space:]]+/, " ", tok)
                    rest = substr(rest, RSTART + RLENGTH)
                    if (!(tok in isfix)) { print "M\t" name ": the Fixers line names " tok ", which is no fix item (a numbered item of ## Act on, or a line - Fold <round>.<item> of ## Consider)"; continue }
                    if ((tok in owner) && owner[tok] == gname) continue
                    if (tok in owner) print "M\t" name ": fix item " tok " is in two Fixers groups (" owner[tok] ", " gname "); write it in one group"
                    else owner[tok] = gname
                    gids = gids (gids == "" ? "" : "|") tok
                }
                if (gids != "") print "G\t" gname "\t" gids
            }
            for (i = 1; i <= ni; i++) {
                if (!(order[i] in owner)) print "M\t" name ": fix item " order[i] " is in no Fixers group; write it in a group of the Fixers line"
                else if (!has[order[i]]) print "M\t" name ": fix item " order[i] " has no Check: line with a path list; write Check: `scripts/check-changed.sh --paths <<<$\047<path>\\n<path>\047`, as the Check line of a slice"
            }
        }' "$1")"
    sibling_logs
    root="$(cd "$(dirname "$0")/.." && pwd)"
    while IFS=$'\t' read -r kind a b; do
        if [[ "$kind" == M ]]; then say "$a"; fi
        [[ "$kind" == G ]] || continue
        total=0 detail="" idlist=""
        IFS='|' read -ra gitems <<<"$b"
        for id in "${gitems[@]}"; do
            gpaths="$(awk -F'\t' -v id="$id" '$1 == "C" && $2 == id { print $3; exit }' <<<"$in")"
            glocked="$(awk -F'\t' -v id="$id" '$1 == "L" && $2 == id { print $3 }' <<<"$in")"
            unit_cost "$glocked" "$gpaths" "item $id"
            total=$((total + unit_secs)) detail+="${detail:+, }$id $unit_secs s" idlist+="${idlist:+, }$id"
        done
        ((total > 0)) || continue
        read_commit_min
        if [[ -z "$commit_min" ]]; then
            say "$name: a Fixers group has seconds, and $root/.claude/hooks/agent-clock.sh has no COMMIT_MIN = <n> line to compare them with"
            break
        fi
        ((total <= commit_min * 30)) ||
            say "$name: Fixers group $a ($idlist) runs $(((total + 59) / 60)) min ($detail), over $(((commit_min * 30 + 59) / 60)) min, half the commit hand-off of .claude/hooks/agent-clock.sh: split the group, or hand its red and green runs to the lead with the field Locked: <run>/<id>-locked.sh (red, green)"
    done <<<"$in"
}

# The awk functions that read the criterion IDs of analysis.md: the undotted ID of a criterion line, the
# parse of an ID, and the ranges "C2 to C5" and "C2-C5" of a listing text. load_criteria keeps the dotted
# rule of its own. A program is "$crit_awk" followed by its own text.
# A global used the other way in a program makes awk exit 2: check-plan.test.sh fails a case on an awk: line.
crit_awk='
# crit_id(line): the ID of a criterion line (a line that starts with "- ", "<n>. ", or "|"), else "".
function crit_id(line,  t) {
    if (line !~ /^(- |[0-9]+\. |\|)/) return ""
    t = line; sub(/^(- |[0-9]+\. |\|)[*[:space:]]*/, "", t)
    if (!match(t, /^[A-Z]+[0-9]+[a-z]*/) || substr(t, RLENGTH + 1, 1) ~ /[A-Za-z0-9]/) return ""
    return substr(t, 1, RLENGTH)
}
# parse(id): prefix gp, number gn, and lower-case suffix gs of a criterion ID.
function parse(id) {
    gp = id; sub(/[0-9]+[a-z]*$/, "", gp)
    gn = id; sub(/^[A-Z]+/, "", gn); gn += 0
    gs = id; sub(/^[A-Z]+[0-9]+/, "", gs)
}
# ranges(s): the ranges "C2 to C5" and "C2-C5" of the listing text ltext[s].
function ranges(s,  rest, r, e, p, ln, lsf) {
    rest = ltext[s]
    while (match(rest, /[A-Z]+[0-9]+[a-z]*( to |-)[A-Z]+[0-9]+[a-z]*/)) {
        r = substr(rest, RSTART, RLENGTH); rest = substr(rest, RSTART + RLENGTH)
        gsub(/ to |-/, " ", r); split(r, e, " ")
        parse(e[1]); p = gp; ln = gn; lsf = gs
        parse(e[2])
        if (p != gp) continue
        nr[s]++; rp[s, nr[s]] = p; lo[s, nr[s]] = ln; los[s, nr[s]] = lsf; hi[s, nr[s]] = gn; his[s, nr[s]] = gs
    }
}
# lists(s, id): ltext[s] names id, alone or in a range that ranges(s) read.
function lists(s, id,  k) {
    if (ltext[s] ~ ("(^|[^A-Za-z0-9])" id "([^A-Za-z0-9]|$)")) return 1
    parse(id)
    for (k = 1; k <= nr[s]; k++)
        if (rp[s, k] == gp && (gn > lo[s, k] || (gn == lo[s, k] && gs >= los[s, k])) && (gn < hi[s, k] || (gn == hi[s, k] && (his[s, k] == "" || gs <= his[s, k])))) return 1
    return 0
}
'

# The awk functions that read the criteria of analysis.md and the rg graders of a criterion line. A program is
# "$rg_awk" followed by its own text; the string starts with crit_awk.
rg_awk="$crit_awk"'
function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
# criteria(file): fill order[1..no] with the ID of each criterion line of the ## Acceptance criteria
# section of file, and ctext[id] with its line and its indented lines.
function criteria(file,  line, inside, cur, id) {
    while ((getline line < file) > 0) {
        if (line ~ /^## /) { inside = (line ~ /^## Acceptance criteria[[:space:]]*$/); cur = ""; continue }
        if (!inside || line ~ /^[[:space:]]*$/) continue
        if (line ~ /^[[:space:]]/) { if (cur != "") ctext[cur] = ctext[cur] " " line; continue }
        cur = ""
        id = crit_id(line)
        if (id == "" || id in ctext) continue
        cur = id; order[++no] = id; ctext[id] = line
    }
    close(file)
}
# graders(s, out): fill out[1..n] with each rg grader of s, and gafter[1..n] with the text of s after its
# closing backtick, and return n. A span opens at a
# backtick and starts with "rg ". It ends at the next backtick outside a quoted argument, or at
# the next backtick when a quote stays open. A span with no word after rg that does not start
# with "-" (rg -c) is no grader.
function graders(s, out,  n, len, i, j, c, q, t, k, w, m, ok) {
    split("", out); n = 0; len = length(s); i = 1
    while (i <= len) {
        if (substr(s, i, 1) != "`") { i++; continue }
        if (substr(s, i + 1, 3) != "rg ") {
            j = index(substr(s, i + 1), "`")
            if (!j) break
            i += j + 1; continue
        }
        q = ""; j = i + 1
        while (j <= len) {
            c = substr(s, j, 1)
            if (q != "") { if (c == q) q = "" }
            else if (c == "\047" || c == "\"") q = c
            else if (c == "`") break
            j++
        }
        if (j > len) { j = index(substr(s, i + 1), "`"); if (!j) break; j += i }
        t = trim(substr(s, i + 1, j - i - 1)); i = j + 1
        k = split(substr(t, 3), w, /[[:space:]]+/); ok = 0
        for (m = 1; m <= k; m++) if (w[m] != "" && w[m] !~ /^-/) ok = 1
        if (ok) { out[++n] = t; gafter[n] = substr(s, i) }
    }
    return n
}
# slice_graders(plan): read the ### slices of plan.md: ns, the slice ID sid[s], the listing text ltext[s] with its
# ranges, and held[s, grader] for each rg grader of its "- Graders:" line.
function slice_graders(plan,  line, inslices, mode, gline, s, n, m, g, w) {
    while ((getline line < plan) > 0) {
        if (line ~ /^## /) { inslices = (line ~ /^## Slices([[:space:]].*)?$/); mode = ""; continue }
        if (!inslices) continue
        if (line ~ /^### /) { split(line, w, " "); gsub(/`/, "", w[2]); sub(/:$/, "", w[2]); sid[++ns] = w[2]; ltext[ns] = line; gline[ns] = ""; mode = ""; continue }
        if (!ns) continue
        if (line ~ /^- Criteria:/) { ltext[ns] = ltext[ns] "\n" line; mode = "c"; continue }
        if (line ~ /^- Graders:/) { gline[ns] = gline[ns] " " line; mode = "g"; continue }
        if (line ~ /^[[:space:]]+[^[:space:]]/ && mode == "c") { ltext[ns] = ltext[ns] "\n" line; continue }
        if (line ~ /^[[:space:]]+[^[:space:]]/ && mode == "g") { gline[ns] = gline[ns] " " line; continue }
        mode = ""
    }
    close(plan)
    for (s = 1; s <= ns; s++) {
        ranges(s)
        n = graders(gline[s], g)
        for (m = 1; m <= n; m++) held[s, g[m]] = 1
    }
}
# words(s, w): split s into shell words in w[1..n] (quotes and backslashes removed), and return n.
function words(s, w,  n, len, i, c, q, cur, has, x) {
    split("", w); n = 0; len = length(s); q = ""; cur = ""; has = 0
    for (i = 1; i <= len; i++) {
        c = substr(s, i, 1)
        if (q == "\047") { if (c == q) q = ""; else cur = cur c; continue }
        if (q == "\"") {
            x = substr(s, i + 1, 1)
            if (c == "\"") q = ""
            else if (c == "\\" && x != "" && index("\"\\$`", x)) { cur = cur x; i++ }
            else cur = cur c
            continue
        }
        if (c == "\047" || c == "\"") { q = c; has = 1; continue }
        if (c == "\\") { cur = cur substr(s, i + 1, 1); i++; has = 1; continue }
        if (c ~ /[[:space:]]/) { if (has) w[++n] = cur; cur = ""; has = 0; continue }
        cur = cur c; has = 1
    }
    if (has) w[++n] = cur
    return n
}
# shq(s): s as one single-quoted shell word.
function shq(s,  out, j) {
    out = ""
    while ((j = index(s, "\047")) > 0) { out = out substr(s, 1, j - 1) "\047\\\047\047"; s = substr(s, j + 1) }
    return "\047" out s "\047"
}
# rgread(cmd): read the first rg command of cmd. It sets rgpat[1..rgnp] (the patterns: -e values, else the
# first word that is no flag), rgpath[1..rgnq] (the file words, up to a word that starts with |, ;, &, <,
# or >), and rgopts (the flags that change what matches, written as rg gets them: -F -i -s -S -w -x -P).
function rgread(cmd,  w, n, i, x, k, ch, val, dd, pos, npos, long) {
    n = words(cmd, w); rgnp = 0; rgnq = 0; rgopts = ""; dd = 0; npos = 0; split("", pos)
    for (i = 2; i <= n; i++) {
        x = w[i]
        if (!dd && x ~ /^([0-9]?>|[|;&<])/) break
        if (dd || x !~ /^-./) { pos[++npos] = x; continue }
        if (x == "--") { dd = 1; continue }
        if (x ~ /^--/) {
            long = x; val = ""
            if (index(x, "=")) { long = substr(x, 1, index(x, "=") - 1); val = substr(x, index(x, "=") + 1) }
            if (long == "--fixed-strings") rgopts = rgopts " -F"
            else if (long == "--ignore-case") rgopts = rgopts " -i"
            else if (long == "--case-sensitive") rgopts = rgopts " -s"
            else if (long == "--smart-case") rgopts = rgopts " -S"
            else if (long == "--word-regexp") rgopts = rgopts " -w"
            else if (long == "--line-regexp") rgopts = rgopts " -x"
            else if (long == "--pcre2") rgopts = rgopts " -P"
            else if (long ~ /^--(regexp|glob|iglob|type|type-not|type-add|max-count|after-context|before-context|context|max-depth|maxdepth|replace|threads|file|encoding|sort|sortr|max-columns|colors|pre|pre-glob|engine|path-separator|ignore-file|max-filesize|dfa-size-limit|regex-size-limit|context-separator|field-context-separator|field-match-separator|hyperlink-format|generate)$/) {
                if (val == "" && !index(x, "=")) val = w[++i]
                if (long == "--regexp") rgpat[++rgnp] = val
            }
            continue
        }
        for (k = 2; k <= length(x); k++) {
            ch = substr(x, k, 1)
            if (ch == "F" || ch == "i" || ch == "s" || ch == "S" || ch == "w" || ch == "x" || ch == "P") rgopts = rgopts " -" ch
            else if (index("efgtTABCmjMEdr", ch)) {
                val = substr(x, k + 1)
                if (val == "") val = w[++i]
                if (ch == "e") rgpat[++rgnp] = val
                break
            }
        }
    }
    k = 1
    if (!rgnp && npos) rgpat[++rgnp] = pos[k++]
    for (; k <= npos; k++) { x = pos[k]; sub(/^\.\//, "", x); sub(/\/+$/, "", x); if (x != "" && x != ".") rgpath[++rgnq] = x }
}
# named(file, p): file is the file, a file under the folder, or a match of the glob p.
function named(file, p,  g, j, c) {
    if (file == p || index(file, p "/") == 1) return 1
    if (p !~ /[*?]/) return 0
    g = ""
    for (j = 1; j <= length(p); j++) {
        c = substr(p, j, 1)
        if (c == "*") { if (substr(p, j + 1, 1) == "*") { g = g ".*"; j++ } else g = g "[^/]*" }
        else if (c == "?") g = g "[^/]"
        else if (index(".+()[]{}^$|\\", c)) g = g "\\" c
        else g = g c
    }
    return file ~ ("^" g "$")
}
'

# The awk text that reads the landings table of plan.md (a table with a Branch and a Lands column): name[r], br[r],
# lands[r], and spec[r] (the Slices cell) of row r of rows, and ids[] with each slice ID of the ### headings.
# A program is "$landings_awk" followed by its own text.
landings_awk='
function num(id) { match(id, /[0-9]+[a-z]*$/); return substr(id, RSTART, RLENGTH) + 0 }
function prefix(id) { sub(/[0-9]+[a-z]*$/, "", id); return id }
# listed(id, spec): id is a slice ID of the Slices cell: a listed ID, or inside "A to B" of one prefix.
function listed(id, spec,  k, i, t) {
    gsub(/ to /, " ~ ", spec); k = split(spec, t, /[[:space:],;]+/)
    for (i = 1; i <= k; i++) {
        if (t[i] == id) return 1
        if (t[i + 1] == "~" && prefix(t[i]) == prefix(id) && num(id) >= num(t[i]) && num(id) <= num(t[i + 2])) return 1
    }
    return 0
}
/^## / { inslices = ($0 ~ /^## Slices([[:space:]].*)?$/); table = 0 }
inslices && /^### / { slice = $2; gsub(/`/, "", slice); sub(/:$/, "", slice); ids[slice] = 1; next }
/^\|/ {
    line = $0; gsub(/\\\|/, "\001", line); n = split(line, cell, "|")
    for (i = 2; i < n; i++) gsub(/^[[:space:]]+|[[:space:]]+$/, "", cell[i])
    if (!table) {
        table = 1; bc = lc = sc = 0
        for (i = 2; i < n; i++) {
            if (cell[i] == "Branch" || cell[i] == "Branch and worktree") bc = i
            if (cell[i] == "Lands") lc = i
            if (cell[i] == "Slices") sc = i
        }
        next
    }
    if (!bc || !lc || cell[2] ~ /^-+$/) next
    rows++; name[rows] = cell[2]; br[rows] = cell[bc]; lands[rows] = cell[lc]; spec[rows] = sc ? cell[sc] : ""
    gsub(/`/, "", br[rows]); gsub(/`/, "", spec[rows])
    next
}
!/^### / { table = 0 }
'

# fix_lines <plan|diff> <lines|parts|files>: read the ## Fix check of the last round file review-<kind>-<n>.md.
# lines (plan gate): a "- <round>.<item>" line for each Act on item of each round file, the new failure part
# of each line, and the control of each item that a criterion change row or a Plan gate changes item names.
# parts (code gate): the new failure part of each line, of the items of CHECK_PLAN_FIX_ITEMS when it is set; from
# proof_cutoff, also a line for each such item, and the covers part of an each or every Invariant (here and in lines).
# From proof_cutoff, lines and parts also need the revert part of a demonstrated item and a red log for it.
# From proof_cutoff, lines also refuses a Plan gate changes start or a criterion change row that names no Act on item of its round
# or no known start form (a row that starts "correcting row" and names the same (plan gate <r> item <n>) clears the row), and
# a Fold <r>.<k> item with no "- Fold <r>.<k>" line; a Fold line has the parts of a control line.
# files (phase 7): the file of each deferred control, and of each revert after a slice, with a red last result line,
# but none of a slice of $later.
# committed (a phase 4 commit row): the same files after a slice of CHECK_PLAN_COMMITTED.
fix_lines() {
    local kind="$1" mode="$2" files="" last_file="" last=0 file n msg proof=0
    [[ -z "$start" || ! "$start" < "$proof_cutoff" ]] && proof=1
    for file in "$run"/review-"$kind"-*.md; do
        [[ "${file##*/}" =~ ^review-$kind-([0-9]+)\.md$ ]] || continue
        n=$((10#${BASH_REMATCH[1]}))
        files+="$file"$'\n'
        ((n > last)) && { last=$n; last_file="$file"; }
    done
    ((last)) || return 0
    while IFS= read -r msg; do say "$msg"; done < <(FIX_FILES="$files" FIX_ITEMS="${CHECK_PLAN_FIX_ITEMS:-}" FIX_COMMITTED="${CHECK_PLAN_COMMITTED:-}" FIX_LATER="$later" awk -v run="$run" -v last_file="$last_file" -v mode="$mode" -v proof="$proof" '
        function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
        # mask(s): s with each backtick span turned into # characters: a part name in backticks is text.
        function mask(s,  t) {
            while (match(s, /`[^`]*`/)) { t = substr(s, RSTART, RLENGTH); gsub(/./, "#", t); s = substr(s, 1, RSTART - 1) t substr(s, RSTART + RLENGTH) }
            return s
        }
        # pfind(line, name, from): the position at or after from of the part name (or of any part name when name is
        # empty) outside backticks, at a word start: at the line start, or after a character that is no letter, digit, _, or -.
        function pfind(line, name, from,  s) {
            if (!match(mask(substr(line, from)), "(^|[^[:alnum:]_-])(" (name == "" ? "new failure|control|covers|revert" : name) "):")) return 0
            s = RSTART
            if (substr(line, from + s - 1, 1) !~ /[[:alnum:]_-]/) s++
            return from + s - 1
        }
        # part(line, name, semi): the text of the part name: it ends at the next part name, and at ";" when semi is 1.
        # Sets hasp to 1 when the line has the part.
        function part(line, name, semi,  i, j, t) {
            i = pfind(line, name, 1); hasp = (i > 0)
            if (!i) return ""
            t = substr(line, i + length(name) + 1)
            j = pfind(t, "", 1); if (j) t = substr(t, 1, j - 1)
            if (semi) { j = index(t, ";"); if (j) t = substr(t, 1, j - 1) }
            return t
        }
        # nf_ok(line): the text after "new failure:" is not empty, and "none" has ": <reason>" after it.
        function nf_ok(line,  t) {
            t = trim(part(line, "new failure", 0))
            if (!hasp) return 0
            if (tolower(t) ~ /^none([^[:alnum:]]|$)/) return substr(t, 5) ~ /^[[:space:]]*:[[:space:]]*[[:alnum:]]/
            return t ~ /[[:alnum:]]/
        }
        # ctl(line): the text of the control part.
        function ctl(line,  t) {
            t = part(line, "control", 1)
            if (!hasp) return ""
            gsub(/`/, "", t); t = trim(t); sub(/[.]$/, "", t)
            return t
        }
        # covcheck(line): 0 for no covers part of the form "<k> of <n>" with n over 0, 1 for k equal to n, 2 for any other k.
        # Sets ck and cn.
        function covcheck(line,  t, cw) {
            t = trim(part(line, "covers", 1))
            if (!hasp || !match(t, /^[0-9]+[[:space:]]+of[[:space:]]+[0-9]+([^[:alnum:]]|$)/)) return 0
            split(t, cw, /[^0-9]+/); ck = cw[1] + 0; cn = cw[2] + 0
            return cn > 0 ? (ck == cn ? 1 : 2) : 0
        }
        # demo(line): the first parenthesis of an Act on item line (its tag) has the word demonstrated, with no
        # "not" right before it.
        function demo(line,  t, ws) {
            if (!match(line, /\([^)]*\)/)) return 0
            t = tolower(substr(line, RSTART + 1, RLENGTH - 2))
            while (match(t, /(^|[^[:alnum:]_-])demonstrated([^[:alnum:]_-]|$)/)) {
                ws = (substr(t, RSTART, 12) == "demonstrated") ? RSTART : RSTART + 1
                if (substr(t, 1, ws - 1) !~ /(^|[^[:alnum:]_-])not[[:space:]]+$/) return 1
                t = substr(t, ws + 12)
            }
            return 0
        }
        # rev(line): the form of the revert part: "a" for "<logs/ or probes/ path> exit <n>" with n over 0, or
        # "<path> FAIL"; "b" for "<path> after <slice ID of plan.md>"; else "". After the form, the part may go on with
        # a note in parentheses or a comma and more text. Sets rpath, rres (exit <n> or FAIL), and rslice.
        function tailok(tl) { return tl == "" || tl ~ /^[[:space:]]*[(,]/ }
        function rev(line,  t, r, n, tl) {
            rpath = rres = rslice = ""
            t = part(line, "revert", 1)
            if (!hasp) return ""
            gsub(/`/, "", t); t = trim(t); sub(/[.]$/, "", t)
            if (!match(t, /^[^[:space:]]+/)) return ""
            rpath = substr(t, 1, RLENGTH); r = trim(substr(t, RLENGTH + 1))
            if (rpath !~ /^(logs|probes)\/[^[:space:]]+$/ || rpath ~ /(^|\/)\.\.(\/|$)/) return ""
            if (match(r, /^exit[[:space:]]+[0-9]+/)) {
                n = substr(r, 1, RLENGTH); tl = substr(r, RLENGTH + 1); gsub(/[^0-9]/, "", n); n += 0
                if (n > 0 && tailok(tl)) { rres = "exit " n; return "a" }
            } else if (match(r, /^FAIL/)) {
                tl = substr(r, RLENGTH + 1)
                if (tailok(tl)) { rres = "FAIL"; return "a" }
            } else if (match(r, /^after[[:space:]]+[^[:space:],(]+/)) {
                n = substr(r, 1, RLENGTH); tl = substr(r, RLENGTH + 1); sub(/^after[[:space:]]+/, "", n)
                if ((n in slice) && tailok(tl)) { rslice = n; return "b" }
            }
            return ""
        }
        # lastres(path): reads the file in the run folder; sets rlast to its last result line (the last line with exit <n>
        # or Error <n>, or with the word FAIL, PASS, or passed; empty for none), and returns 0 when the file is not there.
        function lastres(path,  f, l, r) {
            f = run "/" path; rlast = ""
            r = (getline l < f)
            if (r < 0) return 0
            while (r > 0) {
                if (l ~ /(^|[^[:alnum:]_])(exit|Error) [0-9]+([^[:alnum:]_]|$)/ || l ~ /(^|[^[:alnum:]_])(FAIL|PASS|passed)([^[:alnum:]_]|$)/) rlast = trim(l)
                r = (getline l < f)
            }
            close(f)
            return 1
        }
        # isred(want): rlast is red and equals want: "FAIL" takes the word FAIL, "exit <n>" takes exit <n> or Error <n>, and
        # an empty want takes any red result (the word FAIL, or exit <n> or Error <n> with n over 0). A zero count is no
        # FAIL: a 0 before FAIL ("0 FAIL"), or FAIL with = or : and a 0 that ends the line or the field ("FAIL=0", "FAIL: 0").
        # "FAIL: <text>" is the name of a failed check, so "FAIL: 0 != 1" stays red. A red token has a non-word character
        # or the line start on its left, and an exit or Error number ends at a non-word character.
        function isred(want,  s, v) {
            if (rlast == "") return 0
            s = rlast
            while (gsub(/(^|[[:space:](,;])0[[:space:]]+FAIL([^[:alnum:]_]|$)/, " ", s) + gsub(/(^|[^[:alnum:]_])FAIL[=:]0([[:space:],;)]|$)/, " ", s) + gsub(/(^|[^[:alnum:]_])FAIL[=:][[:space:]]+0[[:space:]]*([,;)]|$)/, " ", s)) {}
            if ((want == "FAIL" || want == "") && s ~ /(^|[^[:alnum:]_])FAIL([^[:alnum:]_]|$)/) return 1
            if (want == "FAIL") return 0
            s = rlast
            while (match(s, /(^|[^[:alnum:]_])(exit|Error) [0-9]+([^[:alnum:]_]|$)/)) {
                v = substr(s, RSTART, RLENGTH); gsub(/[^0-9]/, "", v); v += 0
                if (v > 0 && (want == "" || want == "exit " v)) return 1
                s = substr(s, RSTART + RLENGTH)
            }
            return 0
        }
        # revfile(key, want, verb): the revert file of a Fix check line exists in the run folder and ends in a red result.
        function revfile(key, want, verb) {
            if (!lastres(rpath))
                print lastname ": the Fix check line for " key " " verb " " rpath ", and " rpath " is not in the run folder; run the control or the grader with the fix reverted, and save its log there"
            else if (!isred(want))
                print lastname ": the Fix check line for " key " " verb " " rpath ", and " rpath " has no " (want == "" ? "red last result line" : "last result line that equals " want) " (last result line: " (rlast == "" ? "none" : rlast) "); save the log of the run with the fix reverted, with its result line last"
        }
        # lead(v): v with the leading -, *, backtick, quote, and space characters dropped.
        function lead(v) { while (v != "" && index("-*`\"\047 \t", substr(v, 1, 1))) v = substr(v, 2); return v }
        # eachinv(text): the Invariant field of an Act on item starts with each or every. Its value is the rest of its
        # line, or the first non-empty next line, read after the backtick spans are masked.
        function eachinv(text,  n, L, i, j, v) {
            n = split(text, L, "\n")
            for (i = 1; i <= n; i++) {
                if (!match(mask(L[i]), /Invariant[*[:space:]]*(\([^)]*\))?[*[:space:]]*:/)) continue
                v = lead(substr(L[i], RSTART + RLENGTH))
                for (j = i + 1; v == "" && j <= n; j++) v = lead(L[j])
                return tolower(v) ~ /^(each|every)([^[:alnum:]]|$)/
            }
            return 0
        }
        function eachitem(key, text) { if (key != "" && eachinv(text)) eachkey[key] = 1 }
        # form(c): "a" for "<path> <result>", "b" for "<path> after <slice>", else "". Sets cpath.
        function form(c,  n, t) {
            n = split(c, t, /[[:space:]]+/); cpath = t[1]; cslice = t[3]
            if (cpath !~ /^(logs|probes)\/[^[:space:]]+$/ || cpath ~ /(^|\/)\.\.(\/|$)/) return ""
            if (n == 3 && t[2] == "after") return (t[3] in slice) ? "b" : ""
            if (n == 3 && t[2] == "exit" && t[3] ~ /^[0-9]+$/) return "a"
            if (n == 4 && t[2] ~ /^[0-9]+$/ && t[3] == "of" && t[4] ~ /^[0-9]+$/) return "a"
            if (n == 2 && (t[2] == "PASS" || t[2] == "FAIL")) return "a"
            return ""
        }
        function exists(path,  r) { r = (getline junk < (run "/" path)); close(run "/" path); return r >= 0 }
        # flush_item: a Plan gate changes item with a Criteria ID names the gate item that its start gives: Act on <n>,
        # Gate <r> item <n>, or Plan gate <r> item <n> (key <r>.<n> in need), or Fold <r>.<k> (key "Fold <r>.<k>" in fneed).
        # From proof_cutoff, the lines mode refuses any other start.
        function flush_item(  v, s, o, w, k) {
            if (!pitem) return
            pitem = 0
            if (ptext !~ /Criteria[*]*:/) return
            v = ptext; sub(/.*Criteria[*]*:/, "", v); sub(/\n.*/, "", v)
            if (!match(v, /[A-Z]+[0-9]+[a-z]*/)) return
            o = ptext; sub(/^(- |[0-9]+\. )[*[:space:]]*/, "", o); s = tolower(o)
            k = ""
            if (match(s, /^act on [0-9]+/)) { split(substr(s, RSTART, RLENGTH), w, " "); k = pround "." (w[3] + 0) }
            else if (match(s, /^gate [0-9]+ item [0-9]+/)) { split(substr(s, RSTART, RLENGTH), w, " "); k = (w[2] + 0) "." (w[4] + 0) }
            else if (match(s, /^plan gate [0-9]+ item [0-9]+/)) { split(substr(s, RSTART, RLENGTH), w, " "); k = (w[3] + 0) "." (w[5] + 0) }
            if (k != "") { need[k] = 1; skey[++nskey] = k; sname[nskey] = substr(o, RSTART, RLENGTH) }
            else if (proof && match(s, /^fold [0-9]+\.[0-9]+/)) { split(substr(s, RSTART, RLENGTH), w, /[ .]/); fneed["Fold " (w[2] + 0) "." (w[3] + 0)] = 1 }
            else if (proof && mode == "lines") {
                split(o, w, /[[:space:]]+/)
                print "plan.md: the Plan gate changes item that starts \"" trim(w[1] " " w[2] " " w[3]) "\" has a Criteria ID, and its start needs one of Act on <n>, Gate <r> item <n>, Plan gate <r> item <n>, or Fold <r>.<k> (deliver SKILL.md, Phase 3; lead-judgment.md, Fix check)"
            }
        }
        BEGIN {
            nfiles = split(ENVIRON["FIX_FILES"], F, "\n")
            for (i = 1; i <= nfiles; i++) {
                if (F[i] == "") continue
                name = F[i]; sub(/.*\//, "", name)
                r = name; sub(/^review-[a-z]+-/, "", r); sub(/\.md$/, "", r); r += 0
                act = 0; icur = ""
                while ((getline line < F[i]) > 0) {
                    if (line ~ /^## /) { eachitem(icur, itext); icur = ""; act = (line ~ /^## Act on/) }
                    else if (act && line ~ /^[0-9]+\. /) {
                        eachitem(icur, itext); icur = ""
                        k = line; sub(/\..*/, "", k); key = r "." (k + 0)
                        if (!(key in seen)) { seen[key] = 1; order[++norder] = key; icur = key; itext = line; if (demo(line)) demkey[key] = 1 }
                    } else if (icur != "") itext = itext "\n" line
                }
                eachitem(icur, itext)
                close(F[i])
            }
            lastname = last_file; sub(/.*\//, "", lastname)
            infix = 0; cur = 0
            while ((getline line < last_file) > 0) {
                if (line ~ /^## /) { infix = (line ~ /^## Fix check/); cur = 0; continue }
                if (!infix) continue
                if (line ~ /^- +[0-9]+\.[0-9]+/) {
                    t = line; sub(/^- +/, "", t); match(t, /^[0-9]+\.[0-9]+/); split(substr(t, RSTART, RLENGTH), kk, ".")
                    ltext[++nl] = line; lkey[nl] = (kk[1] + 0) "." (kk[2] + 0); has[lkey[nl]] = 1; cur = nl
                } else if (proof && mode != "parts" && tolower(line) ~ /^- +fold +[0-9]+\.[0-9]+/) {
                    t = tolower(line); sub(/^- +fold +/, "", t); match(t, /^[0-9]+\.[0-9]+/); split(substr(t, RSTART, RLENGTH), kk, ".")
                    ltext[++nl] = line; lkey[nl] = "Fold " (kk[1] + 0) "." (kk[2] + 0); has[lkey[nl]] = 1; cur = nl
                } else if (cur && line ~ /[^[:space:]]/ && line !~ /^- /) ltext[cur] = ltext[cur] " " line
                else cur = 0
            }
            close(last_file)
            while ((getline line < (run "/decisions.tsv")) > 0) {
                split(line, cols, "\t"); d = tolower(cols[3])
                if (d !~ /^(criterion change|correcting row)/) continue
                retract = (d ~ /^correcting row/)
                while (match(d, /plan gate [0-9]+ item [0-9]+/)) {
                    split(substr(d, RSTART, RLENGTH), w, " ")
                    k = (w[3] + 0) "." (w[5] + 0)
                    if (retract) { rkgone[k] = 1; if (k in seen) need[k] = 1 }
                    else { need[k] = 1; delete rkgone[k]; if (!(k in rkseen)) { rkseen[k] = 1; rkey[++nrkey] = k } }
                    d = substr(d, RSTART + RLENGTH)
                }
            }
            inslices = ingate = pitem = 0
            while ((getline line < (run "/plan.md")) > 0) {
                if (line ~ /^## /) {
                    flush_item()
                    inslices = (line ~ /^## Slices([[:space:]].*)?$/); ingate = (line ~ /^## Plan gate( [0-9]+)? changes/)
                    pround = 1
                    if (match(line, /^## Plan gate [0-9]+ changes/)) { split(line, w, " "); pround = w[4] + 0 }
                    continue
                }
                if (inslices && line ~ /^### /) { split(line, w, " "); id = w[2]; gsub(/`/, "", id); sub(/:$/, "", id); slice[id] = 1; continue }
                if (!ingate) continue
                if (line ~ /^(- |[0-9]+\. )/) { flush_item(); pitem = 1; ptext = line }
                else if (pitem) ptext = ptext "\n" line
            }
            flush_item()
            nonly = split(ENVIRON["FIX_ITEMS"], O, " ")
            for (i = 1; i <= nonly; i++) only[O[i]] = 1
            if (mode == "lines" || (mode == "parts" && proof)) {
                for (i = 1; i <= norder; i++) if (!(order[i] in has) && !(mode == "parts" && nonly && !(order[i] in only))) missing = missing " " order[i]
                if (missing != "")
                    print lastname ": the ## Fix check has no \"- <round>.<item>\" line for the Act on item(s)" missing "; write one line for each item of each round, starting with its <round>.<item> (lead-judgment.md, Fix check)"
            }
            if (mode == "lines" && proof) {
                for (i = 1; i <= nskey; i++) if (!(skey[i] in seen)) {
                    split(skey[i], w, ".")
                    print "plan.md: the Plan gate changes item " sname[i] " names " skey[i] ", and review-plan-" w[1] ".md has no Act on item " w[2] "; name a real item, or start Fold <r>.<k> for a folded item (lead-judgment.md, Fix check)"
                }
                for (i = 1; i <= nrkey; i++) if (!(rkey[i] in seen) && !(rkey[i] in rkgone)) {
                    split(rkey[i], w, ".")
                    print "decisions.tsv: a criterion change row names (plan gate " w[1] " item " w[2] "), and review-plan-" w[1] ".md has no Act on item " w[2] "; log a row that starts correcting row and names the wrong key (plan gate " w[1] " item " w[2] ") and the real item (plan gate " w[1] " item <n>)"
                }
                for (k in fneed) if (!(k in has))
                    print lastname ": the ## Fix check has no \"- " k "\" line for the Plan gate changes item that starts " k "; write one line that starts with - " k ", with a new failure: part and a control: part (lead-judgment.md, Fix check)"
            }
            ncom = split(ENVIRON["FIX_COMMITTED"], C, " ")
            for (i = 1; i <= ncom; i++) com[C[i]] = 1
            nlat = split(ENVIRON["FIX_LATER"], C, " ")
            for (i = 1; i <= nlat; i++) lat[C[i]] = 1
            for (i = 1; i <= nl; i++) {
                key = lkey[i]
                if (mode == "parts" && nonly && !(key in only)) continue
                if (mode != "files" && mode != "committed" && !nf_ok(ltext[i]))
                    print lastname ": the Fix check line for " key " has no valid new failure: part; write new failure: <what the fix can break>, or new failure: none: <reason> (lead-judgment.md, Fix check)"
                if (proof && (mode == "lines" || mode == "parts") && (key in eachkey)) {
                    cv = covcheck(ltext[i])
                    if (cv == 0)
                        print lastname ": the Fix check line for " key " has an Invariant that starts with each or every, and needs covers: <k> of <n> with k equal to n, where n counts the site of the finding and each sibling that the Siblings field lists (lead-judgment.md, Fix check)"
                    else if (cv == 2)
                        print lastname ": the Fix check line for " key " has an Invariant that starts with each or every, and covers " ck " of " cn "; fix each other sibling, or narrow the Invariant (lead-judgment.md, Fix check)"
                }
                if (proof && (key in demkey)) {
                    rf = rev(ltext[i])
                    if (mode == "lines" || mode == "parts") {
                        if (rf == "" || (mode == "parts" && rf == "b"))
                            print lastname ": the Fix check line for " key " has the weight demonstrated, and needs revert: <logs/ or probes/ file> <exit n over 0, or FAIL> with the file in the run folder, the log of the run with the fix reverted" (mode == "lines" ? ", or revert: <logs/ or probes/ file> after <slice ID of plan.md>" : "") " (lead-judgment.md, Fix check)"
                        else if (rf == "a") revfile(key, rres, "has revert:")
                    } else if (rf == "b" && (mode == "files" ? !(rslice in lat) : (rslice in com))) revfile(key, "", "defers its revert to")
                }
                c = ctl(ltext[i]); f = form(c)
                if (mode == "lines" && ((key in need) || (key in fneed)) && f == "")
                    print lastname ": the Fix check line for " key " names a plan gate item that changes a criterion, and needs control: <logs/ or probes/ file> <exit n, k of n, PASS, or FAIL> with the file in the run folder, or control: <logs/ or probes/ file> after <slice ID of plan.md> (lead-judgment.md, Fix check)"
                else if (mode == "lines" && ((key in need) || (key in fneed)) && f == "a" && !exists(cpath))
                    print lastname ": the Fix check line for " key " has control: " cpath ", and that file is not in the run folder; run the control and save its log there"
                else if (mode == "files" && (f == "b" || c ~ /^[^ ]+ after /) && !(cslice in lat) && !exists(cpath))
                    print lastname ": the Fix check line for " key " defers its control to " cpath ", and that file is not in the run folder; run the slice and save the log there, then log this row"
                else if (mode == "committed" && f == "b" && (cslice in com) && !exists(cpath))
                    print lastname ": the Fix check line for " key " defers its control to " cpath ", and that file is not in the run folder; run the control, save its log there, then log the commit row of " cslice
            }
        }')
}

if [[ ! -f "$run/analysis.md" ]]; then
    say "no analysis.md in $run"
else
    while IFS= read -r msg; do say "$msg"; done < <(awk '
        /^## / { inside = ($0 ~ /^## Unknowns[[:space:]]*$/); next }
        !inside || !/^\|/ { next }
        {
            line = $0
            gsub(/\\\|/, "\001", line)
            n = split(line, cell, "|")
            for (i = 2; i < n; i++) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", cell[i]) }
        }
        !header { for (i = 2; i < n; i++) col[cell[i]] = i; header = 1; next }
        cell[2] ~ /^-+$/ { next }
        {
            rows++
            id = cell[col["id"]]
            parent[cell[col["parent"]]] = 1
            if (cell[col["resolver"]] == "split") split_ids[id] = 1
            if (cell[col["answer"]] == "" || cell[col["row"]] !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]/)
                print "open unknown: " $0
        }
        END {
            if (!rows) print "analysis.md has no ## Unknowns table with rows"
            for (id in split_ids) if (!(id in parent)) print "split unknown " id " has no child row"
        }' "$run/analysis.md")
fi

if [[ ! -f "$run/plan.md" ]]; then
    say "no plan.md in $run"
else
    # landings: the rows of the landings table. later: the IDs of the slices that only rows after the present landing name.
    read -r landings later < <(awk -v branch="$(run_branch)" "$landings_awk"'
        END {
            for (r = 1; r <= rows; r++) { b = br[r]; sub(/[ ,].*$/, "", b); if (branch != "" && b == branch) now = r }
            out = rows + 0
            if (now) for (id in ids) {
                for (r = 1; r <= rows && !listed(id, spec[r]); r++) {}
                if (r > now && r <= rows) out = out " " id
            }
            print out
        }' "$run/plan.md")
    [[ -z "${CHECK_PLAN_LATER:-}" ]] || { echo "$later"; exit 0; }
    [[ "${CHECK_PLAN_AT_PHASE7:-}" != again ]] || ((landings > 1)) || exit 0
    grep -qE '^(- )?Agents:' "$run/plan.md" || say "plan.md has no Agents: line"
    while IFS= read -r msg; do say "$msg"; done < <(awk '
        function close_slice() { if (slice != "" && !checked) print "slice \"" slice "\" has no \"- Check:\" line"; slice = "" }
        /^## / { close_slice(); inside = ($0 ~ /^## Slices([[:space:]].*)?$/); next }
        !inside { next }
        /^### / { close_slice(); slice = $0; checked = 0; next }
        /^- Check:/ { checked = 1 }
        END { close_slice() }' "$run/plan.md")
    while IFS= read -r msg; do say "$msg"; done < <(awk -v rows="$run/decisions.tsv" -v run="$run" \
        -v at4="${CHECK_PLAN_AT_PHASE4:-}" '
        # load_criteria(file, arr, order): the text of each criterion of the section, as log-decision.sh
        # writes it to criteria-logged.tsv: its line, then its indented lines joined by single spaces.
        function load_criteria(file, arr, order,  l, on, cur, t, id) {
            while ((getline l < file) > 0) {
                if (l ~ /^## /) { on = (l ~ /^## Acceptance criteria[[:space:]]*$/); cur = ""; continue }
                if (!on || l ~ /^[[:space:]]*$/) continue
                if (l ~ /^[[:space:]]/) {
                    if (cur != "") { t = l; gsub(/[\t ]+/, " ", t); sub(/^ /, "", t); sub(/ $/, "", t); arr[cur] = arr[cur] " " t }
                    continue
                }
                cur = ""
                if (l !~ /^(- |[0-9]+\. |\|)/) continue
                t = l; sub(/^(- |[0-9]+\. |\|)[*[:space:]]*/, "", t)
                if (!match(t, /^[A-Z]+[0-9]+(\.[0-9]+)*[a-z]*/) || substr(t, RLENGTH + 1, 1) ~ /[A-Za-z0-9]/) continue
                id = substr(t, 1, RLENGTH)
                if (id in arr) continue
                cur = id; order[++order[0]] = id; gsub(/\t/, " ", l); arr[id] = l
            }
            close(file)
        }
        # changed_ids(): the IDs whose text in analysis.md differs from the last line for the ID in
        # criteria-logged.tsv, else from analysis-gate.md. An ID with neither is new: no change.
        function changed_ids(  now, order, base, border, l, i, id, out) {
            load_criteria(run "/analysis.md", now, order)
            load_criteria(run "/analysis-gate.md", base, border)
            while ((getline l < (run "/criteria-logged.tsv")) > 0) {
                i = index(l, "\t"); id = substr(l, 1, i - 1)
                if (id != "#file") base[id] = substr(l, i + 1)
            }
            close(run "/criteria-logged.tsv")
            for (i = 1; i <= order[0]; i++) {
                id = order[i]
                if ((id in base) && now[id] != base[id]) out = out (out == "" ? "" : ", ") id
            }
            return out
        }
        function close_item(  v) {
            if (!item) return
            if (text !~ /Criteria[*]*:/) {
                print "plan.md: Plan gate changes item " item " has no Criteria: field; write Criteria: <IDs separated by commas> or Criteria: none" \
                    ((v = changed_ids()) == "" ? "" : "; criteria whose text changed since their baseline: " v)
            } else {
                v = text; sub(/.*Criteria[*]*:/, "", v); sub(/\n.*/, "", v)
                while (match(v, /[A-Z]+[0-9]+[a-z]*/)) { ids[substr(v, RSTART, RLENGTH)] = 1; v = substr(v, RSTART + RLENGTH) }
            }
            item = 0
        }
        /^## / { close_item(); inside = ($0 ~ /^## Plan gate( [0-9]+)? changes/); next }
        !inside { next }
        /^(- |[0-9]+\. )/ { close_item(); item = ++n; text = $0; next }
        item { text = text "\n" $0 }
        END {
            close_item()
            # The criterion change decisions. log-decision.sh refuses the first phase 4 row while an ID
            # has no row, so a row after it can only be for a change that came later (the code gate).
            while ((getline line < rows) > 0) {
                split(line, c, "\t")
                if (c[2] == "4") has4 = 1
                if (tolower(c[3]) ~ /^criterion change/) changes[++m] = c[3]
            }
            if (!at4 && !has4) exit
            when = has4 ? "" : " before Phase 4"
            for (id in ids) {
                found = 0
                for (k = 1; k <= m; k++) if (changes[k] ~ ("(^|[^A-Za-z0-9])" id "([^A-Za-z0-9]|$)")) found = 1
                if (!found)
                    print "plan.md: criterion " id " of a plan gate change has no criterion change row" when "; edit analysis.md first, then log it: .claude/skills/deliver/scripts/log-decision.sh " run " 3 \"criterion change " id ": old ..., new ...\" <why> <evidence> <result>"
            }
        }' "$run/plan.md")
    for research in "$run"/research*.md; do
        [[ -f "$research" ]] || continue
        name="${research##*/}"
        if [[ "$name" == research.md ]]; then
            say "$name: name it research-<name>.md, so check-governance.sh checks its docs/research/<name>.md copy at the land"
        else
            copy="docs/research/${name#research-}"
            grep -qF "$copy" "$run/plan.md" || say "$name: plan.md does not name $copy; research findings go to docs/research"
        fi
    done
    # Cutoff 2026-10-20T11:35, one minute after the commit that added the coverage rule: a run that started earlier passes without it.
    start="$(awk -F'\t' '$1 ~ /^[0-9][0-9][0-9][0-9]-/ { print $1; exit }' "$run/decisions.tsv" 2>/dev/null || true)"
    if [[ -f "$run/analysis.md" && ( -z "$start" || ! "$start" < 2026-10-20T11:35 ) ]]; then
        while IFS= read -r msg; do say "$msg"; done < <(awk -v plan="$run/plan.md" "$crit_awk"'
            BEGIN {
                while ((getline line < plan) > 0) {
                    if (line ~ /^## /) inside = (line ~ /^## (Slices|Criteria map)( .*)?$/ || line ~ /^## Plan gate( [0-9]+)? changes/)
                    if (inside) ltext["plan"] = ltext["plan"] "\n" line
                }
                ranges("plan")
                inside = 0
            }
            /^## / { inside = ($0 ~ /^## Acceptance criteria[[:space:]]*$/); next }
            inside {
                id = crit_id($0)
                if (id == "" || id in seen) next
                seen[id] = 1
                if (!lists("plan", id))
                    print "plan.md does not name criterion " id " of analysis.md; name it under ## Slices, ## Criteria map, or ## Plan gate changes (a range such as C2 to C5 counts)"
            }' "$run/analysis.md")
    fi
    if [[ -f "$run/analysis.md" && ( -z "$start" || ! "$start" < "$bench_stat_cutoff" ) ]]; then
        while IFS= read -r msg; do say "$msg"; done < <(awk "$crit_awk"'
            /^## / { inside = ($0 ~ /^## Acceptance criteria[[:space:]]*$/); next }
            inside {
                id = crit_id($0)
                if (id == "") next
                if (tolower($0) ~ /(^|[^a-z0-9_])(p50|p90|p95|p99|median|maximum|max)([^a-z0-9_]|$)/) next
                if ($0 ~ /^\|/) { n = 1; sentence[1] = $0 } else n = split($0, sentence, /\. /)
                for (i = 1; i <= n; i++)
                    if (sentence[i] ~ /(make bench|[A-Za-z]+Benchmark)([^A-Za-z0-9]|$)/ &&
                        (sentence[i] ~ /(under|at most|budget|takes) [0-9]+(\.[0-9]+)? ?(ms|s)([^A-Za-z0-9]|$)/ ||
                         sentence[i] ~ /(^|[^A-Za-z0-9.])[0-9]+(\.[0-9]+)? ?(ms|s) or less/)) {
                        print "analysis.md: criterion " id " names a bench and a time budget with no statistic word (p50, p90, p95, p99, median, or max); name the statistic that the bench measures over its span, for example \"p95 of FooBenchmark at most 8 ms\""
                        break
                    }
            }' "$run/analysis.md")
    fi
    if [[ -f "$run/analysis.md" && -f "$run/plan.md" && ( -z "$start" || ! "$start" < "$graders_cutoff" ) ]]; then
        while IFS= read -r msg; do say "$msg"; done < <(awk -v plan="$run/plan.md" -v analysis="$run/analysis.md" "$rg_awk"'
            BEGIN {
                slice_graders(plan)
                criteria(analysis)
                fix ="copy the grader whole to the \"- Graders:\" line of a slice that lists the criterion, or write a case input in double quotes"
                for (o = 1; o <= no; o++) {
                    id = order[o]; n = graders(ctext[id], g)
                    for (m = 1; m <= n; m++) {
                        if ((id SUBSEP g[m]) in done) continue
                        done[id, g[m]] = 1
                        owners = 0; ok = 0
                        for (s = 1; s <= ns; s++) if (lists(s, id)) { owners++; if ((s, g[m]) in held) ok = 1 }
                        if (!owners)
                            print "analysis.md: criterion " id " has the grader `" g[m] "`, and no slice lists " id " in its ### heading or its \"- Criteria:\" line; " fix
                        else if (!ok)
                            print "analysis.md: criterion " id " has the grader `" g[m] "`, and no slice that lists " id " holds it in a \"- Graders:\" line; " fix
                    }
                }
            }')
    fi
    # Cutoff 2026-10-24T10:00, the commit that added the Landings rule: a run that started earlier passes without it.
    if [[ -z "$start" || ! "$start" < 2026-10-24T10:00 ]]; then
        while IFS= read -r msg; do say "$msg"; done < <(awk "$landings_awk"'
            # sources(s): each Sources/ word of s; a literal \n of a path list and the quotes break words.
            function sources(s,  i, k, out) {
                gsub(/\\n|[$\047"`<>]/, " ", s)
                k = split(s, w, /[[:space:]]+/)
                for (i = 1; i <= k; i++) if (w[i] ~ /^Sources\//) out = out " " w[i]
                return out
            }
            inslices && /^- Check:/ { p = sources($0); paths[slice] = paths[slice] p; all = all p; next }
            END {
                for (r = 1; r <= rows; r++) {
                    if (br[r] !~ /^feat\// || lands[r] !~ /^none/) continue
                    hit = ""; matched = 0
                    if (spec[r] != "") for (id in ids) if (listed(id, spec[r])) { matched = 1; hit = hit paths[id] }
                    if (!matched) hit = all
                    if (hit == "") continue
                    k = split(hit, h, " ")
                    print "plan.md: Landings row \"" name[r] "\" has branch " br[r] " and Lands none, and its slices change " k " Sources/ paths, for example " h[1] "; scripts/tag-release.sh needs a done row in features.md for the run number, so name at least one F-ID in the Lands cell"
                }
            }' "$run/plan.md")
    fi
    if [[ -z "$start" || ! "$start" < "$bare_test_cutoff" ]]; then
        while IFS= read -r msg; do say "$msg"; done < <(awk '
            # negated(pre): a no, not, or never in the last clause of pre.
            function negated(pre) {
                pre = tolower(pre); gsub(/\. |[;:,()]/, "\n", pre); sub(/.*\n/, "", pre)
                return pre ~ /(^|[^a-z])(no|not|never)([^a-z]|$)/
            }
            # bare(span): span is a run of a hook test in the shell form of agent-guard.sh, after NAME=value
            # words. It sets path.
            function bare(s) {
                while (sub(/^[A-Za-z_][A-Za-z0-9_]*=[^ \t]*[ \t]+/, "", s)) {}
                if (!match(s, /^([^ \t`"\047]*\/)?(ba|z|da)?sh([ \t]+-[A-Za-z]+)*[ \t]+[^ \t`"\047]*\.test\.sh/)) return 0
                s = substr(s, 1, RLENGTH); path = s; sub(/^.*[ \t]/, "", path)
                return s !~ /[ \t]-[A-Za-z]*n/ && path !~ /[<>]/ && path !~ /(^|\/)\.scratchpads\//
            }
            /^[[:space:]]*- Inputs:/ { next }
            {
                n = split($0, part, "`")
                step = $0 ~ /^[[:space:]]*- (Check|Red|Green|First test)( \([^)]*\))?:/
                for (i = 2; i < n && !step; i += 2)
                    step = (index(part[i], ">") && bare(part[i])) || part[i - 1] ~ /(^|[^A-Za-z0-9_])(run|runs|Run)[ \t]*:?[ \t]*$/ ||
                        part[i + 1] ~ /^[ \t]*(fails|fail|exits|exit|passes|pass|with)([^A-Za-z0-9_]|$)/
                if (!step) next
                pre = part[1]
                for (i = 2; i < n; i += 2) {
                    if (bare(part[i]) && !negated(pre))
                        print "plan.md line " NR ": `" part[i] "` is a bare bash run of a hook test, which git-guardrails.sh blocks outside .scratchpads/; write the step as scripts/with-lock.sh make test-hooks HOOK_TESTS='\''" path "'\''; a case input passes on a - Inputs: line, with a placeholder path (bash <path>.test.sh), or with no, not, or never before it in its clause"
                    pre = pre "`" part[i] "`" part[i + 1]
                }
            }' "$run/plan.md")
    fi
    # Cutoff 2026-10-31T06:19, the land time of the size rule: a run that started earlier passes without it.
    size_cutoff=2026-10-31T06:19
    if [[ -z "$start" || ! "$start" < "$size_cutoff" ]] &&
        ! awk -F'\t' '$2 == "4" { f = 1 } END { exit !f }' "$run/decisions.tsv" 2>/dev/null; then
        root="$(cd "$(dirname "$0")/.." && pwd)"
        # size_slice: the checks of one slice (slice, paths, and split_lines). The file name goes into the
        # pattern with each ERE metacharacter escaped, so a Split line names it as fixed text.
        size_slice() {
            local p n base base_re ok l rest
            for p in $paths; do
                n="$(git -C "$root" show "origin/main:$p" 2>/dev/null | wc -l | tr -d ' ' || true)"
                ((${n:-0} >= limit - 20)) || continue
                if git -C "$root" show origin/main:scripts/check-sizes.allow 2>/dev/null | cut -f1 | grep -qxF "$p"; then continue; fi
                base="${p##*/}" ok=""
                base_re="$(sed 's/[][\\.*^$+?(){}|]/\\&/g' <<<"$base")"
                for l in ${split_lines[@]+"${split_lines[@]}"}; do
                    [[ "$l" =~ (^|[^A-Za-z0-9_+])${base_re}([^A-Za-z0-9_+]|$) ]] || continue
                    rest="${l//"$base"/}"
                    if [[ "$rest" =~ [A-Za-z0-9_+]+\.swift ]] || [[ "$rest" =~ scripts/check-sizes\.allow[^A-Za-z0-9]*[A-Za-z]{3,} ]]; then ok=1; fi
                done
                [[ -n "$ok" ]] ||
                    say "plan.md: slice $slice names $p, which has $n lines at origin/main (limit $limit; a file of $((limit - 20)) lines or more is near it); before the first phase 4 row add a \"- Split:\" line to the slice that names $base and a target .swift file, or names scripts/check-sizes.allow with a reason (the file also passes when scripts/check-sizes.allow lists it at origin/main)"
            done
        }
        # The awk prints "P<TAB>slice<TAB>paths" for a slice and "S<TAB>line" for each of its Split lines:
        # one record per line, because bash 3.2 does not split on a \001 separator.
        size_in="$(awk '
            # swift(s): each Sources/ or Tests/ Swift word of s; a literal \n of a path list and the quotes break words.
            function swift(s,  i, k, out, w) {
                gsub(/\\n|[$\047"`<>]/, " ", s); k = split(s, w, /[[:space:]]+/)
                for (i = 1; i <= k; i++) if (w[i] ~ /^(Sources|Tests)\/.*\.swift$/) out = out " " w[i]
                return out
            }
            function flush(  i) {
                if (paths != "") { print "P\t" slice "\t" paths; for (i = 1; i <= ns; i++) print "S\t" splits[i] }
                slice = paths = ""; ns = 0
            }
            /^## / { flush(); inslices = ($0 ~ /^## Slices([[:space:]].*)?$/); next }
            inslices && /^### / { flush(); slice = $2; gsub(/`/, "", slice); sub(/:$/, "", slice); next }
            slice == "" { next }
            /^- Check:/ { paths = paths swift($0) }
            /^- Split:/ { splits[++ns] = $0 }
            END { flush() }' "$run/plan.md")"
        limit="$(sed -n 's/^limit=\([0-9]*\)$/\1/p' "$root/scripts/check-sizes.sh" 2>/dev/null || true)"
        if [[ -n "$size_in" && -z "$limit" ]]; then
            say "plan.md: a slice names a Swift file, and $root/scripts/check-sizes.sh has no limit= line to compare it with"
        elif [[ -n "$size_in" ]]; then
            slice="" paths="" split_lines=()
            while IFS= read -r record; do
                if [[ "$record" == P$'\t'* ]]; then
                    [[ -z "$paths" ]] || size_slice
                    record="${record#P$'\t'}"
                    slice="${record%%$'\t'*}" paths="${record#*$'\t'}" split_lines=()
                else
                    split_lines+=("${record#S$'\t'}")
                fi
            done <<<"$size_in"
            size_slice
        fi
    fi
    if [[ -z "$start" || ! "$start" < "$cost_cutoff" ]] &&
        ! awk -F'\t' '$2 == "4" { f = 1 } END { exit !f }' "$run/decisions.tsv" 2>/dev/null; then
        root="$(cd "$(dirname "$0")/.." && pwd)"
        # The awk prints "G<TAB>name<TAB>slice IDs" for each group of the Agents line, "C<TAB>ID<TAB>paths"
        # (paths joined by |) for each slice whose Check line has a $'...' path list, and "L<TAB>ID<TAB>line"
        # for each `- Locked:` line of a slice section.
        agents_in="$(awk '
            function add(list, id) { return index(" " list " ", " " id " ") ? list : (list == "" ? id : list " " id) }
            function ids_of(s,  n, t, i, k, a, b, r, out) {
                gsub(/[^A-Za-z0-9_-]+/, " ", s)
                n = split(s, t, " ")
                for (i = 1; i <= n; i++) {
                    if (!(t[i] in pos)) continue
                    if (t[i + 1] == "to" && (t[i + 2] in pos)) {
                        a = pos[t[i]]; b = pos[t[i + 2]]
                        if (a > b) { r = a; a = b; b = r }
                        for (k = a; k <= b; k++) out = add(out, order[k])
                        i += 2
                    } else out = add(out, t[i])
                }
                return out
            }
            /^(- )?Agents:/ && agents == "" { agents = $0; next }
            /^## / { slice = ""; inslices = ($0 ~ /^## Slices([[:space:]].*)?$/); next }
            inslices && /^### / { slice = $2; gsub(/`/, "", slice); sub(/:$/, "", slice); order[++ns] = slice; pos[slice] = ns; next }
            inslices && slice != "" && /^- Locked:/ { print "L\t" slice "\t" $0 }
            inslices && slice != "" && /^- Check:/ {
                s = $0
                while (match(s, /\$\047[^\047]*\047/)) {
                    p = substr(s, RSTART + 2, RLENGTH - 3); gsub(/\\n/, "|", p)
                    paths[slice] = paths[slice] (paths[slice] == "" ? "" : "|") p
                    s = substr(s, RSTART + RLENGTH)
                }
            }
            END {
                text = agents; sub(/^(- )?Agents:[[:space:]]*/, "", text)
                off = 0; rest = text
                while (match(rest, /(^|[^A-Za-z0-9_-])[A-Za-z0-9_-]+ = /)) {
                    lead = (substr(rest, RSTART, 1) ~ /[A-Za-z0-9_-]/) ? 0 : 1
                    gname[++ng] = substr(rest, RSTART + lead, RLENGTH - lead - 3)
                    gns[ng] = off + RSTART + lead
                    gbody[ng] = off + RSTART + RLENGTH
                    off += RSTART + RLENGTH - 1; rest = substr(rest, RSTART + RLENGTH)
                }
                for (g = 1; g <= ng; g++) {
                    body = substr(text, gbody[g], (g < ng ? gns[g + 1] : length(text) + 1) - gbody[g])
                    sub(/\(.*$/, "", body)
                    sub(/;.*$/, "", body)
                    if (match(body, /\.([[:space:]]|$)/)) body = substr(body, 1, RSTART - 1)
                    ids = ids_of(body)
                    if (ids != "") print "G\t" gname[g] "\t" ids
                }
                if (!ng) { ids = ids_of(text); if (index(ids, " ")) print "U\t" ids }
                for (k = 1; k <= ns; k++) if (paths[order[k]] != "") print "C\t" order[k] "\t" paths[order[k]]
            }' "$run/plan.md")"
        while IFS=$'\t' read -r kind gname gids; do
            if [[ "$kind" == U ]]; then
                say "plan.md: the Agents line names slice IDs ($gname) but no group: write each group as <name> = <slice IDs>"
                continue
            fi
            [[ "$kind" == G ]] || continue
            sibling_logs
            total=0 detail="" idlist=""
            for gid in $gids; do
                idlist+="${idlist:+, }$gid"
                gpaths="$(awk -F'\t' -v id="$gid" '$1 == "C" && $2 == id { print $3; exit }' <<<"$agents_in")"
                glocked="$(awk -F'\t' -v id="$gid" '$1 == "L" && $2 == id { print $3 }' <<<"$agents_in")"
                unit_cost "$glocked" "$gpaths" "slice $gid"
                total=$((total + unit_secs)) detail+="${detail:+, }$gid $unit_secs s"
            done
            ((total > 0)) || continue
            read_commit_min
            if [[ -z "$commit_min" ]]; then
                say "plan.md: an Agents group has seconds, and $root/.claude/hooks/agent-clock.sh has no COMMIT_MIN = <n> line to compare them with"
                break
            fi
            ((total <= commit_min * 30)) ||
                say "plan.md: Agents group $gname ($idlist) runs $(((total + 59) / 60)) min ($detail), over $(((commit_min * 30 + 59) / 60)) min, half the commit hand-off of .claude/hooks/agent-clock.sh: split the group, or hand its red and green runs to the lead with the line - Locked: <run>/<slice>-locked.sh (red, green)"
        done <<<"$agents_in"
    fi
    if [[ -n "$start" && ! "$start" < "$fixers_cutoff" && -z "${CHECK_PLAN_AT_PHASE7:-}" ]] &&
        ! awk -F'\t' '$2 == "7" { f = 1 } END { exit !f }' "$run/decisions.tsv" 2>/dev/null; then
        for file in "$run"/review-diff-*.md; do
            [[ "${file##*/}" =~ ^review-diff-([0-9]+)\.md$ ]] || continue
            n=$((10#${BASH_REMATCH[1]}))
            # A gate-fix row after the verdict row of round n ends the check of that round.
            ! awk -F'\t' -v v="code gate round $n verdict" 'index($3, v) == 1 { seen = 1; next } seen && $2 == "6" && ($3 ~ /^gate fix/ || $3 ~ /^code gate [0-9]+ fix/) { f = 1 } END { exit !f }' "$run/decisions.tsv" 2>/dev/null || continue
            fixers_check "$file" "$n"
        done
    fi
    # Cutoff 2026-10-28T23:50, the commit that added the Fix check line rule: a run that started earlier needs none.
    if [[ ( -n "${CHECK_PLAN_AT_PHASE7:-}" || -n "${CHECK_PLAN_FIX_CHECK:-}" ) && ( -z "$start" || ! "$start" < 2026-10-28T23:50 ) ]]; then
        last=0 missing=""
        for file in "$run"/review-diff-*.md; do
            [[ "${file##*/}" =~ ^review-diff-([0-9]+)\.md$ ]] || continue
            n=$((10#${BASH_REMATCH[1]}))
            ((n > last)) && { last=$n; last_file="$file"; }
        done
        if ((last)); then
            fix="$(awk '/^## / { on = ($0 ~ /^## Fix check/); next } on' "$last_file")"
            for file in "$run"/review-diff-*.md; do
                [[ "${file##*/}" =~ ^review-diff-([0-9]+)\.md$ ]] || continue
                n=$((10#${BASH_REMATCH[1]}))
                while IFS= read -r k; do
                    [[ -z "${CHECK_PLAN_FIX_ITEMS:-}" || " $CHECK_PLAN_FIX_ITEMS " == *" $n.$((10#$k)) "* ]] || continue
                    grep -qE "(^|[^0-9.])$n\\.$k([^0-9]|\$)" <<<"$fix" || missing+=" $n.$k"
                done < <(awk '/^## / { act = ($0 ~ /^## Act on/); next } act && /^[0-9]+\. / { k = $0; sub(/\..*/, "", k); print k }' "$file")
            done
            [[ -z "$missing" ]] ||
                say "${last_file##*/} has no ## Fix check line for the Act on item(s)$missing; write one line for each item of each round, starting with its <round>.<item> (lead-judgment.md, Fix check)"
        fi
        if [[ -z "$start" || ! "$start" < "$fixline_cutoff" ]]; then
            fix_lines diff parts
            [[ -z "${CHECK_PLAN_AT_PHASE7:-}" ]] || { fix_lines plan files; fix_lines diff files; }
        fi
        first6="$(awk -F'\t' '$2 == "6" { print $1; exit }' "$run/decisions.tsv" 2>/dev/null || true)"
        if [[ -n "${CHECK_PLAN_AT_PHASE7:-}" && -f "$run/run.md" && -f "$run/analysis.md" && -n "$first6" && ! "$start" < "$quote_cutoff" ]]; then
            root="$(cd "$(dirname "$0")/.." && pwd)"
            branch="$(run_branch)"
            if ! git -C "$root" rev-parse --verify -q "refs/heads/$branch" >/dev/null; then
                say "run.md: the last - Branch: line names '$branch', and the repo $root has no such branch; write the run branch on a new - Branch: line"
            else
                since="$(date -j -f %Y-%m-%dT%H:%M:%S "$first6:00" +%s)"
                # The grader reading writes the removed and the added lines of each file of each fix commit to
                # files of gtmp, and lets rg match them.
                gon=0 have_rg=0
                [[ "$start" < "$graders_cutoff" ]] || gon=1
                ! command -v rg > /dev/null || have_rg=1
                gtmp="$(mktemp -d)"
                trap 'rm -rf "$gtmp"' EXIT
                # The awk reads a "commit <short hash>" line, then the -U0 diff of that commit, for each fix commit.
                while IFS= read -r msg; do say "$msg"; done < <(
                    while read -r hash short at; do
                        ((at >= since)) || continue
                        echo "commit $short"
                        git -C "$root" show --format= --no-color -U0 "$hash"
                    done < <(git -C "$root" log --no-merges --format='%H %h %at' "origin/main..$branch") |
                        awk -v rows="$run/decisions.tsv" -v analysis="$run/analysis.md" -v run="$run" -v gtmp="$gtmp" -v gon="$gon" -v have_rg="$have_rg" "$rg_awk"'
                        # pair(h, p): the number of the pair of fix commit h and file p, for the lines of the grader reading.
                        function pair(h, p,  key) {
                            key = h SUBSEP p
                            if (!(key in pk)) { pk[key] = ++npair; ph[npair] = h; pp[npair] = p }
                            return pk[key]
                        }
                        # first_match(files): the lowest pair number of the files (names r<n> or a<n> in gtmp) that
                        # the first rg command of cmd matches; 0 when none, and when rg cannot read the pattern.
                        function first_match(files, pats,  cmd, f, k, low) {
                            cmd = "rg -l --no-config --no-messages" rgopts pats " -- " files " 2>/dev/null"
                            low = 0
                            while ((cmd | getline f) > 0) { k = substr(f, length(gtmp) + 3) + 0; if (!low || k < low) low = k }
                            close(cmd)
                            return low
                        }
                        # removed_by(cmd): the fix commit that removes a line that the pattern of the first rg command
                        # of cmd matches, in a file that the command names, when no fix commit adds such a line.
                        function removed_by(cmd,  i, k, rfiles, afiles, pats, low, ok) {
                            rgread(cmd)
                            if (!rgnp) return ""
                            for (i = 1; i <= rgnp; i++) pats = pats " -e " shq(rgpat[i])
                            for (k = 1; k <= npair; k++) {
                                ok = !rgnq
                                for (i = 1; i <= rgnq && !ok; i++) if (named(pp[k], rgpath[i])) ok = 1
                                if (!ok) continue
                                if (k in rbuf) rfiles = rfiles " " shq(gtmp "/r" k)
                                if (k in abuf) afiles = afiles " " shq(gtmp "/a" k)
                            }
                            if (rfiles == "") return ""
                            if (!have_rg) {
                                if (!told_rg++) print "analysis.md: the grader rule of the quote check needs rg on the PATH; install ripgrep"
                                return ""
                            }
                            low = first_match(rfiles, pats)
                            if (!low) return ""
                            if (afiles != "" && first_match(afiles, pats)) return ""
                            return ph[low]
                        }
                        # texts(line): the double-quoted texts of line outside backtick spans, in q[1..n].
                        function texts(line,  n, c, j, t) {
                            n = 0
                            while (match(line, /[`"]/)) {
                                c = substr(line, RSTART, 1); line = substr(line, RSTART + 1)
                                j = index(line, c)
                                if (!j) break
                                t = substr(line, 1, j - 1); line = substr(line, j + 1)
                                if (c == "\"" && t != "" && t !~ /^ | $/) q[++n] = t
                            }
                            return n
                        }
                        /^commit / { h = $2; hunk = 0; next }
                        /^diff --git / { hunk = 0; path = $0; sub(/^.* b\//, "", path); next }
                        /^@@/ { hunk = 1; next }
                        hunk && /^-/ { rl[++nrm] = substr($0, 2); rh[nrm] = h; if (gon) { k = pair(h, path); rbuf[k] = rbuf[k] rl[nrm] "\n" }; next }
                        hunk && /^\+/ { al[++na] = substr($0, 2); if (gon) { k = pair(h, path); abuf[k] = abuf[k] al[na] "\n" } }
                        END {
                            for (k in rbuf) { printf "%s", rbuf[k] > (gtmp "/r" k); close(gtmp "/r" k) }
                            for (k in abuf) { printf "%s", abuf[k] > (gtmp "/a" k); close(gtmp "/a" k) }
                            while ((getline line < rows) > 0) {
                                split(line, c, "\t")
                                if (c[2] == "6") seen6 = 1
                                if (seen6 && tolower(c[3]) ~ /^criterion change/) changes[++m] = c[3]
                            }
                            while ((getline line < analysis) > 0) {
                                if (line ~ /^## /) { on = (line ~ /^## Acceptance criteria[[:space:]]*$/); continue }
                                if (!on) continue
                                id = crit_id(line)
                                if (id == "") continue
                                covered = 0
                                for (k = 1; k <= m; k++) if (changes[k] ~ ("(^|[^A-Za-z0-9])" id "([^A-Za-z0-9]|$)")) covered = 1
                                if (covered || id in told) continue
                                n = texts(line)
                                for (k = 1; k <= n; k++) {
                                    by = ""
                                    for (i = 1; i <= nrm && by == ""; i++) if (index(rl[i], q[k])) by = rh[i]
                                    if (by == "") continue
                                    for (i = 1; i <= na; i++) if (index(al[i], q[k])) break
                                    if (i <= na) continue
                                    told[id] = 1
                                    print "analysis.md: criterion " id " quotes \"" substr(q[k], 1, 60) "\", and fix commit " by " removes it; edit the criterion in analysis.md first, then log it with .claude/skills/deliver/scripts/log-decision.sh " run " --from <file>: line 1 6, line 2 criterion change " id ": old ..., new ..., then the why, the evidence, and the result"
                                    break
                                }
                            }
                            if (!gon) exit
                            close(analysis)
                            criteria(analysis)
                            for (o = 1; o <= no; o++) {
                                id = order[o]
                                covered = 0
                                for (k = 1; k <= m; k++) if (changes[k] ~ ("(^|[^A-Za-z0-9])" id "([^A-Za-z0-9]|$)")) covered = 1
                                if (covered || id in told) continue
                                n = graders(ctext[id], gl)
                                for (g = 1; g <= n; g++) {
                                    by = removed_by(gl[g])
                                    if (by == "") continue
                                    told[id] = 1
                                    print "analysis.md: criterion " id " has the grader `" gl[g] "`, and fix commit " by " removes a line with its pattern; edit the criterion in analysis.md first, then log it with .claude/skills/deliver/scripts/log-decision.sh " run " --from <file>: line 1 6, line 2 criterion change " id ": old ..., new ..., then the why, the evidence, and the result"
                                    break
                                }
                            }
                        }')
            fi
        fi
    fi
    # Each criterion of analysis-gate.md (the copy that log-decision.sh makes at the first phase 4 row)
    # whose line changed or is gone needs a criterion change row after the first phase 4 row.
    if [[ -f "$run/analysis-gate.md" && -f "$run/analysis.md" ]] &&
        { [[ -n "${CHECK_PLAN_AT_PHASE4:-}" ]] || awk -F'\t' '$2 == "4" { f = 1 } END { exit !f }' "$run/decisions.tsv" 2>/dev/null; }; then
        while IFS= read -r msg; do say "$msg"; done < <(awk -v rows="$run/decisions.tsv" -v run="$run" "$crit_awk"'
            function criteria(file, isgate,  line, id, on) {
                while ((getline line < file) > 0) {
                    if (line ~ /^## /) { on = (line ~ /^## Acceptance criteria[[:space:]]*$/); continue }
                    if (!on) continue
                    id = crit_id(line)
                    if (id == "") continue
                    if (isgate) { if (!(id in gate)) { gate[id] = line; gid[++ng] = id } }
                    else if (!(id in now)) now[id] = line
                }
                close(file)
            }
            BEGIN {
                criteria(run "/analysis-gate.md", 1)
                criteria(run "/analysis.md", 0)
                while ((getline line < rows) > 0) {
                    split(line, c, "\t")
                    if (c[2] == "4") seen4 = 1
                    if (seen4 && tolower(c[3]) ~ /^criterion change/) changes[++m] = c[3]
                }
                for (i = 1; i <= ng; i++) {
                    id = gid[i]
                    if (id in now && now[id] == gate[id]) continue
                    found = 0
                    for (k = 1; k <= m; k++) if (changes[k] ~ ("(^|[^A-Za-z0-9])" id "([^A-Za-z0-9]|$)")) found = 1
                    if (!found)
                        print "analysis.md: criterion " id (id in now ? " differs from" : " is gone since") " analysis-gate.md and no criterion change row follows the first phase 4 row; a default, a wording pick, a fix, or a new value changes a criterion; edit analysis.md first, then log it: .claude/skills/deliver/scripts/log-decision.sh " run " 4 \"criterion change " id ": old ..., new ...\" <why> <evidence> <result>"
                }
            }' </dev/null)
    fi
    # The grader values (header, counts_cutoff). The awk prints one line for each grader to run (RUN) or to skip
    # with a note (NOTE). Each field ends with the character \037, so each word of a grader stays one field,
    # and bash runs rg with those words as arguments: no eval, no shell.
    gv_mode=""
    if [[ -f "$run/analysis.md" && ( -z "$start" || ! "$start" < "$counts_cutoff" ) ]]; then
        if [[ -n "${CHECK_PLAN_AT_PHASE7:-}" ]]; then gv_mode=head
        elif [[ -n "${CHECK_PLAN_AT_PHASE4:-}" ]]; then gv_mode=span
        elif awk -F'\t' '$2 == "7" { f = 1 } END { exit !f }' "$run/decisions.tsv" 2>/dev/null; then gv_mode=head
        fi
    fi
    if [[ -n "$gv_mode" ]]; then
        gv_ready=0 gv_skip=0 gv_tree=""
        while IFS=$'\037' read -r -a gv_rec; do
            if [[ "${gv_rec[0]}" == NOTE ]]; then
                echo "check-plan: note: criterion ${gv_rec[1]} has the grader \`${gv_rec[2]}\`, and ${gv_rec[3]}; the rule does not run it" >&2
                continue
            fi
            if ((!gv_ready)); then
                gv_ready=1
                gv_branch="$(run_branch)"
                [[ -z "$gv_branch" ]] || gv_tree="$(git -C "$(dirname "$0")/.." worktree list --porcelain 2>/dev/null | awk -v b="refs/heads/$gv_branch" '$1 == "worktree" { w = substr($0, 10) } $1 == "branch" && $2 == b { print w; exit }' || true)"
                [[ -d "$gv_tree" ]] || gv_tree=""
                command -v rg >/dev/null || { gv_skip=1; echo "check-plan: note: the grader values rule needs rg on the PATH; install ripgrep" >&2; }
            fi
            ((!gv_skip)) || continue
            gv_id="${gv_rec[1]}" gv_head="${gv_rec[2]}" gv_base="${gv_rec[3]}" gv_cmd="${gv_rec[4]}"
            gv_mask="${gv_rec[5]}"
            gv_argv=("${gv_rec[@]:6}")
            gv_dirs=("$run")
            [[ -z "$gv_tree" ]] || gv_dirs=("$gv_tree" "$run")
            gv_count="" gv_err=0 gv_npath=0
            for ((gv_i = 0; gv_i < ${#gv_mask}; gv_i++)); do [[ "${gv_mask:gv_i:1}" != p ]] || gv_npath=$((gv_npath + 1)); done
            for gv_dir in "${gv_dirs[@]}"; do
                # A path word that is not in this directory is left out: rg counts the other paths, and a grader
                # with no path in this directory goes to the next directory.
                gv_run=() gv_have=0
                for ((gv_i = 0; gv_i < ${#gv_argv[@]}; gv_i++)); do
                    if [[ "${gv_mask:gv_i:1}" != p ]]; then gv_run+=("${gv_argv[gv_i]}")
                    elif [[ -e "$gv_dir/${gv_argv[gv_i]}" ]]; then gv_run+=("${gv_argv[gv_i]}"); gv_have=$((gv_have + 1))
                    fi
                done
                ((gv_npath == 0 || gv_have > 0)) || continue
                gv_out="$(cd "$gv_dir" && rg --no-config "${gv_run[@]}" </dev/null 2>/dev/null)" && gv_st=0 || gv_st=$?
                if ((gv_st == 2)); then gv_err=1; continue; fi
                gv_count=0
                while IFS= read -r gv_line; do
                    if [[ "${gv_line##*:}" =~ ^[0-9]+$ ]]; then gv_count=$((gv_count + 10#${gv_line##*:})); fi
                done <<<"$gv_out"
                break
            done
            if [[ -z "$gv_count" ]] && ((!gv_err && gv_npath > 0)); then
                [[ -n "$gv_tree" ]] || { say "analysis.md: criterion $gv_id has the grader \`$gv_cmd\`, and no worktree holds the branch '$gv_branch' of the last - Branch: line of run.md; the rule needs the run tree"; continue; }
                # No directory holds a path word: the count is 0, when the pattern is a valid regex.
                gv_run=()
                for ((gv_i = 0; gv_i < ${#gv_argv[@]}; gv_i++)); do [[ "${gv_mask:gv_i:1}" == p ]] || gv_run+=("${gv_argv[gv_i]}"); done
                (cd "$run" && rg --no-config "${gv_run[@]}" /dev/null </dev/null >/dev/null 2>&1) && gv_st=0 || gv_st=$?
                if ((gv_st != 2)); then gv_count=0; fi
            fi
            if [[ -z "$gv_count" ]]; then
                echo "check-plan: note: criterion $gv_id has the grader \`$gv_cmd\`, and rg exits 2 in the run tree and in the run folder; the rule does not run it" >&2
                continue
            fi
            gv_hn="${gv_head%% *}" gv_hmore=0 gv_ok=0
            [[ "$gv_head" != "no match" ]] || gv_hn=0
            [[ "$gv_head" != *' or more' ]] || gv_hmore=1
            if [[ "$gv_mode" == head ]]; then
                if ((gv_hmore)); then ((gv_count >= gv_hn)) && gv_ok=1; else ((gv_count == gv_hn)) && gv_ok=1; fi
            else
                gv_bn="${gv_base%% *}"
                [[ "$gv_base" != "no match" ]] || gv_bn=0
                if ((gv_count == gv_bn)); then gv_ok=1
                elif ((gv_hmore)); then ((gv_count >= gv_bn || gv_count >= gv_hn)) && gv_ok=1
                elif ((gv_count == gv_hn || (gv_count > gv_bn && gv_count < gv_hn) || (gv_count < gv_bn && gv_count > gv_hn))); then gv_ok=1
                fi
            fi
            ((!gv_ok)) || continue
            if [[ "$gv_mode" == head ]]; then
                gv_what="which counts $gv_count, and its head value is $gv_head" gv_phase=6
            else
                gv_what="which counts $gv_count and has left the span from base to head (base $gv_base, head $gv_head)" gv_phase=4
            fi
            say "analysis.md: criterion $gv_id has the grader \`$gv_cmd\`, $gv_what; edit the value in analysis.md, then log a criterion change row that names $gv_id with .claude/skills/deliver/scripts/log-decision.sh $run --from <file>: line 1 $gv_phase, line 2 criterion change $gv_id: old ..., new ..., then the why, the evidence, and the result"
        done < <(awk -v analysis="$run/analysis.md" -v plan="$run/plan.md" -v later="$([[ "$gv_mode" != head ]] || echo "$later")" -v span="$([[ "$gv_mode" != span ]] || echo 1)" "$rg_awk"'
            # gv_paren(s): the text of the parenthesized group that starts s (after spaces), up to its matching
            # ")" outside backtick spans; "" when s has no such group.
            function gv_paren(s,  i, len, c, depth, tick) {
                sub(/^[[:space:]]+/, "", s)
                if (substr(s, 1, 1) != "(") return ""
                len = length(s); depth = 0; tick = 0
                for (i = 1; i <= len; i++) {
                    c = substr(s, i, 1)
                    if (c == "`") tick = !tick
                    else if (!tick && c == "(") depth++
                    else if (!tick && c == ")" && --depth == 0) return substr(s, 2, i - 2)
                }
                return ""
            }
            # gv_value(p, word): the value after "<word> " in p ("no match", "<n>", or "<n> or more"), else "".
            function gv_value(p, word,  t) {
                if (!match(p, "(^|[^A-Za-z])" word " (no match|[0-9]+( or more)?)")) return ""
                t = substr(p, RSTART, RLENGTH); sub("^[^A-Za-z]*" word " ", "", t)
                return t
            }
            # gv_scan(w, n): read the words w[2..n] of a grader. It sets gv_count to 1 when a word is a count
            # flag, gv_mask to one letter for each word (p: a path word, o: an option or the pattern), and
            # returns the reason why the allow-list skips the grader, else "".
            function gv_scan(w, n,  k, x, dd, pat, why, parts, np, j) {
                gv_count = 0; gv_mask = ""; dd = 0; pat = 0; why = ""
                for (k = 2; k <= n; k++) {
                    x = w[k]
                    if (!dd && x == "--") { dd = 1; gv_mask = gv_mask "o"; continue }
                    if (!dd && x ~ /^-./) {
                        if (x == "-e") {
                            if (k == n) { if (why == "") why = "the option -e has no pattern"; gv_mask = gv_mask "o"; continue }
                            pat = 1; k++; gv_mask = gv_mask "oo"; continue
                        }
                        if (x == "-c" || x == "--count" || x ~ /^-[A-Za-z]*c[A-Za-z]*$/) gv_count = 1
                        if (why == "" && x !~ /^(-c|--count|-U|--multiline|-i|-F|-w|-P)$/ && x !~ /^-[cUiFwP]+$/) why = "the option " x " is not in the allow-list"
                        gv_mask = gv_mask "o"
                        continue
                    }
                    if (!pat) { pat = 1; gv_mask = gv_mask "o"; continue }
                    gv_mask = gv_mask "p"
                    if (why != "") continue
                    if (x ~ /^\//) why = "the path " x " leaves the run tree and the run folder"
                    np = split(x, parts, "/")
                    for (j = 1; j <= np; j++) if (parts[j] == "..") why = "the path " x " leaves the run tree and the run folder"
                }
                return why
            }
            # gv_later(id, g): each slice that lists the criterion and holds the grader is a slice of later.
            function gv_later(id, g,  s, own) {
                for (s = 1; s <= ns; s++) if (lists(s, id) && ((s, g) in held)) { if (!(sid[s] in lat)) return 0; own = 1 }
                return own
            }
            BEGIN {
                us = "\037"
                nlat = split(later, L, " ")
                for (k = 1; k <= nlat; k++) lat[L[k]] = 1
                if (nlat) slice_graders(plan)
                criteria(analysis)
                for (c = 1; c <= no; c++) {
                    id = order[c]; ng = graders(ctext[id], gl)
                    for (g = 1; g <= ng; g++) {
                        p = gv_paren(gafter[g])
                        head = gv_value(p, "head")
                        if (head == "") continue
                        base = gv_value(p, "base")
                        if ((span && base == "") || gv_later(id, gl[g])) continue
                        nw = words(gl[g], w)
                        pipe = 0
                        for (k = 2; k <= nw; k++) if (w[k] ~ /^([0-9]?>|[|;&<])/) { pipe = (w[k] ~ /^\|/); nw = k - 1; break }
                        why = gv_scan(w, nw)
                        if (!gv_count) continue
                        if (why == "" && pipe) why = "a pipe follows rg, so its value is not the count of rg"
                        if (why != "") { print "NOTE" us id us gl[g] us why us; continue }
                        line = "RUN" us id us head us base us gl[g] us gv_mask us
                        for (k = 2; k <= nw; k++) line = line w[k] us
                        print line
                    }
                }
            }')
    fi
    # Row order, not the clock, decides which phase row is last.
    if [[ -n "${CHECK_PLAN_AT_PHASE4:-}" ]]; then
        compgen -G "$run/review-plan-*.md" >/dev/null || say "no review-plan-<n>.md in $run: the plan gate is not closed; run the plan gate (deliver Phase 3), write review-plan-<n>.md, and log its phase 3 row before the first phase 4 row"
        if [[ -z "${CHECK_PLAN_GATE_CLOSE:-}" ]] && ! awk -F'\t' '$2 == "2" { l2 = NR } $2 == "3" { l3 = NR } END { exit !(l3 > l2) }' "$run/decisions.tsv" 2>/dev/null; then
            say "the last phase 2 row of decisions.tsv has no phase 3 row after it: the plan gate is not closed; run the plan gate (deliver Phase 3), write review-plan-<n>.md, and log a new phase 3 row before the first phase 4 row"
        fi
        # Round files are review-plan-<n>.md: a per-lens file such as review-plan-1-premortem.md is none.
        # Cutoff 2026-10-24T10:09, the commit that added the fix check rule: a run that started earlier needs none.
        last=0 acts=0
        for file in "$run"/review-plan-*.md; do
            [[ "${file##*/}" =~ ^review-plan-([0-9]+)\.md$ ]] || continue
            n=$((10#${BASH_REMATCH[1]}))
            ((n > last)) && { last=$n; last_file="$file"; }
            awk '/^## / { act = ($0 ~ /^## Act on/); next } act && /^[0-9]+\. / { found = 1 } END { exit !found }' "$file" && acts=1
        done
        if ((acts)) && [[ -z "$start" || ! "$start" < 2026-10-24T10:09 ]] && ! grep -q '^## Fix check' "$last_file"; then
            say "${last_file##*/} has no ## Fix check, and a round file has a numbered Act on item; run the fix check after the last round (lead-judgment.md, Fix check) and write its result under ## Fix check"
        fi
        # From proof_cutoff, a Plan gate changes item needs a line even with no Act on item or no Fix check.
        if { ((acts)) && [[ -z "$start" || ! "$start" < "$fixline_cutoff" ]] && grep -q '^## Fix check' "$last_file"; } \
            || { ((last)) && [[ -z "$start" || ! "$start" < "$proof_cutoff" ]]; }; then
            fix_lines plan lines
            [[ -z "${CHECK_PLAN_COMMITTED:-}" ]] || fix_lines plan committed
        fi
    fi
    # 2026-10-14, the commit that added the number rule: a run with an older plan gate passed without it.
    first3="$(awk -F'\t' '$2 == "3" { print $1; exit }' "$run/decisions.tsv" 2>/dev/null || true)"
    if [[ -z "$first3" || ! "$first3" < 2026-10-14T03:00 ]]; then
        root="$(cd "$(dirname "$0")/.." && pwd)"
        folder="$(basename "$run")"
        for record in $(grep -oE 'docs/decisions/0[0-9]{3}-[a-z0-9-]+\.md' "$run/plan.md" | sort -u); do
            n="${record#docs/decisions/}" n="${n%%-*}"
            held="$( (cd "$root" && ls docs/decisions/"$n"-*.md 2>/dev/null; git ls-tree --name-only origin/main docs/decisions/ 2>/dev/null) |
                grep "^docs/decisions/$n-" | sort -u || true)"
            others="$(grep -vxF "$record" <<<"$held" || true)"
            if [[ -n "$others" ]]; then
                say "plan.md makes $record, but $(head -1 <<<"$others") has the number $n; take the next free number"
            elif git -C "$root" ls-tree --name-only origin/main -- "$record" 2>/dev/null | grep -q .; then
                continue
            elif ! numbers="$("$root/scripts/wiki.py" numbers 2>&1)"; then
                say "plan.md makes $record, and the wiki cannot give the decision numbers to reserve $n: $numbers"
            else
                # Each entry of the number on the line; one that names another run folder owns it.
                entries="$(grep -m1 '^Decision numbers' <<<"$numbers" | grep -oE "(^|[:,] )$n [^,(]*\([^)]*\)" | sed -E 's/^[:,]? //' || true)"
                other="$(grep -vE "\(run $folder[,)]" <<<"$entries" | grep . | head -1 || true)"
                if [[ -n "$other" ]]; then
                    say "plan.md makes $record, but $n is reserved for another run: $other; take the next free number"
                elif [[ -z "$entries" ]]; then
                    say "plan.md makes $record: reserve $n with scripts/wiki.py reserve --from <file>; write the file with the Write tool, one line: \"$n <title> (run $folder)\", with no comma and no parenthesis in the title"
                fi
            fi
        done
    fi
fi
lead_diff=""
for file in "$run"/review-diff-*.md; do
    [[ "${file##*/}" =~ ^review-diff-[0-9]+\.md$ ]] && grep -qE '^review: lead( |$)' "$file" && { lead_diff="${file##*/}"; break; }
done
if [[ -n "$lead_diff" ]]; then
    grep -qx 'review: lead' "$run/review-plan-1.md" 2>/dev/null ||
        say "$lead_diff has the line review: lead, and review-plan-1.md has none: a code gate is a lead review only when the plan gate was one (deliver, class table)"
    branch="$(run_branch)"
    tree=""
    [[ -z "$branch" ]] || tree="$(git -C "$(dirname "$0")/.." worktree list --porcelain 2>/dev/null | awk -v b="refs/heads/$branch" '$1 == "worktree" { w = substr($0, 10) } $1 == "branch" && $2 == b { print w; exit }' || true)"
    if [[ -z "$tree" ]]; then
        say "$lead_diff has the line review: lead, and no worktree holds the branch '$branch' of the last - Branch: line of run.md; the rule needs the run tree"
    else
        gate="$(grep -m1 -xE 'review: lead [0-9a-f]{7,40}' "$run/$lead_diff" | cut -d' ' -f3 || true)"
        if [[ -z "$gate" ]] || ! git -C "$tree" rev-parse -q --verify "$gate^{commit}" >/dev/null 2>&1; then
            say "$lead_diff has the line review: lead with no gate commit that the run tree holds; write review: lead <commit> with the commit that the code gate reviewed"
        else
            gate_tree="$(mktemp -d)"
            if ! git -C "$tree" worktree add -q --detach "$gate_tree" "$gate" >/dev/null 2>&1; then
                say "$lead_diff has the line review: lead $gate, and git cannot check out the gate commit in $tree"
            elif ! got="$(cd "$gate_tree" && "$(cd "$(dirname "$0")" && pwd)/check-changed.sh" origin/main 2>&1)"; then
                say "$lead_diff has the line review: lead, and check-changed.sh origin/main failed at the gate commit $gate: $got"
            elif ! grep -qx 'review: lead' <<<"$got"; then
                say "$lead_diff has the line review: lead, and check-changed.sh origin/main at the gate commit $gate prints $(grep '^review:' <<<"$got" || echo 'no review line'); ask for a panel review or fix the line"
            fi
            git -C "$tree" worktree remove --force "$gate_tree" >/dev/null 2>&1 || rm -rf "$gate_tree"
        fi
    fi
fi
# 2026-10-05, the commit that added the field rule: an older review file has no fields.
cutoff=1791222684
# 2026-10-09, the commit that added the nit rule (INT-042): an older review file keeps the nit exempt.
nit_cutoff=1791510511
# 2026-10-31, the land time of the round file heading rule (INT-043): an older round file is not read by it.
round_cutoff=1793423981
# 2026-11-07, the land time of the Siblings none rule (INT-080): an older review file keeps a bare none.
none_cutoff=1794022636
for review in "$run"/review-*.md; do
    [[ -f "$review" ]] || continue
    mtime=$(stat -f %m "$review")
    ((mtime >= cutoff)) || continue
    if [[ "${review##*/}" =~ ^review-(plan|diff)-[0-9]+\.md$ ]] && ((mtime >= round_cutoff)); then
        while IFS= read -r msg; do say "$msg"; done < <(awk -v file="${review##*/}" '
            /^## / {
                if ($0 ~ /^## ([A-Z]+[0-9]+[a-z]?|[0-9]+\.)([: (]|$)/)
                    print file ": the heading \"" $0 "\" is an item; write each finding as a numbered item under ## Act on (lead-judgment.md) (a review file from before the rule: do not edit it)"
                if ($0 ~ /^## Act on/) act = 1
                if ($0 ~ /^## Fix check/) fix = 1
            }
            END { if (fix && !act) print file ": has ## Fix check and no ## Act on heading; write ## Act on with a numbered item for each finding, or None. (lead-judgment.md) (a review file from before the rule: do not edit it)" }' "$review")
    fi
    # A code gate round file of a run that started at or after graders_cutoff has a Criteria field in each Act on item.
    critrule=0 idrule=0 round_n=0
    if [[ "${review##*/}" =~ ^review-diff-([0-9]+)\.md$ && -n "${start-}" && ! "${start-}" < "$graders_cutoff" ]]; then
        critrule=1 round_n=$((10#${BASH_REMATCH[1]}))
        [[ -f "$run/analysis.md" && ! "$start" < "$crit_id_cutoff" ]] && idrule=1
    fi
    while IFS= read -r msg; do say "$msg"; done < <(awk -v file="${review##*/}" -v nitrule=$((mtime >= nit_cutoff)) -v nonerule=$((mtime >= none_cutoff)) -v critrule="$critrule" -v idrule="$idrule" -v round="$round_n" -v items="${CHECK_PLAN_CRITERIA_ITEMS:-}" -v analysis="$run/analysis.md" -v phase7="${CHECK_PLAN_AT_PHASE7:+1}" -v rows="$run/decisions.tsv" -v run="$run" "$rg_awk"'
        # crit <what>: the Criteria field of text names a criterion ID or none (its value is the rest of its line,
        # or the first non-empty next line when the colon ends the line, up to the next field). With idrule, each
        # ID is a criterion of analysis.md. At phase 7, and for the items of CHECK_PLAN_CRITERIA_ITEMS, each ID
        # needs a criterion change row from the first phase 6 row on.
        function crit(what,  n, lines, i, j, rest, id, found, k, m, t, has) {
            n = split(text, lines, "\n")
            for (i = 1; i <= n; i++) {
                m = lines[i]
                while (match(m, /`[^`]*`/)) { t = substr(m, RSTART, RLENGTH); gsub(/./, "#", t); m = substr(m, 1, RSTART - 1) t substr(m, RSTART + RLENGTH) }
                if (!match(m, "Criteria[*[:space:]]*(\\([^)]*\\))?[*[:space:]]*:")) continue
                has = 1
                rest = substr(lines[i], RSTART + RLENGTH)
                sub(/^[-*[:space:]]+/, "", rest)
                for (j = i + 1; rest == "" && j <= n; j++) { rest = lines[j]; sub(/^[-*[:space:]]+/, "", rest) }
                if (match(rest, /(^|[^A-Za-z])(Invariant|Siblings|Fix)[*[:space:]]*(\([^)]*\))?[*[:space:]]*:/)) rest = substr(rest, 1, RSTART - 1)
                break
            }
            if (!has) {
                print file ": " what " has no Criteria field; write Criteria: <IDs separated by commas> or Criteria: none"
                return
            }
            if (tolower(rest) ~ /^none([^a-z]|$)/) return
            while (gsub(/\([^()]*\)/, "", rest)) {}
            gsub(/"[^"]*"/, "", rest)
            if (!match(rest, idform)) {
                print file ": " what " has a Criteria field with no criterion ID and no none; write Criteria: <IDs separated by commas> or Criteria: none"
                return
            }
            rowcheck = phase7 || items == "all" || index(" " items " ", " " round "." item " ")
            while (match(rest, idform)) {
                id = substr(rest, RSTART, RLENGTH); sub(/^[^A-Z]/, "", id); sub(/[^A-Za-z0-9_]$/, "", id)
                rest = substr(rest, RSTART + RLENGTH - (substr(rest, RSTART + RLENGTH - 1, 1) ~ /[^A-Za-z0-9_]/))
                if (idrule && !(id in ctext)) {
                    if (!removed(id))
                        print file ": " what " has Criteria: " id ", which is no criterion ID of analysis.md; name a criterion ID or none (a verify check, an unknown, or a manual check is no criterion)"
                    continue
                }
                if (!rowcheck) continue
                found = 0
                for (k = 1; k <= nchanges; k++) if (changes[k] ~ ("(^|[^A-Za-z0-9])" id "([^A-Za-z0-9]|$)")) found = 1
                if (!found)
                    print file ": " what " has Criteria: " id ", and no criterion change row for " id " follows the first phase 6 row; edit the criterion in analysis.md first, then log it with .claude/skills/deliver/scripts/log-decision.sh " run " --from <file>: line 1 6, line 2 criterion change " id ": old ..., new ..., then the why, the evidence, and the result"
            }
        }
        # removed(id): a criterion change row removes id: "<id> [is|was] dropped" (or removed, deleted, gone), or
        # its text before the first colon names id and its new value is none, dropped, removed, deleted, or gone.
        function removed(id,  k, d, head, w) {
            w = "(^|[^a-z0-9])" tolower(id) "([^a-z0-9]|$)"
            for (k = 1; k <= nall; k++) {
                d = tolower(allchanges[k]); head = d; sub(/:.*/, "", head)
                if (d ~ ("(^|[^a-z0-9])" tolower(id) "( is| was)? (dropped|removed|deleted|gone)([^a-z]|$)")) return 1
                if (head ~ w && d ~ /(^|[^a-z])new[:,]? (none|dropped|removed|deleted|gone)([^a-z]|$)/) return 1
            }
            return 0
        }
        # missing <what>: print each field that text does not have, and a Siblings field that says
        # none with no search in its value (the text after its colon, or the first non-empty next line
        # when the colon ends the line, up to the next field).
        function missing(what,  n, lines, i, j, rest) {
            for (f = 1; f <= 2; f++)
                if (text !~ (field[f] "[*[:space:]]*(\\([^)]*\\))?[*[:space:]]*:"))
                    print file ": " what " has no " field[f] " field (a review file from before the rule: add the fields, or do not edit it)"
            if (!nonerule) return
            n = split(text, lines, "\n")
            for (i = 1; i <= n; i++) {
                if (!match(lines[i], field[2] "[*[:space:]]*(\\([^)]*\\))?[*[:space:]]*:")) continue
                rest = tolower(substr(lines[i], RSTART + RLENGTH))
                sub(/^[-*[:space:]]+/, "", rest)
                for (j = i + 1; rest == "" && j <= n; j++) { rest = tolower(lines[j]); sub(/^[-*[:space:]]+/, "", rest) }
                if (match(rest, /(^|[^a-z])(invariant|siblings|fix)[*[:space:]]*(\([^)]*\))?[*[:space:]]*:/)) rest = substr(rest, 1, RSTART - 1)
                if (rest ~ /^(none|n\/a|no|nothing)([^a-z]|$)/ && rest !~ /grepped/ && rest !~ /(^|[^a-z])(rg|grep)([^a-z]|$)/) {
                    print file ": " what " has a Siblings field with no sibling and no search; write \"none, grepped <what you searched>\" (a review file from before the rule: name the search, or do not edit it)"
                    return
                }
            }
        }
        # paren: the first parenthesis of $0 in lower case, or nothing.
        function paren(  t) { t = tolower($0); return match(t, /\([^)]*\)/) ? substr(t, RSTART, RLENGTH) : "" }
        # exempt: the first parenthesis is a nit tag that needs no field. With the nit rule, only a
        # nit tagged `no behavior change` is exempt.
        function exempt(  t) { t = paren(); return t ~ /^\(nit/ && (!nitrule || t ~ /no behavior change/) }
        # taken: the text of the whole bullet has a nit tag and taken (not "not taken"), in or
        # outside the tag, for example "(nit, x) ... Taken: a test case.". "nit" outside a tag does
        # not count: a warning can name the taken-nit rule.
        function taken(  t) {
            t = tolower(text); gsub(/not taken/, "", t)
            return t ~ /\(nit[^a-z]/ && t ~ /(^|[^a-z])taken([^a-z]|$)/
        }
        function close_item() {
            if (item && !skip) { missing("Act on item " item); if (critrule) crit("Act on item " item) }
            if (note && !skip && taken()) missing("Consider item " note)
            item = note = ""
        }
        function close_section() {
            if (inside == "act" && other && !numbered) print file ": ## Act on has no numbered item (a review file from before the rule: do not edit it)"
            inside = numbered = other = 0
        }
        BEGIN {
            field[1] = "Invariant"; field[2] = "Siblings"
            if (idrule) criteria(analysis)
            idform = "(^|[^A-Za-z0-9_])[A-Z]+[0-9]+[a-z]*([^A-Za-z0-9_]|$)"
            while ((phase7 || items != "" || idrule) && (getline line < rows) > 0) {
                split(line, c, "\t")
                if (c[2] == "6") seen6 = 1
                if (tolower(c[3]) !~ /^criterion change/) continue
                allchanges[++nall] = c[3]
                if (seen6) changes[++nchanges] = c[3]
            }
        }
        /^## / {
            close_item(); close_section(); notes = 0
            inside = $0 ~ /^## Act on/ ? "act" : nitrule && $0 ~ /^## Consider/ ? "consider" : ""
            next
        }
        !inside { next }
        inside == "act" && /^[0-9]+\. / {
            close_item(); item = $0 + 0; numbered = 1; text = $0
            # The tag starts the item: a nit tag in the middle of the text does not count.
            tag = tolower($0); sub(/^[0-9]+\.[[:space:]]*\**/, "", tag)
            skip = tag ~ /^\(nit/ && exempt()
            next
        }
        inside == "consider" && /^[-*] / {
            close_item(); note = ++notes; text = $0
            skip = exempt()
            next
        }
        inside == "act" && /^([-*] |### )/ { other = 1 }
        { text = text "\n" $0 }
        END { close_item(); close_section() }' "$review")
done
exit "$fail"
