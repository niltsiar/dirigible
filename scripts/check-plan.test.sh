#!/bin/bash
# Check that check-plan.sh exits 1 and names the failure for a run folder with no Unknowns table,
# an open Unknowns row, a split row with no child row, a slice with no check line, or a plan with
# no Agents: line, or a review file with an Act on item or a taken Consider nit with no Invariant
# or Siblings field, a run research file with no docs/research route in plan.md, or a bare
# research.md, and exits 0 for a good folder, a routed research file, a user row answered with a
# default, a nit tagged no behavior change, a nit that is not taken, and an old review file.
# Check the ## Plan gate changes section of plan.md: each item has a Criteria: field, and each
# criterion ID of a field has a criterion change row from Phase 4 on.
# Check that CHECK_PLAN_AT_PHASE4=1 needs a review-plan-<n>.md file and a phase 3 row after the last
# phase 2 row, that CHECK_PLAN_GATE_CLOSE=1 drops the phase 3 row test only, and that the land check
# without them does not.
# Check that with CHECK_PLAN_AT_PHASE4=1 the last round file has a ## Fix check when a round file has an Act on item.
# Check that plan.md names each criterion ID of the ## Acceptance criteria section of analysis.md.
# Check that a bench criterion with a time budget and no statistic word is refused.
# Check that a backticked rg grader of a criterion that no listing slice copies to a - Graders: line is refused.
# Check that CHECK_PLAN_AT_PHASE7=1 refuses a fix commit that removes a double-quoted criterion text
# with no criterion change row after the first phase 6 row, and the same for the pattern of a backticked
# rg grader (read as rg reads it) in the files that its command names.
# Check that a code gate Act on item has a Criteria: field, and at phase 7 a criterion change row for each ID.
# Check that a review-diff-1.md with the line `review: lead <commit>` needs the line `review: lead` in
# review-plan-1.md and in the check-changed.sh output at <commit>, also when check-plan.sh runs from another tree,
# and that a later commit does not change the verdict.
# Check that an Agents group, one slice too, whose red and green runs cost more than half the commit hand-off of
# agent-clock.sh is refused: the test files, the Sources/ and DirigibleApp/ hold terms of the holds log, the
# Locked line, the newest sibling hooks pass log, a test with no time, the group forms of the Agents line, a
# phase 4 row, and a run that started before cost_cutoff.
# Check that a code gate round file with a fix item (an Act on item, or a - Fold line under Consider) has a Fixers line
# whose groups name each fix item once, name no other ID, list a Check path list for each item, and cost no more than
# an Agents group, and that a gate-fix row after the verdict row of the round, a phase 7 row, and a run that started
# before fixers_cutoff get no check.
# Check that a backticked rg grader with a count flag and a "head <value>" text right after it is run, and
# that a count that misses the head value (head mode: the first phase 7 row and the land) or leaves the span from
# base to head (span mode: a phase 4 row) is refused; that a grader with no such text, a run that started before
# counts_cutoff, and a call with no mode are not run; and that a grader runs no shell, no program of --pre or
# --hostname-bin, and no path outside the run tree and the run folder.
# Check that at phase 7 of a run with a landings table, a deferred control, a deferred revert, and a grader of slices that
# only later landings have is not needed, and that each other one is.
# Check that CHECK_PLAN_COMMITTED (the slices of a phase 4 commit row) with CHECK_PLAN_AT_PHASE4=1 refuses a deferred
# control of those slices whose file is missing, and no other control.
# Check that a Criteria: ID of a code gate Act on item must be a criterion ID of analysis.md (Criteria names no
# criterion), and that CHECK_PLAN_CRITERIA_ITEMS runs the criterion change row check for the items that it names.
# Check that a Fix check line of an Act on item whose Invariant starts with each or every needs covers: <k> of <n>
# with k equal to n, at the plan gate and the code gate, that a line in another list form is no line at the code
# gate, and that a part name inside a word or a backtick span starts no part.
# Check that a Fix check line of an Act on item whose tag has the word demonstrated needs revert: <logs/ or probes/ file>
# <exit n over 0, or FAIL> with a file whose last result line is red and equals it, or at the plan gate revert: <logs/ or
# probes/ file> after <slice>. A zero count (0 FAIL, FAIL=0, FAIL: 0 at the end of the line) is no red result; FAIL: <text>
# is red, and my_exit 1 is no exit token.
# Check that a Plan gate changes item with a Criteria ID starts with the name of a real Act on item of its round, or with
# Fold <r>.<k>, that a criterion change row names a real item, and that a Fold item has its Fix check line with the control parts.
# Check that a correcting row clears a wrong key of a criterion change row only for the rows before it, and that the real
# item that it names gets the control part that a criterion change row gives.
# Check that each awk program reads bytes: a multibyte character right before a part name or a Criteria ID gives the same
# verdict in a UTF-8 locale as in the C locale.
# Run by `make test-hooks`.
set -uo pipefail
script="$(cd "$(dirname "$0")" && pwd)/check-plan.sh"
failures=0
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }

# The decision numbers come from the wiki of scripts/wiki.py. DIRIGIBLE_WIKI names a temp wiki, so
# no case reads or writes the real one. The identity of the wiki commits is in the environment,
# because the git config of the machine is not a test input.
wiki_tool="$(dirname "$script")/wiki.py"
export DIRIGIBLE_WIKI="$tmp/wiki"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
new_wiki() { rm -rf "$DIRIGIBLE_WIKI"; "$wiki_tool" init > /dev/null || fail 'wiki init'; }
new_wiki

run="$tmp/run"
# A good run folder: each Unknowns row is answered with a row time, the split row has a child, a
# cell has an escaped bar, and each slice has a check line.
good() {
  rm -rf "$run"
  mkdir "$run"
  cat > "$run/analysis.md" <<'EOF'
# Analysis: x

## Unknowns

| id | parent | question | resolver | answer | row |
|---|---|---|---|---|---|
| U1 | - | Where does the stamp live? | default | In the git dir. Reverse: say in the tree. | 2026-10-01T17:18 |
| U2 | - | How does the filter read `A\|B`? | split | Two child rows. | 2026-10-01T17:19 |
| U3 | U2 | Does swift take two flags? | probe | Yes (logs/p.log). | 2026-10-01T17:20 |

## Out of scope

- y
EOF
  cat > "$run/plan.md" <<'EOF'
# Plan: x

Agents: B = S1, S2 (serial: one index).

## Slices

### S1 one

- First test: a.
- Check: `targets: check-fast`.

### S2 two

- Check: `targets: check-docs`.

## Gates

### Not a slice

- No check line here.
EOF
}

# pass <name>: exit 0. refuse <name> <reason>: exit 1 and the reason in the output. Each also fails on
# an `awk:` line: a program that awk refuses reports nothing, and the exit of that awk is lost.
pass() {
  local out
  out="$("$script" "$run" 2>&1)" || fail "$1: expected exit 0: $out"
  ! grep -q '^awk:' <<<"$out" || fail "$1: awk error in: $out"
}
refuse() {
  local out code
  out="$("$script" "$run" 2>&1)"
  code=$?
  ! grep -q '^awk:' <<<"$out" || fail "$1: awk error in: $out"
  [[ $code -eq 1 ]] || fail "$1: expected exit 1, got $code: $out"
  [[ "$out" == *"$2"* ]] || fail "$1: no '$2' in: $out"
}

good
pass 'all good'

good
sed -i '' '/^## Unknowns/,/^## Out/{/^|/d;}' "$run/analysis.md"
refuse 'an Unknowns heading with no table' 'no ## Unknowns table'
good
sed -i '' 's/^## Unknowns/## Open questions/' "$run/analysis.md"
refuse 'no Unknowns table' 'no ## Unknowns table'

good
sed -i '' 's/| Yes (logs\/p.log). | 2026-10-01T17:20 |/|  | 2026-10-01T17:20 |/' "$run/analysis.md"
refuse 'a row with no answer' 'open unknown: | U3 | U2 | Does swift take two flags?'
good
sed -i '' 's/| Yes (logs\/p.log). | 2026-10-01T17:20 |/| Yes. | - |/' "$run/analysis.md"
refuse 'a row with no row time' 'open unknown: | U3 |'

good
sed -i '' '/^| U3 /d' "$run/analysis.md"
refuse 'a split row with no child' 'split unknown U2 has no child row'

good
sed -i '' '/^- Check: `targets: check-docs`/d' "$run/plan.md"
refuse 'a slice with no check line' 'slice "### S2 two" has no "- Check:" line'
out="$("$script" "$run" 2>&1)"
[[ "$out" != *'S1 one'* && "$out" != *'Not a slice'* ]] || fail "a slice with no check line: another heading is named: $out"

# A heading with a suffix (`## Slices (serial)`) is a Slices section, as for the landings rule.
good
sed -i '' 's/^## Slices$/## Slices (serial)/' "$run/plan.md"
sed -i '' '/^- Check: `targets: check-docs`/d' "$run/plan.md"
refuse 'a slice with no check line under a suffixed heading' 'slice "### S2 two" has no "- Check:" line'
good
sed -i '' 's/^## Slices$/## Slices (serial)/' "$run/plan.md"
pass 'a suffixed Slices heading and every check line'
good
sed -i '' 's/^## Slices$/## Slicesx/' "$run/plan.md"
sed -i '' '/^- Check: `targets: check-docs`/d' "$run/plan.md"
out="$("$script" "$run" 2>&1)"
[[ "$out" != *'has no "- Check:" line'* ]] || fail "a heading Slicesx is no Slices section: $out"

good
sed -i '' '/^Agents:/d' "$run/plan.md"
refuse 'no Agents: line' 'plan.md has no Agents: line'

good
printf '| U4 | - | Which color? | user | Default: blue, logged. Reverse: say red. | 2026-10-01T17:21 |\n' > "$tmp/u4"
sed -i '' "/^| U3 /r $tmp/u4" "$run/analysis.md"
pass 'a user row answered with a default'

good
rm "$run/plan.md"
refuse 'no plan.md' 'no plan.md'

# A run research file needs its docs/research route in plan.md (deliver Phase 2, research skill).
good
echo '# Research: x' > "$run/research-x.md"
refuse 'a research file with no route' 'research-x.md: plan.md does not name docs/research/x.md'
echo '- Slice 1 copies it to docs/research/x.md.' >> "$run/plan.md"
pass 'a research file with its route'
good
echo '# Research' > "$run/research.md"
echo '- Slice 1 adds docs/research/y.md.' >> "$run/plan.md"
refuse 'a bare research.md, also with a route' 'research.md: name it research-<name>.md'

# Each warning or critical "Act on" item of a review file has an Invariant and a Siblings field.
review="$run/review-plan-1.md"
good
printf '## Act on\n\n1. (warning, premortem) A fix.\n   Invariant: x\n\n## Dismissed\n\n- Siblings: y\n' > "$review"
refuse 'an Act on item with no Siblings field' 'review-plan-1.md: Act on item 1 has no Siblings field'
refuse 'the hint for an old review file' 'a review file from before the rule: add the fields, or do not edit it'
good
printf '## Act on\n\n1. (nit, x) A nit.\n2. (Critical, x) A fix. Siblings: none, grepped x.\n' > "$review"
refuse 'an Act on item with no Invariant field' 'review-plan-1.md: Act on item 2 has no Invariant field'
good
printf '## Act on\n\n1. (nit, x; no behavior change) A nit.\n2. (critical, x) A fix.\n   - **Invariant (state):** x\n   - **Siblings:** y\n' > "$review"
pass 'a no behavior change nit with no field and a critical item with both fields'
# A taken nit needs both fields too, unless its tag has `no behavior change` (INT-042). A review
# file from before the nit rule keeps the old rule.
good
printf '## Act on\n\n1. (nit, x) A nit.\n' > "$review"
refuse 'an Act on nit with no field' 'review-plan-1.md: Act on item 1 has no Invariant field'
good
printf '## Consider\n\n- (nit, x; taken) A note.\n- (nit, y) Another note.\n' > "$review"
refuse 'a taken Consider nit with no field' 'review-plan-1.md: Consider item 1 has no Siblings field'
good
printf '## Consider\n\n- (nit, x) A note. Taken: a test case.\n' > "$review"
refuse 'a Consider nit with Taken outside the first parenthesis' 'review-plan-1.md: Consider item 1 has no Invariant field'
good
printf '## Consider\n\n- S3 (bash 3.2) is slow. (nit, x; taken) A note.\n' > "$review"
refuse 'a Consider nit whose tag is not the first parenthesis' 'review-plan-1.md: Consider item 1 has no Invariant field'
good
printf '## Consider\n\n- (warning, x) The taken-nit rule names no tag.\n' > "$review"
pass 'a Consider warning that names the taken-nit rule'
good
printf '## Consider\n\n- (nit, x; not taken) A note. Not taken: no case.\n' > "$review"
pass 'a Consider nit with not taken in and outside the parenthesis'
good
printf '## Consider\n\n- (nit, x; taken) A note.\n  - Invariant: x\n  - Siblings: y\n' > "$review"
pass 'a taken Consider nit with both fields'
good
printf '## Consider\n\n- (nit, x; taken, no behavior change) A note.\n' > "$review"
pass 'a taken no behavior change Consider nit with no field'
good
printf '## Consider\n\n- (nit, x) A note.\n' > "$review"
pass 'a Consider nit that is not taken'
good
printf '## Consider\n\n- (nit, x; not taken) A note.\n' > "$review"
pass 'a Consider nit tagged not taken'
good
printf '## Act on\n\n1. (nit, x) A nit.\n\n## Consider\n\n- (nit, x; taken) A note.\n' > "$review"
touch -t 202610080000 "$review"
pass 'a review file from before the nit rule'
good
printf '## Act on\n\n1. A fix with no tag.\n   Invariant: x\n' > "$review"
refuse 'an untagged Act on item with no Siblings field' 'review-plan-1.md: Act on item 1 has no Siblings field'
good
printf '## Act on (all fixed)\n\n1. (warning, x) A fix.\n   Siblings: y\n' > "$review"
refuse 'an Act on heading with more words' 'review-plan-1.md: Act on item 1 has no Invariant field'
good
printf '## Act on\n\n- **A1 (warning, x).** A fix.\n' > "$review"
refuse 'an Act on section with a bullet item' 'review-plan-1.md: ## Act on has no numbered item'
refuse 'the hint on an Act on section with no numbered item' 'review-plan-1.md: ## Act on has no numbered item (a review file from before the rule: do not edit it)'
good
printf '## Act on\n\nNone.\n\n## Consider\n\n- A note.\n' > "$review"
pass 'an empty Act on section'
good
printf '## Act on\n\n1. (warning, x) A fix.\n' > "$review"
touch -t 202601010000 "$review"
pass 'a review file older than the field rule'

# A Siblings field that says none names its search (INT-042). A review file older than none_cutoff
# keeps a bare none.
none_msg='has a Siblings field with no sibling and no search; write "none, grepped <what you searched>" (a review file from before the rule: name the search, or do not edit it)'
for sib in '   Siblings: none named' '   Invariant: a. Siblings: none.' '   Siblings: n/a' \
  '   Siblings: no sibling' '   Siblings: nothing' '   - **Siblings:** None' \
  '   Invariant: each rg search line passes the hook. Siblings: none.' '   Siblings: none. Fix: rg the call sites.' \
  $'   Siblings:\n   - none' $'   - **Siblings:**\n\n   none.'; do
  good
  printf '## Act on\n\n1. (warning, x) A fix.\n   Invariant: x\n%s\n' "$sib" > "$review"
  refuse "a Siblings field of: ${sib#   }" "review-plan-1.md: Act on item 1 $none_msg"
done
for sib in '   Siblings: none, grepped Sources/ for x' '   Siblings: none (grepped Tests/)' \
  '   - **Siblings:** none, grepped x' '   Siblings: none other; rg -n Process Sources prints nothing at the base.' \
  '   Siblings: none, grep -n x Tests/ found nothing' '   Siblings: nonexistent rows: a, b' \
  '   Siblings: none, checked with rg.' '   Siblings: none (searched with `grep`)' \
  $'   Siblings:\n   - none, grepped Sources/' $'   Siblings:\n   - Tests/X.swift\n   - none'; do
  good
  printf '## Act on\n\n1. (warning, x) A fix.\n   Invariant: x\n%s\n' "$sib" > "$review"
  pass "a Siblings field of: ${sib#   }"
done
good
printf '## Consider\n\n- (nit, x; taken) A note.\n  - Invariant: x\n  - Siblings: none named\n' > "$review"
refuse 'a taken Consider nit with a bare none' "review-plan-1.md: Consider item 1 $none_msg"
good
printf '## Act on\n\n1. (warning, x) A fix.\n   Invariant: x\n   Siblings: none.\n' > "$review"
touch -t 202611010000 "$review"
pass 'a review file older than none_cutoff keeps a bare none'

# The fixture item comes from the one owner of the format: the Act on line of the interrogate
# ## Output format. A change of that line that this test cannot parse, or that check-plan.sh
# does not read, fails here. The two fields of every gate end the line, or end its text before a
# semicolon (the field of the code gate only follows it).
format="$(dirname "$script")/../.claude/skills/interrogate/SKILL.md"
act_on="$(awk '/^## /{ s = $0; next } s == "## Output format" && /^- \*\*Act on:\*\*/' "$format")"
tag="$(grep -oE '`\([^`]*\)`' <<<"$act_on" | head -n 1 | tr -d '`')"
fields=()
while IFS= read -r f; do fields+=("$f"); done < <(sed -n 's/.*, then \([^;]*\)[;.].*$/\1/p' <<<"$act_on" | grep -oE '\b[A-Z][a-z]+\b')
if [[ "$tag" != *"<severity>"* || ${#fields[@]} -ne 2 ]]; then
  fail "the Act on line of $format: no tag with <severity>, or not two field names: $act_on"
else
  item="${tag/<severity>/warning}"
  item="${item/<lenses>/premortem}"
  good
  printf '## Act on\n\n1. %s A fix.\n' "$item" > "$review"
  refuse 'an item of the Act on format with no fields' "review-plan-1.md: Act on item 1 has no ${fields[0]} field"
  refuse 'an item of the Act on format with no fields' "review-plan-1.md: Act on item 1 has no ${fields[1]} field"
  good
  printf '## Act on\n\n1. %s A fix.\n   - %s: x\n   - %s: y\n' "$item" "${fields[0]}" "${fields[1]}" > "$review"
  pass 'an item of the Act on format with both fields'
fi

# gate <items>: a good folder whose plan.md ends with a ## Plan gate changes section.
gate() {
  good
  printf '\n## Plan gate changes (review-plan-1.md)\n\n%s\n\n## After\n\n- not an item\n' "$1" >> "$run/plan.md"
}
# row <phase> <decision>: append a decisions.tsv row.
row() { printf '%s\t%s\t%s\twhy\tevidence\tdone\n' "${ROW_AT:-2026-10-01T10:00}" "$1" "$2" >> "$run/decisions.tsv"; }
gate $'1. S2: a new case.\n   Criteria: none'
pass 'a plan gate change with Criteria: none'
gate $'1. S2: a new case.'
refuse 'a numbered plan gate change with no Criteria field' 'Plan gate changes item 1 has no Criteria: field'
refuse 'the refusal names the format' 'Criteria: <IDs separated by commas> or Criteria: none'
# The refusal also names each criterion whose text in analysis.md differs from its baseline: the last
# line for the ID in criteria-logged.tsv, else its line in analysis-gate.md.
criteria_gate() {
  gate $'1. S2: a new case for C5 and C6.'
  printf '\n## Acceptance criteria\n\n- C5. Five.\n- C6. Six, now with a new value.\n  A second line of C6.\n' >> "$run/analysis.md"
}
no_criteria_line() { "$script" "$run" 2>&1 | grep 'has no Criteria: field'; }
criteria_gate
printf 'C5\t- C5. Five.\nC6\t- C6. Six.\n#file\tabc\n' > "$run/criteria-logged.tsv"
msg="$(no_criteria_line)"
[[ "$msg" == *'Criteria: none'*C6* && "$msg" != *C5* ]] || fail "a changed criterion is named, an unchanged one is not: $msg"
printf 'C6\t- C6. Six, now with a new value. A second line of C6.\n' >> "$run/criteria-logged.tsv"
msg="$(no_criteria_line)"
[[ "$msg" == *'Criteria: none' ]] || fail "no criterion changed since its last logged line, so the message names none: $msg"
criteria_gate
printf '# Analysis\n\n## Acceptance criteria\n\n- C5. Five.\n- C6. Six.\n' > "$run/analysis-gate.md"
msg="$(no_criteria_line)"
[[ "$msg" == *C6* && "$msg" != *C5* ]] || fail "a criterion with no logged line reads analysis-gate.md: $msg"
gate $'- Slice 1: a new case.\n  - a nested bullet of the item'
refuse 'a bullet plan gate change with no Criteria field' 'Plan gate changes item 1 has no Criteria: field'
gate $'- Slice 1: a new case.\n  - Criteria: none\n- Slice 2: another case.'
refuse 'the second item with no Criteria field' 'Plan gate changes item 2 has no Criteria: field'
good
printf '\n## Plan gate 2 changes\n\n1. S2: a round 2 case.\n' >> "$run/plan.md"
refuse 'a numbered Plan gate 2 changes section' 'Plan gate changes item 1 has no Criteria: field'
# Before Phase 4 a missing row can still come, so only a phase 4 row, or CHECK_PLAN_AT_PHASE4=1
# (log-decision.sh before the first phase 4 row), makes a missing row a failure.
gate $'1. S2: a new case. Criteria: C8, C3b'
pass 'a Criteria field with no decisions.tsv yet'
row 3 'criterion change C8: old 3 s, new 5 s'
pass 'a missing criterion change row before Phase 4'
export CHECK_PLAN_AT_PHASE4=1
: > "$run/review-plan-1.md"
refuse 'a criterion with no criterion change row' 'criterion C3b of a plan gate change has no criterion change row'
refuse 'the refusal says to edit analysis.md first' 'edit analysis.md first'
refuse 'with no phase 4 row, the refusal says before Phase 4' 'criterion change row before Phase 4;'
row 3 'Criterion change C3: old a, new b'
refuse 'a row for C3 does not count for C3b' 'criterion C3b of a plan gate change has no criterion change row'
row 3 'criterion change C3b: old a, new b'
pass 'each criterion has a row at the start of Phase 4'
unset CHECK_PLAN_AT_PHASE4
row 4 'Slice S1 committed'
pass 'each criterion has a row before the first phase 4 row'
gate $'1. S2: a new case. Criteria: C1'
row 4 'Slice S1 committed'
refuse 'after a phase 4 row, the refusal does not say before Phase 4' 'criterion C1 of a plan gate change has no criterion change row; edit'
# A change of the code gate adds an item after Phase 4 starts. log-decision.sh refused the first
# phase 4 row while an earlier item had no row, so a row at any position counts here.
row 3 'criterion change C1: old a, new b'
pass 'a late item with its criterion change row after the first phase 4 row'
gate $'1. S2: a new case. Criteria: C1'
row 3 'criterion change C12: old a, new b'
row 4 'Slice S1 committed'
refuse 'a row for C12 does not count for C1' 'criterion C1 of a plan gate change'
good
printf '\n## Not the section\n\n1. An item with no field.\n' >> "$run/plan.md"
pass 'a numbered item outside the Plan gate changes section'

# The plan gate must be closed at the first phase 4 row (CHECK_PLAN_AT_PHASE4=1, which log-decision.sh
# sets): a review-plan-<n>.md file, and a phase 3 row after the last phase 2 row. The land check
# of an old run has no such variable, so a run with phase 4 rows and no review-plan file passes.
good
row 2 'plan written'
CHECK_PLAN_AT_PHASE4=1 refuse 'a phase 4 row with no review-plan file' 'review-plan-<n>.md'
CHECK_PLAN_AT_PHASE4=1 refuse 'the refusal names the plan gate' 'deliver Phase 3'
row 3 'plan gate 1'
CHECK_PLAN_AT_PHASE4=1 refuse 'a phase 3 row with no review-plan file' 'review-plan-<n>.md'
: > "$run/review-plan-1.md"
CHECK_PLAN_AT_PHASE4=1 pass 'a review-plan file and a phase 3 row after the phase 2 row'
row 2 'plan changed after the gate'
CHECK_PLAN_AT_PHASE4=1 refuse 'a phase 2 row after the last phase 3 row' 'phase 2 row'
row 3 'plan gate 2'
CHECK_PLAN_AT_PHASE4=1 pass 'a phase 3 row after the last phase 2 row'
good
: > "$run/review-plan-1.md"
row 2 'plan written'
CHECK_PLAN_AT_PHASE4=1 refuse 'a review-plan file and a phase 2 row with no phase 3 row' 'phase 3 row'
# CHECK_PLAN_GATE_CLOSE=1 (log-decision.sh, for the phase 3 row that closes the gate) counts that
# pending row: a last phase 2 row passes, but a missing review-plan file still refuses.
CHECK_PLAN_AT_PHASE4=1 CHECK_PLAN_GATE_CLOSE=1 pass 'a review-plan file and a last phase 2 row with the close variable'
rm "$run/review-plan-1.md"
CHECK_PLAN_AT_PHASE4=1 CHECK_PLAN_GATE_CLOSE=1 refuse 'no review-plan file with both variables' 'review-plan-<n>.md'
good
row 2 'plan written'
row 4 'Slice S1 committed'
pass 'phase 4 rows and no review-plan file at the land check'

# Criterion coverage: plan.md names each ID of the ## Acceptance criteria section of analysis.md,
# in ## Slices or ## Criteria map, as a whole word or inside a range. A run whose decisions.tsv
# starts before the rule (2026-10-20T11:35) is not checked. The good() fixture has no such section.
# criteria <lines>: good() plus an ## Acceptance criteria section. names <text>: the First test line
# of slice S1 becomes <text>.
criteria() { good; printf '\n## Acceptance criteria\n\n%s\n' "$1" >> "$run/analysis.md"; }
names() { sed -i '' "s/^- First test: a\.\$/- First test: $1./" "$run/plan.md"; }
CRIT=$'- **C1.** a\n- C2: b'
criteria "$CRIT"
names 'C1'
refuse 'a criterion that plan.md does not name' 'criterion C2'
refuse 'the refusal names the file and the sections' 'plan.md does not name criterion C2 of analysis.md; name it under ## Slices, ## Criteria map, or ## Plan gate changes (a range such as C2 to C5 counts)'
good
printf '\n## Criteria map\n\nC1 is proven.\n' >> "$run/plan.md"
sed -i '' '1a\
\
- R5 is the release of this run.
' "$run/analysis.md"
printf '\n## Acceptance criteria\n\n- C1: a\n' >> "$run/analysis.md"
pass 'an item above the first heading of analysis.md is no criterion'
criteria "$CRIT"
names 'C1 and C2'
pass 'each criterion named'
criteria $'- **C1.** a\n- C2: b\n- C3: c'
names 'C1 to C3'
pass 'a range with to'
criteria $'- **C1.** a\n- C2: b\n- C3: c'
names 'C1-C3'
pass 'a range with a hyphen'
criteria $'- **C1.** a\n- C2: b\n- C4: c'
names 'C1 to C3'
refuse 'an ID outside the range' 'criterion C4'
SUF=$'- C4a: a\n- C4b: b\n- C4c: c\n- C4d: d'
criteria "$SUF"
names 'C4a to C4d'
pass 'a range of suffixed IDs with to'
criteria "$SUF"
names 'C4a-C4d'
pass 'a range of suffixed IDs with a hyphen'
criteria "$SUF"
names 'C4b-C4c and C4a, C4d'
pass 'a narrow suffixed range and single IDs'
criteria $'- C4a: a\n- C4e: e'
names 'C4a to C4d'
refuse 'a suffix after the end of the range' 'criterion C4e'
criteria $'- C1a: a\n- C1b: b\n- C2: c\n- C3: d'
names 'C1a-C3'
pass 'a range with a suffix at one end only'
criteria $'- C1a: a\n- C1b: b\n- C2: c\n- C3: d\n- C4: e'
names 'C1b to C3'
refuse 'a suffix before the start of the range' 'criterion C1a'
criteria $'- **C1.** a\n- C2: b\n- C3: c'
names 'C1 to D3'
refuse 'a range with two prefixes' 'criterion C2'
criteria '- **C1.** a'
names 'C12'
refuse 'C12 does not name C1' 'criterion C1 of analysis.md'
criteria $'| id | text |\n|---|---|\n| C4 | a |'
refuse 'a table row with no ID in plan.md' 'criterion C4'
names 'C4'
pass 'a table row with its ID in plan.md'
criteria $'1. **C1** a\n   - C9: a nested item\n\n### Sub\n\n- C2: b'
names 'C1 and C2'
pass 'a nested item is no ID and a subheading stays in the section'
criteria "$CRIT"
names 'C1'
printf '\n## Criteria map\n\n| C2 | S1 |\n' >> "$run/plan.md"
pass 'a criterion named in the Criteria map'
criteria "$CRIT"
names 'C1'
printf '\n## Criteria map (round 2)\n\n| C2 | S1 |\n' >> "$run/plan.md"
pass 'a Criteria map heading with a suffix'
criteria "$CRIT"
sed -i '' 's/^## Slices$/## Slices (serial)/' "$run/plan.md"
names 'C1 and C2'
pass 'a Slices heading with a suffix'
criteria "$CRIT"
names 'C1'
printf '\n## Plan gate 2 changes\n\n1. S2: a case.\n   Criteria: none\n   Covers C2.\n' >> "$run/plan.md"
pass 'a criterion named in a Plan gate 2 changes section'
criteria "$CRIT"
names 'C1'
printf '\n## Slicesx\n\nC2 here.\n' >> "$run/plan.md"
refuse 'a heading that only starts with Slices' 'criterion C2'
criteria "$CRIT"
sed -i '' 's/^Agents:/Inputs: criteria C1 to C2.\nAgents:/' "$run/plan.md"
names 'C1'
refuse 'a range above the Slices section' 'criterion C2'
criteria "$CRIT"
names 'C1'
printf '2026-10-01T10:00\t2\tplan written\twhy\tevidence\tdone\n' > "$run/decisions.tsv"
pass 'a run whose first row is older than the rule, with no phase 3 row'
printf 'ts\tphase\tdecision\twhy\tevidence\tresult\n2026-10-01T10:00\t2\tplan written\twhy\tevidence\tdone\n' > "$run/decisions.tsv"
pass 'an old first row after a header row'
printf '2026-10-20T11:35\t2\tplan written\twhy\tevidence\tdone\n' > "$run/decisions.tsv"
refuse 'a run whose first row is at the cutoff' 'criterion C2'
printf '2026-10-21T10:00\t2\tplan written\twhy\tevidence\tdone\n' > "$run/decisions.tsv"
refuse 'a run whose first row is after the cutoff' 'criterion C2'

# Bench statistic: a criterion line of ## Acceptance criteria that names a bench (`make bench` or a
# word that ends in Benchmark) and a time budget (under, at most, budget, or takes before a number
# with ms or s, or a number with ms or s before "or less", in the same sentence) names a statistic
# word too (p50, p90, p95, p99, median, max). A table row is one sentence. The rule reads the current
# line of the criterion, and a run whose first row is older than 2026-11-18T21:30 is not checked.
# bench <line>: a run with the criterion C1 of that line, named in plan.md.
bench() { criteria "- C1: $1"; names 'C1'; }
BENCH_REFUSAL='criterion C1 names a bench and a time budget with no statistic word (p50, p90, p95, p99, median, or max)'
bench '`FooBenchmark` at most 8 ms'
refuse 'a bench and a time value with no statistic word' "$BENCH_REFUSAL"
bench 'p95 of `FooBenchmark` at most 8 ms'
pass 'a bench and a time value with p95'
bench 'The median of `FooBenchmark` is at most 8 ms'
pass 'a bench and a time value with median'
bench 'The max of `FooBenchmark` is under 8 ms'
pass 'a bench and a time value with max'
bench '`FooBenchmark` at most 8 ms under `WITH_LOCK_MAX_HOLD` and `p95_LIMIT`'
refuse 'a statistic word inside a name with _' "$BENCH_REFUSAL"
bench 'The max_hold of `FooBenchmark` is under 8 ms'
refuse 'max before _' "$BENCH_REFUSAL"
bench 'The p99 of `make bench` is at most 8 ms'
pass 'make bench with p99 and a time value'
bench '`make bench` takes at most 2 s'
refuse 'make bench and a time value in s with no statistic word' "$BENCH_REFUSAL"
bench '`make bench` prints the row of `FooBenchmark`'
pass 'a bench with no time value'
bench 'The export takes at most 8 ms'
pass 'a time value with no bench'
bench '`FooBenchmark` runs 8 times in 3 hours'
pass 'a number with a unit that is not ms or s'
bench 'The full draw of `LaneRenderBenchmark` stays under 16 ms'
refuse 'a bench with an under budget and no statistic' "$BENCH_REFUSAL"
bench 'The compare of `EditBenchmark` takes 5 ms or less'
refuse 'a bench with an or less budget and no statistic' "$BENCH_REFUSAL"
bench 'No case of `LaneRenderBenchmark` is worse than main by more than 10 % or 1 ms (`scripts/bench-pairs.sh`)'
pass 'a compare with main by more than 10 % or 1 ms'
bench 'Pass: 1 s against 1 ms records no issue; `MouseEventBenchmark.budget` is set to 1 us'
pass 'a fixture of 1 s against 1 ms'
bench 'A 600 s take of `FinalizeBenchmark` stays under 64 MB'
pass 'a fixture length and a budget in MB'
bench '`WhisperEngineBenchmark`: the word start is within 0.25 s of the onset (pass 0.20 s, fail 0.30 s)'
pass 'a within tolerance in s'
bench '`WhisperEngineBenchmark` also runs in the debug build, 20.3 s by step 9'
pass 'a test time with no budget phrase'
bench 'Run `make bench FILTER=FooBenchmark`. The export stays under 8 ms.'
pass 'a bench and a budget in two sentences'
criteria $'| id | text |\n|---|---|\n| C1 | `make bench FILTER=FooBenchmark`. The export stays under 8 ms |'
names 'C1'
refuse 'a table row is one sentence' "$BENCH_REFUSAL"
criteria $'1. **C1** `FooBenchmark` at most 8 ms\n- C2: b'
names 'C1 and C2'
refuse 'a numbered criterion with a bench and no statistic' "$BENCH_REFUSAL"
criteria $'| id | text |\n|---|---|\n| C1 | `FooBenchmark` at most 8 ms |'
names 'C1'
refuse 'a table row with a bench and no statistic' "$BENCH_REFUSAL"
criteria $'- C1: a\n  `FooBenchmark` at most 8 ms on a second line'
names 'C1'
pass 'only the first line of a criterion is read'
# An approved criterion change: the gate copy has the old line with the bench, a criterion change
# row names the ID, and the new line drops the bench. The same run with the bench kept is refused.
ROW_AT=2026-11-19T10:00
bench 'a'
sed 's/^- C1: a$/- C1: `FooBenchmark` at most 8 ms/' "$run/analysis.md" > "$run/analysis-gate.md"
row 2 'plan written'
row 4 'Slice S1 committed'
row 4 'criterion change C1: old a bench at most 8 ms, new a'
pass 'an approved criterion change that drops the bench'
bench '`FooBenchmark` at most 8 ms'
cp "$run/analysis.md" "$run/analysis-gate.md"
row 2 'plan written'
row 4 'Slice S1 committed'
refuse 'a bench criterion of a run with phase 4 rows' "$BENCH_REFUSAL"
bench '`FooBenchmark` at most 8 ms'
ROW_AT=2026-11-18T21:29 row 2 'plan written'
pass 'a run whose first row is older than the bench statistic rule'
bench '`FooBenchmark` at most 8 ms'
ROW_AT=2026-11-18T21:30 row 2 'plan written'
refuse 'a run whose first row is at the bench statistic cutoff' "$BENCH_REFUSAL"
unset ROW_AT

# The graders rule (graders_cutoff, 2026-11-19T00:00): a backticked rg grader of a criterion is copied whole
# to the "- Graders:" line of a slice that lists the criterion in its ### heading or its "- Criteria:" line.
# gcase <criteria lines> [row time]: good() plus the criteria and a phase 2 row. glist <slice> <text>: the
# text joins the ### heading of the slice. gadd <slice> <line>: the line follows the heading of the slice.
gcase() { criteria "$1"; ROW_AT="${2:-2026-11-19T10:00}" row 2 'plan written'; }
glist() { sed -i '' "s/^### $1 .*\$/& ($2)/" "$run/plan.md"; }
gadd() { ADD="$2" awk -v h="### $1 " 'index($0, h) == 1 { print; print ""; print ENVIRON["ADD"]; next } { print }' "$run/plan.md" > "$run/plan.new" && mv "$run/plan.new" "$run/plan.md"; }
GRADER="rg -c 'foo' a.md"
GCRIT="- C1: foo is counted. \`$GRADER\` prints 1."
gcase "$GCRIT"; glist S1 C1
refuse 'a listed criterion with a rg grader and no Graders line' "criterion C1 has the grader \`$GRADER\`"
refuse 'the refusal names the Graders line' '"- Graders:" line'
gcase "$GCRIT"; glist S1 C1; gadd S1 "- Graders: \`$GRADER\`"
pass 'the grader in the Graders line of the listing slice'
gcase "$GCRIT"; glist S1 C1; glist S2 C1; gadd S2 "- Graders: \`$GRADER\`"
pass 'two slices list the criterion and only one holds the grader'
gcase "$GCRIT"; glist S1 C1; gadd S1 "- Graders: \`rg -c 'foo' a.md.bak\`"
refuse 'a Graders line that holds only a longer grader' "criterion C1 has the grader \`$GRADER\`"
gcase "$GCRIT"; glist S1 C1; gadd S2 "- Graders: \`$GRADER\`"
refuse 'the grader in a slice that does not list the criterion' "criterion C1 has the grader \`$GRADER\`"
gcase "$GCRIT"; glist S1 C1; gadd S1 "- Check: \`$GRADER\`"
refuse 'the grader in a Check line only' "criterion C1 has the grader \`$GRADER\`"
# A grader with backticks inside its quotes is one grader.
NESTED="rg -c -F 'as type \`x\` (y)' f.md"
gcase "- C1: nested. \`$NESTED\` prints 1."; glist S1 C1; gadd S1 "- Graders: \`$NESTED\`"
pass 'a nested grader held whole'
gcase "- C1: nested. \`$NESTED\` prints 1."; glist S1 C1; gadd S1 "- Graders: \`rg -c -F 'as type \`"
refuse 'a nested grader held only as its first part' "criterion C1 has the grader \`$NESTED\`"
gcase '- C1: one. `rg -c` prints a count.'; glist S1 C1
pass 'a rg span with no pattern word is no grader'
gcase "- C1: a case input \"$GRADER\" in double quotes."; glist S1 C1
pass 'a case input in double quotes is no grader'
gcase "- C1: foo. \`$GRADER\` prints 1."
printf '\n## Criteria map\n\nC1 is proven by a.md.\n' >> "$run/plan.md"
refuse 'a grader that only the Criteria map names' 'no slice lists C1'
gcase $'- C1: a\n- C2: foo. `rg -c \'foo\' a.md` prints 1.\n- C3: b'; glist S1 'C1 to C3'
refuse 'a range of the heading lists the criterion' 'criterion C2 has the grader'
gcase $'- C1: a\n- C2: foo. `rg -c \'foo\' a.md` prints 1.\n- C3: b'; glist S1 'C1-C3'; gadd S1 "- Graders: \`$GRADER\`"
pass 'a range with a hyphen and the grader held'
gcase "$GCRIT"; gadd S1 '- Criteria: C1, C9'
refuse 'a Criteria line lists the criterion' "criterion C1 has the grader \`$GRADER\`"
gcase "$GCRIT"; gadd S1 '- Criteria: C1'; gadd S1 "- Graders: \`$GRADER\`"
pass 'a Criteria line and a Graders line'
gcase "$GCRIT" 2026-11-18T23:59; glist S1 C1
pass 'a run whose first row is older than the graders cutoff'
gcase "$GCRIT" 2026-11-19T00:00; glist S1 C1
refuse 'a run whose first row is at the graders cutoff' "criterion C1 has the grader \`$GRADER\`"
# The real forms: the C11 grader of upkeep-twentysecond sat only in its analysis, and the C14 grader of
# marquee-select sat in a Negative control sentence. Each plan lists its criterion and runs no grader.
gcase "- C11 (1547) \`scripts/eval/grade.py verdict\` prints \`below <ID>: old <p>/<r>, new <p>/<r>: rerun due\` in place of FAIL. \`rg -c -F 'pooled <id>' scripts/eval/grade.py\` prints nothing at the base and 1 or more after. The pass rule names it: \`rg -c 'below <id>: old' docs/workflow/evals.md\` prints nothing at the base and 1 after."
glist S1 'a small-sample retention drop is rerun due, not a fail (item 1547; C11, C20)'
refuse 'the C11 form of upkeep-twentysecond' "criterion C11 has the grader \`rg -c -F 'pooled <id>' scripts/eval/grade.py\`"
gcase "- C14 The guide states the marquee. \`rg -c 'Shift-drag to make the selection larger' docs/guide.md\` prints nothing (base: 1, line 204). \`rg -c -i 'marquee' docs/guide.md\` prints 1 or more."
glist S1 'the budget, the layer, and the window'; gadd S1 '- Criteria: C11, C12, C13, C14 (the guide part; the record part is S3).'
gadd S1 "- Negative control: \`rg -c 'Shift-drag to make the selection larger' docs/guide.md\` prints 1 before the guide edit."
refuse 'the C14 form of marquee-select' "criterion C14 has the grader \`rg -c 'Shift-drag to make the selection larger' docs/guide.md\`"

# The decision number of a record that the plan makes. A fixture repo holds a copy of the script and
# of wiki.py, and docs/decisions/0042-old.md on origin/main. The temp wiki holds the numbers.
repo="$tmp/repo"
mkdir -p "$repo/scripts" "$repo/docs/decisions" "$repo/.scratchpads/runs"
cp "$script" "$wiki_tool" "$repo/scripts/"
echo old > "$repo/docs/decisions/0042-old.md"
git -C "$repo" init -q && git -C "$repo" add docs \
  && git -C "$repo" -c user.name=t -c user.email=t@t -c core.hooksPath=/dev/null -c commit.gpgsign=false commit -q -m one \
  && git -C "$repo" update-ref refs/remotes/origin/main HEAD
rm "$repo/docs/decisions/0042-old.md" # only origin/main has it now
saved_script="$script" saved_run="$run"
script="$repo/scripts/check-plan.sh" run="$repo/.scratchpads/runs/2026-10-14-new-thing"
# reserve <entries>: the register page holds the line of the old files, as the import copies it. A
# note after the run folder is not an entry that `wiki.py reserve` takes, so the page is written.
reserve() {
  new_wiki
  printf -- '---\ntype: Register\n---\n\nDecision numbers taken or reserved (reserve at Phase 2): 0042 old (run 2026-10-01-old, landed), %s\n' "$1" > "$DIRIGIBLE_WIKI/wiki/decision-numbers.md"
  git -C "$DIRIGIBLE_WIKI" commit -q -a -m fixture || fail 'wiki fixture commit'
}
makes() { good && printf -- '\n- Modules: `%s` (the new record).\n' "$1" >> "$run/plan.md"; }

reserve '0043 other-title (run 2026-10-13-other)'
makes docs/decisions/0044-new-thing.md
refuse 'a new record with no entry' 'reserve 0044 with scripts/wiki.py reserve --from <file>'
reserve '0044 new-thing (run 2026-10-13-other)'
makes docs/decisions/0044-new-thing.md
refuse 'a number that another run holds' 'reserved for another run: 0044 new-thing (run 2026-10-13-other)'
reserve '0044 y (run 2026-10-13-other), 0044 new-thing (run 2026-10-14-new-thing)'
makes docs/decisions/0044-new-thing.md
refuse 'a second entry for a number that another run holds' 'reserved for another run: 0044 y (run 2026-10-13-other)'
reserve '0044 new-thing (run 2026-10-14-new-thing)'
makes docs/decisions/0044-new-thing.md
pass 'a number reserved for this run'
reserve '0044 new-thing (run 2026-10-14-new-thing, landed)'
pass 'a reserved entry with a note after the run folder'
makes docs/decisions/0042-old.md
pass 'a record on origin/main'
makes docs/decisions/0042-mine.md
refuse 'another record with the number on origin/main' 'docs/decisions/0042-old.md has the number 0042'
makes docs/decisions/0045-local.md
echo local > "$repo/docs/decisions/0045-local.md"
refuse 'the own record in the worktree with no reservation' 'reserve 0045 with scripts/wiki.py reserve --from <file>'
reserve '0045 local (run 2026-10-14-new-thing)'
pass 'the own record in the worktree with its reservation'
rm "$repo/docs/decisions/0045-local.md"
reserve '0042 mine (run 2026-10-14-new-thing)'
makes docs/decisions/0042-mine.md
echo mine > "$repo/docs/decisions/0042-mine.md"
refuse 'the own record in the worktree and another record with the number on origin/main' 'docs/decisions/0042-old.md has the number 0042'
rm "$repo/docs/decisions/0042-mine.md"
reserve '0044 new-thing (run 2026-10-14-new-thing)'
makes docs/decisions/0044-new-thing.md
printf '\nIt amends decision 0046, cites 0047 (run 10), and has 2048 characters.\n' >> "$run/plan.md"
pass 'cited numbers with no record file path'
# An entry that wiki.py reserve writes counts: the file holds the line, the tool removes it.
new_wiki
makes docs/decisions/0044-new-thing.md
printf '0044 new-thing (run 2026-10-14-new-thing)\n' > "$tmp/entry.txt"
"$wiki_tool" reserve --from "$tmp/entry.txt" || fail 'wiki reserve'
pass 'a number that wiki.py reserve wrote for this run'
export DIRIGIBLE_WIKI="$tmp/missing"
for w in "$tmp/missing" 'scripts/wiki.py init' DIRIGIBLE_WIKI; do refuse "no wiki, a record: [$w]" "$w"; done
good
pass 'no wiki, a plan that makes no record'
export DIRIGIBLE_WIKI="$tmp/wiki"
makes docs/decisions/0044-new-thing.md
row 3 'plan gate round 1'
pass 'a run whose plan gate came before the rule'
script="$saved_script" run="$saved_run"

# With CHECK_PLAN_AT_PHASE4=1, the last round file review-plan-<n>.md has a Fix check when any round file
# has a numbered Act on item (lead-judgment.md, Fix check). A per-lens file is no round file.
# closed: a good folder with a closed plan gate. round <n> <Act on text> [<tail>]: review-plan-<n>.md.
closed() { good; row 2 'plan written'; row 3 'plan gate'; }
round() { printf '## Act on\n\n%s\n\n## Consider\n\n- none\n%s' "$2" "${3:-}" > "$run/review-plan-$1.md"; }
ACT=$'1. (warning, x) A fix.\n   Invariant: i. Siblings: s.'
FIX=$'\n## Fix check\n\nDone.\n'
# The rule reads the start of decisions.tsv, as the other rules do: ROW_AT dates the rows of this part.
export CHECK_PLAN_AT_PHASE4=1 ROW_AT=2026-10-24T11:00
closed; round 1 "$ACT"
refuse 'the last round file has an Act on item and no Fix check' 'review-plan-1.md has no ## Fix check'
unset CHECK_PLAN_AT_PHASE4
pass 'the same run at the land check'
export CHECK_PLAN_AT_PHASE4=1
closed; round 1 "$ACT" "$FIX"; round 2 'None.'
refuse 'round 1 has the Fix check, round 2 is the last round file and has none' 'review-plan-2.md has no ## Fix check'
closed; round 1 "$ACT"; round 2 'None.' $'\n## Fix check result\n\nDone.\n'
pass 'a Fix check result in the last round file'
closed; round 2 "$ACT"; round 10 'None.' "$FIX"; round 9 "$ACT"
pass 'rounds 9 and 10: the last round file by number has the Fix check'
closed; round 1 'None.'
printf '## Act on\n\n%s\n' "$ACT" > "$run/review-plan-1-premortem.md"
printf '## Act on\n\n%s\n' "$ACT" > "$run/review-plan-harness-1.md"
printf '## Act on\n\n%s\n' "$ACT" > "$run/review-plan-panel-1.md"
pass 'a per-lens file with an Act on item is no round file'
ROW_AT=2026-10-01T10:00 closed; round 1 "$ACT"
pass 'a run that started before the rule, with a round file that a later note changed'
unset CHECK_PLAN_AT_PHASE4 ROW_AT

# Fix check lines (lead-judgment.md, Fix check). From the cutoff in check-plan.sh, the
# plan gate Fix check has a "- <round>.<item>" line for each Act on item of each round, each line has a
# new failure: part, and a line of a plan gate item that changes a criterion has a control: part.
# fixrun <Fix check text> [<Act on text>]: a closed plan gate with round 1, dated now (after the cutoff).
# refuse_only <name> <named> <not named>: exit 1, the message names the first and not the second.
export CHECK_PLAN_AT_PHASE4=1 ROW_AT="$(date +%FT%R)"
fixrun() { closed; round 1 "${2:-$ACT}" $'\n## Fix check\n\n'"$1"$'\n'; }
refuse_only() {
  local out
  refuse "$1" "$2"
  out="$("$script" "$run" 2>&1)"
  [[ "$out" != *"$3"* ]] || fail "$1: '$3' is named in: $out"
}
NF='new failure: none: x.'
fixrun '1. Item 1: closed.'
refuse 'a numbered Fix check line, not a - 1.1 line' '1.1'
fixrun 'Done.'
refuse 'a Fix check of one word' '1.1'
closed; round 1 "$ACT"; round 2 "$ACT" $'\n## Fix check\n\n- 1.1 OK; new failure: none: x.\n'
refuse_only 'a Fix check with a line for 1.1 and none for 2.1' '2.1' '1.1'
fixrun "- 1.1 OK: done; new failure: none: the fix adds no shared name."
pass 'a line with a new failure part that says none and why'
unset CHECK_PLAN_AT_PHASE4
fixrun 'Done.'
pass 'the same refused Fix check at the land check'
export CHECK_PLAN_AT_PHASE4=1
ROW_AT=2026-10-24T11:00 fixrun 'Done.'
pass 'the same Fix check in a run that started before the cutoff'
fixrun '- 1.1 OK: done'
refuse 'a line with no new failure part' 'new failure:'
fixrun '- 1.1 OK; new failure:'
refuse 'an empty new failure part' 'new failure:'
fixrun '- 1.1 OK; new failure: none'
refuse 'new failure: none with no reason' 'new failure:'
fixrun '- 1.1 OK; new failure: the stamp path that land.sh and test-hooks.sh share'
pass 'a new failure part that names the failure'
fixrun '- 1.1 OK; new failure: none: the fix changes one test name.'
pass 'new failure: none with a reason'

# A control for the plan gate item that a criterion change row names, or that a Plan gate changes item
# names with a Criteria: ID. ctl <tail>: item 1 gets <tail> after its new failure part; item 2 has none.
ACT2=$'1. (warning, x) A fix.\n   Invariant: i. Siblings: s.\n2. (warning, x) Another fix.\n   Invariant: i. Siblings: s.'
ctl() {
  closed; row 3 'criterion change C1 (plan gate 1 item 1): old a, new b'
  round 1 "$ACT2" $'\n## Fix check\n\n- 1.1 OK; '"$NF$1"$'\n- 1.2 OK; '"$NF"$'\n'
  mkdir -p "$run/logs" "$run/probes/p1"
}
ctl ''
refuse_only 'a criterion change item with no control' 'control:' '1.2'
refuse 'the refusal names the item' '1.1'
ctl ' control: logs/c1.log exit 0'
refuse 'form (a) with no file' 'logs/c1.log'
ctl ' control: logs/c1.log'; : > "$run/logs/c1.log"
refuse 'form (a) with a file and no result' 'control:'
ctl ' control: logs/c1.log after S9'
refuse 'form (b) with a slice that is no heading' 'control:'
ctl ' control: docs/c1.log exit 0'; mkdir -p "$run/docs"; : > "$run/docs/c1.log"
refuse 'a control path outside logs/ and probes/' 'control:'
ctl ' control: logs/c1.log exit 0'; : > "$run/logs/c1.log"
pass 'form (a) with a file and exit 0'
ctl ' control: probes/p1/c1.log 3 of 3'; : > "$run/probes/p1/c1.log"
pass 'form (a) with a file and 3 of 3'
ctl ' control: logs/c1.log after S2'
pass 'form (b) with a slice heading and no file yet'

# covers: part. An Act on item whose Invariant starts with each or every needs covers: <k> of <n> with k
# equal to n in its Fix check line; each part ends at the next part name that starts a word, outside backticks.
# cvrun <Invariant text> <Fix check line>: item 1 with that Invariant text.
cvrun() { fixrun "$2" $'1. (warning, x) A fix.\n   '"$1"$' Siblings: S2, S3, grepped x.'; }
EACH='Invariant: each parameter has a source.'
cvrun "$EACH" "- 1.1 OK; $NF"
refuse 'an each Invariant and a line with no covers part' 'needs covers: <k> of <n>'
refuse 'the refusal names the item key' 'Fix check line for 1.1'
refuse 'the refusal names the Siblings field' 'Siblings field'
cvrun "$EACH" "- 1.1 OK; $NF; covers: 6 of 6 parameters"
pass 'covers: 6 of 6 parameters'
cvrun "$EACH" "- 1.1 OK; $NF; covers: 5 of 6 parameters"
refuse 'covers: 5 of 6 parameters, the near input' 'fix each other sibling, or narrow the Invariant'
cvrun "$EACH" "- 1.1 OK; $NF; covers: 6 of 5 parameters"
refuse 'covers: 6 of 5 parameters, k over n' 'fix each other sibling, or narrow the Invariant'
cvrun "$EACH" "- 1.1 OK; $NF; covers: 0 of 0"
refuse 'covers: 0 of 0, n is not over 0' 'needs covers: <k> of <n>'
cvrun "$EACH" "- 1.1 OK; $NF; covers: all of them"
refuse 'covers: with no whole numbers' 'needs covers: <k> of <n>'
cvrun 'Invariant: Every parameter has a source.' "- 1.1 OK; $NF"
refuse 'an Invariant that starts with Every' 'needs covers: <k> of <n>'
cvrun '**Invariant:** each parameter has a source.' "- 1.1 OK; $NF"
refuse 'a bold Invariant field that starts with each' 'needs covers: <k> of <n>'
cvrun '- Invariant: each parameter has a source.' "- 1.1 OK; $NF"
refuse 'a bullet Invariant field that starts with each' 'needs covers: <k> of <n>'
cvrun 'Invariant: the parameter has a source.' "- 1.1 OK; $NF"
pass 'an Invariant that starts with the needs no covers part'
cvrun 'Invariant: everything has a source.' "- 1.1 OK; $NF"
pass 'an Invariant that starts with everything needs no covers part'
cvrun "$EACH" "- 1.1 OK; $NF; control: logs/c.log 3 of 3"
refuse 'a control: part with 3 of 3 is no covers part' 'needs covers: <k> of <n>'
ROW_AT=2026-12-10T10:00 cvrun "$EACH" "- 1.1 OK; $NF"
pass 'an each Invariant with no covers part in a run that started before proof_cutoff'
cvrun "$EACH" "- 1.1 OK; new failure: ; covers: 3 of 3 places"
refuse 'covers: after an empty new failure part leaves it empty' 'new failure:'
KB='- 1.1 OK; new failure: none: the text names `covers:` in backticks; covers: 2 of 2'
cvrun "$EACH" "$KB"
pass 'a backticked covers: in the new failure part keeps its text, and a covers part follows'
cvrun "$EACH" '- 1.1 OK; new failure: none: the text names `covers:` in backticks.'
refuse 'a backticked covers: is no covers part' 'needs covers: <k> of <n>'
cvrun "$EACH" "- 1.1 OK; new failure: none: the writer recovers: silence fill; covers: 3 of 3"
pass 'recovers: is text, not a covers: part, so the new failure part keeps its words'
cvrun "$EACH" '- 1.1 OK; new failure: ñandú é `ü` and `ö` x; covers: 3 of 3'
pass 'multibyte characters before and inside backtick spans keep the covers part'
cvrun "$EACH" '- 1.1 OK; new failure: ñandú é `ü` and `ö` x; covers: 2 of 3'
refuse 'the same line with covers: 2 of 3 is a near input' 'fix each other sibling, or narrow the Invariant'
# A multibyte character right before a part name: a byte-wise substr then reads half a character, and an awk in a UTF-8
# locale stops with "towc: multibyte conversion failure" and no verdict. The call sets the locale, so the case holds in any shell.
cvrun "$EACH" $'- 1.1 OK; new failure: x\xe2\x80\x94covers: 2 of 3'
LC_ALL=en_US.UTF-8 refuse 'a multibyte character before covers: 2 of 3 is refused in a UTF-8 locale' 'fix each other sibling, or narrow the Invariant'
cvrun "$EACH" $'- 1.1 OK; new failure: x\xe2\x80\x94covers: 3 of 3'
LC_ALL=en_US.UTF-8 pass 'a multibyte character before covers: 3 of 3 passes in a UTF-8 locale'
closed; row 3 'criterion change C1 (plan gate 1 item 1): old a, new b'
round 1 "$ACT" $'\n## Fix check\n\n- 1.1 OK; new failure: none: no self-control: x; control: logs/c.log exit 1\n'
mkdir -p "$run/logs"; echo 'FAIL: x' > "$run/logs/c.log"
pass 'self-control: is text, not a control: part'
# The real line 1.1 of 2026-12-16-live-deess review-plan-2.md:64, with its control: part before new failure:.
IFS= read -r -d '' LD <<'LINE'
- 1.1 Complete: the rule is in the Design summary for both designs, with near inputs in C5 (32 kHz), C8 g (16 and 24 kHz), C11 (22,050 Hz import), and C13 (slider top); round 2 item 2 adds that a de-ess-only track over the limit plays its plain mix, not 0. Breaks no criterion: `off` and bypass keep the base bits (C5), and C10 a already refuses a command corner at or over 0.45 x the rate. Copies: none remain; the grep of "16,000" and "0.45" in the run files finds only the C1 and C10 ranges, which stay true. Grader: no grader counts this rule; the near-input tests are the check. control: logs/s2-red.log after S2; new failure: an import or a device rate change now silences a de-ess with no message; the C11 and C8 g cases pin it, and the FX popover shows the value as it is.
LINE
LD="${LD%$'\n'}"
cvrun "$EACH" "$LD"
refuse 'a real line of 2026-12-16-live-deess with an each Invariant and no covers part' 'needs covers: <k> of <n>'
cvrun "$EACH" "$LD; covers: 3 of 3"
pass 'the same real line with covers: 3 of 3 at its end'

# revert: part. An Act on item whose tag (its first parenthesis) has the word demonstrated needs revert: <logs/ or
# probes/ file> <exit n over 0, or FAIL> in its Fix check line: the log of the run with the fix reverted, whose
# last result line is red and equals the result of the part. At the plan gate, revert: <logs/ or probes/ file> after
# <slice> also counts.
# rvrun <Fix check line> <log text, or - for no file> [<Act on text>]: item 1 is demonstrated; logs/r.log holds the log text.
DEM=$'1. (warning, x, demonstrated) A fix.\n   Invariant: i. Siblings: s.'
rvrun() { fixrun "$1" "${3:-$DEM}"; mkdir -p "$run/logs"; [[ "$2" == - ]] || printf '%s' "$2" > "$run/logs/r.log"; }
RV='revert: <logs/ or probes/ file> <exit n over 0, or FAIL>'
rvrun "- 1.1 OK; $NF" -
refuse 'a demonstrated item and a line with no revert part' "needs $RV"
refuse 'the refusal names the item key' 'Fix check line for 1.1'
rvrun "- 1.1 OK; $NF; revert: logs/r.log exit 1" $'FAIL: x\nmake: *** [test-hooks] Error 1\n'
pass 'revert: exit 1 and a log whose last result line is Error 1'
rvrun "- 1.1 OK; $NF; revert: logs/r.log exit 0" $'exit 0\n'
refuse 'revert: exit 0, the near input' "needs $RV"
rvrun "- 1.1 OK; $NF; revert: logs/r.log exit 00" $'exit 00\n'
refuse 'revert: exit 00 is exit 0' "needs $RV"
rvrun "- 1.1 OK; $NF; revert: logs/r.log PASS" $'PASS\n'
refuse 'revert: PASS' "needs $RV"
rvrun "- 1.1 OK; $NF; revert: logs/r.log FAIL" $'FAIL: x\n'
pass 'revert: FAIL and a log whose only line is FAIL: x'
rvrun "- 1.1 OK; $NF; revert: logs/r.log exit 1" -
refuse 'revert: exit 1 with no file' 'logs/r.log is not in the run folder'
rvrun "- 1.1 OK; $NF; revert: logs/r.log exit 1" ''
refuse 'revert: exit 1 with an empty file' 'has no last result line that equals exit 1 (last result line: none)'
rvrun "- 1.1 OK; $NF; revert: logs/r.log exit 1" $'step 2: exit 1 (retry)\nall 12 tests passed\nexit 0\n'
refuse 'revert: exit 1 and a log that ends exit 0 after a passed line' 'last result line: exit 0'
rvrun "- 1.1 OK; $NF; revert: logs/r.log exit 1" $'FAIL: x\nmake: *** [test-hooks] Error 1\nexit 2\n'
refuse 'revert: exit 1 and a log that ends exit 2' 'has no last result line that equals exit 1 (last result line: exit 2)'
rvrun "- 1.1 OK; $NF; revert: logs/r.log FAIL" $'FAIL: x\nall 12 tests passed\n'
refuse 'revert: FAIL and a log whose last result line is passed' 'has no last result line that equals FAIL'
rvrun "- 1.1 OK; $NF; revert: logs/r.log FAIL" $'all 12 passed (0 FAIL)\n'
refuse 'revert: FAIL and a last result line with a pass word and 0 FAIL' 'has no last result line that equals FAIL'
rvrun "- 1.1 OK; $NF; revert: logs/r.log FAIL" $'FAIL: 0\n'
refuse 'revert: FAIL and a last result line FAIL: 0, a count that ends the line' 'has no last result line that equals FAIL'
# A zero count is 0 before FAIL, or FAIL with = or : and a 0 that ends the line or the field. FAIL: <text> is the name of a
# failed check, and a name can start with 0.
for green in 'PASS=12 FAIL=0' 'FAIL:0' 'PASS=12, FAIL=0, SKIP=1' 'FAIL=0 FAIL=0' 'ok (FAIL: 0)'; do
  rvrun "- 1.1 OK; $NF; revert: logs/r.log FAIL" "$green"$'\n'
  refuse "revert: FAIL and the count line '$green'" 'has no last result line that equals FAIL'
done
for red in 'PASS=9 FAIL=3' 'FAIL: 0 != 1' 'FAIL: 0 of 12 passed' 'FAIL: 0 of 12 tests' 'FAIL: 0.5 s' 'FAIL=0.5' 'FAIL: 0 minutes is refused'; do
  rvrun "- 1.1 OK; $NF; revert: logs/r.log FAIL" "$red"$'\n'
  pass "revert: FAIL and the message line '$red'"
done
rvrun "- 1.1 OK; $NF; revert: logs/r.log exit 1" $'my_exit 1\n'
refuse 'revert: exit 1 and a last line my_exit 1, no exit token' 'last result line: none'
rvrun "- 1.1 OK; $NF; revert: logs/r.log FAIL" $'3 FAIL, 9 passed\n'
pass 'revert: FAIL and a last result line with 3 FAIL, though a pass word follows the count'
rvrun "- 1.1 OK; $NF; revert: logs/r.log exit 1" $'exit 1x\n'
refuse 'revert: exit 1 and a last line exit 1x, no exit token' 'last result line: none'
rvrun "- 1.1 OK; $NF; revert: logs/r.log exit 1" $'make: *** [t] Error 1x\n'
refuse 'revert: exit 1 and a last line Error 1x, no error token' 'last result line: none'
rvrun "- 1.1 OK; $NF; revert: logs/r.log exit 1" $'make: *** [t] Error 1.\n'
pass 'revert: exit 1 and a last line Error 1 with a full stop after it'
rvrun "- 1.1 OK; $NF; revert: logs/r.log exit 1 (mutant M1), a second note" $'exit 1\n'
pass 'revert: a note in parentheses and a comma after the result'
rvrun "- 1.1 OK; $NF; revert: logs/r.log exit 1 and more" $'exit 1\n'
refuse 'revert: words after the result that are no note' "needs $RV"
rvrun "- 1.1 OK; $NF; revert: logs/r.log after S1" -
pass 'revert: after S1 at the plan gate, with no file yet'
rvrun "- 1.1 OK; $NF; revert: logs/r.log after S9" -
refuse 'revert: after a slice that is no heading' "needs $RV"
rvrun "- 1.1 OK; $NF; revert: docs/r.log exit 1" $'exit 1\n'
refuse 'revert: a path outside logs/ and probes/' "needs $RV"
rvrun "- 1.1 OK; new failure: ; revert: logs/r.log exit 1" $'exit 1\n'
refuse 'revert: after an empty new failure part leaves it empty' 'new failure:'
rvrun "- 1.1 OK; $NF" - $'1. (warning, x) A fix.\n   Invariant: i. Siblings: s.'
pass 'a tag with no demonstrated word needs no revert part'
rvrun "- 1.1 OK; $NF" - $'1. (warning, premortem, not demonstrated) A fix.\n   Invariant: i. Siblings: s.'
pass 'a not demonstrated tag needs no revert part'
rvrun "- 1.1 OK; $NF" - $'1. (warning, x) A fix demonstrated by a probe.\n   Invariant: i. Siblings: s.'
pass 'the word demonstrated outside the tag needs no revert part'
rvrun "- 1.1 OK; $NF" - $'1. (warning, not demonstrated, demonstrated) A fix.\n   Invariant: i. Siblings: s.'
refuse 'a tag with a second demonstrated word that no not precedes' "needs $RV"
ROW_AT=2026-12-10T10:00 rvrun "- 1.1 OK; $NF" -
pass 'a demonstrated item with no revert part in a run that started before proof_cutoff'
# The real log 2026-12-16-upkeep-red-wait-limit/logs/gt-red.log: a passing run, whose last result line is exit 0.
rvrun "- 1.1 OK; $NF; revert: logs/r.log exit 1" $'test-hooks: start .claude/hooks/git-guardrails.test.sh\ntest-hooks: .claude/hooks/git-guardrails.test.sh passed in 637 s\nguardrails-rules\nred-limit\ntest-hooks: 1 tests in 637 s, 1 jobs\nexit 0\n'
refuse 'the real passing log gt-red.log of 2026-12-16-upkeep-red-wait-limit' 'last result line: exit 0'

# deferred control of a committed slice: with CHECK_PLAN_COMMITTED (the slice IDs of a phase 4 row that
# marks slices committed), the control of each Fix check line of those slices, and of no other slice,
# needs its file. cm_run <files in logs/>: three lines, with controls after S1, S2, and S10.
cm_run() {
  local f
  closed; row 3 'criterion change C1 (plan gate 1 item 1): old a, new b'
  awk '/^## Gates/ { print "### S10 ten\n\n- Check: `targets: check-docs`.\n" } { print }' "$run/plan.md" > "$tmp/plan.new" && mv "$tmp/plan.new" "$run/plan.md"
  round 1 $'1. (warning, x) A fix.\n   Invariant: i. Siblings: s.\n2. (warning, x) B fix.\n   Invariant: i. Siblings: s.\n3. (warning, x) C fix.\n   Invariant: i. Siblings: s.' \
    $'\n## Fix check\n\n- 1.1 OK; '"$NF"$' control: logs/c1.log after S1\n- 1.2 OK; '"$NF"$' control: logs/c2.log after S2\n- 1.3 OK; '"$NF"$' control: logs/c10.log after S10\n'
  mkdir -p "$run/logs"
  for f in "$@"; do : > "$run/logs/$f"; done
}
cm_run c1.log c10.log
CHECK_PLAN_COMMITTED=S2 refuse_only 'S2 committed while the S2 control file is missing' 'logs/c2.log' 'logs/c1.log'
CHECK_PLAN_COMMITTED=S2 refuse 'the refusal tells the lead what to run and log' 'log the commit row of S2'
CHECK_PLAN_COMMITTED=S2 refuse 'the refusal names the Fix check line' 'the Fix check line for 1.2 defers its control to logs/c2.log'
CHECK_PLAN_COMMITTED='S1 S2' refuse_only 'S1 and S2 committed with only the S2 file missing' 'logs/c2.log' 'logs/c1.log'
CHECK_PLAN_COMMITTED=S1 pass 'S1 committed while only the S2 file is missing'
CHECK_PLAN_COMMITTED=S9 pass 'a committed slice that no Fix check line names'
pass 'a missing S2 control file with no CHECK_PLAN_COMMITTED (a phase 4 row that is no commit row)'
cm_run c1.log c2.log
CHECK_PLAN_COMMITTED=S10 refuse_only 'S10 committed with only the S10 file missing' 'logs/c10.log' 'logs/c1.log'
CHECK_PLAN_COMMITTED='S1 S2' pass 'S1 and S2 committed with both files present'
cm_run c10.log c2.log
CHECK_PLAN_COMMITTED=S10 pass 'S10 committed while only the S1 file is missing'
CHECK_PLAN_COMMITTED=S1 refuse_only 'S1 committed with the S1 file missing and the S10 file present' 'logs/c1.log' 'logs/c10.log'

# The deferred revert: <logs/ or probes/ file> after <slice>: a phase 4 row `<slice> committed` needs its red file, and
# so does the first phase 7 row (no result to equal there: any red last result line). A commit row of another slice needs none.
rvrun "- 1.1 OK; $NF; revert: logs/r.log after S1" -
CHECK_PLAN_COMMITTED=S1 refuse 'S1 committed while the revert file after S1 is missing' 'defers its revert to logs/r.log'
CHECK_PLAN_COMMITTED=S2 pass 'S2 committed while the revert file after S1 is missing (r2/c3-commit-s2)'
pass 'the revert file after S1 is missing and no slice is committed'
rvrun "- 1.1 OK; $NF; revert: logs/r.log after S1" $'all 12 tests passed\nexit 0\n'
CHECK_PLAN_COMMITTED=S1 refuse 'S1 committed and the revert file after S1 has no red line' 'last result line: exit 0'
rvrun "- 1.1 OK; $NF; revert: logs/r.log after S1" $'FAIL: x\nexit 2\n'
CHECK_PLAN_COMMITTED=S1 pass 'S1 committed and the revert file after S1 ends exit 2'
CHECK_PLAN_AT_PHASE4= CHECK_PLAN_AT_PHASE7=1 pass 'PHASE7: the revert file after S1 ends exit 2'
rvrun "- 1.1 OK; $NF; revert: logs/r.log after S1" -
CHECK_PLAN_AT_PHASE4= CHECK_PLAN_AT_PHASE7=1 refuse 'PHASE7: the revert file after S1 is missing' 'defers its revert to logs/r.log'
rvrun "- 1.1 OK; $NF; revert: logs/r.log after S1" $'all 12 tests passed\n'
CHECK_PLAN_AT_PHASE4= CHECK_PLAN_AT_PHASE7=1 refuse 'PHASE7: the revert file after S1 ends passed' 'has no red last result line (last result line: all 12 tests passed)'
rvrun "- 1.1 OK; $NF; revert: logs/r.log after S1" $'FAIL: x\n'
CHECK_PLAN_AT_PHASE4= CHECK_PLAN_AT_PHASE7=1 pass 'PHASE7: the revert file after S1 ends FAIL'

# A Plan gate changes item as the trigger: the lock-yield shape has a criterion change row with no
# (plan gate <r> item <i>) name, so only its Plan gate changes item names the gate item.
gate_item() { # <review-plan-1.md Fix check line> <criterion change row ID> <plan gate changes text>
  closed; row 3 "criterion change $2: old a, new b"
  round 1 "$ACT" $'\n## Fix check\n\n'"$1"$'\n'
  printf '\n## Plan gate changes\n\n%s\n' "$3" >> "$run/plan.md"
}
gate_item "- 1.1 OK; $NF" C4 $'1. Act on 1: x\n   Criteria: C4'
refuse 'a Plan gate changes item Act on 1 with a Criteria ID and a line with no control' '1.1'
refuse 'the refusal names control:' 'control:'
for start in 'Plan gate 1 item 1' 'plan gate 1 item 1' 'Gate 1 item 1'; do
  gate_item "- 1.1 OK; $NF" C2 "- $start: x Criteria: C2"
  refuse "a '$start' item with a Criteria ID and a line with no control" '1.1'
done
gate_item "- 1.1 OK; $NF" C2 '- Plan gate 1 item 1: x Criteria: none'
pass 'a Plan gate item with Criteria: none needs no control'
gate_item "- 1.1 OK; $NF" C4 $'- Consider 1 (taken): x Criteria: C4'
refuse 'a Consider item with a Criteria ID names no gate item, and no Fold start' 'Fold <r>.<k>'
closed; row 3 'criterion change C2: old a, new b'; round 1 'None.'; round 2 "$ACT" $'\n## Fix check\n\n- 2.1 OK; '"$NF"$'\n'
printf '\n## Plan gate changes\n\n- Gate 2 item 1: x Criteria: C2\n' >> "$run/plan.md"
refuse 'a Gate 2 item 1 item with a Criteria ID and a 2.1 line with no control' '2.1'
# The round is the n of "## Plan gate <n> changes": Act on 1 under heading 2 is item 2.1, not 1.1.
twoloop() { # <2.1 tail>
  closed; row 3 'criterion change C4: old a, new b'
  mkdir -p "$run/logs"; : > "$run/logs/c4.log"
  round 1 "$ACT"; round 2 "$ACT" $'\n## Fix check\n\n- 1.1 OK; '"$NF"$' control: logs/c4.log exit 0\n- 2.1 OK; '"$NF$1"$'\n'
  printf '\n## Plan gate 2 changes\n\n1. Act on 1: x\n   Criteria: C4\n' >> "$run/plan.md"
}
twoloop ''
refuse_only 'Act on 1 under Plan gate 2 changes with a control on 1.1 alone' '2.1' '1.1'
twoloop ' control: logs/c4.log exit 0'
pass 'the same folder with a control on the 2.1 line'

# Fold <r>.<k>. A Plan gate changes item with a Criteria ID starts with the name of a real Act on item of its round
# (Act on <n>, Gate <r> item <n>, Plan gate <r> item <n>), or with Fold <r>.<k> for a folded item, and the line
# - Fold <r>.<k> of the Fix check has the parts of a control line.
# fold_item <round 1 Act on text> <Fix check lines, or - for no Fix check> <criterion ID> <Plan gate changes text>.
fold_item() {
  closed; row 3 "criterion change $3: old a, new b"
  if [[ "$2" == - ]]; then round 1 "$1"; else round 1 "$1" $'\n## Fix check\n\n'"$2"$'\n'; fi
  printf '\n## Plan gate changes\n\n%s\n' "$4" >> "$run/plan.md"
  mkdir -p "$run/logs"
}
ONE="- 1.1 OK; $NF"
FOLD_CTL="- Fold 2.1 OK; $NF control: logs/c5.log exit 0"
FOLD_START='- Fold 2.1: x. Criteria: C5'
fold_item "$ACT" "$ONE" C5 '- Folded nits: x. Criteria: C5'
refuse 'a start that is no gate item and no Fold, with an Act on item' 'Fold <r>.<k>'
refuse 'the refusal names the start words' '"Folded nits: x."'
refuse 'the refusal names the other forms' 'Act on <n>, Gate <r> item <n>, Plan gate <r> item <n>'
fold_item 'None.' - C5 '- Folded nits: x. Criteria: C5'
refuse 'a start that is no gate item and no Fold, with no Act on item and no Fix check' 'Fold <r>.<k>'
fold_item "$ACT" "$ONE" C2 '- Folded nits: x. Criteria: none'
pass 'a start that is no gate item, with Criteria: none'
fold_item 'None.' - C2 '- Folded nits: x. Criteria: none'
pass 'a start that is no gate item, with Criteria: none and no Act on item'
fold_item "$ACT" "$ONE" C5 "$FOLD_START"
refuse 'a Fold start with no Fold line' 'Fold 2.1'
fold_item 'None.' - C5 "$FOLD_START"
refuse 'a Fold start with no Act on item and no Fix check' 'Fold 2.1'
fold_item "$ACT" "$ONE"$'\n'"- Fold 2.1 OK; $NF" C5 "$FOLD_START"
refuse_only 'a Fold line with no control part' 'Fix check line for Fold 2.1 names a plan gate item that changes a criterion, and needs control:' '1.1'
refuse 'the refusal names the Fold line' 'Fix check line for Fold 2.1'
fold_item "$ACT" "$ONE"$'\n'"- Fold 2.1 OK; control: logs/c5.log exit 0" C5 "$FOLD_START"
refuse 'a Fold line with no new failure part' 'Fix check line for Fold 2.1 has no valid new failure: part'
fold_item "$ACT" "$ONE"$'\n'"$FOLD_CTL" C5 "$FOLD_START"
refuse 'a Fold line with a control file that is not in the run folder' 'logs/c5.log'
printf 'FAIL: x\n' > "$run/logs/c5.log"
pass 'a Fold line with new failure, a control, and its file'
fold_item 'None.' "$FOLD_CTL" C5 "$FOLD_START"; printf 'FAIL: x\n' > "$run/logs/c5.log"
pass 'a Fold line with no Act on item in any round file'
fold_item "$ACT" "$ONE"$'\n'"$FOLD_CTL" C5 '- fold 2.01: x. Criteria: C5'; printf 'FAIL: x\n' > "$run/logs/c5.log"
pass 'the start fold 2.01 and the line Fold 2.1 name one item'
fold_item "$ACT" "$ONE"$'\n'"- fold 2.01 OK; $NF control: logs/c5.log exit 0" C5 "$FOLD_START"; printf 'FAIL: x\n' > "$run/logs/c5.log"
pass 'the start Fold 2.1 and the line fold 2.01 name one item'
DEFER="- Fold 2.1 OK; $NF control: logs/c5.log after S1"
fold_item "$ACT" "$ONE"$'\n'"$DEFER" C5 "$FOLD_START"
pass 'a Fold line with a control after S1 and no file at the plan gate'
CHECK_PLAN_AT_PHASE4= CHECK_PLAN_AT_PHASE7=1 refuse 'PHASE7: a Fold line with a control after S1 and no file' 'logs/c5.log'
fold_item 'None.' "$DEFER" C5 "$FOLD_START"
CHECK_PLAN_COMMITTED=S1 refuse 'S1 committed, no Act on item, and a Fold control after S1 with no file' 'logs/c5.log'
CHECK_PLAN_COMMITTED=S2 pass 'S2 committed, and a Fold control after S1 with no file'
printf 'FAIL: x\n' > "$run/logs/c5.log"
CHECK_PLAN_COMMITTED=S1 pass 'S1 committed, no Act on item, and the Fold control file is there'
for start in 'Act on 99' 'Gate 1 item 9' 'Plan gate 1 item 9'; do
  fold_item "$ACT" "$ONE" C5 "- $start: x. Criteria: C5"
  refuse "the start '$start' names an item that round 1 has not" 'review-plan-1.md has no Act on item 9'
done
fold_item "$ACT" "$ONE; control: logs/c5.log exit 1." C5 $'- Act on 1: x. Criteria: C5'
printf 'FAIL: x\n' > "$run/logs/c5.log"
pass 'the start Act on 1 names item 1 of round 1, with its control'
fold_item "$ACT" "$ONE" C5 $'- Act on 1: x. Criteria: C5'
refuse_only 'the start Act on 1 and a line with no control' 'control:' 'has no Act on item'
closed; row 3 'criterion change C5 (plan gate 1 item 9): old a, new b'; round 1 "$ACT" $'\n## Fix check\n\n'"$ONE"$'\n'
refuse 'a criterion change row names (plan gate 1 item 9) and round 1 has no item 9' 'decisions.tsv: a criterion change row names (plan gate 1 item 9)'
refuse 'the refusal names the round file' 'review-plan-1.md has no Act on item 9'
refuse 'the refusal names the correcting row form' 'starts correcting row'
row 3 'correcting row: (plan gate 1 item 8) of the C5 row is a wrong key'
refuse 'a correcting row for item 8 leaves the refusal for item 9' 'decisions.tsv: a criterion change row names (plan gate 1 item 9)'
row 3 'Correcting row: (plan gate 1 item 9) of the C5 row is a wrong key; item 1 is the item'
pass 'a correcting row that names (plan gate 1 item 9) clears the refusal'
row 3 'criterion change C2 (plan gate 1 item 9): old a, new b'
refuse 'a criterion change row after the correcting row brings the refusal for (plan gate 1 item 9) back' 'decisions.tsv: a criterion change row names (plan gate 1 item 9)'
# The correcting row names the wrong key and the real item: the real item gets the control part that its own row would have given it.
CORR='correcting row: (plan gate 1 item 9) of the C5 row is a wrong key; the real key is (plan gate 1 item 1)'
closed; row 3 'criterion change C5 (plan gate 1 item 9): old a, new b'; row 3 "$CORR"; round 1 "$ACT" $'\n## Fix check\n\n'"$ONE"$'\n'
refuse 'a correcting row that names the real item 1 and a line 1.1 with no control' 'Fix check line for 1.1 names a plan gate item that changes a criterion, and needs control:'
mkdir -p "$run/logs"; printf 'FAIL: x\n' > "$run/logs/c5.log"
round 1 "$ACT" $'\n## Fix check\n\n'"$ONE; control: logs/c5.log exit 1."$'\n'
pass 'a correcting row that names the real item 1 and a line 1.1 with its control and file'
unset CHECK_PLAN_AT_PHASE4 ROW_AT

# A feat/ Landings row with Lands none and a Sources/ path in the Check line of one of its slices
# is refused: scripts/tag-release.sh needs an F-ID (DLV-196). The columns come from the header names.
# landings <header> <row>...: a table and three slices: L1-S1 with a Support/ check, L1-S2 with a Tests/
# check, and L2-S3 with the real Check line of run 2026-10-23-read-by-time, one Sources/ path moved after
# a Tests/ path. A fixture repo holds the script, check-sizes.sh, and the record of that line on
# origin/main, and none of its Swift files, so the size and record rules pass at any size of the live files.
repo="$tmp/landings-repo"
mkdir -p "$repo/scripts" "$repo/docs/decisions" "$repo/.scratchpads/runs"
cp "$script" "$(dirname "$script")/check-sizes.sh" "$repo/scripts/"
echo record > "$repo/docs/decisions/0051-agent-manual.md"
git -C "$repo" init -q && git -C "$repo" add . \
  && git -C "$repo" -c user.name=t -c user.email=t@t -c core.hooksPath=/dev/null -c commit.gpgsign=false commit -q -m one \
  && git -C "$repo" update-ref refs/remotes/origin/main HEAD
saved_script="$script" saved_run="$run"
script="$repo/scripts/check-plan.sh" run="$repo/.scratchpads/runs/2026-10-23-read-by-time"
cat > "$tmp/l2s3-check" <<'EOF'
- Check: `scripts/check-changed.sh --paths <<<$'Sources/DirigibleCore/Backup.swift\nSources/DirigibleMCP/AgentManual.swift\nSources/DirigibleMCP/MCPToolTable.swift\nTests/DirigibleCLITests/AgentManualTests.swift\nSources/DirigibleCLI/BackupCommands.swift\nTests/DirigibleCLITests/BackupCommandTests.swift\ndocs/decisions/0051-agent-manual.md'`
EOF
landings() {
  good
  {
    printf '# Plan: x\n\nAgents: B = L1-S1 to L2-S3.\n\n## Landings\n\n%s\n|---|---|---|---|---|\n' "$1"
    shift
    printf '%s\n' "$@"
    printf '\n%s\n\n### L1-S1%s one\n\n- Check: `scripts/check-changed.sh --paths <<<$'"'"'Support/Info.plist\\nTests/A.swift'"'"'`\n' "${SLICES_H:-## Slices}" "${SEP:-}"
    printf '\n### L1-S2%s two\n\n- Check: `scripts/check-changed.sh --paths <<<$'"'"'Tests/A.swift'"'"'`\n' "${SEP:-}"
    printf '\n### L2-S3%s three\n\n' "${SEP:-}"
    cat "$tmp/l2s3-check"
  } > "$run/plan.md"
}
HEAD6='| Landing | Slices | Branch | risk | Code gate | Lands |'
reason='scripts/tag-release.sh needs a done row in features.md'
landings "$HEAD6" '| L2 tester small items | L2-S1 to L2-S3 | `feat/tester-small-items` | no | 1 round | none |'
refuse 'a feat/ row with Lands none whose slice has a Sources/ path after a Tests/ path' "$reason"
refuse 'the refusal counts the Sources/ paths, also the one after a Tests/ path' 'change 4 Sources/ paths, for example Sources/DirigibleCore/Backup.swift'
landings "$HEAD6" '| L1 one | L1-S1 to L1-S2 | `feat/a` | no | 1 round | none |' '| L2 two | L2-S3 | `feat/b` | no | 1 round | F9 |'
pass 'a feat/ row with Lands none whose slices change only Support/ and Tests/, and a feat/ row with an F-ID'
landings "$HEAD6" '| L2 tester small items | L2-S1 to L2-S3 | `fix/tester-small-items` | no | 1 round | none |'
pass 'a fix/ row with Lands none and a Sources/ path'
landings "$HEAD6" '| L2 tester small items | L2-S1 to L2-S3 | `feat/tester-small-items` | no | 1 round | F9, F10 |'
pass 'a feat/ row with an F-ID and a Sources/ path'
landings '| Landing | Items | Criteria | Lands | Branch and worktree |' '| L1 | one | C1 | F122 | `feat/agent-pack`, from origin/main |'
pass 'a table with a Branch and worktree header and an F-ID'
landings '| Landing | Items | Criteria | Lands | Branch and worktree |' '| L1 | one | C1 | none | `feat/agent-pack`, from origin/main |'
refuse 'a Branch and worktree header with Lands none and no Slices column' "$reason"
# A colon after the slice ID of a heading, backticks in the Slices cell, and a suffix of the Slices
# heading do not change which slices a row names.
ONE='| L1 one | L1-S1 to L1-S2 | `feat/a` | no | 1 round | none |'
SEP=: landings "$HEAD6" "$ONE"
pass 'a feat/ row of Support/ and Tests/ slices, with a colon after each slice ID of the headings'
landings "$HEAD6" '| L1 one | `L1-S1` to `L1-S2` | `feat/a` | no | 1 round | none |'
pass 'a feat/ row of Support/ and Tests/ slices, with backticks in the Slices cell'
SLICES_H='## Slices (serial)' landings "$HEAD6" '| L2 tester small items | L2-S1 to L2-S3 | `feat/tester-small-items` | no | 1 round | none |'
refuse 'a Slices heading with a suffix, a feat/ row with Lands none, and a Sources/ path' "$reason"
# A run that started before the rule (2026-10-24T10:00) is not checked.
landings "$HEAD6" '| L2 tester small items | L2-S1 to L2-S3 | `feat/tester-small-items` | no | 1 round | none |'
printf '2026-10-01T10:00\t1\tstart\twhy\tevidence\tdone\n' > "$run/decisions.tsv"
pass 'a run that started before the Landings rule'
script="$saved_script" run="$saved_run"

# A slice whose Check line names a Swift file near the size limit needs a Split line, before the first
# phase 4 row (AGT-097). A fixture repo holds the script, check-sizes.sh, and Swift files of known
# length on origin/main. The cutoff pair takes its dates from the size_cutoff line of the script,
# because a lead step moves that line before the land.
repo="$tmp/size-repo"
mkdir -p "$repo/scripts" "$repo/Sources/A" "$repo/.scratchpads/runs"
cp "$script" "$(dirname "$script")/check-sizes.sh" "$repo/scripts/"
lines() { seq 1 "$2" > "$repo/Sources/A/$1.swift"; }
lines Big 380; lines Big2 380; lines Edge 379; lines Mid 280; lines Full 400; lines Allowed 400; lines 'A+B' 380; lines AB 380
printf '# list\nSources/A/Allowed.swift\tone type holds the whole format\n' > "$repo/scripts/check-sizes.allow"
git -C "$repo" init -q && git -C "$repo" add . \
  && git -C "$repo" -c user.name=t -c user.email=t@t -c core.hooksPath=/dev/null -c commit.gpgsign=false commit -q -m one \
  && git -C "$repo" update-ref refs/remotes/origin/main HEAD
saved_script="$script" saved_run="$run"
script="$repo/scripts/check-plan.sh" run="$repo/.scratchpads/runs/2026-10-31-size"
size_cut="$(sed -n 's/^ *size_cutoff=\(.*\)$/\1/p' "$script")"
[[ -n "$size_cut" ]] || { fail 'check-plan.sh has no size_cutoff= line'; size_cut=2026-10-30T15:30; }
AFTER="$(date -j -v+1d -f %Y-%m-%dT%H:%M "$size_cut" +%Y-%m-%dT%H:%M)"
BEFORE="$(date -j -v-1d -f %Y-%m-%dT%H:%M "$size_cut" +%Y-%m-%dT%H:%M)"
# sized <paths> [<line before the Check line of S2>]: slice S2 checks the paths (separated by a literal
# \n). S1_PATH and S1_SPLIT set the Check path and an extra line of slice S1.
sized() {
  good
  {
    printf '# Plan: x\n\nAgents: B = S1, S2.\n\n## Slices\n\n### S1 one\n\n'
    [[ -z "${S1_SPLIT:-}" ]] || printf '%s\n\n' "$S1_SPLIT"
    printf -- '- Check: `scripts/check-changed.sh --paths <<<$'"'"'%s'"'"'`.\n\n### S2 two\n\n' "${S1_PATH:-docs/x.md}"
    [[ -z "${2:-}" ]] || printf '%s\n\n' "$2"
    printf -- '- Check: `scripts/check-changed.sh --paths <<<$'"'"'%s'"'"'`.\n' "$1"
  } > "$run/plan.md"
  ROW_AT="$AFTER" row 2 'plan written'
}
BIG='Sources/A/Big.swift'
sized "$BIG"
refuse 'a slice that names a file of 380 lines, with no Split line' 'Sources/A/Big.swift'
refuse 'the refusal names the line count' '380 lines'
refuse 'the refusal names the limit' 'limit 400'
refuse 'the refusal names the Split choice' '- Split:'
refuse 'the refusal names the allow list choice' 'scripts/check-sizes.allow'
sized 'Sources/A/Edge.swift'
pass 'a file of 379 lines'
sized 'Sources/A/Mid.swift'
pass 'a file of 280 lines under the limit of 400'
sed -i '' 's/^limit=400$/limit=300/' "$repo/scripts/check-sizes.sh"
refuse 'a file of 280 lines under limit=300 in check-sizes.sh' 'Sources/A/Mid.swift'
sed -i '' 's/^limit=300$/limit=400/' "$repo/scripts/check-sizes.sh"
sized "$BIG" '- Split: Big.swift moves the parser to BigParser.swift.'
pass 'a Split line with the file name and a target .swift file'
sized "$BIG" '- Split: Other.swift moves the parser to OtherParser.swift.'
refuse 'a Split line that names another file' 'Sources/A/Big.swift'
sized "$BIG" '- Split: NotBig.swift moves the parser to NotBigParser.swift.'
refuse 'a Split line that names a file with a longer name' 'Sources/A/Big.swift'
sized "$BIG" '- Split: Big.swift, later.'
refuse 'a Split line with the file name and no target' 'Sources/A/Big.swift'
sized "$BIG" '- Split: Big.swift gets an entry in scripts/check-sizes.allow: one parser type holds the whole format.'
pass 'a Split line with the file name, the allow list, and a reason'
sized "$BIG" '- Split: Big.swift in scripts/check-sizes.allow'
refuse 'a Split line with the file name and the allow list, with no reason' 'Sources/A/Big.swift'
# A Split line names exactly the file that it names: + stays text, and each near-limit file of a slice
# needs a Split line of its own (the target of one line covers no other file).
sized 'Sources/A/A+B.swift' '- Split: A+B.swift moves the parser to ABParser.swift.'
pass 'a Split line for a file name with a +'
sized 'Sources/A/A+B.swift' '- Split: AB.swift moves the parser to ABParser.swift.'
refuse 'a Split line for AB.swift does not cover A+B.swift' 'Sources/A/A+B.swift'
TWO='Sources/A/Big.swift\nSources/A/Big2.swift'
sized "$TWO" $'- Split: Big.swift moves the parser to BigParser.swift.\n\n- Split: Big2.swift moves the parser to Big2Parser.swift.'
pass 'two near-limit files, each with its own Split line'
sized "$TWO" $'- Split: Big2.swift moves the parser to Big2Parser.swift.\n\n- Split: Big.swift, later.'
refuse 'the target of the Split line of Big2.swift does not cover Big.swift' 'Sources/A/Big.swift'
sized "$BIG" 'The file can go in scripts/check-sizes.allow.'
refuse 'a slice that names the allow list only in other text' 'Sources/A/Big.swift'
sized 'Sources/A/Allowed.swift'
pass 'a file of 400 lines that the allow list at origin/main names'
sized 'Sources/A/Full.swift'
refuse 'a file of 400 lines that the allow list at origin/main does not name' 'Sources/A/Full.swift'
sized 'Sources/A/New.swift'
pass 'a path that is not on origin/main'
S1_PATH=Sources/A/Full.swift S1_SPLIT='- Split: Full.swift moves the parser to FullParser.swift.' sized 'Sources/A/Edge.swift'
pass 'a file of 400 lines in another slice, with its own Split line'
S1_PATH=Sources/A/Edge.swift sized "$BIG"
out="$("$script" "$run" 2>&1)"
[[ "$out" == *'slice S2'* && "$out" != *'slice S1'* ]] || fail "the size refusal names slice S2 only: $out"
# Start states: the rule runs before the first phase 4 row, with or without CHECK_PLAN_AT_PHASE4.
export CHECK_PLAN_AT_PHASE4=1
sized "$BIG"; ROW_AT="$AFTER" row 3 'plan gate'; round 1 'None.'
refuse 'CHECK_PLAN_AT_PHASE4=1 with no phase 4 row' 'Sources/A/Big.swift'
ROW_AT="$AFTER" row 4 'implement'
pass 'CHECK_PLAN_AT_PHASE4=1 with a phase 4 row'
unset CHECK_PLAN_AT_PHASE4
pass 'a phase 4 row at the land check'
# The cutoff pair on one plan: a run that started before the rule date is not checked.
sized "$BIG"; rm "$run/decisions.tsv"; ROW_AT="$BEFORE" row 2 'plan written'
pass 'a first row one day before the size_cutoff line'
rm "$run/decisions.tsv"; ROW_AT="$AFTER" row 2 'plan written'
refuse 'a first row one day after the size_cutoff line' 'Sources/A/Big.swift'
script="$saved_script" run="$saved_run"

# A round file review-plan-<n>.md or review-diff-<n>.md writes each finding as a numbered item under
# ## Act on (INT-043): an item-ID heading refuses, also next to ## Act on, and so does a ## Fix check
# with no ## Act on. A per-lens file and a file from before the round_cutoff line are none.
# roundfile <name> <text>: a good folder with the one review file <name>; \n in <text> is a newline.
roundfile() { good; printf '%b' "$2" > "$run/$1"; }
roundfile review-diff-1.md '# Code gate 1\n\n## G1: the hand-over waits for a writer (architecture warning)\n\nFixed in abc123.\n\n## Fix check\n\n- 1.1 OK\n'
refuse 'a round file with an item heading and no Act on' 'review-diff-1.md: '
refuse 'the refusal names the item heading' '## G1:'
refuse 'the refusal names Act on' '## Act on'
refuse 'the hint on an item heading' 'is an item; write each finding as a numbered item under ## Act on (lead-judgment.md) (a review file from before the rule: do not edit it)'
roundfile review-diff-1.md '# Code gate 1\n\n## Fix check\n\n- none\n'
refuse 'a round file with a Fix check and no Act on' 'review-diff-1.md: '
refuse 'the hint on a Fix check with no Act on' 'or None. (lead-judgment.md) (a review file from before the rule: do not edit it)'
roundfile review-plan-1.md '## Act on\n\nNone.\n\n## N9: a nit\n\nText.\n'
refuse 'an item heading N9 next to Act on' '## N9:'
roundfile review-plan-1.md '## 3. a numbered heading\n\nText.\n'
refuse 'a numbered item heading' '## 3.'
roundfile review-plan-1.md '## R2 (warning) a finding\n\nText.\n'
refuse 'an item heading R2 with a parenthesis' '## R2 ('
roundfile review-diff-2.md '# Code gate 2\n\n## Act on\n\nNone.\n\n## G1: the hand-over waits for a writer (architecture warning)\n\nFixed in abc123.\n'
refuse 'an item heading next to an empty Act on' 'review-diff-2.md: '
roundfile review-diff-1.md '## Act on\n\nNone.\n\n## Fix check\n\n- none\n'
pass 'an empty Act on and a Fix check'
roundfile review-diff-1.md '## Notes\n\n- x\n'
pass 'a round file with a Notes heading only'
roundfile review-diff-1.md ''
pass 'an empty round file'
roundfile review-diff-1-code-review.md '## 1. warning\n\nText.\n'
pass 'a per-lens file with a numbered heading'
roundfile review-diff-1.md '## G1: a finding\n\n## Fix check\n\n- none\n'
touch -t 202610290000 "$run/review-diff-1.md"
pass 'a round file older than the round_cutoff line'

# The first phase 7 row (CHECK_PLAN_AT_PHASE7=1): a fix commit (author time at or after the first phase 6
# row) that removes a double-quoted criterion text that no fix commit adds needs a criterion change row
# after the first phase 6 row. A fixture repo holds a copy of the script, origin/main, and the run branch.
p7="$tmp/p7repo"
mkdir -p "$p7/scripts"
cp "$script" "$p7/scripts/"
p7git() { git -C "$p7" -c core.hooksPath=/dev/null -c commit.gpgsign=false "$@"; }
printf 'the old message text\na gone text\nAct on nits stop the gate.\nkeep\n' > "$p7/f"
printf -- '- foo\nat the merge base here\nas type `x` (y)\n12 items\nd+ items\n' > "$p7/lead.md"
printf 'TDD-053\tre-run at the merge base\n' > "$p7/rules.tsv"
p7git init -q && p7git add f lead.md rules.tsv && p7git commit -q -m base && p7git update-ref refs/remotes/origin/main HEAD
p7branch() { p7git checkout -q -f -B chore/fixture refs/remotes/origin/main || fail 'p7 branch'; }
# p7commit <author time> <file> <text>: write <text> (printf %b) to <file> and commit it on the branch.
p7commit() {
  printf '%b' "$3" > "$p7/$2"
  p7git add -- "$2" && GIT_AUTHOR_DATE="$1" p7git commit -q -m "$2 at $1" || fail "p7 commit $2"
}
# p7run <first row time>: a good run folder whose last Branch line names the branch, with criteria C2
# (a quoted text), C3 (a quote in a backtick span), and C4 (a nested quote), and its first row.
p7run() {
  good
  printf -- '- Branch: chore/old\n- Branch: chore/fixture\n' > "$run/run.md"
  printf '\n## Acceptance criteria\n\n- C2: The hook prints "the old message text" on a refusal.\n- C3: `rg -c -F "a gone text" f` prints nothing.\n- C4: The gate reads "More than 5 "Act on" nits stop the gate."\n' >> "$run/analysis.md"
  names 'C2, C3, C4'
  ROW_AT="$1" row 2 'plan written'
}
p7rows() { ROW_AT=2026-11-03T11:00 row 4 'implement'; ROW_AT=2026-11-03T12:00 row 6 'code gate'; }
saved_script="$script"
script="$p7/scripts/check-plan.sh"
export CHECK_PLAN_AT_PHASE7=1
p7branch
p7commit 2026-11-03T12:30:00 f 'the new message text\na gone text\nAct on nits stop the gate.\nkeep\n'
fix_hash="$(p7git log -1 --format=%h)"
p7run 2026-11-03T10:00; p7rows
refuse 'a fix commit that removes a quoted criterion text' 'criterion C2 quotes "the old message text"'
refuse 'the refusal names the fix commit' "fix commit $fix_hash"
refuse 'the refusal gives the --from form of the row' "log-decision.sh $run --from <file>"
refuse 'the refusal names the criterion change row' 'line 2 criterion change C2: old ..., new ...'
cp "$run/analysis.md" "$tmp/p7-gate.md"
sed -i '' 's/"the old message text"/"the new message text"/' "$run/analysis.md"
ROW_AT=2026-11-03T12:40 row 6 'criterion change C2: old the old message text, new the new message text'
cd "$tmp" || fail 'cd to a folder outside the fixture repo'
pass 'C2 edited and a phase 6 criterion change row, from a folder outside the fixture repo'
cd - > /dev/null || fail 'cd back'
cp "$tmp/p7-gate.md" "$run/analysis-gate.md"
pass 'C2 edited and a phase 6 criterion change row, with analysis-gate.md'
p7run 2026-11-03T10:00; ROW_AT=2026-11-03T10:30 row 3 'criterion change C2: old ..., new ...'; p7rows
refuse 'a criterion change row before the first phase 6 row' 'criterion C2 quotes'
p7run 2026-11-03T10:00; p7rows; ROW_AT=2026-11-03T12:40 row 6 'criterion change C2: the text stays, the log has it'
pass 'an unchanged criterion with a criterion change row after the first phase 6 row'
p7run 2026-11-03T10:00; p7rows; printf -- '- Branch: chore/nope\n' >> "$run/run.md"
refuse 'a Branch line that git does not know' 'chore/nope'
p7run 2026-11-03T10:00; p7rows
unset CHECK_PLAN_AT_PHASE7
pass 'the land check, with no CHECK_PLAN_AT_PHASE7'
export CHECK_PLAN_AT_PHASE7=1
rm "$run/run.md"
pass 'a run folder with no run.md'
p7run 2026-11-03T10:00; ROW_AT=2026-11-03T11:00 row 4 'implement'
pass 'a run with no phase 6 row'
p7run 2026-11-02T23:59; p7rows
pass 'a run whose first row is older than the quote_cutoff line'
p7branch
p7commit 2026-11-03T12:30:00 f 'a gone text\nAct on nits stop the gate.\nkeep\n'
p7commit 2026-11-03T12:31:00 g 'the old message text\n'
p7run 2026-11-03T10:00; p7rows
pass 'a fix commit that moves the text to another file'
p7branch
p7commit 2026-11-03T12:30:00 f 'the old message text, with more words\na gone text\nAct on nits stop the gate.\nkeep\n'
p7run 2026-11-03T10:00; p7rows
pass 'a fix commit that changes a line and keeps the text'
p7branch
p7commit 2026-11-03T12:30:00 f 'the old message text\nAct on nits stop the gate.\nkeep\n'
p7run 2026-11-03T10:00; p7rows
pass 'a fix commit that removes a text that a backtick span pins as absent'
p7branch
p7commit 2026-11-03T11:30:00 f 'the new message text\na gone text\nAct on nits stop the gate.\nkeep\n'
p7run 2026-11-03T10:00; p7rows
pass 'a slice commit before the first phase 6 row that removes the text'
p7branch
p7commit 2026-11-03T12:30:00 f 'the old message text\na gone text\nAct on items stop the gate.\nkeep\n'
p7run 2026-11-03T10:00; p7rows
pass 'a fix commit that removes a fragment of a nested quote'

# The rg graders of a criterion (graders_cutoff, 2026-11-19T00:00): a fix commit that removes a line that the
# pattern of a backticked rg grader matches, in a file that the command names (each file when it names none),
# needs the same row, when no fix commit adds such a line to such a file. rg itself reads the pattern:
# a grader with -F matches a literal, one without -F a regex, each on the line with its marker removed.
# p7drop <author time> <file> <line>: commit <file> without the lines that equal <line>.
# p7append <author time> <file> <line>: commit <file> with <line> added at its end.
p7drop() {
  awk -v d="$3" '$0 != d' "$p7/$2" > "$p7/$2.new" && mv "$p7/$2.new" "$p7/$2" \
    && p7git add -- "$2" && GIT_AUTHOR_DATE="$1" p7git commit -q -m "drop from $2" || fail "p7 drop $2"
}
p7append() {
  printf '%s\n' "$3" >> "$p7/$2"
  p7git add -- "$2" && GIT_AUTHOR_DATE="$1" p7git commit -q -m "add to $2" || fail "p7 append $2"
}
# g3run <grader> [first row time]: criterion C8 has the backticked grader, slice S1 lists C8 and holds the grader.
g3run() {
  good
  printf -- '- Branch: chore/fixture\n' > "$run/run.md"
  printf '\n## Acceptance criteria\n\n- C8: The text stays. `%s` prints 1.\n' "$1" >> "$run/analysis.md"
  names 'C8'; glist S1 C8; gadd S1 "- Graders: \`$1\`"
  ROW_AT="${2:-2026-11-19T10:00}" row 2 'plan written'
  ROW_AT=2026-11-19T11:00 row 4 'implement'; ROW_AT=2026-11-19T12:00 row 6 'code gate'
}
# g3 <refuse|pass> <name> <grader> <line> [first row time]: a fix commit drops <line> from lead.md.
g3() {
  p7branch; p7drop 2026-11-19T12:30:00 lead.md "$4"
  g3run "$3" "${5:-}"
  if [[ $1 == refuse ]]; then refuse "$2" "criterion C8 has the grader \`$3\`, and fix commit"; else pass "$2"; fi
}
MB='at the merge base here'
g3 refuse 'C8 form: the phrase leaves lead.md and stays in rules.tsv' "rg -c 'at the merge base' lead.md" "$MB"
refuse 'the refusal names the removing commit' "fix commit $(p7git log -1 --format=%h) removes a line with its pattern"
refuse 'the refusal gives the --from form of the row' "log-decision.sh $run --from <file>: line 1 6, line 2 criterion change C8: old ..., new ..."
ROW_AT=2026-11-19T12:40 row 6 'criterion change C8: old keep, new keep'
pass 'a criterion change row after the first phase 6 row'
g3 refuse 'the phrase leaves lead.md again' "rg -c 'at the merge base' lead.md" "$MB"
ROW_AT=2026-11-19T11:30 row 4 'criterion change C8: old keep, new keep'
sort -o "$run/decisions.tsv" "$run/decisions.tsv"
refuse 'a criterion change row before the first phase 6 row' "criterion C8 has the grader"
p7append 2026-11-19T12:31:00 lead.md "$MB, back"
pass 'a later fix commit adds a line with the pattern back to the named file'
g3 pass 'a fix commit that removes another line' "rg -c 'at the merge base' lead.md" '12 items'
p7branch; p7drop 2026-11-19T11:30:00 lead.md "$MB"; g3run "rg -c 'at the merge base' lead.md"
pass 'a slice commit before the first phase 6 row'
g3 pass 'a run whose first row is older than the graders cutoff' "rg -c 'at the merge base' lead.md" "$MB" 2026-11-18T23:59
g3 refuse 'a pattern with backticks inside its quotes' "rg -c -F 'as type \`x\` (y)' lead.md" 'as type `x` (y)'
# The files that the command names.
g3 pass 'a grader that names another file' "rg -c 'at the merge base' rules.tsv" "$MB"
g3 refuse 'a grader that names no file' "rg -c 'at the merge base'" "$MB"
g3 refuse 'a grader that names a folder' "rg -c 'at the merge base' ." "$MB"
g3 refuse 'a grader that names a glob' "rg -c 'at the merge base' '*.md'" "$MB"
g3 pass 'a glob that does not match' "rg -c 'at the merge base' '*.tsv'" "$MB"
g3 refuse 'a pattern that follows -e' "rg -c -e 'at the merge base' lead.md" "$MB"
g3 refuse 'a file word after a flag' "rg -c 'at the merge base' -i lead.md" "$MB"
g3 refuse 'the first rg of a pipe' "rg 'at the merge base' lead.md | rg -c 'x'" "$MB"
g3 pass 'the second rg of a pipe reads standard input' "rg 'zzz' lead.md | rg -c 'at the merge base'" "$MB"
g3 pass 'a file word after a redirect is no file' "rg -c 'at the merge base' rules.tsv > lead.md" "$MB"
# -F matches a literal and no -F a regex, each on the line without its marker: the line "- foo" holds
# "^- foo" as a regex only.
g3 refuse 'a regex grader with ^ on the removed line' "rg -c '^- foo' lead.md" '- foo'
g3 pass 'the same pattern with -F is a literal' "rg -c -F '^- foo' lead.md" '- foo'
g3 pass 'the bundled -Fc' "rg -Fc '^- foo' lead.md" '- foo'
g3 pass 'the bundled -cF' "rg -cF '^- foo' lead.md" '- foo'
g3 pass 'the long --fixed-strings' "rg --fixed-strings '^- foo' lead.md" '- foo'
g3 refuse 'the bundled -Fc on a literal that the line holds' "rg -Fc 'at the merge base' lead.md" "$MB"
g3 refuse 'the long --fixed-strings on a literal that the line holds' "rg --fixed-strings 'at the merge base' lead.md" "$MB"
g3 refuse 'a regex grader with a dot' "rg -c 'at the m.rge base' lead.md" "$MB"
g3 pass 'a dot is a literal with -F' "rg -c -F 'at the m.rge base' lead.md" "$MB"
g3 refuse '-i matches another case' "rg -ci 'AT THE MERGE BASE' lead.md" "$MB"
g3 pass 'no -i keeps the case' "rg -c 'AT THE MERGE BASE' lead.md" "$MB"
# Forms of the Rust regex dialect: rg reads them, so a line that the form does not match is no false refusal.
g3 refuse 'the form \d' "rg -c '\\d+ items' lead.md" '12 items'
g3 pass 'the form \d does not match the letter d' "rg -c '\\d+ items' lead.md" 'd+ items'
g3 refuse 'the form \b' "rg -c '\\bmerge\\b' lead.md" "$MB"
g3 pass 'the form \b does not match inside a word' "rg -c '\\berge\\b' lead.md" "$MB"
g3 refuse 'the form (?i)' "rg -c '(?i)AT THE MERGE' lead.md" "$MB"
g3 pass 'a regex that rg cannot read matches nothing' "rg -c '(' lead.md" "$MB"
if ! PATH=/usr/bin:/bin command -v rg > /dev/null; then
  p7branch; p7drop 2026-11-19T12:30:00 lead.md "$MB"; g3run "rg -c 'at the merge base' lead.md"
  PATH=/usr/bin:/bin refuse 'rg is not on the PATH' 'needs rg on the PATH'
fi
unset CHECK_PLAN_AT_PHASE7
script="$saved_script"

# The Criteria: field of an Act on item of a review-diff-<n>.md file (graders_cutoff): the IDs that the fix
# moves, or none. At the first phase 7 row (CHECK_PLAN_AT_PHASE7=1), each ID needs a criterion change row
# after the first phase 6 row. A review-plan file, and a run whose first row is older, need no field.
# crun <item tail> [first row time]: a run with one Act on item that has Invariant, Siblings, the tail,
# and a Fix check line.
crun() {
  good
  printf '## Act on\n\n1. (warning, x) A fix.\n   Invariant: i.\n   Siblings: s.\n%s\n\n## Fix check\n\n- 1.1 OK; %s\n' "$1" "$NF" > "$run/review-diff-1.md"
  ROW_AT="${2:-2026-11-19T10:00}" row 2 'plan written'
  ROW_AT=2026-11-19T11:00 row 4 'implement'; ROW_AT=2026-11-19T12:00 row 6 'code gate'
}
crun ''
refuse 'a review-diff Act on item with no Criteria field' 'review-diff-1.md: Act on item 1 has no Criteria field'
refuse 'the refusal names the format' 'Criteria: <IDs separated by commas> or Criteria: none'
crun '   Criteria: none'
pass 'Criteria: none'
CHECK_PLAN_AT_PHASE7=1 pass 'Criteria: none at the first phase 7 row'
crun '   - **Criteria:** none'
pass 'a bold Criteria field'
crun '   Criteria: soon'
refuse 'a Criteria field with no ID and no none' 'Act on item 1 has a Criteria field with no criterion ID and no none'
crun '   Criteria: C9'
pass 'Criteria: C9 at the land check'
CHECK_PLAN_AT_PHASE7=1 refuse 'Criteria: C9 at phase 7, with no row' 'review-diff-1.md: Act on item 1 has Criteria: C9, and no criterion change row for C9 follows the first phase 6 row'
CHECK_PLAN_AT_PHASE7=1 refuse 'the refusal gives the --from form of the row' "log-decision.sh $run --from <file>: line 1 6, line 2 criterion change C9: old ..., new ..."
ROW_AT=2026-11-19T12:40 row 6 'criterion change C9: old 24, new 25'
CHECK_PLAN_AT_PHASE7=1 pass 'Criteria: C9 with a phase 6 row'
crun '   Criteria: C9'; ROW_AT=2026-11-19T11:30 row 4 'criterion change C9: old 24, new 25'
sort -o "$run/decisions.tsv" "$run/decisions.tsv"
CHECK_PLAN_AT_PHASE7=1 refuse 'Criteria: C9 with a row before the first phase 6 row' 'no criterion change row for C9'
crun '   Criteria: C9, C10'; ROW_AT=2026-11-19T12:40 row 6 'criterion change C9: old 24, new 25'
CHECK_PLAN_AT_PHASE7=1 refuse 'Criteria: C9, C10 with a row for C9 only' 'no criterion change row for C10'
out="$(CHECK_PLAN_AT_PHASE7=1 "$script" "$run" 2>&1)"
[[ "$out" != *'no criterion change row for C9'* ]] || fail "a row for C9 is found: $out"
crun '   Criteria: C9'; ROW_AT=2026-11-19T12:40 row 6 'criterion change C90: old 24, new 25'
CHECK_PLAN_AT_PHASE7=1 refuse 'a row for C90 is no row for C9' 'no criterion change row for C9'
crun ''; mv "$run/review-diff-1.md" "$run/review-plan-1.md"
sed -i '' 's/^## Fix check/## Dismissed/' "$run/review-plan-1.md"
pass 'a review-plan Act on item with no Criteria field'
crun '' 2026-11-18T23:59
pass 'a run whose first row is older than the graders cutoff'
crun ''; printf '\n2. (nit, x; no behavior change) A nit.\n3. (warning, x) Another.\n   Invariant: i.\n   Siblings: s.\n   Criteria: none\n' > "$tmp/more"
awk -v more="$tmp/more" '/^## Fix check/ { while ((getline l < more) > 0) print l; print "" } { print }' "$run/review-diff-1.md" > "$tmp/r.md" && mv "$tmp/r.md" "$run/review-diff-1.md"
refuse 'the first item has no field, the nit and the third item are fine' 'Act on item 1 has no Criteria field'
out="$("$script" "$run" 2>&1)"
[[ "$out" != *'Act on item 2'* && "$out" != *'Act on item 3'* ]] || fail "only item 1 lacks the field: $out"

# Criteria names no criterion: from crit_id_cutoff, a Criteria: ID of a code gate Act on item that is no
# criterion ID of analysis.md (a verify check, an unknown, a manual check) is refused in each mode.
# cidrun <Criteria line of item 1> [first row time]: analysis.md has C1 and C5; item 2 has Criteria: C5.
cidrun() {
  good
  printf '\n## Acceptance criteria\n\n- C1: the meter moves.\n- C5: the meter stops.\n' >> "$run/analysis.md"; names 'C1, C5'
  printf '## Act on\n\n1. (warning, x) A fix.\n   Invariant: i.\n   Siblings: s.\n%s\n2. (warning, x) Another fix.\n   Invariant: i.\n   Siblings: s.\n   Criteria: C5\n\n## Fix check\n\n- 1.1 OK; %s\n- 1.2 OK; %s\n' "$1" "$NF" "$NF" > "$run/review-diff-1.md"
  ROW_AT="${2:-2026-12-07T10:00}" row 2 'plan written'
  ROW_AT=2026-12-07T11:00 row 4 'implement'; ROW_AT=2026-12-07T12:00 row 6 'code gate'
}
NOCRIT='review-diff-1.md: Act on item 1 has Criteria: V1, which is no criterion ID of analysis.md; name a criterion ID or none'
cidrun '   Criteria: V1'
refuse 'Criteria names no criterion: V1 in the mode with no variable' "$NOCRIT"
CHECK_PLAN_AT_PHASE7=1 refuse 'Criteria names no criterion: V1 at phase 7' "$NOCRIT"
CHECK_PLAN_CRITERIA_ITEMS=all refuse 'Criteria names no criterion: V1 with CRITERIA_ITEMS' "$NOCRIT"
cidrun '   Criteria: C1'
pass 'Criteria: C1 is a criterion ID of analysis.md'
cidrun '   Criteria: C1, C5'
pass 'Criteria: C1, C5 are criterion IDs of analysis.md'
cidrun '   Criteria: C5(c) new case, C1'
pass 'Criteria: C5(c), C1 with a note in parentheses'
cidrun '   Criteria: C1, M4'
refuse_only 'Criteria: C1, M4 names M4 and not C1' 'Criteria: M4, which is no criterion ID' 'Criteria: C1'
cidrun '   Criteria: none'
pass 'Criteria: none with the ID rule on'
cidrun '   Criteria: V1' 2026-12-05T10:00
pass 'Criteria: V1 in a run that started before crit_id_cutoff'
# Only a whole word in the ID form outside a parenthesis is an ID.
cidrun '   Criteria: C1 (the S2 grader count moves)'
pass 'Criteria names no criterion: a note in parentheses names S2'
cidrun '   Criteria: C1, with cases for "S2 part 1 committed" and "S1 to S3 committed".'
pass 'Criteria names no criterion: quoted case text names S1, S2, S3'
cidrun '   Criteria: C1 on macOS14'
pass 'Criteria names no criterion: an ID form inside a word'
cidrun '   Criteria: C1 and S2 (a note)'
refuse 'Criteria names no criterion: S2 outside the parentheses' 'Act on item 1 has Criteria: S2, which is no criterion ID'
# A `Criteria:` in backticks is a mention of the field name, not the field.
MENTION='   The rule scans the whole `Criteria:` field, so a note in it ("C1 (the S2 grader count moves)") is refused.'
cidrun "$MENTION"$'\n   Criteria: C1'
pass 'Criteria names no criterion: a backticked mention before the field'
cidrun $'   Note `éééééééééééééé S2` Criteria: C1'
pass 'Criteria names no criterion: multibyte characters in a backticked span before the field'
cidrun $'   Criteria: C1\xe2\x80\x94note, V99'
LC_ALL=en_US.UTF-8 refuse 'Criteria names no criterion: a multibyte character before V99 in the field, in a UTF-8 locale' 'Act on item 1 has Criteria: V99, which is no criterion ID'
CHECK_PLAN_CRITERIA_ITEMS=1.1 refuse 'Criteria names no criterion: the field after a backticked mention reads C1' 'Act on item 1 has Criteria: C1, and no criterion change row for C1'
cidrun $'   The `Criteria:` field of C1 is wrong.\n   Criteria: V1'
refuse 'Criteria names no criterion: the field after a mention that names C1 reads V1' "$NOCRIT"
cidrun "$MENTION"
refuse 'Criteria names no criterion: only a backticked mention is no field' 'Act on item 1 has no Criteria field'
# A criterion that a criterion change row names after the fix removes it from analysis.md passes.
cidrun '   Criteria: C1'
sed -i '' '/^- C5:/d' "$run/analysis.md"
refuse 'Criteria names no criterion: C5 removed with no criterion change row' 'Act on item 2 has Criteria: C5, which is no criterion ID'
ROW_AT=2026-12-07T13:00 row 6 'criterion change C50: old a, new C50 dropped'
refuse 'Criteria names no criterion: a row that removes C50 does not remove C5' 'Act on item 2 has Criteria: C5, which is no criterion ID'
ROW_AT=2026-12-07T13:05 row 6 'criterion change C1: old a, new b, as the C5 meter'
refuse 'Criteria names no criterion: a row that only names C5 does not remove it' 'Act on item 2 has Criteria: C5, which is no criterion ID'
ROW_AT=2026-12-07T13:10 row 6 'criterion change C5: old the meter stops, new C5 dropped'
pass 'Criteria names no criterion: C5 removed by a criterion change row'
CHECK_PLAN_CRITERIA_ITEMS=1.2 pass 'Criteria names no criterion: C5 removed by a criterion change row, item 1.2'
cidrun '   Criteria: C1'
sed -i '' '/^- C5:/d' "$run/analysis.md"
ROW_AT=2026-12-07T13:10 row 6 'criterion change C5 (code gate 1 item 2): old the meter stops, new none'
pass 'Criteria names no criterion: C5 removed by a row whose new value is none'

# CHECK_PLAN_CRITERIA_ITEMS (words <round>.<item>, or all): the criterion change row of each Criteria: ID of
# those items, as at the first phase 6 row. Item 1.1 has C1 and item 1.2 has C5 (cidrun).
cidrun '   Criteria: C1'
ROW_AT=2026-12-07T13:00 row 6 'criterion change C1: old a, new b'
pass 'CRITERIA_ITEMS unset: item 1.2 has no row for C5 at the land check'
NOROW5='review-diff-1.md: Act on item 2 has Criteria: C5, and no criterion change row for C5 follows the first phase 6 row'
CHECK_PLAN_CRITERIA_ITEMS=all refuse_only 'CRITERIA_ITEMS=all: item 1.2 has no row for C5' "$NOROW5" 'criterion change row for C1'
CHECK_PLAN_CRITERIA_ITEMS=1.2 refuse 'CRITERIA_ITEMS=1.2 while item 1.2 lacks its row' "$NOROW5"
CHECK_PLAN_CRITERIA_ITEMS='1.1 1.2' refuse 'CRITERIA_ITEMS=1.1 1.2' "$NOROW5"
CHECK_PLAN_CRITERIA_ITEMS=1.1 pass 'CRITERIA_ITEMS=1.1 while only item 1.2 lacks its row'
CHECK_PLAN_CRITERIA_ITEMS=2.2 pass 'CRITERIA_ITEMS=2.2: round 2 has no file'
cidrun '   Criteria: C1'
ROW_AT=2026-12-07T13:00 row 6 'criterion change C5: old a, new b'
CHECK_PLAN_CRITERIA_ITEMS=1.2 pass 'CRITERIA_ITEMS=1.2 while only item 1.1 lacks its row'
CHECK_PLAN_CRITERIA_ITEMS=1.1 refuse 'CRITERIA_ITEMS=1.1 while item 1.1 lacks its row' 'review-diff-1.md: Act on item 1 has Criteria: C1, and no criterion change row for C1'
ROW_AT=2026-12-07T13:05 row 6 'criterion change C1: old a, new b'
CHECK_PLAN_CRITERIA_ITEMS=all pass 'CRITERIA_ITEMS=all with a row for each ID'

# CHECK_PLAN_FIX_CHECK=1 (log-decision.sh, for a phase 6 row that reports a fix check) runs the Fix check
# line rule of the code gate: a line for each Act on item, or for each item of CHECK_PLAN_FIX_ITEMS
# (<round>.<item> words) when that is set, and the parts of those lines. The deferred control files stay
# with CHECK_PLAN_AT_PHASE7=1.
# fcrun <review-diff-1.md Fix check lines>: a run with two Act on items, and a plan gate Fix check line
# that defers its control to logs/c1.log after S1. The run of fcrun, dgrun, dmrun, and fkrun starts after
# proof_cutoff and before fixers_cutoff, because their review-diff-1.md has no Fixers line.
fcrun() {
  good; ROW_AT=2026-12-17T10:00 row 2 'plan written'
  printf '## Act on\n\n%s\n\n## Fix check\n\n%s\n' "${ACT2//Siblings: s./Siblings: s. Criteria: none.}" "$1" > "$run/review-diff-1.md"
  printf '## Act on\n\n%s\n\n## Fix check\n\n- 1.1 OK; %s control: logs/c1.log after S1\n' "$ACT" "$NF" > "$run/review-plan-1.md"
}
export CHECK_PLAN_FIX_CHECK=1
fcrun "- 1.1 OK; $NF"
refuse 'FIX_CHECK: a Fix check with no line for 1.2' '1.2'
CHECK_PLAN_FIX_ITEMS=1.1 pass 'FIX_CHECK: the item 1.1 only'
CHECK_PLAN_FIX_ITEMS=1.2 refuse 'FIX_CHECK: the item 1.2 only' '1.2'
fcrun "- 1.1 OK; $NF"$'\n- 1.2 OK'
refuse 'FIX_CHECK: a line of 1.2 with no new failure part' 'new failure:'
CHECK_PLAN_FIX_ITEMS=1.1 pass 'FIX_CHECK: a bad line of 1.2, and only 1.1 named'
fcrun "- 1.1 OK; $NF"$'\n- 1.2 OK; '"$NF"
pass 'FIX_CHECK: a deferred control with no file'
CHECK_PLAN_AT_PHASE7=1 refuse 'PHASE7: the same deferred control' 'logs/c1.log'
# The covers: part and the line form at the code gate. dgrun <Invariant of item 1> <Fix check lines>: a
# review-diff-1.md with two Act on items, and no plan gate round file. dgcase <name> <mode>: both modes.
dgrun() {
  good; ROW_AT=2026-12-17T10:00 row 2 'plan written'
  printf '## Act on\n\n1. (warning, x) A fix.\n   Invariant: %s Siblings: s. Criteria: none.\n2. (warning, x) Another fix.\n   Invariant: i. Siblings: s. Criteria: none.\n\n## Fix check\n\n%s\n' "$1" "$2" > "$run/review-diff-1.md"
}
dgcase() { # <verdict: pass|refuse> <name> [<text>]
  CHECK_PLAN_FIX_CHECK=1 "$@"
  CHECK_PLAN_FIX_CHECK= CHECK_PLAN_AT_PHASE7=1 "$1" "PHASE7: ${2#FIX_CHECK: }" "${@:3}"
}
dgrun 'each rate has a source.' "- 1.1 OK; $NF"$'\n- 1.2 OK; '"$NF"
dgcase refuse 'FIX_CHECK: an each Invariant and no covers part' 'needs covers: <k> of <n>'
CHECK_PLAN_FIX_ITEMS=1.2 pass 'FIX_CHECK: a missing covers part of 1.1, and only 1.2 named'
dgrun 'each rate has a source.' "- 1.1 OK; $NF; covers: 3 of 3 call sites"$'\n- 1.2 OK; '"$NF"
dgcase pass 'FIX_CHECK: covers: 3 of 3 call sites'
dgrun 'each rate has a source.' "- 1.1 OK; $NF; covers: 2 of 3 call sites"$'\n- 1.2 OK; '"$NF"
dgcase refuse 'FIX_CHECK: covers: 2 of 3 call sites' 'fix each other sibling, or narrow the Invariant'
for form in '* 1.1 OK' '1.1 OK' '- **1.1** OK'; do
  dgrun 'i.' "$form; $NF"$'\n- 1.2 OK; '"$NF"
  dgcase refuse "FIX_CHECK: the line '$form' is no line for 1.1" 'no "- <round>.<item>" line for the Act on item(s) 1.1'
  CHECK_PLAN_FIX_CHECK=1 CHECK_PLAN_FIX_ITEMS=1.2 pass "FIX_CHECK: the line '$form' of 1.1, and only 1.2 named"
done
# The real line 1.1 of 2026-12-15-track-pan review-diff-1.md:64, with control: exit 0 and a note.
IFS= read -r -d '' TP <<'LINE'
- 1.1 correct, answers the finding with the asked rule and no other; new failure: `Session.setLayout`, the one layout setter that the app route choice, `track layout`, and `track_layout` share: a pick of the other layout now drops the pan in the same undo step, as asked; the same layout keeps it, and no other caller changes a layout of an existing track (`rg '\.layout = '`: initializers only). control: logs/fix-check-1.log exit 0 (C9: aLayoutChangeGivesTheCenterPan, tracksGetTheCenterPan, importCopiesThePanAndAPasteCopiesNone, aNewEpisodeKeepsTheShowAndClearsTheEpisode, 4 tests).
LINE
TP="${TP%$'\n'}"
dgrun 'each rate has a source.' "$TP"$'\n- 1.2 OK; '"$NF"
dgcase refuse 'FIX_CHECK: a real line of 2026-12-15-track-pan with an each Invariant and no covers part' 'needs covers: <k> of <n>'
dgrun 'each rate has a source.' "$TP; covers: 4 of 4"$'\n- 1.2 OK; '"$NF"
dgcase pass 'FIX_CHECK: the same real line with covers: 4 of 4 at its end'
dgrun 'each rate has a source.' "- 1.1 OK; new failure: none: the writer recovers: silence fill; covers: 3 of 3"$'\n- 1.2 OK; '"$NF"
dgcase pass 'FIX_CHECK: recovers: is text at the code gate'
# The revert: part at the code gate. dmrun <Fix check lines> <log text, or - for no file>: item 1 is demonstrated.
dmrun() {
  good; ROW_AT=2026-12-17T10:00 row 2 'plan written'
  printf '## Act on\n\n1. (warning, x, demonstrated) A fix.\n   Invariant: i. Siblings: s. Criteria: none.\n2. (warning, x) Another fix.\n   Invariant: i. Siblings: s. Criteria: none.\n\n## Fix check\n\n%s\n' "$1" > "$run/review-diff-1.md"
  mkdir -p "$run/logs"; [[ "$2" == - ]] || printf '%s' "$2" > "$run/logs/r.log"
}
N2=$'\n- 1.2 OK; '"$NF"
dmrun "- 1.1 OK; $NF$N2" -
dgcase refuse 'FIX_CHECK: a demonstrated item and no revert part' "needs $RV"
CHECK_PLAN_FIX_ITEMS=1.2 pass 'FIX_CHECK: a missing revert part of 1.1, and only 1.2 named'
dmrun "- 1.1 OK; $NF; revert: logs/r.log exit 1$N2" $'FAIL: x\nexit 1\n'
dgcase pass 'FIX_CHECK: revert: exit 1 and a log that ends exit 1'
dmrun "- 1.1 OK; $NF; revert: logs/r.log after S1$N2" $'FAIL: x\nexit 1\n'
dgcase refuse 'FIX_CHECK: revert: after S1 is no code gate form' "needs $RV"
dmrun "- 1.1 OK; $NF; revert: logs/r.log exit 1$N2" -
dgcase refuse 'FIX_CHECK: revert: exit 1 with no file' 'logs/r.log is not in the run folder'
dmrun "- 1.1 OK; $NF; revert: logs/r.log exit 1$N2" $'all 12 tests passed\nexit 0\n'
dgcase refuse 'FIX_CHECK: revert: exit 1 and a log that ends exit 0' 'last result line: exit 0'
# The real line 1.4 of 2026-12-16-upkeep-red-wait-limit review-diff-1.md:69 as 1.1: notes with ; and : in its parts.
IFS= read -r -d '' RW <<'LINE'
- 1.1 complete for the rule: no regex loop is left, and the lexer reads each character once; adds C12 and its case; contradicts nothing; the C12 case measures the rule on 5000 words only: the base hook with no rule takes over 120 s on a 10 KB quoted string by another rule (probes/gatefix-diff), so the rule-only time of that input is in step 3 of gatefix-locked.sh; new failure: the rule starts a second python3 process (about 41 ms) after mask_quoted_data, and the absolute 200 ms bound of the first C12 case failed at 336 ms on a loaded machine (logs/gf-green.log); 8e45ab1ca bounds the case in python3 starts of the same run (criterion change C12: under 4 starts; 2.3 to 2.9 at the head, also under taskpolicy -b, 103 on the 896ad62c4 hook; logs/gt-split.log, logs/gt-measure.log, logs/gt-case.log); control: logs/gt-red.log exit 0 (the old bound passes at load 2.8: the fail needs load), logs/gt-green.log exit 0 (`red-limit|corpus`), logs/gt-time.log exit 0 (rule adds 0.079 s at the head, 4.129 s at 896ad62c4; rule only on the 10 KB quoted string 0.120 s, was 62.7 s)
LINE
RW="${RW%$'\n'}"
dmrun "$RW$N2" $'FAIL: x\nexit 1\n'
dgcase refuse 'FIX_CHECK: a real line of 2026-12-16-upkeep-red-wait-limit with a demonstrated tag and no revert part' "needs $RV"
dmrun "$RW; revert: logs/r.log exit 1 (mutant M1)$N2" $'FAIL: x\nexit 1\n'
dgcase pass 'FIX_CHECK: the same real line with revert: exit 1 (mutant M1) at its end'
dmrun "$RW; revert: logs/r.log exit 0 (mutant M1)$N2" $'exit 0\n'
dgcase refuse 'FIX_CHECK: the same real line with revert: exit 0 (mutant M1)' "needs $RV"
# Fold keys and Act on keys of plan.md are plan gate keys: the code gate reads review-diff-1.md only. fkrun <review-diff-1.md
# Act on text>: plan.md has Act on 2 and Fold 1.1; review-plan-1.md has items 1 and 2, the lines 1.1 and 1.2, and Fold 1.1.
fkrun() {
  good; ROW_AT=2026-12-17T10:00 row 2 'plan written'
  printf '\n## Plan gate changes\n\n- Act on 2: x. Criteria: C2\n- Fold 1.1: y. Criteria: C2\n' >> "$run/plan.md"
  printf '## Act on\n\n%s\n\n## Fix check\n\n- 1.1 OK; %s\n- 1.2 OK; %s control: logs/c2.log exit 1\n- Fold 1.1 OK; %s control: logs/c2.log exit 1\n' "$ACT2" "$NF" "$NF" "$NF" > "$run/review-plan-1.md"
  printf '## Act on\n\n%s\n' "$1" > "$run/review-diff-1.md"
}
fkrun $'1. (warning, x) A fix.\n   Invariant: i. Siblings: s. Criteria: none.\n\n## Fix check\n\n- 1.1 OK; '"$NF"
dgcase pass 'FIX_CHECK: Act on 2 and Fold 1.1 of plan.md, and a review-diff-1.md with item 1 only'
fkrun 'None.'
dgcase pass 'FIX_CHECK: Act on 2 and Fold 1.1 of plan.md, and a review-diff-1.md with no item'
unset CHECK_PLAN_FIX_CHECK
fcrun "- 1.1 OK; $NF"
pass 'the land check with a missing line, no CHECK_PLAN_FIX_CHECK'

# The lead review path: a review-diff-1.md with the line `review: lead <commit>` needs the line `review: lead` in
# review-plan-1.md and a `review: lead` line of check-changed.sh origin/main at <commit>. The fixture repo holds the scripts on
# origin/main, a run tree on feat/lead, and a second tree on feat/other with an empty diff.
lrepo="$tmp/lead-repo" ltree="$tmp/lead-tree" lother="$tmp/lead-other" sdir="$(dirname "$script")"
mkdir -p "$lrepo/scripts" "$lrepo/Sources/A" "$lrepo/.scratchpads/runs"
cp "$sdir/check-plan.sh" "$sdir/check-changed.sh" "$sdir/swift-suites.sh" "$sdir/check-stamp.sh" "$lrepo/scripts/"
cp "$sdir/../Makefile" "$lrepo/"
seq 1 3 > "$lrepo/Sources/A/Base.swift"
# check-changed.sh exits 3 when its tree lacks a risk floor path.
for p in $("$sdir/check-changed.sh" --floor); do
  [[ $p == */ ]] && p="${p}A.swift"
  mkdir -p "$lrepo/$(dirname "$p")" && : > "$lrepo/$p"
done
git -C "$lrepo" init -q -b main && git -C "$lrepo" add . \
  && git -C "$lrepo" -c user.name=t -c user.email=t@t -c core.hooksPath=/dev/null -c commit.gpgsign=false commit -q -m one \
  && git -C "$lrepo" update-ref refs/remotes/origin/main HEAD \
  && git -C "$lrepo" worktree add -q -b feat/lead "$ltree" \
  && git -C "$lrepo" worktree add -q -b feat/other "$lother" || fail 'lead review fixture repo'
saved_script="$script" saved_run="$run"
script="$lrepo/scripts/check-plan.sh" run="$lrepo/.scratchpads/runs/2026-11-19-lead"
# lead_run <line of review-plan-1.md> <changed lines of the gate commit> [<branch of run.md>]
# The run tree gets one commit on origin/main, the gate commit, and the diff round file names it.
lc() { git -C "$ltree" -c user.name=t -c user.email=t@t -c core.hooksPath=/dev/null -c commit.gpgsign=false commit -q "$@"; }
lead_run() {
  good
  git -C "$ltree" reset -q --hard origin/main
  seq 1 "$2" > "$ltree/Sources/A/Change.swift"
  git -C "$ltree" add . && lc -m gate || fail 'lead review gate commit'
  gate="$(git -C "$ltree" rev-parse --short HEAD)"
  printf '# Run\n\n- Branch: %s\n' "${3:-feat/lead}" > "$run/run.md"
  printf 'review: lead %s\n\n## Act on\n\nNone.\n' "$gate" > "$run/review-diff-1.md"
  printf '%s\n\n## Act on\n\nNone.\n' "$1" > "$run/review-plan-1.md"
}
lead_run 'review: lead' 5
pass 'a lead diff round file, a lead plan round file, and a small diff'
mkdir -p "$ltree/docs"
seq 1 300 > "$ltree/docs/features.md"
git -C "$ltree" add . && lc -m phase7 || fail 'lead review phase 7 commit'
pass 'a features.md commit of 300 lines after the gate commit'
printf 'review: lead\n\n## Act on\n\nNone.\n' > "$run/review-diff-1.md"
refuse 'a lead diff round file with no gate commit' 'gate commit'
printf 'review: lead 0000000\n\n## Act on\n\nNone.\n' > "$run/review-diff-1.md"
refuse 'a lead diff round file with a commit that the run tree lacks' 'gate commit'
lead_run 'review: panel' 5
refuse 'a lead diff round file and a plan round file with no review: lead line' 'review-plan-1.md has none'
lead_run 'review: lead' 201
refuse 'a lead diff round file and a diff of 201 lines' 'panel (lines)'
out="$("$lother/scripts/check-plan.sh" "$run" 2>&1)"
code=$?
[[ $code -eq 1 && "$out" == *'panel (lines)'* ]] || fail "the 201-line run tree, called from a tree with an empty diff: exit $code: $out"
lead_run 'review: lead' 5 feat/none
refuse 'a run.md branch with no worktree' 'no worktree holds the branch'

# The grader values (counts_cutoff, 2026-12-04T17:00): a backticked rg grader of a criterion that has a count flag and
# a parenthesized text with "head <value>" right after it runs in the run tree (the lead fixture tree), and in the run
# folder when rg exits 2. Head mode refuses a count that misses the head value; span mode (phase 4) refuses a count
# outside base and head. gv <grader> <text after it> <foo lines of a.txt> [<foo lines of b.txt>]: a run with the
# criterion C1, its slice listing, and the two files in the tree.
GV_AT=2026-12-05T10:00
# foos <n> <word>: n lines of the word (seq counts down for 0 on this platform).
foos() { local i; for ((i = 0; i < $1; i++)); do echo "${2:-foo}"; done; }
gv() {
  rm -f "$ltree/a.txt" "$ltree/b.txt" "$ltree/c.txt"
  foos "$3" > "$ltree/a.txt"
  foos "${4:-0}" > "$ltree/b.txt"
  gcase "- C1: foo is counted. \`$1\` $2" "$GV_AT"
  glist S1 C1; gadd S1 "- Graders: \`$1\`"
  printf '# Run\n\n- Branch: feat/lead\n' > "$run/run.md"
}
# gspan: the same run with the plan gate closed, for the calls with CHECK_PLAN_AT_PHASE4=1.
gspan() { gv "$@"; ROW_AT=2026-12-05T10:05 row 3 'plan gate closed'; printf '## Act on\n\nNone.\n' > "$run/review-plan-1.md"; }
# gnote <name> <text>: exit 0 at the first phase 7 row, and a "check-plan: note:" line with the text.
gnote() {
  local out code
  out="$(CHECK_PLAN_AT_PHASE7=1 "$script" "$run" 2>&1)"
  code=$?
  [[ $code -eq 0 && "$out" == *'check-plan: note: '*"$2"* ]] || fail "$1: expected exit 0 and a note with '$2', got $code: $out"
}
G='rg -c foo a.txt'
gv "$G" '(base 3, head 3)' 4
CHECK_PLAN_AT_PHASE7=1 refuse 'head mode: a count of 4 against head 3' "criterion C1 has the grader \`$G\`, which counts 4, and its head value is 3; edit the value in analysis.md, then log a criterion change row that names C1"
CHECK_PLAN_AT_PHASE7=1 refuse 'the refusal gives the --from form of the row' "log-decision.sh $run --from <file>: line 1 6, line 2 criterion change C1: old ..., new ..."
ROW_AT=2026-12-05T11:00 row 7 'verify'
refuse 'the land check with a phase 7 row and no variable' 'and its head value is 3'
gv "$G" '(base 3, head 3)' 3
CHECK_PLAN_AT_PHASE7=1 pass 'head mode: a count of 3 against head 3'
ROW_AT=2026-12-05T11:00 row 7 'verify'
pass 'the land check, a count of 3 against head 3'
# The value edit: head 4 with a criterion change row passes, and with no row the gate-copy rule refuses it.
gv "$G" '(base 3, head 3)' 4
cp "$run/analysis.md" "$run/analysis-gate.md"; sed -i '' 's/head 3)/head 4)/' "$run/analysis.md"
ROW_AT=2026-12-05T10:30 row 4 'implement'
CHECK_PLAN_AT_PHASE7=1 refuse 'a value edit with no criterion change row' 'criterion C1 differs from analysis-gate.md and no criterion change row'
ROW_AT=2026-12-05T10:40 row 4 'criterion change C1: old head 3, new head 4'
CHECK_PLAN_AT_PHASE7=1 pass 'a value edit with its criterion change row'
# The value forms, and their near inputs.
gv "$G" '(base 1, head no match)' 0
CHECK_PLAN_AT_PHASE7=1 pass 'head no match, a count of 0'
gv "$G" '(base 1, head no match)' 1
CHECK_PLAN_AT_PHASE7=1 refuse 'head no match, a count of 1' 'which counts 1, and its head value is no match'
gv "$G" '(base 0, head 3)' 3
CHECK_PLAN_AT_PHASE7=1 pass 'head 3, a count of 3'
gv "$G" '(base 0, head 3)' 4
CHECK_PLAN_AT_PHASE7=1 refuse 'head 3, a count of 4' 'which counts 4, and its head value is 3'
gv "$G" '(base 1, head 2 or more)' 2
CHECK_PLAN_AT_PHASE7=1 pass 'head 2 or more, a count of 2'
gv "$G" '(base 1, head 2 or more)' 1
CHECK_PLAN_AT_PHASE7=1 refuse 'head 2 or more, a count of 1' 'which counts 1, and its head value is 2 or more'
G2='rg -c foo a.txt b.txt'
gv "$G2" '(base 0, head 3)' 1 2
CHECK_PLAN_AT_PHASE7=1 pass 'two files with 1 and 2 lines against head 3'
gv "$G2" '(base 0, head 2)' 1 2
CHECK_PLAN_AT_PHASE7=1 refuse 'two files with 1 and 2 lines against head 2' 'which counts 3, and its head value is 2'
# A grader that the rule does not read: no count flag, no parenthesis right after it, no head value.
gv 'rg foo a.txt' '(base 0, head 3)' 4
CHECK_PLAN_AT_PHASE7=1 pass 'a grader with no count flag'
gv "$G" 'prints 3.' 4
CHECK_PLAN_AT_PHASE7=1 pass 'a grader with no parenthesis after it'
gv "$G" 'prints 3 (head 3)' 4
CHECK_PLAN_AT_PHASE7=1 pass 'a parenthesis that does not follow the grader'
gv "$G" '(base 3)' 4
CHECK_PLAN_AT_PHASE7=1 pass 'a parenthesis with no head value'
gv "$G" '(ahead 3)' 4
CHECK_PLAN_AT_PHASE7=1 pass 'ahead 3 is no head value'
gv 'rg -Uc -e foo a.txt' '(base 0, head 3)' 4
CHECK_PLAN_AT_PHASE7=1 refuse 'a flag bundle with -e runs, and its count counts' 'which counts 4, and its head value is 3'
gv 'rg -c qzxq' '(base 0, head 3)' 0
foos 4 qzxq > "$ltree/c.txt"
CHECK_PLAN_AT_PHASE7=1 refuse 'a grader with no path reads the tree, not the stdin' 'which counts 4, and its head value is 3'
# The span mode of a phase 4 row, with the C12 line of upkeep-twentyfifth (analysis-gate.md).
cat > "$tmp/c12" <<'EOF'
- C12: the 0502 fix adds no longer limit, no retry, and no slow tier. Graders: `rg -c 'seq "\$\{2:-600\}"' .claude/skills/deliver/scripts/mutate.test.sh` (base 1, head 1) and `rg -c 'for _ in \$\(seq 300\)' .claude/skills/deliver/scripts/mutate.test.sh` (base 3, head 3). The command `git diff --quiet origin/main -- Makefile scripts/test-hooks.sh` exits 0 at the base and at the head.
EOF
cat > "$tmp/c12g" <<'EOF'
- Graders: `rg -c 'seq "\$\{2:-600\}"' .claude/skills/deliver/scripts/mutate.test.sh` `rg -c 'for _ in \$\(seq 300\)' .claude/skills/deliver/scripts/mutate.test.sh`
EOF
# c12run <number of seq 300 lines of mutate.test.sh>
c12run() {
  mkdir -p "$ltree/.claude/skills/deliver/scripts"
  { printf '%s\n' 'seq "${2:-600}"'; for _ in $(seq 1 "$1"); do printf '%s\n' 'for _ in $(seq 300); do :; done'; done; } > "$ltree/.claude/skills/deliver/scripts/mutate.test.sh"
  gcase "$(cat "$tmp/c12")" "$GV_AT"
  glist S1 C12; gadd S1 "$(cat "$tmp/c12g")"
  printf '# Run\n\n- Branch: feat/lead\n' > "$run/run.md"
  ROW_AT=2026-12-05T10:05 row 3 'plan gate closed'; printf '## Act on\n\nNone.\n' > "$run/review-plan-1.md"
}
c12run 4
CHECK_PLAN_AT_PHASE4=1 refuse 'span mode: the C12 line at a count of 4 against base 3, head 3' 'criterion C12 has the grader `rg -c '\''for _ in \$\(seq 300\)'\'' .claude/skills/deliver/scripts/mutate.test.sh`, which counts 4 and has left the span from base to head'
CHECK_PLAN_AT_PHASE4=1 refuse 'the span refusal gives the --from form of the row' "log-decision.sh $run --from <file>: line 1 4, line 2 criterion change C12: old ..., new ..."
CHECK_PLAN_AT_PHASE7=1 refuse 'head mode: the C12 line at a count of 4' 'and its head value is 3'
c12run 3
CHECK_PLAN_AT_PHASE4=1 pass 'span mode: the C12 line at a count of 3'
gspan "$G" '(base 0, head 2)' 1
CHECK_PLAN_AT_PHASE4=1 pass 'span mode: a count of 1 between base 0 and head 2'
gspan "$G" '(base 0, head 2)' 3
CHECK_PLAN_AT_PHASE4=1 refuse 'span mode: a count of 3 above base 0 and head 2' 'which counts 3 and has left the span from base to head'
gspan "$G" '(base 3, head no match)' 2
CHECK_PLAN_AT_PHASE4=1 pass 'span mode: a count of 2 between base 3 and head no match'
gspan "$G" '(base 3, head no match)' 4
CHECK_PLAN_AT_PHASE4=1 refuse 'span mode: a count of 4 above base 3 and head no match' 'which counts 4 and has left the span from base to head'
gspan "$G" '(base 2, head 3 or more)' 5
CHECK_PLAN_AT_PHASE4=1 pass 'span mode: a count of 5 against base 2, head 3 or more'
gspan "$G" '(base 2, head 3 or more)' 1
CHECK_PLAN_AT_PHASE4=1 refuse 'span mode: a count of 1 below base 2, head 3 or more' 'which counts 1 and has left the span from base to head'
gspan "$G" '(head 3)' 9
CHECK_PLAN_AT_PHASE4=1 pass 'span mode: a grader with no base value is not run'
# Scope and safety.
gv 'rg -c foo logs/x.log' '(base 0, head 3)' 0
mkdir "$run/logs"; seq 1 4 | sed 's/.*/foo/' > "$run/logs/x.log"
CHECK_PLAN_AT_PHASE7=1 refuse 'a count that only a log of the run folder holds' 'which counts 4, and its head value is 3'
seq 1 3 | sed 's/.*/foo/' > "$run/logs/x.log"
CHECK_PLAN_AT_PHASE7=1 pass 'a log of the run folder with 3 lines against head 3'
# A path that is gone counts as no match, so a deleted or renamed file cannot pass; a regex error is a note.
gv 'rg -c foo nothere.txt' '(base 3, head no match)' 4
CHECK_PLAN_AT_PHASE7=1 pass 'a grader on a missing file against head no match'
printf '# Run\n\n- Branch: feat/none\n' > "$run/run.md"
CHECK_PLAN_AT_PHASE7=1 refuse 'a grader with head no match and no worktree of the branch' "and no worktree holds the branch 'feat/none'"
gv 'rg -c foo nothere.txt' '(base 0, head 3)' 4
CHECK_PLAN_AT_PHASE7=1 refuse 'a grader on a missing file against head 3' 'which counts 0, and its head value is 3'
gv 'rg -c foo a.txt nothere.txt' '(base 0, head 4)' 4
CHECK_PLAN_AT_PHASE7=1 pass 'two paths with one gone: the other path counts 4 against head 4'
gv 'rg -c foo a.txt nothere.txt' '(base 0, head 3)' 4
CHECK_PLAN_AT_PHASE7=1 refuse 'two paths with one gone: the other path counts 4 against head 3' 'which counts 4, and its head value is 3'
gv "rg -c 'foo(' a.txt" '(base 0, head 3)' 4
gnote 'a pattern that is no regex' 'rg exits 2 in the run tree and in the run folder'
# A pipe after rg -c makes the value that of the piped command, so the grader gets a note and does not run.
gv 'rg -c foo a.txt | wc -l' '(base 0, head 1)' 4
gnote 'a grader with a pipe' 'a pipe follows rg, so its value is not the count of rg'
gv 'rg -c foo a.txt 2>/dev/null' '(base 0, head 3)' 4
CHECK_PLAN_AT_PHASE7=1 refuse 'a grader with a redirect and no pipe still runs' 'which counts 4, and its head value is 3'
gv "$G" '(base 3, head 3)' 4
pass 'the no-variable mode with no phase 7 row and a missed value'
GV_AT=2026-12-04T16:59 gv "$G" '(base 3, head 3)' 4
CHECK_PLAN_AT_PHASE7=1 pass 'a run whose first row is before counts_cutoff'
GV_AT=2026-12-04T17:00 gv "$G" '(base 3, head 3)' 4
CHECK_PLAN_AT_PHASE7=1 refuse 'a run whose first row is at counts_cutoff' 'and its head value is 3'
# No shell, and no program that rg runs: --pre and --hostname-bin, an absolute path, and a .. path are skipped.
PWN="$tmp/pwned"
rm -f "$PWN"
gv "rg -c 'foo\$(touch $PWN)' a.txt" '(base 0, head no match)' 4
CHECK_PLAN_AT_PHASE7=1 "$script" "$run" > /dev/null 2>&1
[[ ! -e "$PWN" ]] || fail 'a pattern with $(touch ...) ran a shell'
printf '#!/bin/sh\ntouch "%s/marker-pre"\ncat "$1"\n' "$tmp" > "$tmp/pre.sh"
printf '#!/bin/sh\ntouch "%s/marker-host"\necho h\n' "$tmp" > "$tmp/host.sh"
chmod +x "$tmp/pre.sh" "$tmp/host.sh"
rm -f "$tmp"/marker-*
(cd "$ltree" && rg --no-config -c --pre="$tmp/pre.sh" foo a.txt > /dev/null)
[[ -e "$tmp/marker-pre" ]] || fail 'control: rg with --pre makes no marker file'
rm -f "$tmp"/marker-*
gv "rg -c --pre=$tmp/pre.sh foo a.txt" '(base 0, head 3)' 4
gnote 'a grader with --pre' 'is not in the allow-list'
[[ ! -e "$tmp/marker-pre" ]] || fail 'a grader with --pre ran the program'
gv "rg -c --hostname-bin=$tmp/host.sh foo a.txt" '(base 0, head 3)' 4
gnote 'a grader with --hostname-bin' 'is not in the allow-list'
[[ ! -e "$tmp/marker-host" ]] || fail 'a grader with --hostname-bin ran the program'
gv 'rg -c foo /etc/hosts' '(base 0, head 3)' 4
gnote 'an absolute path' 'leaves the run tree and the run folder'
gv 'rg -c foo ../a.txt' '(base 0, head 3)' 4
gnote 'a .. path' 'leaves the run tree and the run folder'
# A run with several landings: the present landing is the table row whose Branch is the last `- Branch:` line of
# run.md, and a control, a revert, or a grader of slices that only later rows name is not needed yet.
# ldrun <branch> <table rows, or empty for no table>: S1 and S2 each defer a control, S2 also a revert, and each
# holds one grader of C1 (S1: foo, 3 lines in the tree; S2: bar, no line in the tree and head 2).
FOO='rg -c foo a.txt' BAR='rg -c bar a.txt'
ldrun() {
  rm -f "$ltree/b.txt"; foos 3 > "$ltree/a.txt"
  gcase "- C1: \`$FOO\` (base 0, head 3) and \`$BAR\` (base 0, head 2)" 2026-12-17T10:00
  glist S1 C1; gadd S1 "- Graders: \`$FOO\`"; glist S2 C1; gadd S2 "- Graders: \`$BAR\`"
  printf '# Run\n\n- Branch: feat/first\n- Branch: %s\n' "$1" > "$run/run.md"
  [[ -z "$2" ]] || LD="$2" awk '{ print } /^## Slices/ { print "\n| Landing | Branch | Lands | Slices |\n|---|---|---|---|\n" ENVIRON["LD"] }' "$run/plan.md" > "$run/plan.new"
  [[ -z "$2" ]] || mv "$run/plan.new" "$run/plan.md"
  printf '## Act on\n\n1. (warning, x) A fix.\n   Invariant: i. Siblings: s.\n2. (warning, x, demonstrated) B fix.\n   Invariant: i. Siblings: s.\n\n## Fix check\n\n- 1.1 OK; %s control: logs/c1.log after S1\n- 1.2 OK; %s revert: logs/r2.log after S2. control: logs/c2.log after S2\n' "$NF" "$NF" > "$run/review-plan-1.md"
  mkdir "$run/logs"; : > "$run/logs/c1.log"
}
ONE_L='| L1 | `feat/lead`, from origin/main | none | S1 |' TWO_L=$'\n''| L2 | feat/next | F9 | S2 to S3 |'
export CHECK_PLAN_AT_PHASE7=1
ldrun feat/lead "$ONE_L$TWO_L"
pass 'landing 1: the control, the revert, and the grader of a slice of landing 2'
rm "$run/logs/c1.log"
refuse_only 'landing 1: its own control is missing' 'logs/c1.log' 'logs/c2.log'
ldrun feat/lead "$ONE_L$TWO_L"; echo foo >> "$ltree/a.txt"
refuse_only 'landing 1: its own grader misses the head value' "\`$FOO\`, which counts 4" "$BAR"
unset CHECK_PLAN_AT_PHASE7
ldrun feat/lead "$ONE_L$TWO_L"; ROW_AT=2026-12-17T11:00 row 7 'verify'
pass 'the land check of landing 1: the grader of landing 2'
export CHECK_PLAN_AT_PHASE7=1
# Each table where S2 is needed. In the first one, feat/lead is landing 2 and S2 is a slice of landing 1.
for case in "landing 2|${TWO_L#?}"$'\n'"$ONE_L" "a table with one row|$ONE_L" 'no table|' "a branch that no row names|${ONE_L/lead/other}$TWO_L" \
  "a slice that no row names|$ONE_L"$'\n''| L2 | feat/next | F9 | S3 |' "a slice of both rows|${ONE_L/S1/S1, S2}$TWO_L"; do
  ldrun feat/lead "${case#*|}"
  refuse "${case%%|*}: the control of S2 is needed" 'defers its control to logs/c2.log'
  refuse "${case%%|*}: the revert of S2 is needed" 'defers its revert to logs/r2.log'
  refuse "${case%%|*}: the grader of S2 is needed" "\`$BAR\`, which counts 0"
done
unset CHECK_PLAN_AT_PHASE7

script="$saved_script" run="$saved_run"

# An Agents group, one slice too, whose slices cost more than half the commit hand-off (COMMIT_MIN x 30 s
# of .claude/hooks/agent-clock.sh) is refused. The cost of a slice is 2 x the seconds of each .test.sh path of
# its Check path list (the newest sibling logs/hooks-pass.log), plus 2 x S for a Sources/ or Tests/ path, plus V
# for a Sources/DirigibleApp/ path. S and V are the p90 hold seconds of the build holds log of the last 7 days
# (CHECK_PLAN_HOLDS_LOG): S of the make test-filter lines, V of the make app and scripts/verify-copy.sh lines.
# A line "- Locked: <run>/<slice>-locked.sh (red, green)" in the slice sets the 2 x terms to 0. The rule runs
# only for a run that started at or after cost_cutoff, and before the first phase 4 row. The names are built
# in two parts, because a test that holds the whole basename of a hook test is a hook test of that path
# (scripts/check-changed.sh).
agents_dir="$tmp/agents" agents_js=.claude/workflows/review-panel'.js'
agents_t1=.claude/workflows/review-panel'.test.sh' agents_t2=scripts/flake-stats'.test.sh' agents_t3=scripts/provider-limit'.test.sh'
agents_probe=scripts/probe'.test.sh' agents_hid=scripts/hid'.test.sh' agents_guard=.claude/hooks/git-guardrails'.test.sh'
agents_now="$(date +%FT%R)"
agents_holds="$tmp/agents-holds.log"
export CHECK_PLAN_HOLDS_LOG="$agents_holds"
# agents_log <folder> <lines>: the hooks pass log of the sibling run folder <folder>.
agents_log() { mkdir -p "$agents_dir/$1/logs"; printf '%s\n' "$2" > "$agents_dir/$1/logs/hooks-pass.log"; }
# holds_lines <command> <seconds> <count> <age as a date -v word>: <count> hold lines of one command that
# started <age> ago, with the four columns of dirigible-build-holds.log.
holds_lines() {
  local ts i
  ts="$(date -v"$4" +%FT%T)"
  for ((i = 0; i < $3; i++)); do printf '%s\t%s\t%s\t/tree\n' "$ts" "$2" "$1"; done
}
# hold_s <seconds> and hold_v <seconds>: three lines of the make test-filter kind and of the make app kind.
hold_s() { holds_lines 'make test-filter FILTER=aTest' "$1" 3 -1d; }
hold_v() { holds_lines 'make app' "$1" 3 -1d; }
# agents_run <Agents line> <seconds of S1> <seconds of S2> <seconds of S3> [<lines of the holds log>]
agents_run() {
  rm -rf "$agents_dir"; mkdir -p "$agents_dir"
  run="$agents_dir/run"
  good
  {
    printf '# Plan: x\n\n%s\n\n## Slices\n' "$1"
    printf "\n### S1 one\n\n- Check: \`scripts/check-changed.sh --paths <<<\$'$agents_t1'\`\n"
    printf "\n### S2 two\n\n- Check: \`scripts/check-changed.sh --paths <<<\$'$agents_t2'\`\n"
    printf "\n### S3 three\n\n- Check: \`scripts/check-changed.sh --paths <<<\$'$agents_t3'\`\n"
  } > "$run/plan.md"
  printf '%s\t2\tplan written\twhy\tevidence\tdone\n' "$agents_now" > "$run/decisions.tsv"
  agents_log past "test-hooks: $agents_t1 passed in $2 s"$'\n'"test-hooks: $agents_t2 passed in $3 s"$'\n'"test-hooks: $agents_t3 passed in $4 s"
  if [[ -n "${5:-}" ]]; then printf '%s\n' "$5" > "$agents_holds"; else rm -f "$agents_holds"; fi
}
# agents_paths <slice> <paths joined by \n>: the Check path list of the slice.
agents_paths() {
  PATHS="$2" awk -v h="### $1 " 'index($0, h) == 1 { s = 1 } s && /^- Check:/ { print "- Check: `scripts/check-changed.sh --paths <<<$\047" ENVIRON["PATHS"] "\047`"; s = 0; next } { print }' "$run/plan.md" > "$run/plan.new" && mv "$run/plan.new" "$run/plan.md"
}
over='over 30 min, half the commit hand-off of .claude/hooks/agent-clock.sh: split the group, or hand its red and green runs to the lead with the line - Locked: <run>/<slice>-locked.sh (red, green)'
agents_run 'Agents: A = S1, S2 (one agent).' 450 450 1
pass 'an Agents group of two slices at exactly half the commit hand-off'
agents_run 'Agents: A = S1, S2 (one agent).' 450 451 1
refuse 'an Agents group of two slices 2 s over half the commit hand-off' "Agents group A (S1, S2) runs 31 min (S1 900 s, S2 902 s), $over"
agents_run 'Agents: A = S1; B = S2.' 3601 1 1
refuse 'a one-slice Agents group over half the commit hand-off' "Agents group A (S1) runs 121 min (S1 7202 s), $over"
agents_run 'Agents: A = S1.' 901 1 1
refuse 'a one-slice group whose test file has 901 s' "Agents group A (S1) runs 31 min (S1 1802 s), $over"
agents_run 'Agents: A = S1.' 900 1 1
pass 'a one-slice group whose test file has 900 s'
agents_run 'Agents: A = S1.' 1 450 450
agents_paths S1 "$agents_t2\\n$agents_t3"
pass 'two test paths of one slice at exactly half the commit hand-off'
agents_run 'Agents: A = S1.' 1 450 451
agents_paths S1 "$agents_t2\\n$agents_t3"
refuse 'two test paths of one slice add their seconds' "Agents group A (S1) runs 31 min (S1 1802 s), $over"
agents_run 'Agents: A = S1.' 1 450 450
agents_paths S1 "$agents_t2\\n$agents_t3\\n$agents_t2"
pass 'a repeated test path of one slice counts once'

# The newest log by mtime that has a "passed in" line for the test gives its seconds.
agents_run 'Agents: A = S1, S2.' 450 451 1
agents_log recent "test-hooks: $agents_t1 passed in 1 s"$'\n'"test-hooks: $agents_t2 passed in 1 s"
touch -t 202001010000 "$agents_dir/past/logs/hooks-pass.log"
pass 'a newer log with fewer seconds than an older log'
agents_log recent "test-hooks: $agents_t1 passed in 450 s"$'\n'"test-hooks: $agents_t2 passed in 451 s"
agents_log past "test-hooks: $agents_t1 passed in 1 s"$'\n'"test-hooks: $agents_t2 passed in 1 s"
touch -t 202001010000 "$agents_dir/past/logs/hooks-pass.log"
refuse 'a newer log with more seconds than an older log' 'Agents group A (S1, S2) runs 31 min'
agents_log recent "test-hooks: reuse $agents_t1"$'\n'"test-hooks: reuse $agents_t2"
agents_log past "test-hooks: $agents_t1 passed in 450 s"$'\n'"test-hooks: $agents_t2 passed in 451 s"
touch -t 202001010000 "$agents_dir/past/logs/hooks-pass.log"
refuse 'a newer log with a reuse line only falls through to an older log' 'Agents group A (S1, S2) runs 31 min'
agents_run 'Agents: A = S1, S2.' 1 1 1
agents_log past "test-hooks: $agents_t2 passed in 1 s"
out="$("$script" "$run" 2>&1)"
code=$?
[[ $code -eq 0 && "$out" == *"no hook time for $agents_t1"* ]] || fail "a test with no passed line: exit $code, want 0 and the note no hook time for $agents_t1: $out"
agents_run 'Agents: A = S1, S2.' 450 451 1
rm -rf "$agents_dir/past"
pass 'a run with no sibling hooks pass log'
agents_run 'Agents: A = S1, S2.' 1 1 1
rm -rf "$agents_dir/past"
agents_log 'past run' "test-hooks: $agents_t1 passed in 450 s"$'\n'"test-hooks: $agents_t2 passed in 451 s"
refuse 'a sibling run folder with a space in its name' 'Agents group A (S1, S2) runs 31 min'
agents_run 'Agents: A = S1, S2.' 1 1 1
mkdir -p "$run/logs"
printf 'test-hooks: %s passed in 3600 s\n' "$agents_t1" > "$run/logs/hooks-pass.log"
pass 'the hooks pass log of the checked run folder is no sibling log'

# C1 (c): a slice with no .test.sh path in its Check path list costs 0 s, though the HOOK_TESTS word of
# scripts/check-changed.sh for its path names a hook test with seconds in the log. The path is built in two
# parts, because a test that holds the whole basename is a hook test of that path.
agents_run 'Agents: A = S1, S2.' 1 1 1
agents_paths S1 "$agents_js"
agents_log past "test-hooks: $agents_t1 passed in 3601 s"$'\n'"test-hooks: $agents_t2 passed in 1 s"
pass 'a Check path with no .test.sh path costs 0 s, though its HOOK_TESTS word names a test of 3601 s'
agents_run 'Agents: A = S1, S2.' 1 1 1
no_test_path=scripts/release-notes
agents_paths S1 "$no_test_path.sh"
agents_log past "test-hooks: $agents_probe passed in 1800 s"$'\n'"test-hooks: $agents_hid passed in 1801 s"
pass 'a Check path of no hook test of its own no longer sums the whole HOOK_TESTS list'

# C1 (d): a Sources/ or Tests/ path adds 2 x S once, S being the p90 of the make test-filter holds.
agents_src=Sources/DirigibleCore/Nothing'.swift' agents_tst=Tests/DirigibleTests/NothingTests'.swift'
agents_run 'Agents: A = S1.' 1 1 1 "$(hold_s 900)"
agents_paths S1 "$agents_src"
pass 'a Sources/ path with a make test-filter p90 of 900 s'
agents_run 'Agents: A = S1.' 1 1 1 "$(hold_s 901)"
agents_paths S1 "$agents_src"
refuse 'a Sources/ path with a make test-filter p90 of 901 s' "Agents group A (S1) runs 31 min (S1 1802 s), $over"
agents_paths S1 "$agents_tst"
refuse 'a Tests/ path with a make test-filter p90 of 901 s' 'Agents group A (S1) runs 31 min (S1 1802 s)'
agents_paths S1 "$agents_src\\n$agents_tst"
refuse 'a Sources/ and a Tests/ path with a p90 of 901 s add 2 x S once' 'Agents group A (S1) runs 31 min (S1 1802 s)'
agents_run 'Agents: A = S1.' 1 1 1 "$(hold_s 900)"
agents_paths S1 "$agents_src\\n$agents_tst"
pass 'a Sources/ and a Tests/ path with a p90 of 900 s add 2 x S once'
agents_run 'Agents: A = S1.' 1 1 1 "$(holds_lines 'make test-filter FILTER=aTest' 450 9 -1d; holds_lines 'make test-filter FILTER=aTest' 9999 1 -1d)"
agents_paths S1 "$agents_src"
pass 'a Sources/ path: nine holds of 450 s and one of 9999 s have the p90 450 s (the 9th of 10)'
agents_run 'Agents: A = S1.' 1 1 1 "$(holds_lines 'make test-filter FILTER=aTest' 1 1 -1d; holds_lines 'make test-filter FILTER=aTest' 901 9 -1d)"
agents_paths S1 "$agents_src"
refuse 'a Sources/ path: one hold of 1 s and nine of 901 s have the p90 901 s' 'Agents group A (S1) runs 31 min (S1 1802 s)'
agents_run 'Agents: A = S1.' 1 1 1 "$(hold_s 450; holds_lines 'swift test --no-parallel --filter aTest' 9999 5 -1d)"
agents_paths S1 "$agents_src"
pass 'a Sources/ path: holds of another command are no make test-filter holds'

# C1 (e): a Sources/DirigibleApp/ path adds V, the p90 of the make app and scripts/verify-copy.sh holds,
# to 2 x S. DirigibleApp is also under Sources/.
agents_app=Sources/DirigibleApp/Nothing'.swift'
agents_run 'Agents: A = S1.' 1 1 1 "$(hold_s 450; hold_v 901)"
agents_paths S1 "$agents_app"
refuse 'a Sources/DirigibleApp/ path with S 450 s and V 901 s' "Agents group A (S1) runs 31 min (S1 1801 s), $over"
agents_run 'Agents: A = S1.' 1 1 1 "$(hold_s 450; hold_v 900)"
agents_paths S1 "$agents_app"
pass 'a Sources/DirigibleApp/ path with S 450 s and V 900 s'
agents_run 'Agents: A = S1.' 1 1 1 "$(hold_s 450; hold_v 901)"
agents_paths S1 "$agents_src"
pass 'a Sources/ path outside DirigibleApp adds no V'
agents_run 'Agents: A = S1.' 1 1 1 "$(hold_s 450; holds_lines 'make app' 100 5 -1d; holds_lines 'scripts/verify-copy.sh start /x/Show.dirigible' 901 5 -1d)"
agents_paths S1 "$agents_app"
refuse 'a Sources/DirigibleApp/ path: the p90 of the make app and verify-copy holds together is 901 s' 'Agents group A (S1) runs 31 min (S1 1801 s)'

# C1 (f): only the structured Locked line zeroes the red and green terms. A name in prose does not.
agents_run 'Agents: A = S1.' 3601 1 1
gadd S1 '- Locked: <run>/s1-locked.sh (red, green)'
pass 'a Locked line with a test of 3601 s'
agents_run 'Agents: A = S1.' 3601 1 1
gadd S1 '- Notes: the red and green runs go in s1-locked.sh.'
refuse 'a slice whose prose names s1-locked.sh keeps its cost' "Agents group A (S1) runs 121 min (S1 7202 s), $over"
agents_run 'Agents: A = S1.' 3601 1 1
gadd S1 '- Locked: lead'
refuse 'a Locked line with no -locked.sh file keeps its cost' 'Agents group A (S1) runs 121 min (S1 7202 s)'
agents_run 'Agents: A = S1.' 3601 1 1
gadd S1 '- Locked: <run>/s1-locked.sh'
refuse 'a Locked line with no (red, green) keeps its cost' 'Agents group A (S1) runs 121 min (S1 7202 s)'
agents_run 'Agents: A = S1, S2.' 3601 1 1
gadd S2 '- Locked: <run>/s2-locked.sh (red, green)'
refuse 'the Locked line of S2 does not zero S1' 'Agents group A (S1, S2) runs 121 min (S1 7202 s, S2 0 s)'
agents_run 'Agents: A = S1.' 3601 1 1 "$(hold_s 3601; hold_v 900)"
agents_paths S1 "$agents_t1\\n$agents_app"
gadd S1 '- Locked: <run>/s1-locked.sh (red, green)'
pass 'a Locked line zeroes the 2 x S term of a Sources/DirigibleApp/ path too, and keeps V at 900 s'
agents_run 'Agents: A = S1.' 3601 1 1 "$(hold_s 3601; hold_v 1801)"
agents_paths S1 "$agents_t1\\n$agents_app"
gadd S1 '- Locked: <run>/s1-locked.sh (red, green)'
refuse 'a Locked line keeps V' 'Agents group A (S1) runs 31 min (S1 1801 s)'

# C1 (f2): replay of run 2026-12-14-upkeep-lock-detach S2, whose Check line named git-guardrails.test.sh
# (1606 s in the hooks pass log). The old rule passed the group of one slice.
agents_run 'Agents: A = S1.' 1 1 1
agents_paths S1 "$agents_guard"
agents_log past "test-hooks: $agents_guard passed in 1606 s"
refuse 'a one-slice group of git-guardrails.test.sh at 1606 s' "Agents group A (S1) runs 54 min (S1 3212 s), $over"
gadd S1 '- Locked: <run>/s1-locked.sh (red, green)'
pass 'the same slice with a Locked line'

# C1 (g): a hold line older than 7 days is no hold of the window, and no holds log is a note and no failure.
agents_run 'Agents: A = S1.' 1 1 1 "$(hold_s 450; holds_lines 'make test-filter FILTER=aTest' 9999 5 -8d)"
agents_paths S1 "$agents_src"
pass 'a Sources/ path: a make test-filter hold of 8 days ago is not read'
agents_run 'Agents: A = S1.' 1 1 1 "$(holds_lines 'make test-filter FILTER=aTest' 9999 5 -8d)"
agents_paths S1 "$agents_src"
out="$("$script" "$run" 2>&1)"
code=$?
[[ $code -eq 0 && "$out" == *'no hold time for make test-filter'* ]] || fail "a Sources/ path with holds older than 7 days only: exit $code, want 0 and the note no hold time for make test-filter: $out"
agents_run 'Agents: A = S1.' 1 1 1
agents_paths S1 "$agents_app"
out="$("$script" "$run" 2>&1)"
code=$?
[[ $code -eq 0 && "$out" == *'no hold time for make test-filter'* && "$out" == *'no hold time for make app'* ]] || fail "a Sources/DirigibleApp/ path with no holds log: exit $code, want 0 and a note for each kind: $out"

# The groups of the Agents line.
agents_run 'Agents: A = S1; B = S2.' 450 450 1
pass 'two groups of one slice each'
form='write each group as <name> = <slice IDs>'
agents_run 'Agents: one group, S1, S2.' 1 1 1
refuse 'two slice IDs with no group name' "the Agents line names slice IDs (S1 S2) but no group: $form"
agents_run 'Agents: Group A: S1 to S2. Group B: S3.' 1 1 1
refuse 'a prose line with two groups and no name' "the Agents line names slice IDs (S1 S2 S3) but no group: $form"
agents_run 'Agents: S1.' 1 1 1
pass 'an Agents line with one slice ID and no group'
agents_run 'Agents: one agent for each slice.' 3601 3601 3601
pass 'an Agents line that says one agent for each slice'
agents_run 'Agents: B = S3 (after S1).' 3601 1 450
pass 'a group that ends at its first parenthesis'
agents_run 'Agents: A = S1, S2 (S3 starts after it).' 450 450 3601
pass 'a group with a parenthesis that names another slice'
agents_run 'Agents: B = S1 to S2.' 450 451 1
refuse 'a range of two slices' 'Agents group B (S1, S2) runs 31 min'
agents_run 'Agents: A = S1, S3.' 400 3601 400
pass 'a group of S1 and S3 with S2 outside it'
agents_run 'Agents: B = S1 to S3.' 400 400 400
refuse 'a range that holds the slice between its ends' 'Agents group B (S1, S2, S3) runs 40 min'
agents_run 'Agents: A = S1, S2. B = S3.' 450 451 1
out="$("$script" "$run" 2>&1)"
[[ "$out" == *'Agents group A (S1, S2)'* && "$out" != *'Agents group B'* ]] || fail "a group that ends at a period: $out"
agents_run 'Agents: A = S1 B = S2, S3' 1 450 451
out="$("$script" "$run" 2>&1)"
[[ "$out" == *'Agents group B (S2, S3)'* && "$out" != *'Agents group A'* ]] || fail "a group that ends at the next name: $out"
agents_run 'Agents: one.' 3601 3601 3601
pass 'an Agents line that names no slice'

# A run that started before cost_cutoff, or that has a phase 4 row, gets no Agents minutes check.
agents_run 'Agents: A = S1, S2.' 450 451 1
refuse 'the over-limit group of the cutoff cases' 'Agents group A'
printf '%s\t4\tstart\twhy\tevidence\tdone\n' "$agents_now" >> "$run/decisions.tsv"
pass 'an over-limit group with a phase 4 row'
printf '2026-12-03T10:00\t2\tplan written\twhy\tevidence\tdone\n' > "$run/decisions.tsv"
pass 'an over-limit group in a run that started on 2026-12-03'
printf '2026-12-20T00:00\t2\tplan written\twhy\tevidence\tdone\n' > "$run/decisions.tsv"
pass 'an over-limit group in a run that started before cost_cutoff'
run="$saved_run"

# C2: a code gate round file with a fix item (a numbered Act on item, or a "- Fold <r>.<k>" line under Consider)
# has a Fixers line, and each group of it costs no more than an Agents group (unit_cost). A line of the
# ## Fix check section is no fix item. The rule runs from fixers_cutoff, with no phase 7 row, and stops at the
# first gate-fix row after the verdict row of the round. The run folder is the one of agents_run: the seconds of
# the test paths are the arguments of fx_run, and the holds are S 539 s and V 658 s in the replay.
fover='over 30 min, half the commit hand-off of .claude/hooks/agent-clock.sh: split the group, or hand its red and green runs to the lead with the field Locked: <run>/<id>-locked.sh (red, green)'
fx_chk() { printf "   Check: \`scripts/check-changed.sh --paths <<<\$'%s'\`\n" "$1"; }
# fx_act <k> <paths joined by \n, or -> [<extra field line>]: Act on item k of round 1. fx_fold <k> ...: Fold 1.k.
fx_act() {
  printf '%s. (warning, x) A finding.\n   Fix: x.\n   Invariant: each x holds.\n   Siblings: none, grepped x.\n   Criteria: none.\n' "$1"
  [[ "$2" == - ]] || fx_chk "$2"
  [[ -z "${3:-}" ]] || printf '   %s\n' "$3"
}
fx_fold() {
  printf -- '- Fold 1.%s (nit, no behavior change) A fold.\n' "$1"
  [[ "$2" == - ]] || fx_chk "$2"
  [[ -z "${3:-}" ]] || printf '  %s\n' "$3"
}
# fx_run <seconds of t1> <of t2> <of t3> [<holds log lines>]: the run folder of agents_run, with no group in its Agents line.
fx_run() { agents_run 'Agents: one.' "$@"; }
# fx_diff <Act on items> <Consider lines> <Fixers line>: review-diff-1.md, with a Fix check that repeats two IDs.
fx_diff() {
  {
    printf '# Code gate round 1: x\n\n'
    [[ -z "$3" ]] || printf '%s\n\n' "$3"
    printf '## Act on\n\n%s\n\n## Consider\n\n%s\n\n## Fix check\n\n- 1.1 holds.\n- Fold 1.1 holds.\n' "${1:-None.}" "${2:-- none}"
  } > "$run/review-diff-1.md"
}
# fx_row <phase> <decision>: a row of decisions.tsv at ROW_AT, else at the start of the run.
fx_row() { printf '%s\t%s\t%s\twhy\tevidence\tdone\n' "${ROW_AT:-$agents_now}" "$1" "$2" >> "$run/decisions.tsv"; }
fx_acts() { printf '%s\n\n%s' "$(fx_act 1 "$agents_t1")" "$(fx_act 2 "$agents_t2")"; }

# C2 (a): a fix item and no Fixers line.
fx_run 1 1 1
fx_diff "$(fx_act 1 "$agents_t1")" '' 'Fixers: A = 1.1.'
pass 'a Fixers line that names its one Act on item'
fx_diff "$(fx_act 1 "$agents_t1")" '' ''
refuse 'a fix item and no Fixers line' 'review-diff-1.md has a fix item and no Fixers line'
fx_diff "$(fx_act 1 "$agents_t1")" "$(fx_fold 1 "$agents_t2")" ''
refuse 'an Act on item, a Fold item, and no Fixers line' 'review-diff-1.md has a fix item and no Fixers line'
fx_diff '' '' ''
pass 'a round file with no fix item and no Fixers line'
fx_diff '' '- A nit that nobody takes.' ''
pass 'a Consider line that starts no Fold ID is no fix item'

# C2 (b), (c), (d): the IDs of the Fixers line and the fix items of the file.
fx_diff "$(fx_acts)" '' 'Fixers: A = 1.1.'
refuse 'a fix item in no group' 'review-diff-1.md: fix item 1.2 is in no Fixers group'
fx_diff "$(fx_acts)" '' 'Fixers: A = 1.1; B = 1.2.'
pass 'two groups that hold one fix item each'
fx_diff "$(fx_acts)" '' 'Fixers: A = 1.1, 1.2; B = 1.1.'
refuse 'a fix item in two groups' 'review-diff-1.md: fix item 1.1 is in two Fixers groups (A, B)'
fx_diff "$(fx_acts)" '' 'Fixers: A = 1.1, 1.2, 1.1.'
pass 'an ID twice in one group'
fx_diff "$(fx_acts)" '' 'Fixers: A = 1.1, 1.2, 1.9.'
refuse 'an ID that is no fix item' 'review-diff-1.md: the Fixers line names 1.9, which is no fix item'
fx_diff "$(fx_acts)" '' 'Fixers: A = 1.1, 1.2, Fold 1.1.'
refuse 'a Fold ID that only the Fix check section names' 'review-diff-1.md: the Fixers line names Fold 1.1, which is no fix item'
fx_diff "$(fx_acts)" "$(fx_fold 1 "$agents_t3")" 'Fixers: A = 1.1, 1.2; B = Fold 1.1.'
pass 'a Fold item in a group of its own'
fx_diff "$(fx_acts)" "$(fx_fold 1 "$agents_t3")" 'Fixers: A = 1.1, 1.2.'
refuse 'a Fold item in no group' 'review-diff-1.md: fix item Fold 1.1 is in no Fixers group'
fx_diff "$(fx_acts)" '' 'Fixers: 1.1, 1.2.'
refuse 'a Fixers line with no group name' 'review-diff-1.md: fix item 1.1 is in no Fixers group'
fx_diff "$(fx_act 1 "$agents_t1")" '' 'Fixers: A = 1.1.'
pass 'a ## Fix check section that repeats - 1.1 holds. and - Fold 1.1 holds. has no fix item of its own'

# C2 (e): a listed item has a Check line with a $'...' path list.
fx_diff "$(fx_act 1 -)" '' 'Fixers: A = 1.1.'
refuse 'an Act on item with no Check line' 'review-diff-1.md: fix item 1.1 has no Check: line with a path list'
fx_diff "$(fx_act 1 - 'Check: `targets: check-fast`')" '' 'Fixers: A = 1.1.'
refuse 'an Act on item with a Check line with no path list' 'review-diff-1.md: fix item 1.1 has no Check: line with a path list'
fx_diff '' "$(fx_fold 1 -)" 'Fixers: A = Fold 1.1.'
refuse 'a Fold item with no Check line' 'review-diff-1.md: fix item Fold 1.1 has no Check: line with a path list'
fx_diff "$(fx_act 1 "$agents_t1")" "$(fx_fold 1 "$agents_t2")" 'Fixers: A = 1.1, Fold 1.1.'
pass 'an Act on item and a Fold item in one group'

# C2 (f): the cost of a group is that of the Agents groups: 2 x the test seconds, 2 x S, and V.
fx_run 450 450 450
fx_diff "$(fx_acts)" '' 'Fixers: A = 1.1, 1.2.'
pass 'a Fixers group at exactly half the commit hand-off'
fx_run 450 451 450
fx_diff "$(fx_acts)" '' 'Fixers: A = 1.1, 1.2.'
refuse 'a Fixers group 2 s over half the commit hand-off' "review-diff-1.md: Fixers group A (1.1, 1.2) runs 31 min (1.1 900 s, 1.2 902 s), $fover"
fx_diff "$(fx_acts)" '' 'Fixers: A = 1.1; B = 1.2.'
pass 'the same two items in two groups'
fx_run 450 450 451
fx_diff "$(fx_act 1 "$agents_t1")" "$(fx_fold 1 "$agents_t3")" 'Fixers: A = 1.1, Fold 1.1.'
refuse 'an Act on item and a Fold item over half the commit hand-off' "review-diff-1.md: Fixers group A (1.1, Fold 1.1) runs 31 min (1.1 900 s, Fold 1.1 902 s), $fover"
fx_run 1 1 1 "$(hold_s 539; hold_v 658)"
fx_diff "$(fx_act 1 Sources/DirigibleApp/Nothing'.swift')" '' 'Fixers: A = 1.1.'
pass 'a group of one Sources/DirigibleApp/ item (2 x 539 + 658 = 1736 s)'
fx_diff "$(fx_act 1 Sources/DirigibleApp/Nothing'.swift')"$'\n\n'"$(fx_act 2 Sources/DirigibleApp/Other'.swift')" '' 'Fixers: A = 1.1, 1.2.'
refuse 'a group of two Sources/DirigibleApp/ items' "review-diff-1.md: Fixers group A (1.1, 1.2) runs 58 min (1.1 1736 s, 1.2 1736 s), $fover"
fx_run 3601 3601 1
fx_diff "$(fx_act 1 "$agents_t1" 'Locked: <run>/1-1-locked.sh (red, green)')" '' 'Fixers: A = 1.1.'
pass 'an Act on item with a Locked field and a test of 3601 s'
fx_diff '' "$(fx_fold 1 "$agents_t1" 'Locked: <run>/Fold-1-1-locked.sh (red, green)')" 'Fixers: A = Fold 1.1.'
pass 'a Fold item with a Locked field and a test of 3601 s'
fx_diff "$(fx_act 1 "$agents_t1" 'Locked: lead')" '' 'Fixers: A = 1.1.'
refuse 'a Locked field that names no -locked.sh file keeps the cost' "review-diff-1.md: Fixers group A (1.1) runs 121 min (1.1 7202 s), $fover"
fx_diff "$(fx_act 1 "$agents_t1" 'Fix: the lead runs 1-1-locked.sh.')" '' 'Fixers: A = 1.1.'
refuse 'a name of a -locked.sh file in prose keeps the cost' 'review-diff-1.md: Fixers group A (1.1) runs 121 min (1.1 7202 s)'
fx_diff "$(fx_act 1 "$agents_t1" 'Locked: <run>/1-1-locked.sh (red, green)')"$'\n\n'"$(fx_act 2 "$agents_t2")" '' 'Fixers: A = 1.1, 1.2.'
refuse 'the Locked field of item 1.1 does not zero item 1.2' 'review-diff-1.md: Fixers group A (1.1, 1.2) runs 121 min (1.1 0 s, 1.2 7202 s)'

# C2 (g): replay of the code gate fixer of run 2026-12-20-track-gate: one group of its two Act on items and five
# Fold items, each with the paths of its fix commit (45b4858c9, 3a6951985, 7a63b8a77, 2bcdc878c, f4ef12808), and
# the 7-day holds p90 of the plan time (S 539 s, V 658 s).
fx_popover='Sources/DirigibleApp/Timeline/TrackFXPopover.swift\nTests/DirigibleTests/TrackFXPopoverTests+Height.swift'
fx_bench='Tests/DirigibleAudioTests/ListenPushBenchmark.swift'
fx_range='Sources/DirigibleAudio/DSP/CompressorDetector+Design.swift\nTests/DirigibleAudioTests/CompressorDetectorTests+Gate.swift'
# Built from parts: a hook test that names the table file is a hook test of each strings path (check-changed.sh).
fx_loc='Localizable.str''ings'
fx_strings="Support/Resources/de.lproj/$fx_loc\nSupport/Resources/en.lproj/$fx_loc\nSupport/Resources/es.lproj/$fx_loc\nSupport/Resources/fr.lproj/$fx_loc\nSupport/Resources/it.lproj/$fx_loc\nSupport/Resources/nl.lproj/$fx_loc\nSupport/Resources/pt-PT.lproj/$fx_loc\nSupport/Resources/pt.lproj/$fx_loc"
fx_design='Sources/DirigibleAudio/DSP/CompressorDetector+Design.swift\nSources/DirigibleAudio/Listen/ListenDesign.swift\nSources/DirigibleAudio/Listen/Listener.swift\nSources/DirigibleAudio/Render/MixReader+Stage.swift\nTests/DirigibleAudioTests/CompressorDetectorTests+Gate.swift\nTests/DirigibleAudioTests/CompressorDetectorTests.swift\nTests/DirigibleAudioTests/ListenPushTests+NoiseGate.swift\nTests/DirigibleAudioTests/ListenPushTests.swift\nTests/DirigibleAudioTests/ListenRingMixTests+NoiseGate.swift\nTests/DirigibleAudioTests/ListenerTests+Compressor.swift\nTests/DirigibleAudioTests/NoiseGateBenchmark.swift'
fx_run 1 1 1 "$(hold_s 539; hold_v 658)"
fx_replay="$(fx_act 1 "$fx_popover")"$'\n\n'"$(fx_act 2 "$fx_bench")"
fx_folds="$(fx_fold 1 "$fx_range")"$'\n'"$(fx_fold 2 "$fx_design")"$'\n'"$(fx_fold 3 "$fx_bench")"$'\n'"$(fx_fold 4 "$fx_strings")"$'\n'"$(fx_fold 5 "$fx_design")"
fx_diff "$fx_replay" "$fx_folds" 'Fixers: A = 1.1, 1.2, Fold 1.1, Fold 1.2, Fold 1.3, Fold 1.4, Fold 1.5.'
refuse 'the replay of the track-gate fixer: one group of seven fix items' 'review-diff-1.md: Fixers group A (1.1, 1.2, Fold 1.1, Fold 1.2, Fold 1.3, Fold 1.4, Fold 1.5) runs 137 min (1.1 1736 s, 1.2 1078 s, Fold 1.1 1078 s, Fold 1.2 1078 s, Fold 1.3 1078 s, Fold 1.4 1078 s, Fold 1.5 1078 s)'
fx_diff "$fx_replay" "$fx_folds" 'Fixers: A = 1.1; B = 1.2; C = Fold 1.1; D = Fold 1.2; E = Fold 1.3; F = Fold 1.4; G = Fold 1.5.'
pass 'the replay of the track-gate fixer in groups of at most 1800 s'
# A strings table path starts the reader suites through test-filter.sh, so it counts 2 x S as a Sources or Tests path.
fx_strings_one="Support/Resources/en.lproj/$fx_loc"
fx_diff "$(fx_act 1 "$fx_strings_one")" '' 'Fixers: A = 1.1.'
pass 'a group of one strings table item (2 x 539 = 1078 s)'
fx_diff "$(fx_act 1 "$fx_strings_one")"$'\n\n'"$(fx_act 2 "$fx_strings_one")" '' 'Fixers: A = 1.1, 1.2.'
refuse 'a group of two strings table items' "review-diff-1.md: Fixers group A (1.1, 1.2) runs 36 min (1.1 1078 s, 1.2 1078 s), $fover"
# A column-0 "- Check:" or "- Locked:" line under a Fold item belongs to that item, as under an Act on item.
fx_diff '' "$(fx_fold 1 -)"$'\n'"- Check: \`scripts/check-changed.sh --paths <<<\$'$agents_t1'\`" 'Fixers: A = Fold 1.1.'
pass 'a Fold item with a Check line at column 0'
fx_diff '' "$(fx_fold 1 -)"$'\n'"- Check: \`scripts/check-changed.sh --paths <<<\$'$agents_t1'\`"$'\n'"- Locked: <run>/Fold-1-1-locked.sh (red, green)" 'Fixers: A = Fold 1.1.'
pass 'a Fold item with a Check line and a Locked line at column 0'
fx_diff '' "$(fx_fold 1 -)"$'\n'"- A Consider line of no fix item."$'\n'"- Check: \`scripts/check-changed.sh --paths <<<\$'$agents_t1'\`" 'Fixers: A = Fold 1.1.'
refuse 'a Check line at column 0 after a Consider line that is no fix item' 'review-diff-1.md: fix item Fold 1.1 has no Check: line with a path list'

# C2: the check of round n stops at the first gate-fix row after the verdict row of round n. The Fixers line
# of these files is wrong: there is none.
fx_run 1 1 1
fx_diff "$(fx_act 1 "$agents_t1")" '' ''
fx_row 6 'code gate round 1 verdict: 1 Act on item'
refuse 'a verdict row and no gate-fix row' 'review-diff-1.md has a fix item and no Fixers line'
fx_row 6 'gate fix 1.1: x'
pass 'a bad Fixers line after a gate fix row that follows the verdict row'
fx_run 1 1 1
fx_diff "$(fx_act 1 "$agents_t1")" '' ''
fx_row 6 'code gate round 1 verdict: 1 Act on item'
fx_row 6 'code gate 1 fix 1.1: x'
pass 'a bad Fixers line after a code gate <m> fix row'
fx_run 1 1 1
fx_diff "$(fx_act 1 "$agents_t1")" '' ''
fx_row 6 'gate fix 1.1: x'
fx_row 6 'code gate round 1 verdict: 1 Act on item'
refuse 'a gate fix row before the verdict row' 'review-diff-1.md has a fix item and no Fixers line'
fx_run 1 1 1
fx_diff "$(fx_act 1 "$agents_t1")" '' ''
fx_row 6 'code gate round 1 verdict: 1 Act on item'
fx_row 5 'gate fix 1.1: x'
refuse 'a gate fix row of phase 5 after the verdict row' 'review-diff-1.md has a fix item and no Fixers line'
fx_run 1 1 1
fx_diff "$(fx_act 1 "$agents_t1")" '' ''
fx_row 6 'code gate round 1 verdict: 1 Act on item'
fx_row 6 'gate fix item 1: x'
cp "$run/review-diff-1.md" "$run/review-diff-2.md"
refuse 'a round 2 file with no gate-fix row after its own verdict row' 'review-diff-2.md has a fix item and no Fixers line'
fx_row 6 'code gate round 2 verdict: 1 Act on item'
out="$("$script" "$run" 2>&1)"
[[ "$out" == *'review-diff-2.md has a fix item'* && "$out" != *'review-diff-1.md has a fix item'* ]] || fail "the gate fix row of round 1 ends the check of round 1 only: $out"

# C2: no check with a phase 7 row, with CHECK_PLAN_AT_PHASE7, or in a run that started before fixers_cutoff.
fx_run 1 1 1
fx_diff "$(fx_act 1 "$agents_t1")" '' ''
refuse 'the bad file of the phase cases' 'review-diff-1.md has a fix item and no Fixers line'
out="$(CHECK_PLAN_AT_PHASE7=1 "$script" "$run" 2>&1)"
[[ "$out" != *'no Fixers line'* ]] || fail "CHECK_PLAN_AT_PHASE7 set: the Fixers rule ran: $out"
fx_row 7 'land'
pass 'a bad Fixers line with a phase 7 row'
printf '2026-12-20T00:00\t2\tplan written\twhy\tevidence\tdone\n' > "$run/decisions.tsv"
pass 'a bad Fixers line in a run that started before fixers_cutoff'
run="$saved_run"

# plan step with a bare hook test: from bare_test_cutoff, a span of a plan.md step line that starts with
# a shell word and <path>.test.sh (git-guardrails.sh blocks it outside .scratchpads/) is refused. The refused
# lines are the four steps of the upkeep-thirtieth plan-0, a span after NAME=value words, and the forms of
# code gate 1 item 3.
# bare <line> [first row time]: the good folder with the line in slice S1.
bare() { good; gadd S1 "$1"; [[ -z "${2:-}" ]] || ROW_AT="$2" row 2 'plan written'; }
BARE='is a bare bash run of a hook test'
for line in '- First test (red): Run `bash scripts/evals-for.test.sh > <run>/logs/s1-red.log 2>&1; echo "exit $?" >> <run>/logs/s1-red.log`. Expect a nonzero exit.' \
  '- Green: `bash scripts/evals-for.test.sh > <run>/logs/s1-green.log 2>&1` exits 0 with "evals-for tests: all passed".' \
  '- First test (red): Run `bash .claude/skills/reflect/scripts/cost.test.sh > <run>/logs/s3-red.log 2>&1`.' \
  '- Green: `bash .claude/skills/reflect/scripts/cost.test.sh > <run>/logs/s3-green.log 2>&1` exits 0.' \
  '- Red: `HOOK_CASES=agent-guard bash .claude/hooks/git-guardrails.test.sh` fails.'; do
  bare "$line"
  refuse "plan step with a bare hook test: $line" "$BARE"
done
# A step line has a step head or a context word next to a span, and each span on it counts.
bare '- Tests: `scripts/a.sh` and `bash scripts/x.test.sh` pass.'
refuse 'plan step with a bare hook test: the second span of a list' "\`bash scripts/x.test.sh\` $BARE"
bare '- Check: `bash scripts/x.test.sh`.'
refuse 'plan step with a bare hook test: a Check line with no context word' "\`bash scripts/x.test.sh\` $BARE"
bare '- Red: `bash -e scripts/x.test.sh`.'
refuse 'plan step with a bare hook test: a Red line with a shell flag' "\`bash -e scripts/x.test.sh\` $BARE"
bare '- First test: `/bin/sh scripts/x.test.sh`.'
refuse 'plan step with a bare hook test: a First test line with a shell path' "\`/bin/sh scripts/x.test.sh\` $BARE"
bare '- Green: `bash scripts/a.test.sh` and `zsh scripts/b.test.sh`.'
refuse 'plan step with a bare hook test: the first span of two' "\`bash scripts/a.test.sh\` $BARE"
refuse 'plan step with a bare hook test: the second span of two' "\`zsh scripts/b.test.sh\` $BARE"
bare '- Green: `bash scripts/evals-for.test.sh > <run>/logs/s1-green.log 2>&1` exits 0.' 2026-12-07T10:00
refuse 'plan step with a bare hook test: the message names the line and the test-hooks form' "plan.md line 9: \`bash scripts/evals-for.test.sh > <run>/logs/s1-green.log 2>&1\` $BARE"
refuse 'plan step with a bare hook test: the test-hooks form of the message' "scripts/with-lock.sh make test-hooks HOOK_TESTS='scripts/evals-for.test.sh'"
refuse 'plan step with a bare hook test: the message names the routes of a case input' 'a case input passes on a - Inputs: line'
for line in "- Green: Run \`scripts/with-lock.sh make test-hooks HOOK_TESTS='scripts/evals-for.test.sh' > <log>\`." \
  '- Probe: Run `bash .scratchpads/x/a.test.sh > log`.' '- Inputs: Call it for `bash scripts/land.test.sh`, `make test-hooks`.' \
  '- Never run `bash scripts/check-plan.test.sh > <log>`.' '- Red: Run `bash <path>.test.sh > <log>`.' \
  '- Check: `scripts/a.sh` passes, not `bash scripts/x.test.sh`.' '- Check: `bash -n scripts/x.test.sh`.' \
  '- Inputs: Run it for `bash scripts/land.test.sh > <log>`.'; do
  bare "$line"
  pass "plan step with a bare hook test, near input: $line"
done
bare '- Green: `bash scripts/evals-for.test.sh > <run>/logs/s1-green.log 2>&1` exits 0.' 2026-12-06T07:00
pass 'plan step with a bare hook test in a run that started before bare_test_cutoff'

out="$("$script" 2>&1)"
code=$?
[[ $code -eq 2 && "$out" == usage:* ]] || fail "no argument: exit $code: $out"

[[ $failures -eq 0 ]] && echo "check-plan tests: all passed"
exit $((failures > 0))
