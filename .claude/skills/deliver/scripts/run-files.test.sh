#!/bin/bash
# Check that log-decision.sh appends one row of six tab-separated columns from a five-line file
# (--from), changes a tab in a field to a space, refuses a file with four lines and appends
# nothing, keeps the six-argument form, and refuses a row whose decision or result starts with
# default and whose why has no `Reverse:` (any case), and refuses a phase that is not one digit.
# Check that a criterion change row needs a criterion whose text in analysis.md differs from its text at
# the last row for that ID (criteria-logged.tsv), and the words old and new. Check
# that the first phase 4 row of a run folder with a plan.md needs a passing scripts/check-plan.sh
# (a Criteria: field for each plan gate change, and a criterion change row for each ID).
# Check that a row that starts correcting row and names (plan gate <r> item <n>) is logged after the Fix check of
# review-plan-<r>.md, that the real item that it names needs its control at the next row, and that another correcting row is not exempt.
# Check that a phase 4 row in the commit form (<slice> committed) is refused while a control that the Fix check of the
# plan gate defers to that slice has no file, and that a row that is no commit row is not.
# Check that a gate-fix row (the <round>.<item> IDs of its first clause, gate_fix_forms in log-decision.sh), a row that
# reports a fix check, and a code gate close row are refused while a Criteria: ID of their Act on items has no criterion
# change row, also for a phase 4 relabel once the run has a phase 6 row, that a gate-fix row with no ID or with an ID
# that is no Act on item is refused, and that a row with no gate head, no fix verb, a negated fix verb, an excluded
# first-clause word, or no gate word, and a phase 4 row of a run with no phase 6 row are not.
# Check that a row of phase 5, 6, or 7 is refused while a slice with a screen check has no passed verdict on screen.
# Check that each phase 7 row of a run with a landings table of two or more rows needs a passing check-plan.sh.
# Check that a row that claims a test result on the red tree or the old tree needs an existing file
# of the logs/ folder of the run in its evidence.
# Check that a row that enters phase 5, 6, or 7 needs a graded eval key for each evals.md row that the branch adds or re-keys.
# Check that new-run.sh reads the wiki: it reports the later count, the size of the next list, the
# upkeep items, and a due architecture audit, opens a run with one log row, refuses a third
# non-feature run in a row with no --blocks-feature reason, and refuses to open a run with no wiki.
# Run by `make test-hooks`.
set -uo pipefail
log="$(cd "$(dirname "$0")" && pwd)/log-decision.sh"
failures=0
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
run="$tmp/run"
mkdir "$run"
: > "$run/decisions.tsv"

fail() { echo "FAIL: $1"; failures=$((failures + 1)); }

# The last row has six columns, a ts from the clock, and the expected fields.
check_row() {
  local name="$1" want="$2" row
  row="$(tail -n 1 "$run/decisions.tsv")"
  [[ "$(awk -F'\t' '{print NF}' <<< "$row")" == 6 ]] || fail "$name: row has not six columns: $row"
  [[ "$(cut -f1 <<< "$row")" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}$ ]] || fail "$name: no ts: $row"
  [[ "$(cut -f2- <<< "$row")" == "$want" ]] || fail "$name: fields differ: $row"
}

printf '4\nuse make check && git commit\nwhy\nevidence\ndone\n' > "$tmp/five"
"$log" "$run" --from "$tmp/five" || fail "--from with five lines exits $?"
check_row '--from' $'4\tuse make check && git commit\twhy\tevidence\tdone'
[[ "$(wc -l < "$run/decisions.tsv")" -eq 1 ]] || fail '--from did not append exactly one row'
[[ ! -e "$tmp/five" ]] || fail '--from kept its file after an append that exited 0'

printf '4\na\tb\nwhy\nevidence\ndone\n' > "$tmp/tab"
"$log" "$run" --from "$tmp/tab" || fail "--from with a tab exits $?"
check_row 'a tab in a field' $'4\ta b\twhy\tevidence\tdone'
[[ ! -e "$tmp/tab" ]] || fail '--from kept its file after the row with a tab'

before="$(shasum -a 256 "$run/decisions.tsv")"
printf '4\ndecision\nwhy\nevidence\n' > "$tmp/four"
err="$("$log" "$run" --from "$tmp/four" 2>&1)"
code=$?
[[ $code -eq 2 ]] || fail "four lines: expected exit 2, got $code"
[[ "$err" == *"five lines"* ]] || fail "four lines: no reason in the message: $err"
[[ "$(shasum -a 256 "$run/decisions.tsv")" == "$before" ]] || fail 'four lines: decisions.tsv changed'
[[ -e "$tmp/four" ]] || fail 'four lines: the refused --from file is gone'

"$log" "$run" 2 decision why evidence done || fail "six arguments exit $?"
check_row 'six arguments' $'2\tdecision\twhy\tevidence\tdone'

# A row whose result starts with `default` names the word that reverses it in its why.
for form in from args; do
  before="$(shasum -a 256 "$run/decisions.tsv")"
  if [[ $form == from ]]; then
    printf '2\nuse blue\nno reference app\nevidence\ndefault: blue\n' > "$tmp/default"
    err="$("$log" "$run" --from "$tmp/default" 2>&1)"
  else
    err="$("$log" "$run" 2 'use blue' 'no reference app' evidence 'Default: blue' 2>&1)"
  fi
  code=$?
  [[ $code -eq 2 ]] || fail "a default row with no Reverse: ($form): expected exit 2, got $code"
  [[ "$err" == *'Reverse:'* ]] || fail "a default row with no Reverse: ($form): no reason in the message: $err"
  [[ "$(shasum -a 256 "$run/decisions.tsv")" == "$before" ]] || fail "a default row with no Reverse: ($form): decisions.tsv changed"
  [[ $form != from || -e "$tmp/default" ]] || fail 'a default row with no Reverse: the refused --from file is gone'
done
rows="$(wc -l < "$run/decisions.tsv")"
"$log" "$run" 2 'use blue' 'no reference app. Reverse: say red.' evidence 'default: blue' || fail "a default row with Reverse: exits $?"
check_row 'a default row with Reverse:' $'2\tuse blue\tno reference app. Reverse: say red.\tevidence\tdefault: blue'
[[ "$(wc -l < "$run/decisions.tsv")" -eq $((rows + 1)) ]] || fail 'a default row with Reverse: did not append exactly one row'
"$log" "$run" 2 'use blue' 'the user asked' evidence 'done' || fail "a row with another result exits $?"
[[ "$(wc -l < "$run/decisions.tsv")" -eq $((rows + 2)) ]] || fail 'a row with another result did not append exactly one row'
# The decision column starts with default too; Reverse: matches in any case.
before="$(shasum -a 256 "$run/decisions.tsv")"
err="$("$log" "$run" 2 'Default: blue' 'no reference app' evidence 'done' 2>&1)"
code=$?
[[ $code -eq 2 ]] || fail "a default decision with no Reverse: expected exit 2, got $code"
[[ "$(shasum -a 256 "$run/decisions.tsv")" == "$before" ]] || fail 'a default decision with no Reverse: decisions.tsv changed'
"$log" "$run" 2 'use blue' 'no reference app. reverse: say red.' evidence 'default: blue' || fail "a default row with reverse: exits $?"
[[ "$(wc -l < "$run/decisions.tsv")" -eq $((rows + 3)) ]] || fail 'a default row with reverse: did not append exactly one row'

# The phase is one digit, so land.sh finds the mutation pass row of phase 7.
for phase in '4 implement' implement 10 ''; do
  before="$(shasum -a 256 "$run/decisions.tsv")"
  err="$("$log" "$run" "$phase" decision why evidence done 2>&1)"
  code=$?
  [[ $code -eq 2 ]] || fail "phase '$phase': expected exit 2, got $code"
  [[ "$err" == *'one digit'* ]] || fail "phase '$phase': no reason in the message: $err"
  [[ "$(shasum -a 256 "$run/decisions.tsv")" == "$before" ]] || fail "phase '$phase': decisions.tsv changed"
done
printf '4 implement\ndecision\nwhy\nevidence\ndone\n' > "$tmp/phase"
"$log" "$run" --from "$tmp/phase" 2> /dev/null && fail "--from with the phase '4 implement' exits 0"
"$log" "$run" 0 decision why evidence done || fail "phase 0 exits $?"
"$log" "$run" 9 decision why evidence done || fail "phase 9 exits $?"
check_row 'phase 9' $'9\tdecision\twhy\tevidence\tdone'

# A criterion change row needs a criterion whose text differs from its text at the last row for that
# ID, and the words old and new. The file time of analysis.md decides nothing.
refused() {
  local name="$1" reason="$2" before err code
  shift 2
  before="$(shasum -a 256 "$run/decisions.tsv")"
  err="$("$log" "$run" "$@" 2>&1)"
  code=$?
  [[ $code -eq 2 ]] || fail "$name: expected exit 2, got $code"
  [[ "$err" == *"$reason"* ]] || fail "$name: no '$reason' in the message: $err"
  [[ "$(shasum -a 256 "$run/decisions.tsv")" == "$before" ]] || fail "$name: decisions.tsv changed"
}
change=(4 'Criterion change C1: old 3 s, new 5 s' 'the probe gives 4 s' evidence done)
refused 'a criterion change with no analysis.md' analysis.md "${change[@]}"
printf '# A\n\n## Acceptance criteria\n\n- C1: 3 s.\n' > "$run/analysis.md"
refused 'a criterion change with no old and new' 'old and new' 4 'criterion change C1: 5 s' 'the probe gives 4 s' evidence done
"$log" "$run" "${change[@]}" || fail "a criterion change for a new criterion exits $?"
check_row 'a criterion change for a new criterion' $'4\tCriterion change C1: old 3 s, new 5 s\tthe probe gives 4 s\tevidence\tdone'
refused 'a second criterion change with no change of the criterion' 'differs from its text' "${change[@]}"
touch "$run/analysis.md"
refused 'a criterion change after a touch of analysis.md' 'differs from its text' "${change[@]}"
"$log" "$run" 7 'criterion 4 verified' 'the test passes' evidence done || fail "a criterion verification row exits $?"

# The text of a criterion is its line and its indented lines. cc_row logs a phase 3 row in a folder
# of its own and reads the exit status; a refusal also names its reason.
cc="$tmp/cc"
cc_fresh() { rm -rf "$cc"; mkdir "$cc"; : > "$cc/decisions.tsv"; }
cc_crit() { # <text of C1> ...: analysis.md with C1..Cn, a decoy C9 and an outside I3 below the section
  local i=1 t
  { printf '# A\n\n## Acceptance criteria\n\n'; for t in "$@"; do printf -- '- C%d: %s\n' "$i" "$t"; i=$((i + 1)); done
    printf '\n## Other\n\n- C9: not a criterion.\n- I3: outside the section.\n'; } > "$cc/analysis.md"
}
cc_row() { # <name> <want exit> <decision>
  local name="$1" want="$2" err code
  shift 2
  err="$("$log" "$cc" 3 "$1" why evidence done 2>&1)"
  code=$?
  [[ $code -eq $want ]] || { fail "criterion text, $name: exit $code (want $want): $err"; return; }
  [[ $want -eq 0 || "$err" == *'differs from its text'* || "$err" == *'Acceptance criteria'* ]] || fail "criterion text, $name: no reason in the message: $err"
}
cc_fresh
cc_crit a b c d e
cc_row 'first row for C1 (new ID)' 0 'criterion change C1: old none, new a'
cc_row 'C1 again with no edit' 2 'criterion change C1: old none, new a'
cc_crit a2 b2 c2 d2 e2
for i in 2 3 4 5 1; do cc_row "one edit of five, row for C$i" 0 "criterion change C$i: old x, new y"; done
cc_row 'C3 again with no edit' 2 'criterion change C3: old x, new y'
cc_crit a2 b2 'c3 \d back\slash' d2 e2
cc_row 'C3 edited (backslash text)' 0 'criterion change C3: old x, new y'
cc_crit a2 b2 'c3 \d back\slash2' d2 e2
cc_row 'C3 edited again (one backslash part)' 0 'criterion change C3: old x, new y'
cc_row 'C3 third row with no edit' 2 'criterion change C3: old x, new y'
touch "$cc/analysis.md"
cc_row 'C3 after a touch only' 2 'criterion change C3: old x, new y'
cc_crit a2 b4 c5 d2 e2
cc_row 'two IDs in one row' 0 'criterion change C2 and C3: old x, new y'
cc_row 'both again with no edit' 2 'criterion change C2, C3: old x, new y'
cc_row 'a stray token that is no criterion ID' 2 'criterion change U5 C2: old x, new y'
# A row for an ID of no criteria section is refused, also after an edit of analysis.md. A row with
# no ID needs another hash of analysis.md. A word such as MP3 is no ID.
cc_fresh
cc_crit a b
cc_row 'ID outside the section' 2 'criterion change I3: old x, new y'
cc_row 'C9, which the section does not hold' 2 'criterion change C9: old x, new y'
printf '# A\n\n## Acceptance criteria\n\n- C1: a\n\n## Other\n\n- I3: outside the section, edited\n' > "$cc/analysis.md"
cc_row 'outside ID, analysis.md edited' 2 'criterion change I3: old x, new y'
err="$("$log" "$cc" 3 'criterion change I3: old x, new y' why evidence done 2>&1)"
[[ "$err" == *'Acceptance criteria'*'check-plan.sh'*'name its ID'* ]] || fail "outside ID: the message names no section rule: $err"
cc_crit a2 b
cc_row 'C1 changed plus an outside ID' 0 'criterion change C1 I3: old x, new y'
cc_row 'the outside ID alone after that' 2 'criterion change I3: old x, new y'
[[ "$(wc -l < "$cc/decisions.tsv" | tr -d ' ')" == 1 ]] || fail "outside ID: $(wc -l < "$cc/decisions.tsv") rows, not 1"
cc_fresh
cc_crit a b
cc_row 'no ID, first row' 0 'criterion change: old x, new y'
cc_row 'no ID, no edit' 2 'criterion change: old x, new y'
cc_crit a2 b
cc_row 'no ID, after an edit' 0 'criterion change: old x, new y'
cc_row 'C1, which differs from its line at the last C1 row' 0 'criterion change C1: old a, new a2'
cc_row 'C1 again with no edit' 2 'criterion change C1: old a, new a2'
cc_fresh
cc_crit a b
cc_row 'no ID, codec word' 0 'criterion change: MP3 export, old x, new y'
cc_row 'no ID, codec word, no edit' 2 'criterion change: MP3 export, old x, new y'
cc_crit a2 b
cc_row 'no ID, codec word, after an edit' 0 'criterion change: MP3 export, old x, new y'
cc_row 'C77, which no line holds' 2 'criterion change C77: old x, new y'
cc_crit a3 b
cc_row 'C77 after an edit' 2 'criterion change C77: old x, new y'
# A run with no baseline (no line in criteria-logged.tsv, no analysis-gate.md) reads the file time:
# the first row needs an analysis.md newer than decisions.tsv, with an ID or with none.
cc_fresh
cc_crit a b
touch -t 200001020000 "$cc/decisions.tsv"
touch -t 200001010000 "$cc/analysis.md"
cc_row 'no baseline, unchanged analysis.md, ID row' 2 'criterion change C1: old 10, new 20'
cc_crit a2 b
cc_row 'no baseline, analysis.md edited, ID row' 0 'criterion change C1: old 10, new 20'
cc_fresh
cc_crit a b
touch -t 200001020000 "$cc/decisions.tsv"
touch -t 200001010000 "$cc/analysis.md"
cc_row 'no baseline, unchanged analysis.md, no ID' 2 'criterion change: old 10, new 20'
cc_crit a b
cc_row 'no baseline, analysis.md edited, no ID' 0 'criterion change: old 10, new 20'
# A dotted ID is one ID: an edit of C4.2 is a row for C4.2, and C4.1 stays unchanged.
cc_fresh
cc_dot() { printf '# A\n\n## Acceptance criteria\n\n- C4.1: %s\n- C4.2: %s\n' "$1" "$2" > "$cc/analysis.md"; }
cc_dot a b
cc_row 'dotted, first row for C4.1 and C4.2' 0 'criterion change C4.1 C4.2: old x, new y'
cc_dot a b2
cc_row 'dotted, only C4.1 again' 2 'criterion change C4.1: old x, new y'
cc_row 'dotted, C4.2 edited' 0 'criterion change C4.2: old x, new y'
[[ "$(awk -F'\t' '$1 == "C4.2" { print $2 }' "$cc/criteria-logged.tsv" | tail -n 1)" == '- C4.2: b2' ]] || fail 'dotted: criteria-logged.tsv holds no text of C4.2'
# Each row of any phase gives a baseline to every criterion that has none, so a row for an ID that was
# in the file at an earlier row needs an edit of that ID, in the first row of a run too.
logged_text() { awk -F'\t' -v id="$1" '$1 == id { t = $2 } END { print t }' "$cc/criteria-logged.tsv"; }
cc_fresh
cc_crit a b
cc_row 'baselines, first row for C1' 0 'criterion change C1: old none, new a'
cc_row 'baselines, C2 with no edit of C2' 2 'criterion change C2: old a, new b'
cc_crit a b2
cc_row 'baselines, C2 after an edit of C2' 0 'criterion change C2: old b, new b2'
cc_fresh
cc_crit a b
"$log" "$cc" 1 'plan started' why evidence done || fail "baselines: a phase 1 row exits $?"
[[ "$(logged_text C1)" == '- C1: a' && "$(logged_text C2)" == '- C2: b' ]] || fail 'baselines: a phase 1 row did not write the text of C1 and C2'
cc_crit a2 b
cc_row 'baselines, phase 1 row first, C2 with no edit' 2 'criterion change C2: old b, new b'
cc_row 'baselines, phase 1 row first, C1 edited' 0 'criterion change C1: old a, new a2'
cc_row 'baselines, no ID, no edit since the C1 row' 2 'criterion change: old x, new y'
# An ID that appears after the last row is new: its row needs no edit after the add.
cc_fresh
cc_crit a b
"$log" "$cc" 1 'plan started' why evidence done || fail "baselines: a phase 1 row exits $?"
cc_crit a b c
cc_row 'baselines, a new ID C3' 0 'criterion change C3: old none, new c'
# Before the gate copy, an edit of an ID is not a free row after it: the row that makes the gate copy
# gives every ID the gate text as its baseline.
cc_fresh
cc_crit a b
"$log" "$cc" 1 'plan started' why evidence done || fail "baselines: a phase 1 row exits $?"
cc_crit a2 b2
"$log" "$cc" 4 'slice committed' why evidence done || fail "baselines: the first phase 4 row exits $?"
cc_row 'baselines, C1 edited before the gate copy, no edit since' 2 'criterion change C1: old a, new a2'
cc_row 'baselines, no ID, no edit since the gate copy' 2 'criterion change: old x, new y'
cc_crit a3 b2
cc_row 'baselines, C1 edited after the gate copy' 0 'criterion change C1: old a2, new a3'
# analysis-gate.md is the baseline of an ID with no row, and a removed criterion needs one row.
cc_fresh
cc_crit a b
cp "$cc/analysis.md" "$cc/analysis-gate.md"
cc_row 'C1 unchanged since the gate copy' 2 'criterion change C1: old a, new a'
cc_crit a2 b
cc_row 'C1 changed since the gate copy' 0 'criterion change C1: old a, new a2'
cc_row 'C2 unchanged since the gate copy' 2 'criterion change C2: old b, new b'
printf '# A\n\n## Acceptance criteria\n\n- C1: a2\n' > "$cc/analysis.md"
cc_row 'C2 removed' 0 'criterion change C2: old b, new gone'
cc_row 'C2 removed again' 2 'criterion change C2: old b, new gone'
# The indented lines under a criterion are part of its text; a paragraph after the list is not.
cc_fresh
cc_sub() { # <C1 sub value> <C2 sub value>
  printf '# A\n\n## Acceptance criteria\n\n- C1: main one\n  - proof: %s\n\n  - near miss: x\n- C2: main two\n\t- proof: %s\n\nA paragraph after the list, not part of C2.\n\n## Other\n' "$1" "$2" > "$cc/analysis.md"
}
cc_sub p1 q1
cc_row 'indented, first row C1 and C2' 0 'criterion change C1 C2: old none, new main'
cc_sub p2 q1
cc_row 'only the C1 sub-bullet changed, row for C2' 2 'criterion change C2: old a, new b'
cc_row 'sub-bullet edit of C1' 0 'criterion change C1: old p1, new p2'
cc_row 'C1 again with no edit' 2 'criterion change C1: old p1, new p2'
cc_sub p3 q3
cc_row 'one edit of both sub-bullets, row for C1' 0 'criterion change C1: old p2, new p3'
cc_row 'one edit of both sub-bullets, row for C2' 0 'criterion change C2: old q1, new q3'
printf '# A\n\n## Acceptance criteria\n\n- C1: main one\n  - proof: p3\n\n  - near miss: x\n- C2: main two\n\t- proof: q3\n\nA changed paragraph after the list.\n\n## Other\n' > "$cc/analysis.md"
cc_row 'a changed paragraph after the list' 2 'criterion change C2: old a, new b'
printf '# A\n\n## Acceptance criteria\n\n- C1: main one\n  - proof: p3\n\n  - near miss: x2\n- C2: main two\n\t- proof: q3\n' > "$cc/analysis.md"
cc_row 'sub-bullet after a blank line edited' 0 'criterion change C1: old x, new x2'
# A refused row keeps decisions.tsv, criteria-logged.tsv, and the folder; a later row only appends.
cc_fresh
cc_crit a b c
cc_row 'first row' 0 'criterion change C1: old none, new a'
before="$(shasum -a 256 < "$cc/criteria-logged.tsv")" files_before="$(ls -a "$cc")"
cc_row 'refused: no change' 2 'criterion change C1: old none, new a'
cc_row 'refused: outside ID' 2 'criterion change I3: old x, new y'
"$log" "$cc" 3 'criterion change C1: 5 s' why evidence done 2> /dev/null
[[ "$(shasum -a 256 < "$cc/criteria-logged.tsv")" == "$before" && "$(ls -a "$cc")" == "$files_before" ]] ||
  fail 'criterion text: a refused row changed criteria-logged.tsv or left a file'
head -n "$(wc -l < "$cc/criteria-logged.tsv")" "$cc/criteria-logged.tsv" > "$tmp/logged-prefix"
cc_crit a2 b c
cc_row 'C1 after an edit' 0 'criterion change C1: old a, new a2'
cmp -s "$tmp/logged-prefix" <(head -n "$(wc -l < "$tmp/logged-prefix")" "$cc/criteria-logged.tsv") ||
  fail 'criterion text: a later row changed an earlier line of criteria-logged.tsv'

# A row that claims a test result on the red tree or the old tree names a file of the logs/ folder
# of the run in its evidence. The phrase is read at a word start, in the decision or the why.
mkdir "$run/logs"
: > "$run/review-diff-2.md"
printf 'red output\n' > "$run/logs/s1-red.log"
claim='The item 4 test passed on the red tree'
appended() {
  local name="$1" rows
  shift
  rows="$(wc -l < "$run/decisions.tsv")"
  "$log" "$run" "$@" || fail "$name: exit $?"
  [[ "$(wc -l < "$run/decisions.tsv")" -eq $((rows + 1)) ]] || fail "$name: no row appended"
}
refused 'a red-tree claim with a file outside logs/' 'name the rule INR-030/claim' 6 'item 4 fixed' "$claim" review-diff-2.md done
printf '6\nitem 4 fixed\n%s\nreview-diff-2.md\ndone\n' "$claim" > "$tmp/claim"
refused 'a red-tree claim, --from form' 'logs/' --from "$tmp/claim"
[[ -e "$tmp/claim" ]] || fail 'a refused claim row: the --from file is gone'
refused 'a claim in the decision' 'logs/' 6 'item 4 fails on the old tree' 'the fix is in' review-diff-2.md done
for why in 'the test failed on the red-tree' 'It Passed on the red build' 'the old tree gave exit 0' 'the old-tree run'; do
  refused "the claim phrase '$why'" 'logs/' 6 decision "$why" review-diff-2.md done
done
"$log" "$run" 6 'item 4 fixed' "$claim" 'logs/s1-red.log:3.' done || fail "a red-tree claim with a log exits $?"
check_row 'a red-tree claim with a log' $'6\titem 4 fixed\tThe item 4 test passed on the red tree\tlogs/s1-red.log:3.\tdone'
printf '6\nitem 4 fixed\n%s\nlogs/s1-red.log\ndone\n' "$claim" > "$tmp/claim"
"$log" "$run" --from "$tmp/claim" || fail "a red-tree claim with a log, --from form, exits $?"
# Evidence forms: a word is logs/<file>, or ends in /<run name>/logs/<file>, and the file exists.
appended 'a log in parentheses' 6 d "$claim" 'the red run (logs/s1-red.log)' done
appended 'a log between other files' 6 d "$claim" 'review-diff-2.md, logs/s1-red.log; a.txt' done
appended 'the absolute path of the log' 6 d "$claim" "$run/logs/s1-red.log" done
appended 'the log in quotes after a name' 6 d "$claim" 'red="logs/s1-red.log"' done
refused 'a log that does not exist' 'logs/' 6 d "$claim" logs/s9-missing.log done
refused 'a log of another run' 'logs/' 6 d "$claim" /x/other-run/logs/s1-red.log done
refused 'a path out of logs/' 'logs/' 6 d "$claim" logs/../review-diff-2.md done
refused 'the word logs alone' 'logs/' 6 d "$claim" 'review-diff-2.md in logs' done
# Rows with no claim phrase are not read: a word that holds the letters, the rule named by its key,
# and a loop that is red-capable.
appended 'a tree that is no red tree' 6 'the measured tree' 'a scored tree' review-diff-2.md done
appended 'a red-capable loop' 6 d 'no test without a red-capable loop' review-diff-2.md done
appended 'the rule named by its key' 6 'apply the INR-030/claim rule of log-decision.sh' 'the key names the rule' review-diff-2.md done

# Each logs/ and controls/ file that the evidence names exists in the run folder.
missing='has no such file'
refused 'a missing log' "names logs/s9.log, and the run folder $missing" 6 d w 'logs/s1-red.log, logs/s9.log' done
refused 'a missing control log in backticks' "$missing" 6 d w 'the run (`controls/m9.log:3`)' done
refused 'a missing log by its absolute path' "$missing" 6 d w "$run/logs/s9.log" done
for form in "${run##*/}/logs/s9.log" ".scratchpads/runs/${run##*/}/logs/s9.log" '"logs/s9.log"' "'logs/s9.log'" '[logs/s9.log]' \
  '<logs/s9.log>.' '{logs/s9.log}' red=logs/s9.log "red=\"$run/controls/s9.log\""; do
  refused "a missing log in the form $form" "$missing" 6 d w "$form" done
done
refused 'a missing log before another sentence' "$missing" 6 d w 'logs/s9.log after the fix' done
refused 'a log that the other run lacks' "$missing" 6 d w '2026-10-01-other-eq logs/s9.log' done
mkdir -p "$tmp/2026-10-01-other-eq/logs"
: > "$tmp/2026-10-01-other-eq/logs/o1.log"
for free in logs/s1-red.log:3 logs/ "$run/logs" 'logs/s*.log' 'logs/m1..m5' 'logs/m1 to m7' 'logs/m1.log to logs/m7.log' \
  'no logs/s9.log in the folder' 'no "logs/s9.log"' 'logs/s9.log after S2' 'logs/m[12].log' 'logs/{a,b}.log' 'logs/<slice>.log' red=logs/s1-red.log '2026-10-01-other-eq logs/o1.log' 'other-eq logs/o1.log:7' \
  /x/other-run/logs/s9.log probe/logs/s9.log ''; do
  appended "the evidence '$free'" 6 d w "$free" done
done

# A row that cites a step that is WRONG in a status file of scripts/proof-steps.sh has the word WRONG.
printf '%s\n' 'S8-red: exit 2, want nonzero: ok' 'S8-green: exit 2, want zero, failed fit: WRONG' 'S8 at abc: 2 steps, 1 WRONG: S8-green' > "$run/logs/S8-status.txt"
printf '%s\n' 'S9-green: exit 0, want zero: ok' 'S9 at abc: 1 steps, 0 WRONG' > "$run/logs/S9-status.txt"
printf '%s\n' 'S7 at abc: 0 steps, 1 WRONG: no-step' > "$run/logs/S7-status.txt"
printf '%s\n' 'S6-red: exit 143 before its end: WRONG' 'S6 at abc: 1 of 2 steps, 1 WRONG: S6-red' | tee "$run/logs/S6-status.txt" > "$run/logs/S6-locked.log"
printf '%s\n' 'S8 at abc: 2 steps, 1 WRONG: S8-green' 'proof-steps: 2 files, 1 WRONG: S8-locked.sh' > "$run/logs/chain.log"
printf '%s\n' 'S8 at abc: 2 steps, 0 WRONG' 'proof-steps: 2 files, 0 WRONG' > "$run/logs/chain-ok.log"
printf '%s\n' 'proof-steps: 2 files, 1 WRONG: S8-locked.sh' 'the text above is a case of a test' > "$run/logs/quote.log"
touch "$run/logs/S6-red.log" "$run/logs/S8-red.log" "$run/logs/S8-green.log" "$run/logs/S8-green-2.log"
for evidence in logs/S8-green.log 'logs/S8-red.log, logs/S8-green.log:12.' logs/S8-status.txt "($run/logs/S8-status.txt)"; do
  refused "a WRONG step in the evidence '$evidence'" 'S8-green is WRONG in' 4 'S8 proven: the green passes' why "$evidence" pass
done
refused 'the log of more files with a WRONG one' 'S8-locked.sh is WRONG in logs/chain.log' 4 'S8 proven' why logs/chain.log pass
refused 'the log of a stopped run' 'S6-red is WRONG in logs/S6-locked.log' 4 'S6 proven' why logs/S6-locked.log pass
refused 'the cut log of a stopped step' 'S6-red is WRONG in logs/S6-status.txt' 4 'S6 proven' why logs/S6-red.log pass
refused 'a status file with no step' 'no-step is WRONG in logs/S7-status.txt' 4 'S7 proven' why logs/S7-status.txt pass
appended 'a row that says WRONG' 4 'S8 not proven: S8-green is WRONG' why logs/S8-green.log 'runs again'
for evidence in logs/S8-red.log logs/S8-green-2.log logs/S9-status.txt logs/chain-ok.log logs/quote.log; do
  appended "an ok step in the evidence '$evidence'" 4 'S8 proven' why "$evidence" pass
done

# A row that calls a mutant killed or caught names no control log whose last result is WRONG FAILURE,
# in this run or another one. The rerun, a row with no such claim, and another log pass.
mkdir -p "$run/controls" "$tmp/other-run/controls"
printf '# result: WRONG FAILURE\n' | tee "$run/controls/m1.log" > "$tmp/other-run/controls/m4.log"
printf '# result: WRONG FAILURE\n# result: killed\n' > "$run/controls/m1b.log"
again='run that mutant again with --expect'
: > "$run/logs/pass.log"
refused 'a caught mutant with a wrong failure' "$again" 7 'mutation pass: 2 of 2 caught' why 'logs/pass.log, controls/m1b.log; controls/m1.log.' done
refused 'a killed mutant in the result' "$again" 7 'mutation pass' why "($run/controls/m1.log:3)" 'killed: m1'
refused 'a wrong failure of another run' "$again" 7 'mutation pass' 'm4 is killed' "$tmp/other-run/controls/m4.log" done
# A range counts each log of its folder, also one between the two ends, and a glob each log that it matches. A bare
# name after a control log, and a path from the repo root, count too.
mkdir -p "$run/controls/r" "$run/controls/ok" "$tmp/.scratchpads/runs/x/controls"
for n in 1 2 3; do printf '# result: killed\n' | tee "$run/controls/r/m$n.log" > "$run/controls/ok/m$n.log"; done
printf '# result: WRONG FAILURE\n' | tee "$run/controls/r/m2.log" > "$tmp/.scratchpads/runs/x/controls/m5.log"
refused 'a wrong failure inside a range' 'name each log' 7 'mutation pass: 3 of 3 caught' why 'controls/r/m1.log to controls/r/m3.log' done
refused 'a wrong failure inside a short range' 'name each log' 7 'mutation pass: 3 of 3 caught' why 'controls/r/m1 to m3' done
refused 'a wrong failure under a glob' 'name each log' 7 'mutation pass: 3 of 3 caught' why 'controls/r/m*.log' done
refused 'a wrong failure inside a dotted range' 'name each log' 7 'mutation pass: 3 of 3 caught' why 'controls/r/m1..m3' done
refused 'a wrong failure by its bare name' "$again" 7 'mutation pass: 2 of 2 caught' why 'controls/r/m1.log, m2.log' done
appended 'a glob of killed mutants beside a wrong failure' 7 'mutation pass: 1 of 1 caught' why 'controls/r/m3*.log' done
appended 'a range of killed mutants' 7 'mutation pass: 3 of 3 caught' why 'controls/ok/m1.log to controls/ok/m3.log' done
rooted="$tmp/.scratchpads/runs/y"
mkdir -p "$rooted"
head -1 "$run/decisions.tsv" > "$rooted/decisions.tsv"
out="$("$log" "$rooted" 7 'mutation pass: m5 killed' why .scratchpads/runs/x/controls/m5.log done 2>&1)" &&
  { echo "FAIL: a wrong failure by its path from the repo root: appended"; failures=$((failures + 1)); }
[[ "$out" == *"$again"* ]] || { echo "FAIL: a wrong failure by its path from the repo root: $out"; failures=$((failures + 1)); }
appended 'a mutant that ran again' 7 'mutation pass: m1 killed' why controls/m1b.log done
appended 'a wrong failure with no kill claim' 7 'mutant m1 is not killed' 'it runs again' controls/m1.log failed
refused 'a kill with no such log' "$missing" 7 'mutation pass: m2 killed' why controls/m2.log done

# Each phase 4 row of a run with a plan.md runs scripts/check-plan.sh on the run folder: a plan
# gate change with no Criteria: field, or a criterion with no criterion change row, refuses the
# row, while a fix can still come before Phase 4. A run with no plan.md is not checked.
gated="$tmp/gated"
mkdir -p "$gated/logs"
printf '# A\n\n## Unknowns\n\n| id | parent | question | resolver | answer | row |\n|---|---|---|---|---|---|\n| U1 | - | q | code | a | 2026-10-01T10:00 |\n' > "$gated/analysis.md"
printf '# P\n\nAgents: one.\n\n## Slices\n\n### S1\n\n- Check: x\n\n## Plan gate changes\n\n1. S1: a case.\n' > "$gated/plan.md"
: > "$gated/decisions.tsv"
printf '# R\n\n## Act on\n\n1. (warning, x, read) A case. Invariant: the case. Siblings: none, grepped x.\n2. (warning, x, read) A late case. Invariant: the case. Siblings: none, grepped x.\n' > "$gated/review-plan-1.md"
"$log" "$gated" 3 'plan gate item 1' why evidence done || fail "a phase 3 row with a plan item with no field exits $?"
# The Fix check comes after that row: a phase 3 row after the heading runs the check of the first phase 4 row.
printf '\n## Fix check\n\n- 1.1 OK; new failure: none: x; control: logs/c8.log exit 1\n- 1.2 OK; new failure: none: x; control: logs/c5.log exit 1\n' >> "$gated/review-plan-1.md"
printf 'FAIL: x\n' > "$gated/logs/c8.log"
printf 'FAIL: x\n' > "$gated/logs/c5.log"
before="$(shasum -a 256 "$gated/decisions.tsv")"
err="$("$log" "$gated" 4 'Slice S1 committed' why evidence done 2>&1)"
[[ $? -eq 2 ]] || fail "the first phase 4 row with a plan item with no Criteria field was not refused"
[[ "$err" == *'Criteria: <IDs separated by commas> or Criteria: none'* ]] || fail "the refusal names no format: $err"
[[ "$(shasum -a 256 "$gated/decisions.tsv")" == "$before" ]] || fail "a refused phase 4 row changed decisions.tsv"
printf '# P\n\nAgents: one.\n\n## Slices\n\n### S1\n\n- Check: x\n\n## Plan gate changes\n\n1. Act on 1: a case. Criteria: C8\n' > "$gated/plan.md"
err="$("$log" "$gated" 4 'Slice S1 committed' why evidence done 2>&1)"
[[ $? -eq 2 ]] || fail "the first phase 4 row with no criterion change row for C8 was not refused"
[[ "$err" == *'log-decision.sh'*'criterion change C8: old'* ]] || fail "the refusal gives no fixing command: $err"
printf '# A\n\n## Acceptance criteria\n\n- C8: 5 s.\n\n## Unknowns\n\n| id | parent | question | resolver | answer | row |\n|---|---|---|---|---|---|\n| U1 | - | q | code | a | 2026-10-01T10:00 |\n' > "$gated/analysis.md"
"$log" "$gated" 3 'criterion change C8: old 3 s, new 5 s' why evidence done || fail "the criterion change row for C8 exits $?"
"$log" "$gated" 4 'Slice S1 committed' why evidence done || fail "the first phase 4 row after the C8 row exits $?"
printf '# P\n\nAgents: one.\n\n## Slices\n\n### S1\n\n- Check: x\n\n## Plan gate changes\n\n1. S1: a case.\n' > "$gated/plan.md"
"$log" "$gated" 4 'Slice S2 committed' why evidence done 2>/dev/null
[[ $? -eq 2 ]] || fail "a second phase 4 row with a plan item with no Criteria field was not refused"
# A late plan gate change (C5, after the first phase 4 row) passes once its row is in.
printf '# P\n\nAgents: one.\n\n## Slices\n\n### S1\n\n- Check: x\n\n## Plan gate changes\n\n1. Act on 1: a case. Criteria: C8\n2. Act on 2: a late case. Criteria: C5\n' > "$gated/plan.md"
"$log" "$gated" 4 'Slice S3 committed' why evidence done 2>/dev/null
[[ $? -eq 2 ]] || fail "a phase 4 row with a late C5 and no row was not refused"
printf '# A\n\n## Acceptance criteria\n\n- C8: 5 s.\n- C5: b.\n\n## Unknowns\n\n| id | parent | question | resolver | answer | row |\n|---|---|---|---|---|---|\n| U1 | - | q | code | a | 2026-10-01T10:00 |\n' > "$gated/analysis.md"
"$log" "$gated" 6 'criterion change C5: old a, new b' why evidence done || fail "the criterion change row for C5 exits $?"
"$log" "$gated" 4 'Slice S3 committed' why evidence done || fail "the next phase 4 row after the late C5 row exits $?"

# A phase 3 row that closes the plan gate runs the check of the first phase 4 row, so a plan gate
# change with no criterion change row refuses the close row while a fix can still come.
closing="$tmp/closing"
mkdir -p "$closing/logs"
printf '# A\n\n## Acceptance criteria\n\n- C8: 5 s.\n\n## Unknowns\n\n| id | parent | question | resolver | answer | row |\n|---|---|---|---|---|---|\n| U1 | - | q | code | a | 2026-10-01T10:00 |\n' > "$closing/analysis.md"
printf '# P\n\nAgents: one.\n\n## Slices\n\n### S1\n\n- Check: x\n\n## Plan gate changes\n\n1. Act on 1: a case. Criteria: C8\n' > "$closing/plan.md"
: > "$closing/decisions.tsv"
printf '# R\n\n## Act on\n\n1. (warning, x, read) A case. Invariant: the case. Siblings: none, grepped x.\n' > "$closing/review-plan-1.md"
"$log" "$closing" 2 'plan written' why evidence done || fail "a phase 2 row of the closing run exits $?"
before="$(shasum -a 256 "$closing/decisions.tsv")"
err="$("$log" "$closing" 3 'plan gate 1 closed after 2 rounds' why evidence done 2>&1)"
[[ $? -eq 2 ]] || fail "a close row with no criterion change row for C8 was not refused"
[[ "$err" == *'a phase 3 row that closes the plan gate, or comes after its Fix check, needs the check of the first phase 4 row'* ]] || fail "the close refusal names no rule: $err"
[[ "$(shasum -a 256 "$closing/decisions.tsv")" == "$before" ]] || fail "a refused close row changed decisions.tsv"
"$log" "$closing" 3 'Close the plan gate after round 1' why evidence done 2>/dev/null
[[ $? -eq 2 ]] || fail "a close row in the Close the plan gate form was not refused"
# The other close forms of past phase 3 rows.
for form in 'plan gate round 2 closed: 3 Act on items applied' 'plan gate round 1 closed by the lead: 3 Act on items' \
  'plan gate round on S0a and S0b closed (review-plan-2.md)' 'plan gate 2 judged and closed: 2 Act on items' \
  'plan gate 3 (output term redesign) closed: 4 Act on items fixed' 'L1 plan gate closed after round 2 and the lead fix check' \
  'default: plan gate closed; phase 4 starts later' 'plan gate fix check: 10 of 10 pass; gate closed' \
  'fix check of plan gate 1: 14 corrections applied, no added rule, gate closed' \
  'plan gate of the second refresh closed after round 2' 'plan gate 1, two lenses, closed' 'the gate is closed: plan gate 1' \
  'correction of the 20:36 plan gate closed row: round 2 has 4 items' 'default: the plan gate stays closed after the UI ruling' \
  'plan gate 1: 0 Act on, closed' 'plan gate 1: all closed' 'plan gate: now closed' 'plan gate closure'; do
  err="$("$log" "$closing" 3 "$form" 'Reverse: x' evidence done 2>&1)"
  [[ $? -eq 2 && "$err" == *'a phase 3 row that closes the plan gate, or comes after its Fix check, needs'* ]] || fail "the close row form was not refused by the close check: $form"
done
"$log" "$closing" 3 'plan gate 1 round 1 verdict: 3 Act on' why evidence done || fail "a round verdict row exits $?"
"$log" "$closing" 3 'do not close the plan gate yet' why evidence done || fail "a row that only names the close exits $?"
err="$("$log" "$closing" 3 'plan gate 1: 0 Act on; All closed' why evidence done 2>&1)"
[[ "$err" == *'these words read as a gate close: All closed'* ]] || fail "the close refusal does not print the clause: $err"
# A row that says what a later fix check does, or that the gate is open, and the other senses of close, closed, and gate.
free_rows=("plan gate 1: 3 Act on, none is critical, so the fix check closes the gate" 'plan gate 1: 3 Act on; the gate will then be closed'
  'cannot close the plan gate: 1.2 has no line' "the plan gate isn't closed" 'no close of the plan gate yet' 'no closure of the plan gate yet'
  'the lead may close the plan gate' 'the level is close to the gate threshold' 'the noise gate is closed below -40 dB'
  'plan gate 1 item 3: a failed listener add fails closed' 'plan gate 1: the code gate reads the detach closure')
for form in "${free_rows[@]}"; do
  "$log" "$closing" 3 "$form" why evidence done || fail "the row '$form' exits $?"
done
# A close that stands only in the result, with the gate there or in the decision.
for result in 'done: plan gate closed' 'closed'; do
  err="$("$log" "$closing" 3 'plan gate round 1: 3 Act on items applied' why evidence "$result" 2>&1)"
  [[ $? -eq 2 && "$err" == *'a phase 3 row that closes the plan gate, or comes after its Fix check, needs'* ]] || fail "a close in the result '$result' was not refused by the close check"
done
"$log" "$closing" 3 'plan gate round 1: 3 Act on' why evidence 'the gate closes after the fixes' || fail "a row with a close to come in its result exits $?"
"$log" "$closing" 3 'plan gate fix check ready: the lead can close the gate' why evidence done || fail "a row that says that the gate can close exits $?"
"$log" "$closing" 3 'plan gate round on s1 not yet closed' why evidence done || fail "a row that says the round is not yet closed exits $?"
"$log" "$closing" 3 'not plan gate closed' why evidence done || fail "a row that says not plan gate closed exits $?"
[[ "$(wc -l < "$closing/decisions.tsv")" -eq $((7 + ${#free_rows[@]})) ]] || fail "the near rows did not append, or a refused row did"
printf '\n## Fix check\n\n- 1.1 OK; new failure: none: x; control: logs/c8.log exit 1\n' >> "$closing/review-plan-1.md"
printf 'FAIL: x\n' > "$closing/logs/c8.log"
printf '# A\n\n## Acceptance criteria\n\n- C8: 6 s.\n\n## Unknowns\n\n| id | parent | question | resolver | answer | row |\n|---|---|---|---|---|---|\n| U1 | - | q | code | a | 2026-10-01T10:00 |\n' > "$closing/analysis.md"
"$log" "$closing" 3 'criterion change C8: old 5 s, new 6 s' why evidence done || fail "the criterion change row for C8 on the closing run exits $?"
"$log" "$closing" 3 'plan gate 1 closed after 2 rounds' why evidence done || fail "a close row after the C8 row exits $?"
# A criterion change row with a wrong key (plan gate 1 item 9) is cleared by a row that starts correcting row and names
# that key: once review-plan-1.md has its Fix check, that row is logged although the wrong key stays until it is appended.
# wk_run <name> <Fix check line>: phase 2 row, then a criterion change row for C8 that names (plan gate 1 item 9).
wk_run() {
  local d="$tmp/$1"
  mkdir -p "$d/logs"
  printf '# A\n\n## Acceptance criteria\n\n- C8: 5 s.\n\n## Unknowns\n\n| id | parent | question | resolver | answer | row |\n|---|---|---|---|---|---|\n| U1 | - | q | code | a | 2026-10-01T10:00 |\n' > "$d/analysis.md"
  printf '# P\n\nAgents: one.\n\n## Slices\n\n### S1\n\n- Check: x. Criteria: C8.\n' > "$d/plan.md"
  : > "$d/decisions.tsv"
  printf '# R\n\n## Act on\n\n1. (warning, x, read) A case. Invariant: the case. Siblings: none, grepped x.\n\n## Fix check\n\n%s\n' "$2" > "$d/review-plan-1.md"
  printf 'FAIL: x\n' > "$d/logs/c8.log"
  "$log" "$d" 2 'plan written' why evidence done || fail "$1: the phase 2 row exits $?"
  printf '# A\n\n## Acceptance criteria\n\n- C8: 6 s.\n\n## Unknowns\n\n| id | parent | question | resolver | answer | row |\n|---|---|---|---|---|---|\n| U1 | - | q | code | a | 2026-10-01T10:00 |\n' > "$d/analysis.md"
  "$log" "$d" 3 'criterion change C8 (plan gate 1 item 9): old 5 s, new 6 s' why evidence done || fail "$1: the criterion change row exits $?"
}
WKFIX='- 1.1 OK; new failure: none: x; control: logs/c8.log exit 1'
CORR='correcting row: (plan gate 1 item 9) of the C8 row is a wrong key; the real key is (plan gate 1 item 1)'
wk_run wk1 "$WKFIX"
"$log" "$tmp/wk1" 3 "$CORR" why evidence done || fail "a correcting row after the Fix check exits $?"
"$log" "$tmp/wk1" 3 'plan gate 1 closed after 2 rounds' why evidence done || fail "a close row after the correcting row exits $?"
wk_run wk2 '- 1.1 OK; new failure: none: x'
"$log" "$tmp/wk2" 3 "$CORR" why evidence done || fail "a correcting row exits $? when the line 1.1 has no control"
err="$("$log" "$tmp/wk2" 3 'plan gate 1 closed after 2 rounds' why evidence done 2>&1)"
[[ $? -eq 2 && "$err" == *'needs control:'* ]] || fail "the real item 1 of a correcting row has no control requirement: $err"
wk_run wk3 "$WKFIX"
err="$("$log" "$tmp/wk3" 3 'correcting row: a typo in the C8 row' why evidence done 2>&1)"
[[ $? -eq 2 && "$err" == *'log a row that starts correcting row'* ]] || fail "a correcting row that names no key was not refused: $err"
# A folder with no plan.md has no plan to check: the close row appends.
noplan="$tmp/noplan"
mkdir "$noplan"
: > "$noplan/decisions.tsv"
"$log" "$noplan" 3 'plan gate closed' why evidence done || fail "a close row of a folder with no plan.md exits $?"

# Once the review-plan-<n>.md with the highest number has a ## Fix check heading, each phase 3 row
# except a criterion change row runs the check of the first phase 4 row. Without the heading, or
# when a later round file has none, a phase 3 row appends.
# fix_run <name> <heading|none>: a run folder whose plan has a plan gate change for C6, whose
# analysis.md moved C6 after the first row, and whose review-plan-1.md has an Act on item.
fix_run() {
  local d="$tmp/$1"
  mkdir "$d"
  printf '# A\n\n## Acceptance criteria\n\n- C6: 5 s.\n\n## Unknowns\n\n| id | parent | question | resolver | answer | row |\n|---|---|---|---|---|---|\n| U1 | - | q | code | a | 2026-10-01T10:00 |\n' > "$d/analysis.md"
  printf '# P\n\nAgents: one.\n\n## Slices\n\n### S1\n\n- Check: x\n\n## Plan gate changes\n\n1. Act on 1: a case. Criteria: C6\n' > "$d/plan.md"
  : > "$d/decisions.tsv"
  printf '# R\n\n## Act on\n\n1. (warning, x, read) A case. Invariant: a. Siblings: none, grepped x.\n' > "$d/review-plan-1.md"
  [[ $2 == heading ]] && {
    printf '\n## Fix check\n\n- 1.1 pass: done; new failure: none: x; control: logs/c6.log exit 1.\n' >> "$d/review-plan-1.md"
    mkdir "$d/logs"
    printf 'FAIL: x\n' > "$d/logs/c6.log"
  }
  "$log" "$d" 2 'plan written' why evidence done || fail "$1: the phase 2 row exits $?"
  printf '# A\n\n## Acceptance criteria\n\n- C6: 6 s.\n\n## Unknowns\n\n| id | parent | question | resolver | answer | row |\n|---|---|---|---|---|---|\n| U1 | - | q | code | a | 2026-10-01T10:00 |\n' > "$d/analysis.md"
}
fix_run fixed heading
before="$(shasum -a 256 "$tmp/fixed/decisions.tsv")"
err="$("$log" "$tmp/fixed" 3 'fix check of the plan gate by an agent that did not write the fixes: 3 of 5 fixes wrong' 'the lead corrected them' evidence 'failed 3 of 5, corrected; gate closed' 2>&1)"
[[ $? -eq 2 && "$err" == *'criterion C6 of a plan gate change has no criterion change row'* ]] \
  || fail "a fix check row after the Fix check heading, with C6 unlogged, was not refused: $err"
[[ "$(shasum -a 256 "$tmp/fixed/decisions.tsv")" == "$before" ]] || fail "the refused fix check row changed decisions.tsv"
err="$("$log" "$tmp/fixed" 3 'C1 red bench at 94c6903a: exit 1' why evidence done 2>&1)"
[[ $? -eq 2 && "$err" == *'criterion C6 of a plan gate change has no criterion change row'* && "$err" == *'comes after its Fix check'* ]] \
  || fail "a non-close phase 3 row after the Fix check heading, with C6 unlogged, was not refused: $err"
[[ "$(shasum -a 256 "$tmp/fixed/decisions.tsv")" == "$before" ]] || fail "the refused non-close row changed decisions.tsv"
"$log" "$tmp/fixed" 3 'criterion change C6: old 5 s, new 6 s' why evidence done \
  || fail "a criterion change row after the Fix check heading exits $?"
[[ "$(wc -l < "$tmp/fixed/decisions.tsv")" -eq 2 ]] || fail "the criterion change row did not append"
fix_run unfixed none
"$log" "$tmp/unfixed" 3 'plan gate 1 round 1 verdict: 1 Act on' why evidence done || fail "a round verdict row with no Fix check heading exits $?"
fix_run round2 heading
printf '# R\n\n## Act on\n\n1. (warning, x, read) Again. Invariant: a. Siblings: none, grepped x.\n' > "$tmp/round2/review-plan-2.md"
"$log" "$tmp/round2" 3 'plan gate round 2 (doc lenses): act on 2 items' why evidence done \
  || fail "a round 2 verdict row, with the heading only in review-plan-1.md, exits $?"

# A phase 6 row runs scripts/check-plan.sh with no CHECK_PLAN_AT_PHASE4 value, the check of the land
# (check-governance.sh): an Act on item with no Siblings field refuses the row and keeps the --from
# file. A phase 2 row after the phase 3 row is no refusal, because only the phase 4 check tests the
# plan gate. The criterion change row of the gated run above is the case that skips the check.
# A round file of a run dated now has a Fixers line, and each fix item a Check field (check-plan.sh,
# fixers_cutoff). The Check path names no test, so each Fixers group costs 0 s.
fx_check="   Check: \`scripts/check-changed.sh --paths <<<\$'x'\`"
p6="$tmp/p6"
mkdir "$p6"
printf '# A\n\n## Unknowns\n\n| id | parent | question | resolver | answer | row |\n|---|---|---|---|---|---|\n| U1 | - | q | code | a | 2026-10-01T10:00 |\n' > "$p6/analysis.md"
printf '# P\n\nAgents: one.\n\n## Slices\n\n### S1\n\n- Check: x\n' > "$p6/plan.md"
: > "$p6/decisions.tsv"
: > "$p6/review-plan-1.md"
"$log" "$p6" 2 'plan written' why evidence done || fail "p6: the phase 2 row exits $?"
"$log" "$p6" 3 'plan gate closed' why evidence done || fail "p6: the phase 3 row exits $?"
"$log" "$p6" 4 'Slice S1 committed' why evidence done || fail "p6: the phase 4 row exits $?"
printf '# V\n\nFixers: A = 1.1.\n\n## Act on\n\n1. (warning, x, read) A case is missing. Invariant: each case has a test.\n%s\n' "$fx_check" > "$p6/review-diff-1.md"
printf '6\ncode gate 1 fix 1.1\nthe case\nevidence\nfixed\n' > "$tmp/p6row"
before="$(shasum -a 256 "$p6/decisions.tsv")"
err="$("$log" "$p6" --from "$tmp/p6row" 2>&1)"
code=$?
[[ $code -eq 2 ]] || fail "p6: an Act on item with no Siblings field: expected exit 2, got $code"
[[ "$err" == *'Siblings'* ]] || fail "p6: the refusal names no Siblings field: $err"
[[ "$(shasum -a 256 "$p6/decisions.tsv")" == "$before" ]] || fail 'p6: the refused phase 6 row changed decisions.tsv'
[[ -e "$tmp/p6row" ]] || fail 'p6: the refused --from file is gone'
printf '# V\n\nFixers: A = 1.1.\n\n## Act on\n\n1. (warning, x, read) A case is missing. Invariant: each case has a test. Siblings: none, grepped x. Criteria: none.\n%s\n' "$fx_check" > "$p6/review-diff-1.md"
"$log" "$p6" --from "$tmp/p6row" || fail "p6: the phase 6 row with both fields exits $?"
[[ "$(tail -n 1 "$p6/decisions.tsv" | cut -f2-)" == $'6\tcode gate 1 fix 1.1\tthe case\tevidence\tfixed' ]] || fail 'p6: no phase 6 row after the field came'
[[ ! -e "$tmp/p6row" ]] || fail 'p6: the --from file is still there after the append'
"$log" "$p6" 2 'plan changed late' why evidence done || fail "p6: the late phase 2 row exits $?"
"$log" "$p6" 6 'code gate 1 fix 1.1 again' 'the plan gate has no row after the late phase 2 row' evidence fixed || fail "p6: a phase 6 row after a late phase 2 row exits $?"

# The first phase 7 row of a run with a plan.md needs a line in the ## Fix check of the last
# review-diff-<n>.md for each Act on item of each round (a line that has the whole word <round>.<item>).
# A run with no Act on item, and a run whose first row is older than the rule, need none.
p7_run() { # <name> <first row time>: a run folder with a plan and two review rounds
  local d="$tmp/$1"
  mkdir "$d"
  printf '# A\n\n## Unknowns\n\n| id | parent | question | resolver | answer | row |\n|---|---|---|---|---|---|\n| U1 | - | q | code | a | 2026-10-01T10:00 |\n' > "$d/analysis.md"
  printf '# P\n\nAgents: one.\n\n## Slices\n\n### S1\n\n- Check: x\n' > "$d/plan.md"
  printf '%s\t2\tplan written\twhy\tevidence\tdone\n' "$2" > "$d/decisions.tsv"
  printf '# V\n\n## Act on\n\n1. (warning, x, read) One. Invariant: a. Siblings: none, grepped x. Criteria: none.\n2. (warning, x, read) Two. Invariant: a. Siblings: none, grepped x. Criteria: none.\n3. (warning, x, read) Three. Invariant: a. Siblings: none, grepped x. Criteria: none.\n' > "$d/review-diff-1.md"
  printf '# V\n\n## Act on\n\n1. (warning, x, read) Again. Invariant: a. Siblings: none, grepped x. Criteria: none.\n\n## Fix check\n\n- 1.1 OK: done; new failure: none: x.\n- 1.2 OK: done; new failure: none: x.\n- 2.1 OK: done; new failure: none: x.\n- 11.3 OK: another item; new failure: none: x.\n' > "$d/review-diff-2.md"
}
p7_run p7 "$(date +%FT%R)"
before="$(shasum -a 256 "$tmp/p7/decisions.tsv")"
err="$("$log" "$tmp/p7" 7 'criterion 1 verified' why evidence done 2>&1)"
code=$?
[[ $code -eq 2 && "$err" == *1.3* && "$err" != *1.1* ]] || fail "p7: a Fix check with no line for item 1.3: exit $code: $err"
[[ "$(shasum -a 256 "$tmp/p7/decisions.tsv")" == "$before" ]] || fail 'p7: the refused phase 7 row changed decisions.tsv'
printf -- '- 1.3 OK: done\n' >> "$tmp/p7/review-diff-2.md"
err="$("$log" "$tmp/p7" 7 'criterion 1 verified' why evidence done 2>&1)"
code=$?
[[ $code -eq 2 && "$err" == *1.3* && "$err" == *'new failure:'* && "$err" != *1.1* ]] || fail "p7: a line for 1.3 with no new failure part: exit $code: $err"
[[ "$(shasum -a 256 "$tmp/p7/decisions.tsv")" == "$before" ]] || fail 'p7: the phase 7 row with no new failure part changed decisions.tsv'
sed -i.bak 's/^- 1.3 OK: done$/&; new failure: none: x./' "$tmp/p7/review-diff-2.md" && rm "$tmp/p7/review-diff-2.md.bak"
"$log" "$tmp/p7" 7 'criterion 1 verified' why evidence done || fail "p7: a Fix check with a line for each item exits $?"
# A plan gate line with a deferred control (form b) refuses the first phase 7 row until its file exists.
p7_run p7-ctl "$(date +%FT%R)"
printf -- '- 1.3 OK; new failure: none: x.\n' >> "$tmp/p7-ctl/review-diff-2.md"
printf '# V\n\n## Act on\n\n1. (warning, x, read) One. Invariant: a. Siblings: none, grepped x.\n\n## Fix check\n\n- 1.1 OK; new failure: none: x; control: logs/c1.log after S1\n' > "$tmp/p7-ctl/review-plan-1.md"
printf '2026-11-02T00:00\t3\tcriterion change C1 (plan gate 1 item 1): old a, new b\twhy\tevidence\tdone\n' >> "$tmp/p7-ctl/decisions.tsv"
before="$(shasum -a 256 "$tmp/p7-ctl/decisions.tsv")"
err="$("$log" "$tmp/p7-ctl" 7 'criterion 1 verified' why evidence done 2>&1)"
code=$?
[[ $code -eq 2 && "$err" == *1.1* && "$err" == *logs/c1.log* ]] || fail "p7: a deferred control with no file: exit $code: $err"
[[ "$(shasum -a 256 "$tmp/p7-ctl/decisions.tsv")" == "$before" ]] || fail 'p7: the phase 7 row with a missing control file changed decisions.tsv'
mkdir "$tmp/p7-ctl/logs"; : > "$tmp/p7-ctl/logs/c1.log"
"$log" "$tmp/p7-ctl" 7 'criterion 1 verified' why evidence done || fail "p7: a deferred control with its file exits $?"
# A code gate line defers its log too, and the heading of its slice has a dot after the ID.
p7_run p7-dot "$(date +%FT%R)"
sed 's/^### S1$/### S1. The meter/' "$tmp/p7-ctl/plan.md" > "$tmp/p7-dot/plan.md"
printf -- '- 1.3 OK; new failure: none: x; control: logs/c3.log after S1\n' >> "$tmp/p7-dot/review-diff-2.md"
err="$("$log" "$tmp/p7-dot" 7 'criterion 1 verified' why evidence done 2>&1)"
code=$?
[[ $code -eq 2 && "$err" == *1.3* && "$err" == *logs/c3.log* ]] || fail "p7: a deferred log of the code gate with no file: exit $code: $err"
mkdir "$tmp/p7-dot/logs"; : > "$tmp/p7-dot/logs/c3.log"
"$log" "$tmp/p7-dot" 7 'criterion 1 verified' why evidence done || fail "p7: a deferred log of the code gate with its file exits $?"
# A run whose plan has a landings table of two rows: each phase 7 row runs the check, for the landing of the last
# - Branch: line of run.md. A criterion change row is exempt after the first one. A run with one row checks the first row only.
# The tree has a fake check-eval-keys.sh that passes.
mkdir -p "$tmp/ld/scripts" "$tmp/ld/.claude/skills/deliver/scripts"
cp "$(dirname "$log")/../../../../scripts/check-plan.sh" "$tmp/ld/scripts/"
printf '#!/bin/bash\n' > "$tmp/ld/scripts/check-eval-keys.sh"; chmod +x "$tmp/ld/scripts/check-eval-keys.sh"
ldlog="$tmp/ld/.claude/skills/deliver/scripts/log-decision.sh"; cp "$log" "$ldlog"
p7_land() { # <name> <rows of the table>
  p7_run "$1" "$(date +%FT%R)"
  printf -- '- 1.3 OK; new failure: none: x.\n' >> "$tmp/$1/review-diff-2.md"
  printf '# P\n\nAgents: one.\n\n## Slices\n\n| Landing | Branch | Lands | Slices |\n|---|---|---|---|\n%s\n\n### S1\n\n- Check: x\n\n### S2\n\n- Check: x\n' "$2" > "$tmp/$1/plan.md"
  printf '# V\n\n## Act on\n\n1. (warning, x, read) One. Invariant: a. Siblings: none, grepped x.\n\n## Fix check\n\n- 1.1 OK; new failure: none: x; control: logs/c2.log after S2\n' > "$tmp/$1/review-plan-1.md"
  printf '# R\n\n- Branch: main\n' > "$tmp/$1/run.md"
}
p7_land p7-land $'| 1 | main | none | S1 |\n| 2 | HEAD | none | S2 |'
"$ldlog" "$tmp/p7-land" 7 'criterion 1 verified' why evidence done || fail "p7: landing 1 with a missing control of landing 2 exits $?"
"$ldlog" "$tmp/p7-land" 7 'criterion 2 verified' why evidence done || fail "p7: the second phase 7 row of landing 1 exits $?"
printf -- '- Branch: HEAD\n' >> "$tmp/p7-land/run.md"
before="$(shasum -a 256 "$tmp/p7-land/decisions.tsv")"
err="$("$ldlog" "$tmp/p7-land" 7 'criterion 3 verified' why evidence done 2>&1)"
code=$?
[[ $code -eq 2 && "$err" == *logs/c2.log* ]] || fail "p7: landing 2 with its control missing, after a phase 7 row of landing 1: exit $code: $err"
[[ "$(shasum -a 256 "$tmp/p7-land/decisions.tsv")" == "$before" ]] || fail 'p7: the refused phase 7 row of landing 2 changed decisions.tsv'
printf '\n## Acceptance criteria\n\n- C1: a new text\n' >> "$tmp/p7-land/analysis.md"
printf '\n## Criteria map\n\nC1: S1\n' >> "$tmp/p7-land/plan.md"
"$ldlog" "$tmp/p7-land" 7 'criterion change C1: old none, new a new text' why evidence done || fail "p7: a criterion change row of landing 2 exits $?"
mkdir "$tmp/p7-land/logs"; : > "$tmp/p7-land/logs/c2.log"
"$ldlog" "$tmp/p7-land" 7 'criterion 3 verified' why evidence done || fail "p7: landing 2 with its control exits $?"
p7_land p7-one '| 1 | main | none | S1, S2 |'
mkdir "$tmp/p7-one/logs"; : > "$tmp/p7-one/logs/c2.log"
"$ldlog" "$tmp/p7-one" 7 'criterion 1 verified' why evidence done || fail "p7: a table with one row exits $?"
rm "$tmp/p7-one/logs/c2.log"
"$ldlog" "$tmp/p7-one" 7 'criterion 2 verified' why evidence done || fail "p7: the second phase 7 row with a one-row table exits $?"
p7_run p7-none "$(date +%FT%R)"
printf '# V\n\n## Consider\n\n- a nit\n' > "$tmp/p7-none/review-diff-1.md"
printf '# V\n\n## Consider\n\n- a nit\n' > "$tmp/p7-none/review-diff-2.md"
"$log" "$tmp/p7-none" 7 'criterion 1 verified' why evidence done || fail "p7: a run with no Act on item exits $?"
p7_run p7-old 2026-10-01T10:00
"$log" "$tmp/p7-old" 7 'criterion 1 verified' why evidence done || fail "p7: a run older than the rule exits $?"

# slice commit row with no control log: a phase 4 row in the commit form (slice IDs of the plan, then
# `committed`) is refused while a Fix check line of the last review-plan-<n>.md defers its control to
# logs/<file> after one of those slices and the file is missing. A row that is no commit row is not.
sc="$tmp/sc"
mkdir -p "$sc/logs"
printf '# A\n\n## Unknowns\n\n| id | parent | question | resolver | answer | row |\n|---|---|---|---|---|---|\n| U1 | - | q | code | a | 2026-10-01T10:00 |\n' > "$sc/analysis.md"
printf '# P\n\nAgents: one.\n\n## Slices\n\n### S1: one\n\n- Check: x\n\n### S2: two\n\n- Check: x\n\n### S3: three\n\n- Check: x\n\n### S10: ten\n\n- Check: x\n' > "$sc/plan.md"
{
  printf '# V\n\n## Act on\n\n'
  for i in 1 2 3; do printf '%s. (warning, x, read) Item %s. Invariant: a. Siblings: none, grepped x.\n' "$i" "$i"; done
  printf '\n## Fix check\n\n- 1.1 OK; new failure: none: x; control: logs/c1.log after S1\n- 1.2 OK; new failure: none: x; control: logs/c2.log after S2\n- 1.3 OK; new failure: none: x; control: logs/c10.log after S10\n'
} > "$sc/review-plan-1.md"
: > "$sc/decisions.tsv"
"$log" "$sc" 2 'plan written' why evidence done || fail "sc: the phase 2 row exits $?"
"$log" "$sc" 3 'plan gate closed' why evidence done || fail "sc: the phase 3 row exits $?"
sc_files() { rm -f "$sc"/logs/*; local f; for f in "$@"; do : > "$sc/logs/$f"; done; }
sc_refused() { # <name> <decision> <the file the refusal names> [<a file it must not name>]
  local before err code
  before="$(shasum -a 256 "$sc/decisions.tsv")"
  err="$("$log" "$sc" 4 "$2" why evidence done 2>&1)"
  code=$?
  [[ $code -eq 2 ]] || fail "sc: $1: expected exit 2, got $code: $err"
  [[ "$err" == *"$3"* && "$err" == *'log the commit row of'* ]] || fail "sc: $1: the refusal does not name $3 and the commit row: $err"
  [[ -z "${4:-}" || "$err" != *"$4"* ]] || fail "sc: $1: the refusal names $4: $err"
  [[ "$(shasum -a 256 "$sc/decisions.tsv")" == "$before" ]] || fail "sc: $1: the refused row changed decisions.tsv"
}
sc_passes() { # <name> <decision>
  local err
  err="$("$log" "$sc" 4 "$2" why evidence done 2>&1)" || fail "sc: $1: expected exit 0, got $?: $err"
}
sc_files
sc_refused 'S2 committed with no control file' 'S2 committed: c0f13b0e0 feat(capture): x' logs/c2.log logs/c1.log
sc_refused 'the slice word before the ID' 'slice S2 committed' logs/c2.log
sc_files c1.log c10.log
sc_refused 'S1 and S2 committed with only the S2 file missing' 'S1 and S2 committed: c0f13b0e0 x' logs/c2.log logs/c1.log
sc_refused 'S1, S2 committed with only the S2 file missing' 'slices S1, S2 committed' logs/c2.log
sc_refused 'S1, and S2 committed with only the S2 file missing' 'S1, and S2 committed: x' logs/c2.log
sc_refused 'S1 + S2 committed with only the S2 file missing' 'S1 + S2 committed: x' logs/c2.log
sc_passes 'S1 committed while only the S2 file is missing' 'S1 committed: c0f13b0e0 x'
sc_passes 'a row that says S2 not committed' 'S2 not committed: build lock held'
sc_passes 'a row that says S2 uncommitted' 'S2 uncommitted: build lock held'
sc_passes 'a plan change row of S2' 'plan change S2: new test name'
sc_passes 'a colon before committed' 'S2: the agent committed the test'
sc_files c1.log c2.log
sc_refused 'S10 committed with only the S10 file missing' 'S10 committed: c0f13b0e0 x' logs/c10.log logs/c1.log
sc_files c10.log c2.log
sc_passes 'S10 committed while only the S1 file is missing' 'S10 committed: c0f13b0e0 x'
sc_files c1.log c2.log c10.log
sc_passes 'S2 committed after its control file exists' 'S2 committed: c0f13b0e0 x'
# A range S<a> to S<b> names each slice from a to b in plan order, and a backticked ID counts. A part, a stage, or
# the red step of a slice before `committed` is no commit row of the slice.
sc_files c1.log c10.log
sc_refused 'S1 to S3 committed with only the S2 file missing' 'S1 to S3 committed: c0f13b0e0 x' logs/c2.log logs/c10.log
sc_refused 'a backticked slice ID' '`S2` committed: c0f13b0e0 x' logs/c2.log
sc_refused 'backticked IDs joined by and' 'slices `S1` and `S2` committed' logs/c2.log
sc_passes 'S2 part 1 committed' 'S2 part 1 committed: c0f13b0e0 x'
sc_passes 'S2 red test committed' 'S2 red test committed: c0f13b0e0 x'
sc_passes 'S2 stage A committed' 'S2 stage A committed: c0f13b0e0 x'

# A row of phase 5, 6, or 7 is refused while a slice with a screen check in plan.md has no passed verdict. The run starts at
# the cutoff of the rule. sv_plan <slices text> writes its plan.md.
sv="$tmp/.scratchpads/runs/sv"
mkdir -p "$sv/shots" "$tmp/shots"
: > "$sv/shots/a.png"; : > "$tmp/shots/root.png"
printf '# A\n\n## Unknowns\n\n| id | parent | question | resolver | answer | row |\n|---|---|---|---|---|---|\n| U1 | - | q | code | a | 2026-10-01T10:00 |\n\n## Acceptance criteria\n\n- C1: the meter moves.\n' > "$sv/analysis.md"
printf '## Act on\n\nNone.\n' > "$sv/review-plan-1.md"
sv_start=2027-01-01T00:00
sv_plan() { printf '# P\n\nAgents: one.\n\n## Slices\n\nC1.\n\n%b' "$1" > "$sv/plan.md"; }
sv_try() { # <name> <text of the refusal, empty for an accepted row> <phase> <decision> <result> [<phase>|<decision>|<result> of an earlier row ...]
  local name="$1" want="$2" phase="$3" dec="$4" res="$5" row p d r before err code
  shift 5
  printf 'ts\tphase\tdecision\twhy\tevidence\tresult\n' > "$sv/decisions.tsv"
  for row in '2|plan written|done' '3|plan gate closed|done' "$@"; do
    IFS='|' read -r p d r <<<"$row"
    printf '%s\t%s\t%s\tw Reverse: x\te\t%s\n' "$sv_start" "$p" "$d" "$r" >> "$sv/decisions.tsv"
  done
  before="$(shasum -a 256 "$sv/decisions.tsv")"
  err="$("$log" "$sv" "$phase" "$dec" 'w Reverse: x' e "$res" 2>&1)"
  code=$?
  if [[ -z "$want" ]]; then
    [[ $code -eq 0 ]] || fail "sv: $name: expected exit 0, got $code: $err"
  else
    [[ $code -eq 2 && "$err" == *"$want"* ]] || fail "sv: $name: expected exit 2 with '$want', got $code: $err"
    [[ "$(shasum -a 256 "$sv/decisions.tsv")" == "$before" ]] || fail "sv: $name: the refused row changed decisions.tsv"
  fi
}
sv_ok='4|S1 on screen|PASS, on screen, shots/a.png'
sv_open='4|S1 on screen|INCONCLUSIVE, on screen, the screen is locked'
sv_plan '### S1: a\n\n- On screen: x\n- Check: x\n\n### S2: b\n\n- Check: x\n'
for phase in 5 6 7; do
  sv_try "phase $phase with no verdict" 'S1: no verdict' $phase 'the step' done '4|S1 committed: c0f13b0e0 x|done'
  sv_try "phase $phase after a pass" '' $phase 'the step' done "$sv_ok"
  sv_try "a phase $phase row that gives the verdict itself" '' $phase 'S1 on screen' 'VERIFIED, on screen, shots/a.png' "$sv_open"
  sv_try "a phase $phase default row" '' $phase 'default: S1 lands with no on-screen check' default
done
sv_try 'a phase 4 commit row with no verdict' '' 4 'S1 committed: c0f13b0e0 x' done
sv_try 'a correcting row' '' 5 'correcting row (plan gate 1 item 1): x' done
for verdict in FAIL 'NOT VERIFIED' 'not verified' INCONCLUSIVE; do
  sv_try "$verdict and then phase 5" "S1: the last verdict is $(tr '[:upper:]' '[:lower:]' <<<"$verdict")" 5 cleanup done "$sv_ok" "4|S1 on screen|$verdict, on screen, shots/a.png"
done
sv_try 'a pass after an INCONCLUSIVE' '' 5 cleanup done "$sv_open" "$sv_ok"
sv_try 'a later row of S1 with no verdict' '' 5 cleanup done "$sv_ok" '4|S1 committed|done'
sv_try 'a verdict in the decision' '' 5 cleanup done '4|S1 on screen: VERIFIED, on screen, `shots/a.png`.|done'
sv_try 'a path with a colon after it' '' 5 cleanup done '4|S1 on screen|PASS, on screen, shots/a.png: the row shows the count'
sv_try 'other words before on screen' '' 5 cleanup done '4|S1: the new menu item, on screen, in the verify copy|PASS, on screen, shots/a.png'
sv_try 'other words in a later row' '' 5 cleanup done "$sv_ok" '4|S1: the head, on screen too|done'
sv_try 'a path from the repo root' '' 5 cleanup done '4|S1 on screen|PASS, on screen, shots/root.png'
sv_try 'an absolute path' '' 5 cleanup done "4|S1 on screen|PASS, on screen, $sv/shots/a.png"
sv_try 'a screenshot that does not exist' 'S1: no file shots/no.png' 5 cleanup done '4|S1 on screen|PASS, on screen, shots/no.png'
sv_try 'a folder as the screenshot' 'S1: no file shots' 5 cleanup done '4|S1 on screen|PASS, on screen, shots'
sv_try 'a verdict row that names no slice' 'S1: no verdict' 5 cleanup done '4|the panel|PASS, on screen, shots/a.png'
sv_try 'a verdict row of S10' 'S1: no verdict' 5 cleanup done '4|S10 on screen|PASS, on screen, shots/a.png'
sv_try 'a default row about a fix' 'S1: no verdict' 5 cleanup done '4|default: S1 lands with the on-screen fix of the label|default'
# With more than one verdict in a row, the worst one counts for each slice of the row.
sv_plan '### S1: a\n\n- On screen: x\n- Check: x\n\n### S2: b\n\n- On screen: x\n- Check: x\n'
pass='PASS, on screen, shots/a.png' open='INCONCLUSIVE, on screen, locked'
for result in "$pass; $open" "$open; $pass"; do
  sv_try "the result '$result'" $'S1: the last verdict is inconclusive\nS2: the last verdict is inconclusive' 5 cleanup done "4|S1 and S2 on screen|$result"
done
sv_try 'two passes in one row' '' 5 cleanup done "4|S1 and S2 on screen|$pass; $pass"
# The bullet forms, and a criteria map that sends an app slice to a screen check.
for bullet in 'On screen:' 'On screen, in the verify copy:' 'On the screen, in the verify copy:' 'On-screen check:' 'On screen (step 5):' 'On screen with the grid on:'; do
  sv_plan "### S1: a\n\n- $bullet x\n- Check: x\n"
  sv_try "the bullet '$bullet'" 'S1: no verdict' 5 cleanup done
done
sv_plan '### S1: a\n\n- On screen before the commit (no visible change)\n- Check: x\n'
sv_try 'a bullet that says no visible change' '' 5 cleanup done
sv_plan '### S1: a\n\n- Check: `Sources/DirigibleApp/A.swift`\n\n### S2: b\n\n- Check: x\n\n## Criteria map\n\n- C1: S1, S2, then screen check 1.\n'
sv_try 'a screen check of the criteria map' 'S1: no verdict' 5 cleanup done
sv_try 'the map check of S1 only' '' 5 cleanup done "$sv_ok"
# A slice that only a later landing names is not due at the present landing.
sv_plan '| Landing | Branch | Lands | Slices |\n|---|---|---|---|\n| 1 | `fix/a` | none | S1 |\n| 2 | `fix/b` | none | S2 |\n\n### S1: a\n\n- Check: x\n\n### S2: b\n\n- On screen: x\n- Check: x\n'
printf -- '- Branch: fix/a\n' > "$sv/run.md"
sv_try 'a screen slice of landing 2 at landing 1' '' 5 cleanup done '5|deslop|done'
printf -- '- Branch: fix/b\n' >> "$sv/run.md"
sv_try 'a screen slice of landing 2 at landing 2' 'S2: no verdict' 5 cleanup done '5|deslop|done'
rm "$sv/run.md"
# A run that starts before the cutoff, and a run with no plan.md, get no check.
sv_plan '### S1: a\n\n- On screen: x\n- Check: x\n'
sv_start=2026-12-31T23:59 sv_try 'a run from before the cutoff' '' 5 cleanup done
rm "$sv/plan.md"
sv_try 'a run with no plan.md' '' 5 cleanup done

# A phase 6 row that reports a fix check needs a line in the ## Fix check of the last review-diff-<n>.md
# for each Act on item that the row checks: a close row checks each item, another row checks the
# <round>.<item> words that equal an item (an "a to b" or "a-b" range of one round expanded), else each item.
# A row that only says the fix check is still to come needs none. A criterion change row skips the check.
fc_run() { # <name> <Act on item count> <Fix check lines or empty>: a run with a plan, dated now
  local d="$tmp/$1" i
  mkdir "$d"
  printf '# A\n\n## Unknowns\n\n| id | parent | question | resolver | answer | row |\n|---|---|---|---|---|---|\n| U1 | - | q | code | a | 2026-10-01T10:00 |\n\n## Acceptance criteria\n\n- C1: the meter moves.\n' > "$d/analysis.md"
  printf '# P\n\nAgents: one.\n\n## Slices\n\n### S1\n\n- Check: C1\n' > "$d/plan.md"
  printf '%s\t2\tplan written\twhy\tevidence\tdone\n' "$(date +%FT%R)" > "$d/decisions.tsv"
  {
    printf '# V\n\nFixers: A = 1.1'
    for ((i = 2; i <= $2; i++)); do printf ', 1.%s' "$i"; done
    printf '.\n\n## Act on\n\n'
    for ((i = 1; i <= $2; i++)); do printf '%s. (warning, x, read) Item %s. Invariant: a. Siblings: none, grepped x. Criteria: none.\n%s\n' "$i" "$i" "$fx_check"; done
    [[ -z "$3" ]] || printf '\n## Fix check\n\n%b' "$3"
  } > "$d/review-diff-1.md"
}
FCL='; new failure: none: x.\n'
fc_refused() { # <name> <run> <decision> <text the refusal has> [<text it must not have>]
  local before err code
  before="$(shasum -a 256 "$tmp/$2/decisions.tsv")"
  err="$("$log" "$tmp/$2" 6 "$3" 'why. Reverse: say so.' evidence done 2>&1)"
  code=$?
  [[ $code -eq 2 && "$err" == *"$4"* && ( -z "${5:-}" || "$err" != *"$5"* ) ]] || fail "fc: $1: exit $code: $err"
  [[ "$(shasum -a 256 "$tmp/$2/decisions.tsv")" == "$before" ]] || fail "fc: $1: the refused phase 6 row changed decisions.tsv"
}
fc_accepted() { # <name> <run> <decision>
  local rows
  rows="$(wc -l < "$tmp/$2/decisions.tsv")"
  "$log" "$tmp/$2" 6 "$3" 'why. Reverse: say so.' evidence done > /dev/null 2>&1 || fail "fc: $1: exit $?"
  [[ "$(wc -l < "$tmp/$2/decisions.tsv")" -eq $((rows + 1)) ]] || fail "fc: $1: no row appended"
}

# The rows of run architecture-audit-5 (decisions.tsv, 13:57 and 14:14), then its fix check row of 17:38, over a
# review-diff-1.md with one Act on item and no ## Fix check.
fc_run fc-a5 1 ''
printf '2026-11-18T13:57\t6\tcode gate round 1 verdict: 1 Act on item (two inline EditFailure text switches in ClipRenderWork and SplitWork), 4 Consider items, 1 refuted\twhy\tevidence\tdone\n2026-11-18T14:14\t6\tFix the Act-on item of code gate 1: one EditFailure text for clip render and split\twhy\tevidence\tfixed\n' >> "$tmp/fc-a5/decisions.tsv"
a5_row='fix check of the gate fix 73b26c497: the two conformances replace the two inline switches, drag is private(set), ImportWork keeps its own text'
fc_refused 'the audit-5 fix check row with no Fix check section' fc-a5 "$a5_row" 1.1
printf '\n## Fix check\n\n- 1.1 OK: the two conformances hold; new failure: none: the texts stay.\n' >> "$tmp/fc-a5/review-diff-1.md"
fc_accepted 'the audit-5 fix check row with the line of item 1.1' fc-a5 "$a5_row"

# Each form of a row that reports a fix check, and each close form, is refused while item 1.1 has no line.
fc_run fc-forms 1 ''
for form in 'fix check: the gate fix holds' 'fix check 1.1 to 1.9: all hold' 'Fix check of the gate fix: ok' 'the lead ran the fix check of 1.1: ok' \
  'code gate 1 fix check: ok' 'code gate round 1 fix check: ok' 'L2 code gate 1 fix check: ok' 'lead code gate 1 fix check: ok' \
  'G1 fix check: ok' 'L2 fix check: ok' 'code gate closed: the fix check passed' 'code gate round 2 closed' \
  'code gate L1 closed after the fix check' 'close the code gate' 'default: code gate closed' \
  'default close code gate 1 with the 9 fix commits, no round 2' 'code gate of landing 3 closed: round 1' 'code gate round 1 of S1 closed: one test added' \
  'The code gate of the drag preview is closed with no warning' 'code gate closed in name only: the gate is not closed yet' \
  'code gate 1: 0 Act on, all closed' 'the fix check holds and the code gate is closed'; do
  fc_refused "the row '$form'" fc-forms "$form" 1.1
done
fc_refused 'the clause that reads as a close' fc-forms 'code gate 1: 0 Act on; the Gate is closed' 'these words read as a gate close: the Gate is closed'
fc_refused 'a fix check row with no close' fc-forms 'fix check: the fix holds' 1.1 'read as a gate close'
# A row that says the fix check is still to come, or that is no report of one, needs no line.
for form in 'code gate round 1 verdict: 3 Act on, no critical; the lead runs the fix check' \
  'default: the work waits for the fix check' 'gate fix 1.2 committed before the fix check' \
  'code gate round 1 verdict: 2 Act on; the gate closes after the fixes' \
  'code gate round 1 verdict: 3 Act on, none is critical, so the fix check closes the gate' "code gate 1: 1.1 is open, so the gate isn't closed" \
  'fix check pending: gate fixes 1.1 committed' 'fix check of 1.1 to come after the build' 'fix check started' \
  'code gate 1 fix check waits for the lock' 'L2 fix check next' 'fix check of 1.1-1.1 is pending' \
  'fix check: pending' 'fix check 1.1 to 1.9 pending' 'fix check 1.3 to come' \
  'fix check of round 1 waits; the gate passes after it'; do
  fc_accepted "the row '$form'" fc-forms "$form"
done
fc_refused 'a gate-fix row with no item ID' fc-forms 'Fix the Act-on item of code gate 1' 'names no item'
# A to-come word with a result word in the fix check clause, or in a clause that names an item, is a report.
for form in 'fix check after the gate fix: 1.1 ok' 'fix check of 1.1 after the build: the fix holds' 'fix check pending; 1.1 fails'; do
  fc_refused "the row '$form'" fc-forms "$form" 1.1
done
sed 's/^- C1: the meter moves\./- C1: the meter moves at 24 fps./' "$tmp/fc-forms/analysis.md" > "$tmp/fc-forms/analysis.new" && mv "$tmp/fc-forms/analysis.new" "$tmp/fc-forms/analysis.md"
fc_accepted 'a criterion change row that names a fix check' fc-forms 'criterion change C1: old the meter moves, new the meter moves at 24 fps; fix check of 1.1'
fc_run fc-old 1 ''
printf '2026-10-01T10:00\t2\tplan written\twhy\tevidence\tdone\n' > "$tmp/fc-old/decisions.tsv"
fc_accepted 'a run older than the Fix check line rule' fc-old 'fix check of 1.1: ok'

# Two Act on items and a Fix check with the line of 1.1 only: a row checks the items that it names, else each item.
fc_run fc-two 2 "- 1.1 OK$FCL"
fc_accepted 'fix check of 1.1, the only line that exists' fc-two 'fix check of 1.1: ok'
fc_refused 'a fix check row that names no item' fc-two 'fix check: ok' 1.2 1.1
fc_refused 'fix check of 1.2' fc-two 'fix check of 1.2: ok' 1.2 1.1
fc_refused 'a close row' fc-two 'code gate closed: each fix holds' 1.2 1.1
# A row that says in a later clause that a gate is closed is a close row.
for form in 'code gate round 2: one critical, two important, and one warning are fixed, and four small folds are done; the gate is closed after its last round' \
  'code gate round 1: one warning and four nits, all fixed; no critical finding, so the gate is closed' 'code gate 1: no finding left. Gate closed' \
  'code gate round 1 verdict: 0 Act on, 1 dismissed; code gate closed' 'code gate round 1: two warnings; the plan gate is closed'; do
  fc_refused "the row '$form'" fc-two "$form" 1.2 1.1
done
for form in 'code gate round 2: one warning is fixed; the gate is not closed yet' 'code gate round 1: the docs pass runs before the gate is closed'; do
  fc_accepted "the row '$form'" fc-two "$form"
done

# A d.d word that is no item changes nothing, and a range of one round names each item between its ends.
fc_run fc-three 3 "- 1.1 OK$FCL- 1.2 OK$FCL"
fc_refused 'a close row with the word 1.5 s' fc-three 'code gate closed: under the 1.5 s budget' 1.3 1.2
fc_refused 'fix check of 1.1 to 1.3' fc-three 'fix check of 1.1 to 1.3: ok' 1.3 1.2
fc_refused 'fix check of the 2.5 s timeout' fc-three 'fix check of the 2.5 s timeout: ok' 1.3 1.2
fc_refused 'code gate 1 fix check' fc-three 'code gate 1 fix check: ok' 1.3 1.2
fc_accepted 'fix check of 1.1 and 1.2' fc-three 'fix check of 1.1 and 1.2: ok'
fc_run fc-range 3 "- 1.1 OK$FCL- 1.3 OK$FCL"
fc_refused 'fix check of 1.1 to 1.3, with no line for 1.2' fc-range 'fix check of 1.1 to 1.3: ok' 1.2 1.3
fc_accepted 'fix check of 1.3 on swift 6.2' fc-range 'fix check of 1.3 on swift 6.2: ok'
fc_refused 'fix check of 1.1-1.3, with no line for 1.2' fc-range 'fix check of 1.1-1.3: ok' 1.2 1.3
fc_refused 'fix check of 1.1 - 1.3, with no line for 1.2' fc-range 'fix check of 1.1 - 1.3: ok' 1.2 1.3
fc_accepted 'fix check of 1.1-1.1' fc-range 'fix check of 1.1-1.1: ok'

# A line with no new failure part refuses a row that checks its item. A row that names another item passes.
fc_run fc-parts 2 "- 1.1 OK$FCL- 1.2 OK\n"
fc_refused 'a line of 1.2 with no new failure part' fc-parts 'fix check of 1.2: ok' 'new failure:'
fc_accepted 'fix check of 1.1 beside a bad line of 1.2' fc-parts 'fix check of 1.1: ok'

# gate-fix row with no criterion change row: a row that fixes, checks, or closes an Act on item needs a criterion
# change row (from the first phase 6 row on) for each Criteria: ID of that item. The rows are a gate-fix row of phase 4
# or later once the run has a phase 6 row, a row that reports a fix check, and a code gate close row.
# gf_run <name> [no6]: round 1 with Act on items 1 (Criteria: C1), 2 (C5), and 3 (C4), a Fix check line for each, and
# the phase 6 row of the verdict (none with no6). gf_crit <run> <ID>: a criterion change row, appended as a raw row.
gf_run() {
  local d="$tmp/$1" i ts
  ts="$(date +%FT%R)"
  mkdir "$d"
  printf '# A\n\n## Unknowns\n\n| id | parent | question | resolver | answer | row |\n|---|---|---|---|---|---|\n| U1 | - | q | code | a | 2026-10-01T10:00 |\n\n## Acceptance criteria\n\n- C1: the meter moves.\n- C4: the meter fades.\n- C5: the meter stops.\n' > "$d/analysis.md"
  printf '# P\n\nAgents: one.\n\n## Slices\n\n### S1\n\n- Check: C1, C4, C5\n' > "$d/plan.md"
  printf '## Act on\n\nNone.\n' > "$d/review-plan-1.md"
  printf '%s\t2\tplan written\twhy\tevidence\tdone\n%s\t3\tplan gate closed\twhy\tevidence\tdone\n%s\t4\timplement\twhy\tevidence\tdone\n' "$ts" "$ts" "$ts" > "$d/decisions.tsv"
  [[ "${2:-}" == no6 ]] || printf '%s\t6\tcode gate round 1 verdict: 3 Act on items\twhy\tevidence\tdone\n' "$ts" >> "$d/decisions.tsv"
  {
    printf '# V\n\nFixers: A = 1.1, 1.2, 1.3.\n\n## Act on\n\n'
    i=0
    for id in C1 C5 C4; do
      i=$((i + 1)); printf '%s. (warning, x, read) Item %s. Invariant: a. Siblings: none, grepped x. Criteria: %s.\n%s\n' "$i" "$i" "$id" "$fx_check"
    done
    printf '\n## Fix check\n\n%b' "- 1.1 OK$FCL- 1.2 OK$FCL- 1.3 OK$FCL"
  } > "$d/review-diff-1.md"
}
gf_crit() { printf '%s\t6\tcriterion change %s: old a, new b\twhy\tevidence\tdone\n' "$(date +%FT%R)" "$2" >> "$tmp/$1/decisions.tsv"; }
gf_refused() { # <name> <run> <phase> <decision> <the ID the refusal names> [<an ID it must not name>]
  local before err code
  before="$(shasum -a 256 "$tmp/$2/decisions.tsv")"
  err="$("$log" "$tmp/$2" "$3" "$4" 'why. Reverse: say so.' evidence done 2>&1)"
  code=$?
  [[ $code -eq 2 && "$err" == *"has Criteria: $5, and no criterion change row for $5"* && ( -z "${6:-}" || "$err" != *"criterion change row for $6"* ) ]] || fail "gf: $1: exit $code: $err"
  [[ "$(shasum -a 256 "$tmp/$2/decisions.tsv")" == "$before" ]] || fail "gf: $1: the refused row changed decisions.tsv"
}
gf_accepted() { # <name> <run> <phase> <decision>
  local rows err
  rows="$(wc -l < "$tmp/$2/decisions.tsv")"
  err="$("$log" "$tmp/$2" "$3" "$4" 'why. Reverse: say so.' evidence done 2>&1)" || fail "gf: $1: exit $?: $err"
  [[ "$(wc -l < "$tmp/$2/decisions.tsv")" -eq $((rows + 1)) ]] || fail "gf: $1: no row appended"
}
gf_unnamed() { # <name> <run> <phase> <decision>: refused with the message of a row that names no item, no row appended
  local before err code
  before="$(shasum -a 256 "$tmp/$2/decisions.tsv")"
  err="$("$log" "$tmp/$2" "$3" "$4" 'why. Reverse: say so.' evidence done 2>&1)"
  code=$?
  [[ $code -eq 2 && "$err" == *'names no item'* && "$err" == *'<round>.<item> ID'* && "$err" == *'not or nothing'* ]] || fail "gf: $1: exit $code: $err"
  [[ "$(shasum -a 256 "$tmp/$2/decisions.tsv")" == "$before" ]] || fail "gf: $1: the refused row changed decisions.tsv"
}
gf_unknown() { # <name> <run> <phase> <decision> <the ID the refusal names> [<an ID it must not name>]: refused, no row appended
  local before err code
  before="$(shasum -a 256 "$tmp/$2/decisions.tsv")"
  err="$("$log" "$tmp/$2" "$3" "$4" 'why. Reverse: say so.' evidence done 2>&1)"
  code=$?
  [[ $code -eq 2 && "$err" == *"names $5, which is no Act on item"* && "$err" == *'<round>.<item> ID'* && ( -z "${6:-}" || "$err" != *"$6"*", which"* ) ]] || fail "gf: $1: exit $code: $err"
  [[ "$(shasum -a 256 "$tmp/$2/decisions.tsv")" == "$before" ]] || fail "gf: $1: the refused row changed decisions.tsv"
}
gf_run gf
gf_refused 'a gate-fix row of item 1.1' gf 6 'code gate 1 fix 1.1: grade.py prints the unasked line' C1 C5
gf_refused 'the same row logged as phase 4 (a relabel)' gf 4 'code gate 1 fix 1.1: grade.py prints the unasked line' C1 C5
gf_refused 'fix 1.2 committed' gf 6 'code gate 1 fix 1.2 committed 5fc2690aa: the meter stops' C5 C1
gf_refused 'Code gate 1 item 1.3 fixed' gf 6 'Code gate 1 item 1.3 fixed: the meter fades' C4 C1
gf_refused 'a fix check row of item 1.2' gf 6 'fix check of 1.2: holds' C5 C1
gf_refused 'a code gate close row' gf 6 'code gate closed after round 1 and the fix check: the fixes hold' C1
gf_accepted 'a verdict row with Act on items and no number' gf 6 'code gate round 1 verdict: 9 Act on items'
gf_accepted 'a probe row with Act on 3 and no fix verb' gf 6 'Quit Now probe of Act on 3: the window closes'
gf_accepted 'a judged row that names Act on items and no fix verb' gf 6 'code gate 1 judged: Act on 1 and 2 valid, Act on 3 refuted'
gf_accepted 'a start form with an item and no fix verb' gf 6 'code gate 1 Act on 1: grade.py prints the unasked line'
gf_crit gf C5
gf_accepted 'fix 1.2 committed after the row of C5' gf 6 'code gate 1 fix 1.2 committed 5fc2690aa: the meter stops'
gf_refused 'fix 1.1 committed while only item 1.1 lacks its row' gf 6 'code gate 1 fix 1.1 committed 5fc2690aa: the meter moves' C1 C5
gf_accepted 'the fix check row of item 1.2 after the row of C5' gf 6 'fix check of 1.2: holds'
gf_refused 'a close row while C1 and C4 have no row' gf 6 'code gate closed after round 1 and the fix check: the fixes hold' C1
gf_crit gf C1; gf_crit gf C4
gf_accepted 'the gate-fix row of item 1.1 after the rows of C1, C4, and C5' gf 6 'code gate 1 fix 1.1: grade.py prints the unasked line'
gf_accepted 'the phase 4 relabel after the rows' gf 4 'code gate 1 fix 1.1: grade.py prints the unasked line'
gf_accepted 'a code gate close row after the rows' gf 6 'code gate closed after round 1 and the fix check: the fixes hold'
# A run with no phase 6 row has no code gate yet: its phase 4 row gets no criterion row check.
gf_run gf-no6 no6
gf_accepted 'fix 1.1 committed at phase 4 in a run with no phase 6 row' gf-no6 4 'code gate 1 fix 1.1 committed: the meter moves'
# A gate-fix row also needs the Fix check line of its item once the round file has a Fix check heading.
gf_run gf-fix
sed -i '' '/^- 1.2 OK/d' "$tmp/gf-fix/review-diff-1.md"
# The refusal gives the criterion change row hint only when a criterion change row is missing.
crit_hint='need the criterion change row of each Criteria ID'
err="$("$log" "$tmp/gf-fix" 6 'code gate 1 fix 1.1 committed 5fc2690aa: the meter moves' 'why. Reverse: say so.' evidence done 2>&1)"
[[ $? -eq 2 && "$err" == *"$crit_hint"* ]] || fail "gf: the refusal of a missing criterion change row has no row hint: $err"
gf_crit gf-fix C1; gf_crit gf-fix C5; gf_crit gf-fix C4
err="$("$log" "$tmp/gf-fix" 6 'code gate 1 fix 1.2 committed 5fc2690aa: the meter stops' 'why. Reverse: say so.' evidence done 2>&1)"
[[ $? -eq 2 && "$err" == *'no ## Fix check line for the Act on item(s) 1.2'* ]] || fail "gf: a gate-fix row of item 1.2 with no Fix check line: $err"
[[ "$err" != *"$crit_hint"* ]] || fail "gf: a Fix check line refusal gives the criterion change row hint: $err"
gf_accepted 'a gate-fix row of item 1.1, which has its Fix check line' gf-fix 6 'code gate 1 fix 1.1 committed 5fc2690aa: the meter moves'
gf_run gf-nofc
sed -i '' '/^## Fix check/,$d' "$tmp/gf-nofc/review-diff-1.md"
gf_crit gf-nofc C5
gf_accepted 'a gate-fix row of item 1.2 with no Fix check heading yet' gf-nofc 6 'code gate 1 fix 1.2 committed 5fc2690aa: the meter stops'
# The strict form (gate_fix_forms): a gate-fix row names its items as <round>.<item> IDs in its first clause, before the
# first colon: one ID, a list joined by `,` or `and`, or a range with `-` or `to`. With not or nothing before the fix
# verb, the first clause names no item.
gf_run gf-forms
gf_refused 'Act on 1.2 is item 1.2' gf-forms 6 'Act on 1.2 fixed: the meter stops' C5 C1
gf_refused 'gate fix 1.3' gf-forms 6 'Code gate fix 1.3: the meter fades' C4 C1
gf_accepted 'Act on 2 not fixed' gf-forms 6 'Act on 2 not fixed: the build lock held'
gf_accepted 'nothing to fix for Act on 2' gf-forms 6 'nothing to fix for Act on 2, the test holds'
gf_accepted 'an ID with not before the fix verb' gf-forms 6 'code gate 1 item 1.2 not fixed: the build lock held'
gf_accepted 'a start form whose next clause says not fixed' gf-forms 6 'code gate 1 Act on 2: not fixed, the build lock held'
gf_accepted 'a verdict row with a count of Act on items' gf-forms 6 'code gate round 1 verdict: 9 Act on items'
gf_accepted 'a row for a slice that names a count of items' gf-forms 4 'S3 committed: the 2 items of the list'
gf_accepted 'an item that is on screen' gf-forms 6 'code gate 1 item 7 on screen (verify-this): back to Phase 4 for a test-first fix'
gf_accepted 'a default row that names gate_fix_items with act on text' gf-forms 6 'default: code gate 1 item 1 also widens the start form of gate_fix_items (no code, a landing label, round after gate, a comma before act on, a parenthesis before the colon), beyond the forms the review item lists'
gf_accepted 'a count row with fixes as a noun' gf-forms 6 'code gate round 1: 7 Act on items (gain ceiling of the monitor, four doc and naming fixes), 1 Consider and 1 Noted to later items, 3 dismissed'
gf_run gf-noact
printf '## Act on\n\nNone.\n' > "$tmp/gf-noact/review-diff-1.md"
gf_accepted 'a count of Act on items in a run with no Act on item' gf-noact 6 'code gate 1 fix: the 7 Act on items of review-diff-1.md'
gf_crit gf-forms C1
gf_refused 'a list 1.1 and 1.2' gf-forms 6 'code gate 1 fix 1.1 and 1.2: the meter moves and stops' C5 C1
gf_crit gf-forms C5
gf_refused 'a list 1.2, 1.3' gf-forms 6 'code gate 1 fix 1.2, 1.3 committed: the meter stops and fades' C4 C5
gf_refused 'a range 1.1-1.3' gf-forms 6 'code gate 1 fix 1.1-1.3: the meter' C4 C1
gf_refused 'gate fix 1.1 to 1.3' gf-forms 6 'Gate fix 1.1 to 1.3 in one commit' C4 C5
gf_crit gf-forms C4
gf_accepted 'a range 1.1-1.3 after the rows of C1, C4, and C5' gf-forms 6 'code gate 1 fix 1.1-1.3: the meter'
gf_accepted 'a fix check row after the rows' gf-forms 6 'code gate 1 fix check: the gate fix holds'
gf_accepted 'a close row with a fix verb and act on after the rows' gf-forms 6 'code gate closed: each fix committed, and the act on items hold'

# The row names exactly the items of its IDs. Each item has its own Criteria ID, the row is refused for the ID of each item
# in turn, and accepted after the last row. A row that misses an item is accepted too early, and a row that names an extra
# item stays refused.
gf_items_run() { # <name> <rounds> [<round>.<item>=<ID> ...]: nine Act on items in each round file; an item with no pair has none
  local d="$tmp/$1" rounds="$2" r n spec id ids="" crit="" ts
  shift 2
  mkdir "$d"
  ts="$(date +%FT%R)"
  for spec in "$@"; do id="${spec#*=}"; ids+="$id "; crit+="- $id: the meter moves.\n"; done
  printf '# A\n\n## Unknowns\n\n| id | parent | question | resolver | answer | row |\n|---|---|---|---|---|---|\n| U1 | - | q | code | a | 2026-10-01T10:00 |\n\n## Acceptance criteria\n\n%b' "$crit" > "$d/analysis.md"
  printf '# P\n\nAgents: one.\n\n## Slices\n\n### S1\n\n- Check: %s\n' "${ids// /, }" > "$d/plan.md"
  printf '## Act on\n\nNone.\n' > "$d/review-plan-1.md"
  printf '%s\t2\tplan written\twhy\tevidence\tdone\n%s\t3\tplan gate closed\twhy\tevidence\tdone\n%s\t4\timplement\twhy\tevidence\tdone\n%s\t6\tcode gate round 1 verdict: 9 Act on items\twhy\tevidence\tdone\n' "$ts" "$ts" "$ts" "$ts" > "$d/decisions.tsv"
  for ((r = 1; r <= rounds; r++)); do
    printf '# V\n\nFixers: A = %s.1, %s.2, %s.3, %s.4, %s.5, %s.6, %s.7, %s.8, %s.9.\n\n## Act on\n\n' "$r" "$r" "$r" "$r" "$r" "$r" "$r" "$r" "$r" > "$d/review-diff-$r.md"
    for n in 1 2 3 4 5 6 7 8 9; do
      id=none
      for spec in "$@"; do [[ "${spec%%=*}" == "$r.$n" ]] && id="${spec#*=}"; done
      printf '%s. (warning, x, read) Item %s. Invariant: a. Siblings: none, grepped x. Criteria: %s.\n%s\n' "$n" "$n" "$id" "$fx_check" >> "$d/review-diff-$r.md"
    done
  done
}
gf_row_items=0
gf_names() { # <rounds> <decision> <round>.<item> ...: the row names exactly these items (item n of round r has the ID C<9(r-1)+n>)
  local rounds="$1" dec="$2" r n w specs=() run
  shift 2
  gf_row_items=$((gf_row_items + 1)); run="gf-items-$gf_row_items"
  for ((r = 1; r <= rounds; r++)); do for n in 1 2 3 4 5 6 7 8 9; do specs+=("$r.$n=C$((9 * (r - 1) + n))"); done; done
  gf_items_run "$run" "$rounds" "${specs[@]}"
  for w; do
    r="${w%.*}" n="${w#*.}"
    gf_refused "$dec: item $w" "$run" 6 "$dec" "C$((9 * (r - 1) + n))"
    gf_crit "$run" "C$((9 * (r - 1) + n))"
  done
  gf_accepted "$dec: after the row of each item" "$run" 6 "$dec"
}
gf_names 1 'code gate 1 fix 1.3: grade.py verdict exits 2 when the old or the new set has no row' 1.3
gf_names 1 'code gate 1 fix 1.2, 1.4: the meter stops' 1.2 1.4
gf_names 1 'code gate 1 fixes 1.2 and 1.5 done: the meter stops' 1.2 1.5
gf_names 1 'code gate 1 fix 1.2 to 1.5: the meter stops' 1.2 1.3 1.4 1.5
gf_names 1 'code gate 1 fix 1.6-1.8 applied: the meter stops' 1.6 1.7 1.8
gf_names 2 'code gate 2 fix 2.1 and 1.9: the meter stops' 1.9 2.1
# A hyphen makes a range only between two IDs: a signed number, a hyphenated word, and a hyphen after a comma name no item.
gf_names 1 'code gate 1 fix 1.2 - 1.4: stops' 1.2 1.3 1.4
gf_names 1 'code gate 1 fix 1.1 (-1.3 dB): the gain floor' 1.1
gf_names 1 'code gate 1 fix 1.1 (swift-6.2): compiles' 1.1
gf_names 1 'code gate 1 fix 1.1 for PR-1.2: compiles' 1.1
gf_names 1 'code gate 1 fix 1.2, - 1.4: stops' 1.2 1.4
# act-on and items are heads alone; not after the fix verb keeps the IDs; a dot after an ID ends a sentence.
gf_names 1 'Act-on 1.2 fixed: the meter stops' 1.2
gf_names 1 'Items 1.2 and 1.3 fixed: the meter stops' 1.2 1.3
gf_names 1 'code gate 1 fix 1.2 committed, not the docs: the meter stops' 1.2
gf_names 1 'code gate 1 fix 1.3. The meter stops' 1.3
# A range across two rounds names only its two end IDs.
gf_names 2 'code gate 2 fix 1.2 to 2.5: the meter stops' 1.2 2.5
# Nine items, each with its own Criteria ID and no criterion change row: a row that names an item is refused for its ID.
gf_items_run gf-strict 1 1.1=C1 1.2=C2 1.3=C3 1.4=C4 1.5=C5 1.6=C6 1.7=C7 1.8=C8 1.9=C9
# An excluded word counts only as a whole word.
gf_refused 'RawVerdict is no verdict word' gf-strict 6 'code gate 1 fix 1.4, RawVerdict case: the meter stops' C4
gf_refused 'scaffold is no fold word' gf-strict 6 'code gate 1 fix 1.5 in the scaffold: the meter stops' C5
gf_refused 'enclosed is no closed word' gf-strict 6 'code gate 1 fix 1.6, enclosed test: the meter stops' C6
gf_refused 'colored step is no red step' gf-strict 6 'code gate 1 fix 1.7, colored step: the meter stops' C7
gf_refused 'fix checker is no fix check' gf-strict 6 'code gate 1 fix 1.8 and the fix checker: the meter stops' C8
# An excluded word in the first clause makes no gate-fix row (phase 4, so no fix check or close check runs).
gf_accepted 'verdict in the first clause' gf-strict 4 'code gate 1 verdict on the fixes: 3 Act on items'
gf_accepted 'fix check in the first clause' gf-strict 4 'code gate 1 fix check done: the gate fix holds'
gf_accepted 'closed in the first clause' gf-strict 4 'code gate closed, each fix done: the fixes hold'
gf_accepted 'fold in the first clause' gf-strict 4 'Fold 1.2 committed, as the Act on items ask: the label moves'
gf_accepted 'a fold head' gf-strict 4 'code gate fix 3 (fold): 0d566069d the Settings check reads a plain file'
gf_accepted 'red step in the first clause' gf-strict 4 'Gate fix red step: theProgressSheetCountsTheFilesOfTheJob (item 7) passed on the unfixed code'
# The same word after the colon does not count.
gf_unnamed 'verdict after the colon' gf-strict 6 'code gate 1 item 3 fixed in b643a83: grade.py verdict exits 2 when the old or the new set has no row'
gf_unnamed 'fix check after the colon' gf-strict 6 'code gate fix 6: the Fix check section of lead-judgment.md says where the lead writes the result'
gf_unnamed 'closed after the colon' gf-strict 6 'code gate 1 fix done: the gate closed'
gf_unnamed 'fold after the colon' gf-strict 6 'code gate 1 fixes committed: fold the menu into the bar'
gf_unnamed 'red step after the colon' gf-strict 6 'code gate 1 fix committed: the red step failed first'
# Each fix verb and each gate word, in rows that name no ID.
gf_unnamed 'Fixed code gate 1 item 2' gf-strict 6 'Fixed code gate 1 item 2: the meter stops'
gf_unnamed 'Item 2 of code gate 1 fixed' gf-strict 6 'Item 2 of code gate 1 fixed: the meter stops'
gf_unnamed 'item as the only gate word' gf-strict 6 'Item 2 fixed: the meter stops'
gf_unnamed 'act on as the only gate word' gf-strict 6 'Act on 2 fixed: the meter stops'
gf_unnamed 'fixes' gf-strict 6 'code gate 1 fixes: the meter stops'
gf_unnamed 'done' gf-strict 6 'code gate 1 item 2 done: one EventGate'
gf_unnamed 'applied' gf-strict 6 'code gate item 3 applied: a failed grep'
gf_unnamed 'committed' gf-strict 6 'Code gate 1 item 4 time case committed: 8e45ab1ca'
gf_unnamed 'a fix count' gf-strict 6 'L1 gate fix 3 commit 7894699c: the take feed restarts'
gf_unnamed 'a count of the Act on items' gf-strict 6 'code gate 1 fix: the 7 Act on items of review-diff-1.md, 3b9ed7d16..d3f9764bb'
gf_unnamed 'IDs after the colon' gf-strict 6 'code gate 1 fix: 1.2 and 1.3 done'
gf_unnamed 'item numbers in words' gf-strict 6 'Code gate 1 items 2 to 6, 9, and nit 7 committed: cb48b18bd'
gf_unnamed 'a nit number' gf-strict 6 'code gate 1 nit 7 fixed: the label moves'
gf_unnamed 'fixes verified' gf-strict 6 'code gate round 2 fixes verified: c80c63342, cd7f4fece (items 1 to 5)'
# A row with no fix verb or no gate word is no gate-fix row: it names no item, also with an ID.
gf_accepted 'a deferred row' gf-strict 6 'code gate 1 item 4: no code change, a later item'
gf_accepted 'an ID and no fix verb' gf-strict 6 'code gate 1.4: no code change, a later item'
gf_accepted 'fix inside a longer word' gf-strict 6 'code gate 1 item 1 widens gate_fix_items'
gf_accepted 'a fix verb and an ID with no gate word' gf-strict 4 'S3 committed 1.5 s faster: the meter moves'
# An ID that is no Act on item is refused with its name; a range stops at the last item of its round.
gf_unknown 'an ID past the last item' gf-strict 6 'code gate 1 fix 1.12: the meter' 1.12
gf_unknown 'a list with one unknown ID' gf-strict 6 'code gate 1 fix 1.2, 2.4: the meter' 2.4 1.2
gf_unknown 'a range to a large number' gf-strict 6 'code gate 1 fix 1.8 to 1.999999999: the meter' 1.999999999 1.8
gf_unknown 'a repeated unknown ID is named once' gf-strict 6 'code gate 1 fix 1.12, 1.12: the meter' 1.12
# Act on items 1, 2, and 4 (C1, C5, C4): a range names only the items that exist, so the ID 1.3 stays unknown.
gf_run gf-gap
sed -i '' 's/^3\. /4. /; s/^- 1\.3 OK/- 1.4 OK/; s/^Fixers: A = 1\.1, 1\.2, 1\.3\.$/Fixers: A = 1.1, 1.2, 1.4./' "$tmp/gf-gap/review-diff-1.md"
gf_unknown 'a range over a gap and the gap ID' gf-gap 6 'code gate 1 fix 1.1 to 1.4, 1.3: the meter' 1.3 1.4
for id in C1 C5 C4; do
  gf_refused "a range over a gap, $id" gf-gap 6 'code gate 1 fix 1.1 to 1.4: the meter' "$id"
  gf_crit gf-gap "$id"
done
gf_accepted 'a range over a gap after the rows of 1.1, 1.2, and 1.4' gf-gap 6 'code gate 1 fix 1.1 to 1.4: the meter'
# gate-fix is no head and no fix verb, close after a head is an excluded word, and nothing before the fix verb names no item.
for dec in 'code gate L2 gate-fix stopped at 6321e7c79: items 4, 7, and 10 are not committed' \
  'Gate-fix agent of code gate 1 done: it handed back' 'code gate 1 fixes committed, close the gate: ok' \
  'code gate 1 item 1.2 nothing to fix: the premise was wrong'; do
  gf_accepted "no gate-fix row: $dec" gf-strict 4 "$dec"
done
# A gate-fix row starts with a gate head: an optional landing label, then code gate, gate, item, items, act on, or a fix
# verb with a gate word. In this check a hyphen is a word letter, so gate-fix, fix-check, and red-step are one word.
for dec in 'eval pass of reflect rule 8 after the last gate fix (812e5b1ec to 8e45ab1ca, folder eval-final, tag f1): verdict PASS, no revert' \
  'deslop of the gate-fix commits c0b52b586..72a9c1c77: no change, no commit' 'wiki items 1649, 1652, 1665 moved from later to done' \
  'rebased the run branch on origin/main before the gate fixes' 'Gate-fix locked steps handed back: gatefix-locked.sh runs' \
  'Phase 7 done for all Act on items: every criterion verified' 'close the code gate after the fixes: ok' \
  'code gate 1 folded nits committed as 81dd8ea0e (test(with-lock): probe caller fds)' \
  'Code gate round 1 folds committed as 05e59e654 docs(studio): tighten docs' 'code gate 1 fix-check done: ok' \
  'Gate fix red-step: test passed on unfixed code' 'Fix the artwork flake in the test: await the import job task' \
  'fix(l10n): correct the rewritten message translations (commit ab3cda2d0)'; do
  gf_accepted "no gate-fix row: $dec" gf-strict 4 "$dec"
done
gf_unnamed 'a landing label before the head' gf-strict 6 'L2 gate 1 item 1 fixed: committed 9da3b341'
gf_refused 'a landing label before the head, with an ID' gf-strict 6 'L2 code gate 1 fix 1.2: the meter stops' C2 C1

# The first phase 4 row copies analysis.md to analysis-gate.md when that file is absent and the run
# has no phase 4 row. After that, a criterion line of analysis.md that differs from the copy, or
# is gone, needs a criterion change row that names its ID as a whole word, logged after the first
# phase 4 row. A run with phase 4 rows and no copy is older than the rule and needs none.
g10_run() { # <name>: a run folder that is ready for its first phase 4 row
  local d="$tmp/$1"
  mkdir "$d"
  printf '# A\n\n## Unknowns\n\n| id | parent | question | resolver | answer | row |\n|---|---|---|---|---|---|\n| U1 | - | q | code | a | 2026-10-01T10:00 |\n\n## Acceptance criteria\n\n- C1: the meter moves.\n- C12: the file is saved.\n- C2: the file is read.\n\n## Other\n\n- C9: not a criterion.\n' > "$d/analysis.md"
  printf '# P\n\nAgents: one.\n\n## Slices\n\n### S1\n\n- Check: C1 C2 C3 C12\n' > "$d/plan.md"
  : > "$d/decisions.tsv"
  : > "$d/review-plan-1.md"
  "$log" "$d" 2 'plan written' why evidence done || fail "g10: the phase 2 row exits $?"
  "$log" "$d" 3 'plan gate closed' why evidence done || fail "g10: the phase 3 row exits $?"
}
g10_run g10
[[ ! -e "$tmp/g10/analysis-gate.md" ]] || fail 'g10: analysis-gate.md exists before the first phase 4 row'
"$log" "$tmp/g10" 4 'Slice S1 committed' why evidence done || fail "g10: the first phase 4 row exits $?"
cmp -s "$tmp/g10/analysis.md" "$tmp/g10/analysis-gate.md" || fail 'g10: the first phase 4 row did not copy analysis.md to analysis-gate.md'
sed 's/^- C1: the meter moves\./- C1: the meter moves at 24 fps./' "$tmp/g10/analysis-gate.md" > "$tmp/g10/analysis.md"
before="$(shasum -a 256 "$tmp/g10/decisions.tsv")"
err="$("$log" "$tmp/g10" 4 'Slice S3 committed' why evidence done 2>&1)"
code=$?
[[ $code -eq 2 && "$err" == *'criterion C1 '* && "$err" != *'criterion C12 '* && "$err" != *'criterion C2 '* && "$err" == *'a default, a wording pick, a fix'* ]] ||
  fail "g10: a changed C1 with no row: exit $code: $err"
[[ "$(shasum -a 256 "$tmp/g10/decisions.tsv")" == "$before" ]] || fail 'g10: the refused phase 4 row changed decisions.tsv'
"$log" "$tmp/g10" 6 'fix item 1' why evidence fixed 2>/dev/null
[[ $? -eq 2 ]] || fail 'g10: a phase 6 row with a changed C1 and no row was not refused'
"$log" "$tmp/g10" 4 'criterion change C12: old saved, new saved twice' why evidence done 2>/dev/null
[[ $? -eq 2 ]] || fail "g10: a criterion change row for the unedited C12 exits $?"
err="$("$log" "$tmp/g10" 4 'Slice S3 committed' why evidence done 2>&1)"
code=$?
[[ $code -eq 2 && "$err" == *'criterion C1 '* ]] || fail "g10: a row for C12 stood for the changed C1: exit $code: $err"
"$log" "$tmp/g10" 4 'criterion change C1: old the meter moves, new the meter moves at 24 fps' why evidence done ||
  fail "g10: the criterion change row for C1 exits $?"
"$log" "$tmp/g10" 4 'Slice S3 committed' why evidence done || fail "g10: a phase 4 row after the C1 row exits $?"
sed '/^- C2: /d' "$tmp/g10/analysis.md" > "$tmp/g10/analysis.new" && mv "$tmp/g10/analysis.new" "$tmp/g10/analysis.md"
err="$("$log" "$tmp/g10" 4 'Slice S4 committed' why evidence done 2>&1)"
code=$?
[[ $code -eq 2 && "$err" == *'criterion C2 '* && "$err" != *'criterion C1 '* ]] || fail "g10: a removed C2 with no row: exit $code: $err"
"$log" "$tmp/g10" 6 'criterion change C2: old the file is read, new gone' why evidence done || fail "g10: the criterion change row for C2 exits $?"
"$log" "$tmp/g10" 4 'Slice S4 committed' why evidence done || fail "g10: a phase 4 row after the C2 row exits $?"
printf -- '- C3: a new criterion.\n' >> "$tmp/g10/analysis.md"
sed -i.bak 's/^- C9: not a criterion\./- C9: another text./' "$tmp/g10/analysis.md" && rm "$tmp/g10/analysis.md.bak"
"$log" "$tmp/g10" 4 'Slice S5 committed' why evidence done || fail "g10: a new criterion C3 and a changed line outside the section exit $?"
g10_run g10-old
printf '2026-10-01T10:00\t4\tSlice S1 committed\twhy\tevidence\tdone\n' >> "$tmp/g10-old/decisions.tsv"
sed -i.bak 's/^- C1: the meter moves\./- C1: the meter moves at 24 fps./' "$tmp/g10-old/analysis.md" && rm "$tmp/g10-old/analysis.md.bak"
"$log" "$tmp/g10-old" 4 'Slice S2 committed' why evidence done || fail "g10: a run with phase 4 rows and no copy exits $?"
[[ ! -e "$tmp/g10-old/analysis-gate.md" ]] || fail 'g10: a run with phase 4 rows got an analysis-gate.md'

# A row that enters phase 6 of a run whose branch adds an evals.md key with no graded eval folder is refused
# (scripts/check-eval-keys.sh, against origin/main, with the worktree of the last - Branch: line),
# and the --from file stays. A run folder with no run.md is not checked.
ek="$tmp/ek"
eg() { git -C "$ek" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
mkdir -p "$ek/docs/workflow" "$ek/runs/r"
eg init -q -b main
printf '## Scenarios\n\n| ID | Type | Source | Question | Key points | Files | Old | New |\n|---|---|---|---|---|---|---|---|\n' > "$ek/docs/workflow/evals.md"
eg add docs
eg commit -q -m base
eg update-ref refs/remotes/origin/main main
eg worktree add -q -b chore/k "$tmp/ek-wt"
printf '| E4 | policy | s | q | (a) new. | `a.md` | - | - |\n' >> "$tmp/ek-wt/docs/workflow/evals.md"
git -C "$tmp/ek-wt" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -am keys
printf '# Run r\n\n- Branch: chore/k\n' > "$ek/runs/r/run.md"
: > "$ek/runs/r/decisions.tsv"
printf '6\nfix item 1\nthe case\nevidence\nfixed\n' > "$tmp/ekrow"
err="$("$log" "$ek/runs/r" --from "$tmp/ekrow" 2>&1)"
code=$?
[[ $code -eq 2 ]] || fail "ek: a phase 6 row with an ungraded key: expected exit 2, got $code"
[[ "$err" == *E4* ]] || fail "ek: the refusal names no ID: $err"
[[ "$err" == *'the lead runs'* ]] || fail "ek: the refusal names no lead step: $err"
[[ ! -s "$ek/runs/r/decisions.tsv" ]] || fail 'ek: the refused phase 6 row changed decisions.tsv'
[[ -e "$tmp/ekrow" ]] || fail 'ek: the refused --from file is gone'
mv "$ek/runs/r/run.md" "$ek/run.md.off"
"$log" "$ek/runs/r" 6 'fix item 0' 'no run.md' evidence fixed || fail "ek: a phase 6 row with no run.md exits $?"
mv "$ek/run.md.off" "$ek/runs/r/run.md"
mkdir "$ek/runs/r/eval"
printf '## E4\n(a) new.\n\n' > "$ek/runs/r/eval/keys.md"
printf 'p7\tE4\tpolicy\ta\t1\tPASS\t\n' > "$ek/runs/r/eval/scores.tsv"
"$log" "$ek/runs/r" --from "$tmp/ekrow" || fail "ek: a phase 6 row with a graded key exits $?"

# The key check runs only at a row that enters phase 5, 6, or 7: its phase differs from the phase
# of the last row (the header row counts as none). The fake check-eval-keys.sh fails until a
# `pass` file stands beside it. A gate-fix row after a phase 6 row is not an entry.
fk="$tmp/fk"
mkdir -p "$fk/.claude/skills/deliver/scripts" "$fk/scripts" "$fk/runs/r"
cp "$log" "$fk/.claude/skills/deliver/scripts/log-decision.sh"
printf '#!/bin/bash\n[[ -e "${0%%/*}/pass" ]] && exit 0\necho "fake: ungraded key E4"\nexit 1\n' > "$fk/scripts/check-eval-keys.sh"
chmod +x "$fk/scripts/check-eval-keys.sh"
fklog="$fk/.claude/skills/deliver/scripts/log-decision.sh"
fkrun="$fk/runs/r"
printf '# Run r\n\n- Branch: chore/k\n' > "$fkrun/run.md"
printf 'ts\tphase\tdecision\twhy\tevidence\tresult\n' > "$fkrun/decisions.tsv"
# fk_row <name> <phase> <ok|no>: log a row and check that it is accepted (ok) or refused with the check text (no).
fk_row() {
  local before err code
  before="$(shasum -a 256 "$fkrun/decisions.tsv")"
  err="$("$fklog" "$fkrun" "$2" "row $1" why evidence done 2>&1)"
  code=$?
  if [[ "$3" == ok ]]; then
    [[ $code -eq 0 ]] || fail "fk $1: a phase $2 row is refused: exit $code: $err"
  else
    [[ $code -eq 2 && "$err" == *'fake: ungraded key E4'* && "$err" == *'phase 5, 6, or 7'* ]] || fail "fk $1: a phase $2 row is accepted or has no check text: exit $code: $err"
    [[ "$(shasum -a 256 "$fkrun/decisions.tsv")" == "$before" ]] || fail "fk $1: the refused phase $2 row changed decisions.tsv"
  fi
}
fk_row 'phase 3 after the header' 3 ok
fk_row 'phase 4 after phase 3' 4 ok
fk_row 'phase 4 after phase 4' 4 ok
fk_row 'phase 5 entry from phase 4' 5 no
touch "$fk/scripts/pass"
fk_row 'phase 5 entry with a graded key' 5 ok
rm "$fk/scripts/pass"
fk_row 'phase 5 after phase 5' 5 ok
fk_row 'phase 6 entry from phase 5' 6 no
touch "$fk/scripts/pass"
fk_row 'phase 6 entry with a graded key' 6 ok
rm "$fk/scripts/pass"
fk_row 'phase 6 gate fix after phase 6' 6 ok
fk_row 'phase 6 second gate fix' 6 ok
fk_row 'phase 7 entry from phase 6' 7 no
touch "$fk/scripts/pass"
fk_row 'phase 7 entry with a graded key' 7 ok
rm "$fk/scripts/pass"
fk_row 'phase 7 after phase 7' 7 ok
fk_row 'phase 4 after phase 7' 4 ok
fk_row 'phase 6 entry from phase 4' 6 no
fkrun="$tmp/fk-head"
mkdir -p "$fkrun"
printf '# Run r\n' > "$fkrun/run.md"
printf 'ts\tphase\tdecision\twhy\tevidence\tresult\n' > "$fkrun/decisions.tsv"
fk_row 'phase 5 as the first row' 5 no

# The backlog and the run log are the wiki of scripts/wiki.py. DIRIGIBLE_WIKI names a temp wiki, so
# no case reads or writes the real one. The git config is off in this test, so the identity of the
# wiki commits is in the environment.
new_run="$(dirname "$log")/new-run.sh"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
wiki_tool="$(cd "$(dirname "$log")/../../../.." && pwd)/scripts/wiki.py"
export DIRIGIBLE_WIKI="$tmp/wiki"
new_wiki() { rm -rf "$DIRIGIBLE_WIKI"; "$wiki_tool" init > /dev/null || fail 'wiki init'; }
# put_log: the lines on stdin are appended to the log of the wiki, as new-run.sh does.
put_log() { cat > "$tmp/put-log.txt"; "$wiki_tool" log --from "$tmp/put-log.txt" || fail 'wiki log'; }
# put_item <status> <title> <description>: add one item with the tool.
put_item() {
  printf '%s\n%s\n\nbody\n' "$2" "$3" > "$tmp/put-item.txt"
  "$wiki_tool" add "$1" --from "$tmp/put-item.txt" > /dev/null || fail "wiki add $1 $2"
}
# bulk_next <n>: 142 next items of 21 words in their `list next` line (the ID, 8 title words, and 12
# description words), and one more with 8 title words and <n> description words: 2991 + <n> words in
# all. The pages are written in one commit, because 143 calls of the tool take a minute.
bulk_next() {
  local i n
  mkdir -p "$DIRIGIBLE_WIKI/wiki/items"
  for i in $(seq 143); do
    n=12
    [[ $i -eq 143 ]] && n="$1"
    printf -- '---\ntype: Item\ntitle: "t1 t2 t3 t4 t5 t6 t7 t8"\ndescription: "%s"\nstatus: next\ngenerated: 2026-10-23\n---\n\nbody\n' \
      "$(printf 'd%.0s ' $(seq "$n") | sed 's/ $//')" > "$DIRIGIBLE_WIKI/wiki/items/$(printf '%04d' "$i").md"
  done
  git -C "$DIRIGIBLE_WIKI" add -A && git -C "$DIRIGIBLE_WIKI" commit -q -m 'fixture: next items' || fail 'bulk_next commit'
}
repo="$tmp/repo"
mkdir -p "$repo/.scratchpads/runs/2026-01-01-old"
git -C "$repo" init -q
today="$(date +%Y-%m-%d)"

# With no wiki, new-run.sh exits nonzero, names the path, `init`, and DIRIGIBLE_WIKI, and makes no
# run folder and no wiki.
out="$(cd "$repo" && DIRIGIBLE_WIKI="$tmp/missing" "$new_run" nowiki feat 2>&1)"
code=$?
[[ $code -ne 0 ]] || fail 'no wiki: new-run exits 0'
for w in "$tmp/missing" 'scripts/wiki.py init' DIRIGIBLE_WIKI; do
  [[ "$out" == *"$w"* ]] || fail "no wiki: the message lacks [$w]: $out"
done
[[ ! -e "$repo/.scratchpads/runs/$today-nowiki" && ! -e "$tmp/missing" ]] || fail 'no wiki: new-run made a run folder or a wiki'

# new-run.sh reports the wiki on stderr and keeps stdout to the run folder. It warns when
# `wiki.py list next` has over 3000 words (3000 gives no warning), writes `- Later items: <n>` in
# the new run.md, and prints the later count with the change from the `Later items:` line of the
# last run.md. It makes the logs/ folder, where cost.sh of reflect counts the check and bench logs,
# and it adds one open row to the log: a second call for the open run adds none.
new_wiki; bulk_next 9
(cd "$repo" && "$new_run" limit feat > /dev/null 2> "$tmp/err") || fail "new-run with 3000 next words exits $?"
grep -q 'words' "$tmp/err" && fail "a warning at 3000 next words: $(cat "$tmp/err")"
rm -r "$repo/.scratchpads/runs/$today-limit"
new_wiki; bulk_next 10
for s in a b c; do put_item later "$s" x; done
printf '# Run 2026-01-01-old\n\n- Later items: 1\n' > "$repo/.scratchpads/runs/2026-01-01-old/run.md"
out="$(cd "$repo" && "$new_run" big feat 2> "$tmp/err")" || fail "new-run with a long next list exits $?"
dir="$repo/.scratchpads/runs/$today-big"
[[ "$out" == "$(cd "$repo" && pwd -P)/.scratchpads/runs/$today-big" ]] || fail "new-run stdout is not the run folder: $out"
grep -q 'wiki.py list next has 3001 words, over 3000' "$tmp/err" || fail "no warning that names list next and 3001 words: $(cat "$tmp/err")"
grep -qx -- '- Later items: 3' "$dir/run.md" || fail "run.md has no '- Later items: 3' line"
[[ -d "$dir/logs" ]] || fail 'new-run made no logs/ folder'
grep -q 'later has 3 items (+2 since 2026-01-01-old)' "$tmp/err" || fail "no later count with the change: $(cat "$tmp/err")"
[[ "$("$wiki_tool" runs | grep -cxF "| $today-big | big | open | |")" == 1 ]] || fail "no single open row for the new run: $("$wiki_tool" runs)"
[[ -z "$(ls "$dir/logs")" ]] || fail "the row file stays in logs/: $(ls "$dir/logs")"
[[ -z "$(git -C "$DIRIGIBLE_WIKI" status --porcelain)" ]] || fail 'the wiki tree is not clean after new-run'

# It writes analysis.md and plan.md skeletons, so a subagent fills them with the Edit tool.
# check-plan.sh refuses the skeletons, and a second call for the open run keeps each edited file.
grep -qx '## Unknowns' "$dir/analysis.md" && grep -qx '| id | parent | question | resolver | answer | row |' "$dir/analysis.md" ||
  fail "no analysis.md skeleton with the Unknowns header line: $(cat "$dir/analysis.md" 2>&1)"
grep -qx '## Slices' "$dir/plan.md" || fail "no plan.md skeleton with ## Slices: $(cat "$dir/plan.md" 2>&1)"
out="$("$(cd "$(dirname "$log")/../../../.." && pwd)/scripts/check-plan.sh" "$dir" 2>&1)"
code=$?
[[ $code -eq 1 && "$out" == *'no ## Unknowns table with rows'* ]] || fail "check-plan.sh on the skeletons: exit $code: $out"
# The skeletons exist, and write-guard.sh refuses a Write over them: Phase 1 and Phase 2 of the
# skill name the Edit route.
skill="$(cd "$(dirname "$log")/.." && pwd)/SKILL.md"
for f in analysis plan; do
  grep -qE "^Fill \`$f.md\` with the Edit tool" "$skill" || fail "SKILL.md: the $f.md heading does not name the Edit route: $(grep -n "$f.md\`:" "$skill")"
done
echo '| U1 | - | q | code | a | 2026-01-01T00:00 |' >> "$dir/analysis.md"
echo '### S1' >> "$dir/plan.md"
before="$(cat "$dir/analysis.md" "$dir/plan.md" | shasum)"
(cd "$repo" && "$new_run" big feat > /dev/null 2>&1) || fail "new-run again for the open run exits $?"
[[ "$(cat "$dir/analysis.md" "$dir/plan.md" | shasum)" == "$before" ]] || fail 'a second new-run changed an edited skeleton'

new_wiki; put_item next short x; put_item later a x
rm -r "$dir"
printf '# Run 2026-01-01-old\n' > "$repo/.scratchpads/runs/2026-01-01-old/run.md"
(cd "$repo" && "$new_run" small feat > /dev/null 2> "$tmp/err") || fail "new-run with a short next list exits $?"
grep -q 'words' "$tmp/err" && fail "warning for a short next list: $(cat "$tmp/err")"
grep -qx 'backlog: later has 1 items' "$tmp/err" || fail "no later count without a last count: $(cat "$tmp/err")"
grep -qx 'upkeep items: 0' "$tmp/err" || fail "no upkeep count of 0: $(cat "$tmp/err")"
grep -q 'warning' "$tmp/err" && fail "warning with no upkeep item: $(cat "$tmp/err")"

# It counts the upkeep items of status next only, and warns at 8 or more (reflect rule 6): 7 next
# items and one later item give no warning; 8 next items give one.
new_wiki
for i in $(seq 7); do put_item next "upkeep k$i" x; done
put_item later 'upkeep d' x
(cd "$repo" && "$new_run" upkeep-seven feat > /dev/null 2> "$tmp/err") || fail "new-run with 7 upkeep items exits $?"
grep -qx 'upkeep items: 7' "$tmp/err" || fail "no upkeep count of 7: $(cat "$tmp/err")"
grep -q 'warning' "$tmp/err" && fail "warning at 7 upkeep items: $(cat "$tmp/err")"
put_item next 'upkeep k8' x
(cd "$repo" && "$new_run" upkeep feat > /dev/null 2> "$tmp/err") || fail "new-run with 8 upkeep items exits $?"
grep -qx 'upkeep items: 8' "$tmp/err" || fail "no upkeep count of 8: $(cat "$tmp/err")"
grep -q 'warning:.*upkeep run' "$tmp/err" || fail "no warning at 8 upkeep items: $(cat "$tmp/err")"

# It reminds of an architecture audit at 5 distinct product runs after the last run whose name has
# architecture and a done row. A run has an open and a done row. A product run has a run.md branch
# of type feat, fix, or perf, and a slug with no hardening. The current run does not count.
# ledger_typed <run>:<type> ...: a new wiki with an open row and a later done row of each run in its
# log, and the run.md of each run.
ledger_typed() {
  new_wiki
  local spec r rows=""
  for spec in "$@"; do
    r="${spec%%:*}"
    mkdir -p "$repo/.scratchpads/runs/$r"
    printf '# Run %s\n\n- Branch: %s/x\n' "$r" "${spec##*:}" > "$repo/.scratchpads/runs/$r/run.md"
    rows+="$(printf '| %s | x | open | |\n| %s | x | done | |' "$r" "$r")"$'\n'
  done
  printf '%s' "$rows" | put_log
}
# ledger_rows <run> ...: a run whose name has workflow, upkeep, or docs is of type docs, else feat.
ledger_rows() {
  local r specs=()
  for r in "$@"; do
    case "$r" in *workflow* | *upkeep* | *docs*) specs+=("$r:docs") ;; *) specs+=("$r:feat") ;; esac
  done
  ledger_typed "${specs[@]}"
}
audit() { (cd "$repo" && "$new_run" "$1" feat > /dev/null 2> "$tmp/err") || fail "new-run $1 exits $?"; }
ledger_rows 2026-01-01-architecture-a 2026-01-02-p1 2026-01-03-p2 2026-01-04-p3 2026-01-05-p4
audit audit-four
grep -q 'architecture audit' "$tmp/err" && fail "a reminder at 4 product runs: $(cat "$tmp/err")"
ledger_rows 2026-01-01-architecture-a 2026-01-02-p1 2026-01-03-p2 2026-01-04-p3 2026-01-05-p4 2026-01-06-p5
audit audit-five
grep -q 'architecture audit due: 5 product runs' "$tmp/err" || fail "no reminder at 5 product runs: $(cat "$tmp/err")"
ledger_rows 2026-01-02-p1 2026-01-03-p2 2026-01-04-p3 2026-01-05-p4 2026-01-06-p5
echo '| 2026-01-07-architecture-b | x | open | |' | put_log
audit audit-open
grep -q 'architecture audit due: 5 product runs' "$tmp/err" || fail "an open architecture run reset the count: $(cat "$tmp/err")"
echo '| 2026-01-07-architecture-b | x | done | |' | put_log
audit audit-reset
grep -q 'architecture audit' "$tmp/err" && fail "a reminder after a done architecture run: $(cat "$tmp/err")"
ledger_rows 2026-01-01-architecture-a 2026-01-02-workflow-a 2026-01-03-upkeep-b 2026-01-04-docs-c 2026-01-05-workflow-d 2026-01-06-docs-e
audit audit-docs
grep -q 'architecture audit' "$tmp/err" && fail "a reminder for workflow, upkeep, and docs runs: $(cat "$tmp/err")"

# A run counts by the type of its run.md branch, not by its name: docs, build, and chore runs do not
# count, nor does a run with hardening in its slug. feat, fix, and perf runs do.
ledger_typed 2026-01-01-architecture-a:docs 2026-01-02-p1:feat 2026-01-03-p2:fix 2026-01-04-p3:perf 2026-01-05-p4:feat \
  2026-01-06-cycle:docs 2026-01-07-tool:build 2026-01-08-hardening:fix 2026-01-09-cleanup:chore
audit audit-types
grep -q 'architecture audit' "$tmp/err" && fail "a reminder at 4 product runs among docs, build, chore, and hardening runs: $(cat "$tmp/err")"
ledger_typed 2026-01-01-architecture-a:docs 2026-01-02-p1:feat 2026-01-03-p2:fix 2026-01-04-p3:perf 2026-01-05-p4:feat \
  2026-01-06-cycle:docs 2026-01-07-tool:build 2026-01-08-hardening:fix 2026-01-09-p5:fix
audit audit-types-five
grep -q 'architecture audit due: 5 product runs' "$tmp/err" || fail "no reminder at 5 feat, fix, and perf runs: $(cat "$tmp/err")"

# It prints `consolidation due` when the words of the workflow docs (scripts/workflow-words.sh sum:
# the pin line leaves out its folders) are over the TOTAL row of docs/workflow/budgets.tsv x 1.03, and
# it exits 0 either way (decision 0028, Word budgets). A references file counts.
mkdir -p "$repo/docs/workflow" "$repo/.claude/skills/pin" "$repo/.claude/skills/s/references"
printf 'path\twords\tdecision\nTOTAL\t10000\tx\n' > "$repo/docs/workflow/budgets.tsv"
n_words() { seq "$2" | tr '\n' ' ' > "$repo/$1"; git -C "$repo" add "$1"; }
n_words AGENTS.md 10300
audit total-10300
grep -q 'consolidation due' "$tmp/err" && fail "consolidation due at TOTAL x 1.03: $(cat "$tmp/err")"
n_words AGENTS.md 10301
audit total-10301
grep -q 'consolidation due: the workflow docs have 10301 words, over TOTAL x 1.03 (10000 in docs/workflow/budgets.tsv)' "$tmp/err" \
  || fail "no consolidation due at 10301 words: $(cat "$tmp/err")"
n_words AGENTS.md 10000
n_words .claude/skills/pin/SKILL.md 5000
printf 'Pinned skills: `pin`.\n' > "$repo/.claude/skills/THIRD_PARTY.md"
audit pinned-words
grep -q 'consolidation due' "$tmp/err" && fail "the words of a pinned skill count: $(cat "$tmp/err")"
n_words .claude/skills/s/references/r.md 301
audit references-file
grep -q 'consolidation due: the workflow docs have 10301 words' "$tmp/err" || fail "a references file does not count: $(cat "$tmp/err")"

# It prints `dependency check due` when the first `Last check: YYYY-MM-DD` line of
# docs/workflow/dependency-check.md is 30 or more calendar days old, or when no such line is a real
# date. A date after today and no doc print nothing. Each call exits 0 and prints the run folder.
dep_doc="$repo/docs/workflow/dependency-check.md"
dep_run='; add one dependency check item with status next unless the next list has one (docs/workflow/dependency-check.md)'
dep_case() {
  local out
  out="$(cd "$repo" && "$new_run" "$1" feat 2> "$tmp/err")" || fail "new-run $1 exits $?"
  [[ "$out" == "$(cd "$repo" && pwd -P)/.scratchpads/runs/$today-$1" ]] || fail "new-run $1 stdout is not the run folder: $out"
}
day30="$(date -v-30d +%F)"
printf '# x\n\nLast check: %s\n' "$day30" > "$dep_doc"
dep_case dep-30
grep -qxF "dependency check due: last check $day30, 30 days ago$dep_run" "$tmp/err" || fail "no dependency check due at 30 days: $(cat "$tmp/err")"
for d in "$(date -v-29d +%F)" "$(date +%F)" "$(date -v+1d +%F)"; do
  printf 'Last check: %s\n' "$d" > "$dep_doc"
  dep_case "dep-$d"
  grep -q 'dependency check due' "$tmp/err" && fail "a dependency check due for Last check: $d: $(cat "$tmp/err")"
done
for line in 'Last checked: 2026-11-02' 'Last check: 2026-11-31' 'Last check: 2026-13-45'; do
  printf '# x\n%s\n' "$line" > "$dep_doc"
  dep_case "dep-bad-${line//[^0-9]/}"
  grep -qxF "dependency check due: no valid Last check: line in docs/workflow/dependency-check.md$dep_run" "$tmp/err" \
    || fail "no dependency check due for '$line': $(cat "$tmp/err")"
done
rm "$dep_doc"
dep_case dep-no-doc
grep -q 'dependency check due' "$tmp/err" && fail "a dependency check due with no doc: $(cat "$tmp/err")"
rm -rf "$repo/AGENTS.md" "$repo/.claude" "$repo/docs"

# It refuses a third non-feature run in a row: the two runs of the log with the highest PR numbers
# in their done rows (open rows do not count; a run with two rows counts once, by its last row) have
# a run.md branch type other than feat, and the new type is not feat. The type is
# the text between "- Branch: " and the first slash, as the real run.md lines have it.
# guard_ledger <run> <branch line> ...: a new wiki with done rows with PR numbers 101, 102, ... in argument order.
guard_ledger() {
  new_wiki
  local r t n=100 rows=""
  while [[ $# -gt 0 ]]; do
    r="$1" t="$2" n=$((n + 1)); shift 2
    mkdir -p "$repo/.scratchpads/runs/$r"
    printf '# Run %s\n\n- Status: done\n- Branch: %s\n' "$r" "$t" > "$repo/.scratchpads/runs/$r/run.md"
    rows+="$(printf '| %s | x | done | https://github.com/o/r/pull/%s, a..b: x |' "$r" "$n")"$'\n'
  done
  printf '%s' "$rows" | put_log
}
# done_row <run> <PR number>: one more done row, at the end of the log.
done_row() { printf '| %s | x | done | https://github.com/o/r/pull/%s, a..b: x |\n' "$1" "$2" | put_log; }
guard() { (cd "$repo" && "$new_run" "$@" > "$tmp/out" 2> "$tmp/err"); code=$?; }
gdir() { echo "$repo/.scratchpads/runs/$(date +%Y-%m-%d)-$1"; }
guard_ledger 2026-02-01-f 'feat/f (worktree /x/dirigible-f, from origin/main 1234abcd)' \
  2026-02-02-c 'chore/upkeep-batch-12, cut from origin/main 897b01d3, in the worktree /x/dirigible-upkeep' \
  2026-02-03-r 'refactor/size-split (worktree /x/dirigible-upkeep, from 41bd906c)'
echo '| 2026-02-04-open-feat | x | open | |' | put_log
lines="$("$wiki_tool" runs | wc -l)"
guard speed perf
[[ $code -eq 2 ]] || fail "guard: a third non-feature run exits $code"
grep -qF "new-run: a third non-feature run in a row; give --blocks-feature '<reason>'" "$tmp/err" || fail "guard: no refusal message: $(cat "$tmp/err")"
[[ ! -e "$(gdir speed)" ]] || fail 'guard: the refusal made a run folder'
[[ "$("$wiki_tool" runs | wc -l)" -eq $lines ]] || fail 'guard: the refusal wrote a log row'
guard speed perf --blocks-feature 'R2 needs it'
[[ $code -eq 0 ]] || fail "guard: a run with a reason exits $code: $(cat "$tmp/err")"
awk -F'\t' '$2 == 0 && $3 ~ /third non-feature run/ && $4 == "R2 needs it"' "$(gdir speed)/decisions.tsv" 2>/dev/null | grep -q . || fail "guard: no phase 0 row with the reason: $(cat "$(gdir speed)/decisions.tsv" 2>&1)"
grep -qx -- '- Branch: perf/speed' "$(gdir speed)/run.md" || fail "guard: no Branch line in run.md: $(cat "$(gdir speed)/run.md" 2>&1)"
guard speed perf
[[ $code -eq 0 ]] || fail "guard: a second call for the open run exits $code: $(cat "$tmp/err")"
guard feature feat
[[ $code -eq 0 ]] || fail "guard: a feat run after two non-feature runs exits $code: $(cat "$tmp/err")"
guard_ledger 2026-02-01-c 'chore/a' 2026-02-02-f 'feat/b (worktree /x/y)' 2026-02-03-r 'refactor/c'
guard after-feat fix
[[ $code -eq 0 ]] || fail "guard: a feat run before the last one exits $code: $(cat "$tmp/err")"
# The land order is the PR order, not the log order: a feat run that started first and landed
# last is the newest run. A run with two done rows counts once.
guard_ledger 2026-02-01-f 'feat/f' 2026-02-02-c 'chore/c' 2026-02-03-r 'refactor/r'
new_wiki
echo '| 2026-01-30-old | x | done | no PR |' | put_log
done_row 2026-02-01-f 30; done_row 2026-02-02-c 10; done_row 2026-02-03-r 20
guard land-order fix
[[ $code -eq 0 ]] || fail "guard: a feat run that landed last exits $code: $(cat "$tmp/err")"
new_wiki
done_row 2026-02-02-c 10; done_row 2026-02-01-f 20; done_row 2026-02-03-r 30; done_row 2026-02-03-r 31
guard two-rows fix
[[ $code -eq 0 ]] || fail "guard: a run with two done rows counts twice: exit $code: $(cat "$tmp/err")"
guard bad-type feature
[[ $code -eq 2 ]] || fail "guard: a type that is not a Conventional Commits type exits $code"
[[ ! -e "$(gdir bad-type)" ]] || fail 'guard: a bad type made a run folder'

# The ledger has three done forms: `done` with a pull/<n> URL in the Result cell, `done: PR #<n>, ...`,
# and `done, PR <n>, ...` in the Status cell. The audit counter and the feature guard read all three, and the
# PR number comes from the URL, else from the Status cell. The rows below are not in PR order.
mixed_ledger() { # mixed_ledger <product runs after the architecture run>
  new_wiki
  { printf '| 2026-02-01-p1 | x | done: PR #141, a..b: x | y |\n| 2026-02-02-p2 | x | done | https://x/pull/142, a..b: x |\n'
    printf '| 2026-02-03-p3 | x | done | https://x/pull/130, a..b: x |\n| 2026-02-04-p4 | x | done: PR #131, a..b: x |\n'
    printf '| 2026-02-05-p5 | x | done | https://x/pull/132, a..b: x |\n| 2026-02-06-architecture-x | x | done, PR 143, v0.3.1 | y |\n'
    local i; for i in $(seq "$1"); do printf '| 2026-02-%02d-q%d | x | done, PR %d, v0.3.1 | y |\n' $((6 + i)) "$i" $((143 + i)); done
  } | put_log
  for i in $(seq "$1"); do
    mkdir -p "$repo/.scratchpads/runs/$(printf '2026-02-%02d-q%d' $((6 + i)) "$i")"
    printf '# Run\n\n- Branch: feat/x\n' > "$repo/.scratchpads/runs/$(printf '2026-02-%02d-q%d' $((6 + i)) "$i")/run.md"
  done
}
mixed_ledger 1; audit mixed-one
grep -q 'architecture audit' "$tmp/err" && fail "a reminder after a done, PR 143 architecture row and 1 product run: $(cat "$tmp/err")"
mixed_ledger 5; audit mixed-five
grep -q 'architecture audit due: 5 product runs' "$tmp/err" || fail "no reminder at 5 product runs after a done, PR 143 architecture row: $(cat "$tmp/err")"
grep -q 'scripts/' "$tmp/err" && grep -q '\.githooks' "$tmp/err" || fail "the reminder does not name scripts/ and .githooks: $(cat "$tmp/err")"
# mixed_guard <type of the PR 143 run>: PR 143 (a done, PR row) and PR 142 (a URL row) are the newest lands.
mixed_guard() {
  new_wiki
  printf '| 2026-02-03-g3 | x | done, PR 143, v0.3.1 | y |\n| 2026-02-02-g2 | x | done | https://x/pull/142, a..b: x |\n| 2026-02-01-g1 | x | done: PR #141, a..b: x | y |\n' | put_log
  local r t
  for r in g1:feat g2:docs g3:"$1"; do
    t="${r#*:}" r="2026-02-0${r:1:1}-${r%%:*}"
    mkdir -p "$repo/.scratchpads/runs/$r"
    printf '# Run %s\n\n- Branch: %s/x\n' "$r" "$t" > "$repo/.scratchpads/runs/$r/run.md"
  done
}
mixed_guard docs; guard mixed-docs fix
[[ $code -eq 2 ]] && grep -qF 'a third non-feature run in a row' "$tmp/err" || fail "guard: PR 143 and PR 142 are docs runs, but the exit is $code: $(cat "$tmp/err")"
mixed_guard feat; guard mixed-feat fix
[[ $code -eq 0 ]] || fail "guard: a feat run at PR 143 exits $code: $(cat "$tmp/err")"

# It prints one health line on stderr: the product and the workflow PRs of the runs with a done row
# and a name dated in the last 7 days, the newest test-shards seconds of a done run's push-check.log,
# and the minutes of the hold lines in the last 7 days. A missing source prints none, and the exit is 0.
# Calendar days: a step of 86400 s across a daylight saving change lands on the wrong date near midnight.
days_ago() { date -v-"$1"d +%FT%T; }
new_wiki
old="$(days_ago 8 | cut -c1-10)-ho" prod="$(days_ago 1 | cut -c1-10)-hp" flow="$(days_ago 2 | cut -c1-10)-hw"
printf '| %s | x | open | |\n| %s | x | done | https://x/pull/1 |\n| %s | x | done | https://x/pull/2 |\n| %s | x | done | https://x/pull/3 |\n' \
  "$old" "$old" "$prod" "$flow" | put_log
for r in "$old:feat" "$prod:feat" "$flow:chore"; do
  mkdir -p "$repo/.scratchpads/runs/${r%%:*}/logs"
  printf '# Run\n\n- Branch: %s/x\n' "${r#*:}" > "$repo/.scratchpads/runs/${r%%:*}/run.md"
done
printf 'test-shards: 999 of 999 tests in 999 s\n' > "$repo/.scratchpads/runs/$old/logs/push-check.log"
printf 'test-shards: shard 1 (/x/shard-1.log)\ntest-shards: 512 of 520 tests in 512 s\nlater line\n' > "$repo/.scratchpads/runs/$prod/logs/push-check.log"
holds="$repo/.git/dirigible-build-holds.log"
printf '%s\t600\tmake test\t/t\n%s\t1200\tmake dmg\t/t\tlimit\n%s\t900\tmake test\t/t\n' "$(days_ago 1)" "$(days_ago 2)" "$(days_ago 8)" > "$holds"
(cd "$repo" && "$new_run" health-line feat > /dev/null 2> "$tmp/err") || fail "health: new-run exits $?"
grep -qxF 'health: 7 days: 1 product PRs, 1 workflow PRs; test-shards 512 s; lock held 30 min' "$tmp/err" || fail "health: wrong line: $(cat "$tmp/err")"
rm "$holds" "$repo/.scratchpads/runs/$prod/logs/push-check.log" "$repo/.scratchpads/runs/$old/logs/push-check.log"
(cd "$repo" && "$new_run" health-none feat > /dev/null 2> "$tmp/err") || fail "health: new-run with no source exits $?"
grep -qxF 'health: 7 days: 1 product PRs, 1 workflow PRs; test-shards none; lock held none' "$tmp/err" || fail "health: wrong line with no source: $(cat "$tmp/err")"

[[ $failures -eq 0 ]] && echo "run-files tests: all passed"
exit $((failures > 0))
