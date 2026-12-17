#!/bin/bash
# Append one row to the decisions.tsv of a run. The script writes the ts column from the clock,
# so no agent types or estimates a time.
# Usage: log-decision.sh <run folder> <phase> <decision> <why> <evidence> <result>
#        log-decision.sh <run folder> --from <file>
# With --from, the file has five lines: phase, decision, why, evidence, result. Use it when a
# field has text that the guardrail hook blocks in a command, for example the check and the commit.
# The script removes the file after the row is appended, as .githooks/post-commit does for the
# commit message; a refused row keeps it.
# A row whose decision or result starts with `default` (any case) needs `Reverse:` (any case) in
# its why: the word or line that reverses the default (deliver autonomy rules). The phase is one
# digit (0-9), so land.sh finds the mutation pass row of phase 7. A decision that starts with
# `criterion change` (any case) needs a criterion of analysis.md whose text differs from its text at
# the last row for that ID (the rule below), and the words old and new. A decision or why with "red tree", "red-tree", "passed on the
# red", "old tree", or "old-tree" at a word start (any case) claims a test result on that tree:
# its evidence then names a file of the logs/ folder of the run (logs/<file>, or a path that ends
# in /<run name>/logs/<file>) that exists. Name the rule by its key (INR-030/claim), not by those
# words. Each phase 4 row of a run folder with a plan.md needs a
# passing scripts/check-plan.sh (CHECK_PLAN_AT_PHASE4=1): a Criteria: field for each plan gate
# change, and a criterion change row for each of its IDs, while such a row can still come before
# Phase 4. The plan gate must be closed: a review-plan-<n>.md file, and a phase 3 row after the
# last phase 2 row. For a run that starts after the cutoff in check-plan.sh, the Fix check of the last
# review-plan-<n>.md also has its lines (lead-judgment.md, Fix check). A phase 4 row in the commit form
# (`S2 committed: <hash>`, `S1 and S2 committed`; the rule is in commit_slices below) also needs, in the run
# folder, the file of each part that the Fix check defers to those slices (lead-judgment.md, Fix check).
# A phase 3 row that closes the
# plan gate (its decision starts with `plan gate closed` or another close form, such as `plan gate
# round 2 closed` or `close the plan gate`) of a run with a plan.md runs the same check,
# with that row counted as the phase 3 row. So does each phase 3 row, whatever its words, once the
# review-plan-<n>.md with the highest number has a `## Fix check` heading, except a row whose decision
# starts with `criterion change`: that row repairs the gap, and the check cannot count it before the
# append. A row that starts with `correcting row` and names (plan gate <r> item <n>) skips the plan checks of
# phases 3, 4, and 6 for the same reason: a criterion change row with a wrong key stays in decisions.tsv, and the
# check asks for that row. A later round file with no heading ends the check. A phase 6 row needs a passing scripts/check-plan.sh with
# no variable, the check of the land: the review files have their fields. A criterion change row skips that check.
# A phase 6 row that reports a fix check also runs it with CHECK_PLAN_FIX_CHECK=1: the Fix check of the last
# review-diff-<n>.md has a line, with its parts, for each Act on item that the row checks. A row reports a fix
# check when its decision starts with `fix check`, has `fix check of`, has a code gate name or a landing label
# (L2, G1) just before `fix check`, or closes the code gate (`code gate closed`, `close the code gate`, and
# not `not closed`). A close row checks each item. Another row checks the <round>.<item> words that are an
# item (`1.1 to 1.3` and `1.1-1.3` are a range of one round); a word that is no item (`1.5 s`) counts for
# nothing; no item named means each item. A row is no report when a to-come word (pending, to come, waits,
# started, next, after) follows `fix check`, its `of` part, a colon, or item words (`1.1 to 1.9`), and no
# clause of the row (split at `;` and a sentence end) with `fix check` or an item has a result word (ok,
# pass, holds, fails, corrected).
# The same rows also run CHECK_PLAN_CRITERIA_ITEMS: each Criteria: ID of the items that the row checks needs a
# criterion change row (all items for a close row; the items of a fix check row; the items of a gate-fix row, whose
# forms are in gate_fix_forms below). A gate-fix row counts at phase 4 or later once the run has a phase 6
# row, so a relabel to phase 4 gets the check; when the last review-diff-<n>.md has a `## Fix check` heading, the
# Fix check line of each such item is also needed. A gate-fix row that names no item is refused, and the message
# prints gate_fix_forms.
# A row of a run folder with a run.md that enters phase 5, 6, or 7 (the last row of decisions.tsv
# has another phase, and the header row counts as none) also needs a passing
# scripts/check-eval-keys.sh against origin/main: each evals.md key that the branch of the last
# `- Branch:` line adds or changes has a graded eval folder. A gate-fix row after a phase 6 row is
# no entry, so it is not checked again. The first phase 4 row copies analysis.md to analysis-gate.md; check-plan.sh then
# needs a criterion change row for each criterion line that differs from the copy. A phase 4 row
# that is a criterion change row skips the plan check once the copy exists. The first phase 7 row of a run folder with a plan.md needs a passing
# scripts/check-plan.sh (CHECK_PLAN_AT_PHASE7=1): the Fix check has a line for each Act on item of
# each review-diff-<n>.md round, with the parts that lead-judgment.md, Fix check names, and each deferred
# control of the plan gate has its file. Else the script appends nothing and exits 2.
set -euo pipefail

usage="usage: log-decision.sh <run folder> <phase> <decision> <why> <evidence> <result>
       log-decision.sh <run folder> --from <file>"
from_file=""
if [[ $# -eq 3 && "$2" == --from ]]; then
    [[ -f "$3" ]] || { echo "no file $3" >&2; exit 2; }
    from_file="$3"
    fields=()
    while IFS= read -r line || [[ -n "$line" ]]; do fields+=("$line"); done < "$3"
    [[ ${#fields[@]} -eq 5 ]] || { echo "$3 has ${#fields[@]} lines; it must have five lines" >&2; exit 2; }
    set -- "$1" "${fields[@]}"
fi
[[ $# -eq 6 ]] || { echo "$usage" >&2; exit 2; }
file="$1/decisions.tsv"
[[ -f "$file" ]] || { echo "no decisions.tsv in $1; open the run with new-run.sh" >&2; exit 2; }
shift
[[ "$1" =~ ^[0-9]$ ]] || { echo "the phase '$1' is not one digit; write the phase number only, for example 4" >&2; exit 2; }
lower() { tr '[:upper:]' '[:lower:]' <<<"$1"; }
if [[ "$(lower "$2")" == default* || "$(lower "$5")" == default* ]] && [[ "$(lower "$3")" != *reverse:* ]]; then
    echo "the decision or the result starts with default, and the why has no Reverse: <the word or line that reverses it>" >&2
    exit 2
fi
# A criterion change row needs a criterion whose text in analysis.md differs from its text at the
# last row for that ID. The text of a criterion is its line of the ## Acceptance criteria section
# and the indented lines under it, joined by single spaces (the rule of check-plan.sh for the first
# line). The last row for an ID is its last line in criteria-logged.tsv of the run folder; an ID with
# no line there reads analysis-gate.md, and an ID with neither counts as new. The row names the ID
# (a whole word; an ID may have dotted parts, so C4.2 is not C4). A row that names an ID which is in no criteria section is refused: a criterion
# outside the section has no text to compare, so no edit buys the row. Such a word is an ID only when
# it starts with C or with the capitals of a criterion ID, or when it starts an item line of analysis.md
# or analysis-gate.md, so a word such as MP3 is no ID. A row that names no ID needs an
# analysis.md whose hash differs from the #file line of criteria-logged.tsv (else from analysis-gate.md).
# A run with no baseline at all (no line in criteria-logged.tsv and no analysis-gate.md) has none to
# compare: its first row needs an analysis.md newer than decisions.tsv, the old file-time rule.
# A passing row appends one line "<ID><TAB><text>" for each ID that it names, and a #file line.
# Each row of any phase also gives a baseline to the criteria that have none: while no
# analysis-gate.md exists, it appends the same line for each ID of the section with no line yet (and
# a #file line when there is none), so a later row for that ID compares with the text at the first
# row after the ID appeared. An ID that appears after that row, or after the gate copy, has no
# baseline: it is new, and its first row needs no edit after the add. The row that makes the gate
# copy appends a line for each ID and a #file line, so the baseline of every ID is the gate text.
# criteria-logged.tsv is append-only, as decisions.tsv is: only this script writes it.
# criteria <file> prints "<ID><TAB><text>" for each criterion of the section.
criteria() {
    [[ -f "$1" ]] || return 0
    awk '
        function flush() { if (cur != "") print cur "\t" txt; cur = "" }
        /^## / { flush(); on = ($0 ~ /^## Acceptance criteria[[:space:]]*$/); next }
        !on { next }
        /^[[:space:]]*$/ { next }
        /^[[:space:]]/ {
            if (cur != "") { t = $0; gsub(/[\t ]+/, " ", t); sub(/^ /, "", t); sub(/ $/, "", t); txt = txt " " t }
            next
        }
        {
            flush()
            if ($0 !~ /^(- |[0-9]+\. |\|)/) next
            t = $0; sub(/^(- |[0-9]+\. |\|)[*[:space:]]*/, "", t)
            if (!match(t, /^[A-Z]+[0-9]+(\.[0-9]+)*[a-z]*/) || substr(t, RLENGTH + 1, 1) ~ /[A-Za-z0-9]/) next
            id = substr(t, 1, RLENGTH)
            if (id in seen) next
            seen[id] = 1; cur = id; txt = $0; gsub(/\t/, " ", txt)
        }
        END { flush() }' "$1"
}
new_logged=""
# A correcting row (it starts with those words and names (plan gate <r> item <n>)) is the row that a check-plan.sh
# refusal asks for after a criterion change row with a wrong key: the check cannot count it before the append, so it
# skips the plan checks below, as a criterion change row does.
correcting_row() {
    local d
    d="$(lower "$1")"
    [[ "$d" == "correcting row"* && "$d" =~ plan\ gate\ [0-9]+\ item\ [0-9]+ ]]
}
if [[ "$(lower "$2")" == "criterion change"* ]]; then
    run_dir="${file%/*}"
    [[ -f "$run_dir/analysis.md" ]] || {
        echo "a criterion change row needs ${run_dir}/analysis.md: change the criterion there, then log the row" >&2
        exit 2
    }
    word='(^|[^a-z])old([^a-z]|$)'
    text="$(lower "$2 $3")"
    [[ "$text" =~ $word && "$text" =~ ${word/old/new} ]] || { echo "a criterion change row names the old and new value (the words old and new)" >&2; exit 2; }
    criteria "$run_dir/analysis.md" > "$run_dir/.criteria-now.$$"
    criteria "$run_dir/analysis-gate.md" > "$run_dir/.criteria-gate.$$"
    file_sha="$(shasum -a 256 < "$run_dir/analysis.md")"
    gate_sha=""
    [[ ! -f "$run_dir/analysis-gate.md" ]] || gate_sha="$(shasum -a 256 < "$run_dir/analysis-gate.md")"
    baseless=0 newer=0
    if [[ ! -s "$run_dir/criteria-logged.tsv" && ! -f "$run_dir/analysis-gate.md" ]]; then
        baseless=1
        ! awk -v a="$(stat -f %Fm "$run_dir/analysis.md")" -v d="$(stat -f %Fm "$file")" 'BEGIN { exit !(a > d) }' || newer=1
    fi
    code=0
    new_logged="$(BASELESS="$baseless" NEWER="$newer" DECISION="$2" NOW="$run_dir/.criteria-now.$$" GATE="$run_dir/.criteria-gate.$$" LOGGED="$run_dir/criteria-logged.tsv" FILESHA="$file_sha" GATESHA="$gate_sha" ANALYSIS="$run_dir/analysis.md" GATEFILE="$run_dir/analysis-gate.md" awk '
        function load(file, text, has,  l, i, id) {
            while ((getline l < file) > 0) { i = index(l, "\t"); id = substr(l, 1, i - 1); text[id] = substr(l, i + 1); has[id] = 1; known[id] = 1 }
            close(file)
        }
        # items(file): the ID of each item line of the file, in any section.
        function items(file,  l, t) {
            while ((getline l < file) > 0) {
                if (l !~ /^(- |[0-9]+\. |\|)/) continue
                t = l; sub(/^(- |[0-9]+\. |\|)[*[:space:]]*/, "", t)
                if (match(t, /^[A-Z]+[0-9]+(\.[0-9]+)*[a-z]*/) && substr(t, RLENGTH + 1, 1) !~ /[A-Za-z0-9]/) item[substr(t, 1, RLENGTH)] = 1
            }
            close(file)
        }
        BEGIN {
            load(ENVIRON["NOW"], now, hasnow); load(ENVIRON["GATE"], gate, hasgate); load(ENVIRON["LOGGED"], logged, haslogged)
            delete known["#file"]
            items(ENVIRON["ANALYSIS"]); items(ENVIRON["GATEFILE"])
            prefix["C"] = 1
            for (id in known) { p = id; sub(/[0-9].*/, "", p); prefix[p] = 1 }
            rest = ENVIRON["DECISION"]
            while (match(rest, /(^|[^A-Za-z0-9])[A-Z]+[0-9]+(\.[0-9]+)*[a-z]*([^A-Za-z0-9]|$)/)) {
                tok = substr(rest, RSTART, RLENGTH); rest = substr(rest, RSTART + RLENGTH)
                gsub(/^[^A-Z]+/, "", tok); gsub(/[^A-Za-z0-9]+$/, "", tok)
                p = tok; sub(/[0-9].*/, "", p)
                if (tok in known) named[tok] = 1; else if ((p in prefix) || (tok in item)) outside[tok] = 1
            }
            if (length(named) == 0 && length(outside) > 0) exit 4
            ok = 0
            for (id in named) {
                base = (id in haslogged) ? logged[id] : ((id in hasgate) ? gate[id] : "")
                if (((id in hasnow) ? now[id] : "") != base) ok = 1
            }
            if (length(named) == 0) ok = (ENVIRON["FILESHA"] != (("#file" in haslogged) ? logged["#file"] : ENVIRON["GATESHA"]))
            if (ENVIRON["BASELESS"] == 1) ok = (ENVIRON["NEWER"] == 1)
            if (!ok) exit 3
            for (id in named) print id "\t" ((id in hasnow) ? now[id] : "")
            print "#file\t" ENVIRON["FILESHA"]
        }')" || code=$?
    rm -f "$run_dir/.criteria-now.$$" "$run_dir/.criteria-gate.$$"
    case "$code" in
        0) ;;
        4)
            echo "a criterion change row names an ID that is in no ## Acceptance criteria section of ${run_dir}/analysis.md or analysis-gate.md: put the criterion in that section (scripts/check-plan.sh reads it there), and name its ID" >&2
            exit 2 ;;
        *)
            echo "a criterion change row needs a criterion whose text in ${run_dir}/analysis.md differs from its text at the last row for that ID (the first row reads analysis-gate.md; a run with no baseline needs an analysis.md newer than decisions.tsv): change the criterion there, and name its ID in the row" >&2
            exit 2 ;;
    esac
fi
claim='(^|[^a-z])(red[- ]tree|passed on the red|old[- ]tree)'
if [[ "$(lower "$2 $3")" =~ $claim ]]; then
    run_dir="${file%/*}"
    run_name="$(basename "$run_dir")"
    named=0
    while IFS= read -r evidence_word; do
        evidence_word="${evidence_word%.}"
        evidence_word="${evidence_word%%:*}"
        if [[ "$evidence_word" == logs/* ]]; then log_file="${evidence_word#logs/}"
        elif [[ "$evidence_word" == */"$run_name"/logs/* ]]; then log_file="${evidence_word##*/"$run_name"/logs/}"
        else continue
        fi
        [[ "$log_file" != *..* && -f "$run_dir/logs/$log_file" ]] && named=1
    done < <(tr ',;() \t' '\n' <<<"$4")
    [[ $named -eq 1 ]] || {
        echo "a row that claims a red-tree or old-tree test result names a file of $run_dir/logs/ in its evidence: write the log there, then log the row, or, for no test claim, name the rule INR-030/claim" >&2
        exit 2
    }
fi

plan_check="$(cd "$(dirname "$0")/../../../.." && pwd)/scripts/check-plan.sh"
# commit_slices <plan.md> <decision>: the slice IDs of a decision in the commit form, space separated, else nothing.
# The form: the start, an optional `slice` or `slices` word, one or more IDs of `###` headings of the plan joined
# by `,`, `and`, or `+` (an ID ends at a character that is not a letter, a digit, or `-`; backticks do not count),
# then up to 40 characters with no `:` or `;`, then the word `committed`. `<a> to <b>` names each slice from a to b
# in plan order. `not` up to three words before `committed`, or `uncommitted`, is no commit row (the not_closed
# form); nor is a part, a stage, or the red step (`part`, `stage`, or `red` before `committed`).
commit_slices() {
    DECISION="$2" awk -v plan="$1" '
        BEGIN {
            while ((getline l < plan) > 0) {
                if (l ~ /^## /) { ins = (l ~ /^## Slices([[:space:]].*)?$/); continue }
                if (ins && l ~ /^### /) { split(l, w, " "); id = w[2]; gsub(/`/, "", id); sub(/:$/, "", id); if (!(id in slice)) { slice[id] = ++m; ord[m] = id } }
            }
            rest = ENVIRON["DECISION"]; gsub(/`/, "", rest)
            if (match(rest, /^[Ss]lices? +/)) rest = substr(rest, RLENGTH + 1)
            n = 0; from = ""
            while (match(rest, /^[A-Za-z0-9-]+/) && (substr(rest, 1, RLENGTH) in slice)) {
                id = substr(rest, 1, RLENGTH); rest = substr(rest, RLENGTH + 1)
                if (from != "") for (k = slice[from] + 1; k < slice[id]; k++) ids[++n] = ord[k]
                ids[++n] = id; from = ""
                if (match(rest, /^ +to +/)) from = id
                else if (!match(rest, /^( *[,+] *| *, *and +| +and +)/)) break
                joined = substr(rest, RLENGTH + 1)
                if (!match(joined, /^[A-Za-z0-9-]+/) || !(substr(joined, 1, RLENGTH) in slice)) break
                rest = joined
            }
            if (!n) exit
            low = tolower(rest)
            if (!match(low, /(^|[^a-z0-9])committed([^a-z0-9]|$)/)) exit
            before = substr(low, 1, RSTART - 1 + (substr(low, RSTART, 1) !~ /[a-z0-9]/))
            if (length(before) > 40 || before ~ /[:;]/) exit
            if (before ~ /(^|[^a-z])not( [a-z]+)?( [a-z]+)?( [a-z]+)? *$/) exit
            if (before ~ /(^|[^a-z])(parts?|stages?|red)([^a-z]|$)/) exit
            for (i = 1; i <= n; i++) printf "%s%s", (i > 1 ? " " : ""), ids[i]
        }'
}
# A phase 4 row: the plan gate is closed, so plan.md must pass check-plan.sh now. A row in the commit form
# also needs the file of each control that the Fix check defers to its slices.
if [[ "$1" == 4 && -f "${file%/*}/plan.md" ]] && ! [[ "$(lower "$2")" == "criterion change"* && -f "${file%/*}/analysis-gate.md" ]] && ! correcting_row "$2"; then
    if ! out="$(CHECK_PLAN_AT_PHASE4=1 CHECK_PLAN_COMMITTED="$(commit_slices "${file%/*}/plan.md" "$2")" "$plan_check" "${file%/*}" 2>&1)"; then
        printf '%s\na phase 4 row needs a passing check-plan.sh: fix plan.md, log the rows above, or add the Fix check lines, then log this row\n' "$out" >&2
        exit 2
    fi
fi
# A phase 3 row that closes the plan gate, or comes after the Fix check (a ## Fix check heading in
# the review-plan-<n>.md with the highest number), runs the check of the first phase 4 row, with the
# row itself counted as the phase 3 row. A criterion change row skips it, as the header says.
# close_form_of <gate name> <pattern of an optional label after the name>: the regex of a decision that closes the gate.
close_form_of() {
    printf '%s' "^((default:? )?([a-z0-9]+ )?$1$2( is| [0-9]+( \([^)]*\))?| round ([0-9]+|on [^:;,]*))?( round [0-9]+)?( judged and)? closed|($1 fix check|fix check of (the )?$1).*[;,] (the )?gate closed|(close|closes|closed|closing) (the )?$1)([^a-z]|\$)"
}
close_form="$(close_form_of 'plan gate' '')"
code_close_form="$(close_form_of 'code gate' '( l[0-9]+[a-z]?)?')"
not_closed='(^|[^a-z])not( [a-z]+){0,3} clos(e|ed|es|ing)([^a-z]|$)'
fix_checked=0
if [[ "$1" == 3 && -f "${file%/*}/plan.md" ]]; then
    last=0 last_review=""
    for review in "${file%/*}"/review-plan-*.md; do
        [[ "${review##*/}" =~ ^review-plan-([0-9]+)\.md$ ]] || continue
        if ((10#${BASH_REMATCH[1]} > last)); then last=$((10#${BASH_REMATCH[1]})); last_review="$review"; fi
    done
    if [[ -n "$last_review" ]] && grep -q '^## Fix check' "$last_review"; then fix_checked=1; fi
fi
if [[ "$1" == 3 && -f "${file%/*}/plan.md" && "$(lower "$2")" != "criterion change"* ]] && ! correcting_row "$2" \
    && { [[ $fix_checked -eq 1 ]] || [[ "$(lower "$2")" =~ $close_form && ! "$(lower "$2")" =~ $not_closed ]]; }; then
    if ! out="$(CHECK_PLAN_AT_PHASE4=1 CHECK_PLAN_GATE_CLOSE=1 "$plan_check" "${file%/*}" 2>&1)"; then
        printf '%s\na phase 3 row that closes the plan gate, or comes after its Fix check, needs the check of the first phase 4 row: log the criterion change rows or add the Fix check lines, then log this row\n' "$out" >&2
        exit 2
    fi
fi
# The first phase 4 row: analysis.md is copied to analysis-gate.md, so check-plan.sh can find a criterion
# that a later row changes. A run that has phase 4 rows and no copy is older than the rule.
gate_made=0
if [[ "$1" == 4 && -f "${file%/*}/analysis.md" && ! -e "${file%/*}/analysis-gate.md" ]] && ! awk -F'\t' '$2 == "4" { f = 1 } END { exit !f }' "$file"; then
    cp "${file%/*}/analysis.md" "${file%/*}/analysis-gate.md"
    gate_made=1
fi
# A phase 6 row: check-plan.sh passes as the land check runs it (no plan gate test), so the review
# fields are complete before the fixer starts. The criterion change row repairs a missing criterion
# change row, which that check refuses, so it skips the check. A row that reports a fix check also
# needs the Fix check line of each item that it checks (the header gives the words that make a report).
gate_fix_form='^(lead )?((l[0-9]+[a-z]? )?code gate[^:;]{0,30}|[lg][0-9]+[a-z]?) fix check([^a-z]|$)'
to_come_form='fix check( of( [a-z0-9.,-]+){1,8})?:?( ([0-9]+\.[0-9]+(-[0-9]+\.[0-9]+)?|to|and|-),?)*:? (is |are )?(pending|to come|waits|started|next|after)([^a-z]|$)'
result_form='(^|[^a-z])(ok|pass(es|ed)?|holds?|held|fail(s|ed)?|corrected)([^a-z]|$)'
# act_items <run folder>: one <round>.<item> line for each numbered item under `## Act on` of each review-diff-<n>.md.
act_items() {
    local review round
    for review in "$1"/review-diff-*.md; do
        [[ "${review##*/}" =~ ^review-diff-([0-9]+)\.md$ ]] || continue
        round=$((10#${BASH_REMATCH[1]}))
        awk -v round="$round" '/^## / { act = ($0 ~ /^## Act on/); next } act && /^[0-9]+\. / { k = $0; sub(/\..*/, "", k); print round "." (k + 0) }' "$review"
    done
}
# fix_check_items <run folder> <decision>: the <round>.<item> words of the decision that are an Act on item
# of a review-diff-<n>.md, a range "a.b to a.c" or "a.b-a.c" of one round expanded, in one line.
fix_check_items() {
    act_items "$1" | DECISION="$2" awk '
        { item[$0] = 1 }
        END {
            d = tolower(ENVIRON["DECISION"])
            while (match(d, /[0-9]+\.[0-9]+ ?- ?[0-9]+\.[0-9]+/)) {
                s = substr(d, RSTART, RLENGTH); sub(/ ?- ?/, " to ", s)
                d = substr(d, 1, RSTART - 1) s substr(d, RSTART + RLENGTH)
            }
            gsub(/[^[:alnum:]_.]/, " ", d)
            n = split(d, t, " ")
            for (i = 1; i <= n; i++) { w = t[i]; sub(/\.+$/, "", w); tok[i] = (w ~ /^[0-9]+\.[0-9]+$/) ? w : "" }
            for (i = 1; i <= n; i++) {
                if (tok[i] == "") continue
                split(tok[i], a, "."); r = a[1] + 0
                if ((r "." (a[2] + 0)) in item) named[r "." (a[2] + 0)] = 1
                if (t[i + 1] == "to" && tok[i + 2] != "") {
                    split(tok[i + 2], b, ".")
                    if (r == b[1] + 0) for (k = a[2] + 0; k <= b[2] + 0; k++) if ((r "." k) in item) named[r "." k] = 1
                }
            }
            for (k in named) printf "%s ", k
        }'
}
# fix_check_result <run folder> <decision>: true when a clause of the decision (split at ; and at a sentence end)
# has a result word and `fix check` or an Act on item, so a result about the gate in another clause is none.
fix_check_result() {
    local clause
    while IFS= read -r clause; do
        [[ "$clause" =~ $result_form ]] || continue
        [[ "$clause" == *"fix check"* || -n "$(fix_check_items "$1" "$clause")" ]] && return 0
    done < <(awk '{ gsub(/;|\. /, "\n"); print }' <<<"$2")
    return 1
}
# fix_check_report <run folder> <decision>: prints close for a row that closes the code gate, report for another
# row that reports a fix check, and nothing for any other row.
fix_check_report() {
    local d
    d="$(lower "$2")"
    if [[ "$d" =~ $code_close_form && ! "$d" =~ $not_closed ]]; then echo close
    elif [[ "$d" =~ $to_come_form ]] && ! fix_check_result "$1" "$d"; then return 0
    elif [[ "$d" == "fix check"* || "$d" == *"fix check of"* || "$d" =~ $gate_fix_form ]]; then echo report
    fi
}
# gate_fix_forms: the row forms that name an Act on item, and the rule that a negated fix clause names none. This text is
# the only copy: the refusal below prints it, and the header and lead-judgment.md point to it.
gate_fix_forms='A gate-fix row names each Act on item that it fixes in one of these forms. A fix verb is fix, fixed, committed, done, or applied, as a whole word.
1. A clause (it ends at : or ;) with a fix verb that has `act on <items>`, `gate fix [<label>] item(s) <items>`, `gate fix <r>.<n>`, or `(code gate <r> item <n>)`.
2. The start `(code) gate <r> act on|item(s) <items>:`, also with a landing label, `round` after `gate`, a comma before `act on`, or a parenthesis before the colon.
3. The start `(code) gate [<r>] [fix <n>,] [fixes] item(s)|nit(s)|act on <items>`, with a fix verb or `fixes` in its first clause.
4. After a head `(code) gate [<r>] fixes [<fix verb>]:` or `(code) gate [<r>] item(s) <fix verb>:`, a clause that starts with `item(s) <items>`, and each later `, item(s) <items>` of that clause.
<items> is <n> or <r>.<n> words joined by `,`, `and`, `to`, or `-` (`to` and `-` give a range of one round). The word `item`, `items`, `nit`, or `nits` may come before a word of the list. A word with no round takes the number after `gate` or `round`; with none, each round that has the item.
A clause with `not` or `nothing` before its fix verb fixes no item. A fix number (`gate fix 3`) and a count of items name no item. A row that names a nit or Consider number is not refused. A fold row, a red-step row, a verdict row, a fix check row, and a code gate close row are no gate-fix row.'
# gate_fix_read <run folder> <decision> <mode>: reads the decision for the forms in gate_fix_forms. Mode items prints the
# <round>.<item> words that it names, in one line. Mode unnamed prints 1 for a gate-fix row that names no number in these
# forms, and nothing else (a row with no Act on item has nothing to name; code_close_form and not_closed give the close row).
# A call of `match` resets RSTART and RLENGTH, so a helper that calls `match` runs before its caller reads them.
gate_fix_read() {
    act_items "$1" | DECISION="$2" MODE="$3" CLOSE="$code_close_form" NOTCLOSED="$not_closed" awk '
        BEGIN {
            verb = "(^|[^a-z0-9_])(fix|fixed|committed|done|applied)([^a-z0-9_]|$)"
            V = "(fix|fixed|committed|done|applied)"
            lab = "^([lg][0-9]+[a-z]? )?(code )?gate( round)?"
            list = "^[0-9]+(\\.[0-9]+)?( *(,|and|, and|to|-) *((nits?|items?) )?[0-9]+(\\.[0-9]+)?)*"
        }
        { item[$0] = 1; split($0, p, "."); has[p[1] + 0] = 1; nitems++ }
        function name(r, n,  key, rr) {
            anynum = 1
            if (r != "") { key = (r + 0) "." (n + 0); if (key in item) named[key] = 1; return }
            for (rr in has) { key = rr "." (n + 0); if (key in item) named[key] = 1 }
        }
        # names(s, r): name each item of the <items> list at the start of s.
        function names(s, r,  n, t, i, a, b, rr, lo, hi, k) {
            match(s, list)
            s = substr(s, 1, RLENGTH); gsub(/ *- */, " to ", s); gsub(/,/, " ", s)
            n = split(s, t, " ")
            for (i = 1; i <= n; i++) {
                if (t[i] !~ /^[0-9]/) continue
                if (index(t[i], ".")) { split(t[i], a, "."); rr = a[1]; lo = a[2] } else { rr = r; lo = t[i] }
                name(rr, lo)
                if (t[i + 1] != "to" || t[i + 2] !~ /^[0-9]/) continue
                hi = t[i + 2]
                if (index(hi, ".")) { split(hi, b, "."); if (rr == "" || b[1] + 0 != rr + 0) continue; hi = b[2] }
                for (k = lo + 1; k < hi + 0; k++) name(rr, k)
            }
        }
        function negated(c) {
            if (!match(c, /(^|[^a-z])(not|nothing)([^a-z]|$)/)) return 0
            return substr(c, RSTART + RLENGTH - 1) ~ verb
        }
        function roundof(h,  s) {
            if (!match(h, /gate( round)? +[0-9]+/)) return ""
            s = substr(h, RSTART, RLENGTH); sub(/^[^0-9]*/, "", s); return s + 0
        }
        function parse(d,  rnd, s, h, rest, after, fc, c2, nc, clause, i, c, r, t) {
            if (d ~ /verdict/) return
            rnd = ""
            if (match(d, /(^|[^a-z])(code gate|gate|round) +[0-9]+([^0-9.]|$)/)) {
                rnd = substr(d, RSTART, RLENGTH); sub(/^[^0-9]*/, "", rnd); sub(/[^0-9].*$/, "", rnd)
            }
            fc = d; sub(/[:;].*/, "", fc)
            # Form 2: the start with an item list before the colon.
            if (match(d, lab " +[0-9]+,? +(act on|items?) +[0-9]")) {
                s = substr(d, 1, RLENGTH - 1); sub(/^.*gate( round)? +/, "", s); rest = substr(d, RLENGTH)
                if (match(rest, list "( *\\([^)]*\\))?:")) {
                    after = substr(rest, RLENGTH + 1); sub(/[:;].*/, "", after)
                    if (!negated(after)) names(rest, s + 0)
                }
            }
            # Form 3: the start with a fix verb or fixes in the first clause.
            if (match(d, lab "( +[0-9]+)?,?( +fix +[0-9]+,?)?( +fixes)? +(items?|nits?|act on) +[0-9]")) {
                h = substr(d, 1, RLENGTH - 1); rest = substr(d, RLENGTH)
                if ((fc ~ verb || h ~ / fixes /) && !negated(fc)) names(rest, roundof(h))
            }
            # Form 4: a gate-fix head, and the next clause starts with the item list.
            if (fc ~ (lab "( +[0-9]+)? +(fixes( +" V ")?|items? +" V ") *$")) {
                nc = split(d, clause, /[:;]/)
                c2 = clause[2]; gsub(/\([^)]*\)/, "", c2)
                if (!negated(c2) && match(c2, /^ *items? +[0-9]/)) {
                    c2 = substr(c2, RLENGTH); r = roundof(fc); names(c2, r)
                    while (match(c2, /, *items? +[0-9]/)) { c2 = substr(c2, RSTART + RLENGTH - 1); names(c2, r) }
                }
            }
            # Form 1: a clause with a fix verb.
            nc = split(d, clause, /[:;]/)
            for (i = 1; i <= nc; i++) {
                c = clause[i]
                if (c !~ verb || negated(c)) continue
                while (match(c, /\(code gate [0-9]+ item [0-9]+\)/)) {
                    s = substr(c, RSTART, RLENGTH); c = substr(c, RSTART + RLENGTH)
                    split(s, t, " "); name(t[3], t[5])
                }
                c = clause[i]
                while (match(c, /(^|[^a-z0-9])(act on|gate[- ]fix( [a-z][0-9]?)?( items?)?) +[0-9]/)) {
                    s = substr(c, RSTART, RLENGTH); c = substr(c, RSTART + RLENGTH - 1)
                    if (s ~ /act on|item/ || c ~ /^[0-9]+\.[0-9]/) names(c, rnd)
                }
            }
        }
        function unnamed(d,  fc, nc, clause, i, c, hit) {
            if (anynum || nitems == 0) return 0
            if (d ~ /verdict|fix check|red step/) return 0
            if (d ~ ENVIRON["CLOSE"] && d !~ ENVIRON["NOTCLOSED"]) return 0
            fc = d; sub(/[:;].*/, "", fc)
            if (fc ~ /(^|[^a-z])fold([^a-z]|$)/ || d ~ /^fold [0-9]+\.[0-9]+/) return 0
            hit = 0
            nc = split(d, clause, /[:;]/)
            for (i = 1; i <= nc; i++) {
                c = clause[i]
                if (c !~ verb || negated(c)) continue
                if (i == 1 && c ~ (lab "( +[0-9]+)?,? +(fix|fixes|items?|act on)([^a-z]|$)")) hit = 1
                if (c ~ /(^|[^a-z])act on([^a-z]|$)/) hit = 1
            }
            return hit
        }
        END {
            d = tolower(ENVIRON["DECISION"]); gsub(/act-on/, "act on", d)
            parse(d)
            if (ENVIRON["MODE"] == "unnamed") { if (unnamed(d)) print 1; exit }
            for (k in named) printf "%s ", k
        }'
}
# gate_fix_items <run folder> <decision>: the <round>.<item> words that a gate-fix row names, in one line, else nothing.
# The forms are in gate_fix_forms.
gate_fix_items() { gate_fix_read "$1" "$2" items; }
# gate_fix_unnamed <run folder> <decision>: prints 1 for a gate-fix row that names no item (see gate_fix_read).
gate_fix_unnamed() { gate_fix_read "$1" "$2" unnamed; }
# diff_fix_checked <run folder>: true when the review-diff-<n>.md with the highest number has a ## Fix check heading.
diff_fix_checked() {
    local review last=0 last_review=""
    for review in "$1"/review-diff-*.md; do
        [[ "${review##*/}" =~ ^review-diff-([0-9]+)\.md$ ]] || continue
        if ((10#${BASH_REMATCH[1]} > last)); then last=$((10#${BASH_REMATCH[1]})); last_review="$review"; fi
    done
    [[ -n "$last_review" ]] && grep -q '^## Fix check' "$last_review"
}
# A gate-fix row of phase 4 or later counts once the run has a phase 6 row (a phase 6 row always counts), so a
# row that a phase 6 refusal sent to phase 4 gets the same check.
gate_items=""
if [[ "$1" =~ ^[4-9]$ && -f "${file%/*}/plan.md" && "$(lower "$2")" != "criterion change"* ]] && ! correcting_row "$2" \
    && { [[ "$1" == 6 ]] || awk -F'\t' '$2 == "6" { f = 1 } END { exit !f }' "$file"; }; then
    gate_items="$(gate_fix_items "${file%/*}" "$2")"
    if [[ -z "$gate_items" && -n "$(gate_fix_unnamed "${file%/*}" "$2")" ]]; then
        printf 'a gate-fix row names no item, so the Criteria check of its items cannot run. Name each item that the row fixes:\n%s\n' "$gate_fix_forms" >&2
        exit 2
    fi
fi
fix_check="" fix_items="" fix_hint="" crit_items=""
if [[ ( "$1" == 6 || -n "$gate_items" ) && -f "${file%/*}/plan.md" && "$(lower "$2")" != "criterion change"* ]] && ! correcting_row "$2"; then
    if [[ "$1" == 6 ]]; then
        case "$(fix_check_report "${file%/*}" "$2")" in
            close) fix_check=1 crit_items=all ;;
            report) fix_check=1 fix_items="$(fix_check_items "${file%/*}" "$2")" crit_items="${fix_items:-all}" ;;
        esac
    fi
    if [[ -n "$gate_items" ]]; then
        [[ "$crit_items" == all ]] || crit_items="$crit_items$gate_items"
        if diff_fix_checked "${file%/*}"; then
            [[ -n "$fix_check" && -z "$fix_items" ]] || fix_items="$fix_items$gate_items"
            fix_check=1
        fi
    fi
    [[ -z "$fix_check" ]] || fix_hint=' (a row that reports a fix check also needs the Fix check line of each item that it checks)'
    if ! out="$(CHECK_PLAN_FIX_CHECK="$fix_check" CHECK_PLAN_FIX_ITEMS="$fix_items" CHECK_PLAN_CRITERIA_ITEMS="$crit_items" "$plan_check" "${file%/*}" 2>&1)"; then
        [[ -z "$crit_items" || "$out" != *'and no criterion change row for'* ]] ||
            fix_hint+=' (a gate-fix row, a fix check row, and a code gate close row need the criterion change row of each Criteria ID of their items: log it first)'
        printf '%s\na phase 6 row, or a gate-fix row, needs a passing check-plan.sh: fix the review file or the plan, then log this row%s\n' "$out" "$fix_hint" >&2
        exit 2
    fi
fi
# The first phase 7 row: the Fix check of the last review round has a line for each Act on item.
if [[ "$1" == 7 && -f "${file%/*}/plan.md" ]] && ! awk -F'\t' '$2 == "7" { f = 1 } END { exit !f }' "$file"; then
    if ! out="$(CHECK_PLAN_AT_PHASE7=1 "$plan_check" "${file%/*}" 2>&1)"; then
        printf '%s\nthe first phase 7 row needs a passing check-plan.sh: add or fix the Fix check lines, then log this row\n' "$out" >&2
        exit 2
    fi
fi
# A row that enters phase 5, 6, or 7 (the last row has another phase, and the header row counts as
# none): each evals.md key of the branch has its grade before the gates (RFL-037).
if [[ "$1" =~ ^[567]$ && -f "${file%/*}/run.md" && "$(tail -n 1 "$file" | cut -f2)" != "$1" ]]; then
    if ! out="$("${plan_check%/*}/check-eval-keys.sh" origin/main "${file%/*}" 2>&1)"; then
        printf '%s\na row that enters phase 5, 6, or 7 needs a graded key for each new evals.md key\n' "$out" >&2
        exit 2
    fi
fi

# A tab or a line break in a field would break the TSV columns. Change each one to a space.
row="$(date +%FT%R)"
for field in "$@"; do
    row+=$'\t'"$(printf '%s' "$field" | tr '\t\n\r' '   ')"
done
printf '%s\n' "$row" >> "$file"
[[ -z "$new_logged" ]] || printf '%s\n' "$new_logged" >> "${file%/*}/criteria-logged.tsv"
# Baselines (see the rule above): the criteria that no line holds, and every criterion at the gate copy.
run_dir="${file%/*}"
if [[ -f "$run_dir/analysis.md" && ( ! -e "$run_dir/analysis-gate.md" || $gate_made -eq 1 ) ]]; then
    baselines="$(criteria "$run_dir/analysis.md" | LOGGED="$run_dir/criteria-logged.tsv" FRESH="$new_logged" ALL="$gate_made" SHA="$(shasum -a 256 < "$run_dir/analysis.md")" awk '
        BEGIN {
            while ((getline l < ENVIRON["LOGGED"]) > 0) { i = index(l, "\t"); if (i) old[substr(l, 1, i - 1)] = 1 }
            n = split(ENVIRON["FRESH"], f, "\n")
            for (k = 1; k <= n; k++) { i = index(f[k], "\t"); if (i) cur[substr(f[k], 1, i - 1)] = 1 }
            all = (ENVIRON["ALL"] == 1)
        }
        { id = substr($0, 1, index($0, "\t") - 1); if (!(id in cur) && (all || !(id in old))) print }
        END { if (!("#file" in cur) && (all || !("#file" in old))) print "#file\t" ENVIRON["SHA"] }')"
    [[ -z "$baselines" ]] || printf '%s\n' "$baselines" >> "$run_dir/criteria-logged.tsv"
fi
[[ -z "$from_file" ]] || rm -f "$from_file"
