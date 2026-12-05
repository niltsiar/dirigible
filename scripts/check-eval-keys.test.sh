#!/bin/bash
# Check that check-eval-keys.sh refuses an evals.md row that the branch adds or re-keys when no eval
# folder of the run holds its exact key text, a scores.tsv line of its ID, and a labels.tsv packet
# that holds the ID and another ID (a mixed packet). It refuses a holdout key of holdout-keys.md that differs from
# the key of an earlier run folder, or that none holds, in the same way. It passes for a branch
# with no key change, for a rebased branch, for a holdout row of the table and a row of type agent,
# and for a key change that only the base made after the branch point. It reads the branch tree, also from the
# main checkout. It exits 2 with the branch name when no worktree holds the run branch, and when
# the branch of the last `- Branch:` line is landed (no commit off the base). With two `- Branch:`
# lines it checks the last one, or the tree that the caller names. The refusal of an ungraded key
# names the lead as the step that grades. It finds keys.md in any folder of the run and takes
# scores.tsv and labels.tsv from the same folder. It reads a branch name in backticks.
# It refuses a file of the run folder that holds a holdout key line of holdout-keys.md, or one key
# point of 40 characters or more, also split by a line wrap, except in an
# eval folder, a build folder, a link, a file that it cannot read, a file with no UTF-8 text, and a
# file over 1 MiB.
# Run by `make test-hooks`.
set -uo pipefail
script="$(cd "$(dirname "$0")" && pwd)/check-eval-keys.sh"
failures=0
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }

main="$tmp/main"
run="$main/.scratchpads/runs/r1"
g() { git -C "$1" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "${@:2}"; }

# evals_md <E1 key> [<extra row>]: a Scenarios table with a graded row E1, a holdout H1, and a row of type agent.
evals_md() {
  printf '# Evals\n\n## Result\n\n| E9 | 0 of 3 | `a.md` |\n\n## Scenarios\n\n| ID | Type | Source | Question | Key points | Files | Old | New |\n|---|---|---|---|---|---|---|---|\n'
  printf '| E1 | policy | s | q | %s | `a.md` | - | - |\n' "$1"
  printf '| H1 | retention | s | q | In the run folder (holdout). | `a.md` | - | - |\n'
  printf '| E3 | agent | s | q | (a) the agent edits. | `a.md` | - | - |\n'
  [[ -z "${2:-}" ]] || printf '%s\n' "$2"
}
row() { printf '| %s | policy | s | q | %s | `a.md` | - | - |' "$1" "$2"; }

# work <worktree>: commit a file that is no evals.md change, so the branch has a commit off main.
work() { printf 'w\n' > "$1/work.txt"; g "$1" add work.txt; g "$1" commit -q -m work; }
# fresh: main holds evals.md with E1 key "(a) base."; the worktree $tmp/wt1 holds branch feat/a, with one commit; run.md names it.
fresh() {
  rm -rf "$tmp/main" "$tmp/wt1" "$tmp/wt2"
  mkdir -p "$main/docs/workflow" "$run"
  g "$main" init -q -b main
  evals_md '(a) base.' > "$main/docs/workflow/evals.md"
  printf 'a\n' > "$main/a.md"
  g "$main" add docs a.md
  g "$main" commit -q -m base
  g "$main" worktree add -q -b feat/a "$tmp/wt1"
  work "$tmp/wt1"
  printf '# Run r1\n\n- Branch: feat/a\n' > "$run/run.md"
}
# branch_evals <worktree> <E1 key> [<extra row>]: commit a new evals.md on the branch of the worktree.
branch_evals() {
  evals_md "$2" "${3:-}" > "$1/docs/workflow/evals.md"
  g "$1" add docs
  g "$1" commit -q -m keys
}
# label <name> <tag> <ID> [<packet>]: add a labels.tsv row (label, tag, packet, ID, set, run) of the ID.
label() { printf 'LBL%s\t%s\t%s\t%s\ta\t1\n' "$RANDOM" "$2" "${4:-1}" "$3" >> "$run/$1/labels.tsv"; }
# score <name> <tag> <ID> [<packet>]: add a scores.tsv line and a labels.tsv row of the ID to the eval folder of the run.
score() { printf '%s\t%s\tpolicy\ta\t1\tPASS\t\n' "$2" "$3" >> "$run/$1/scores.tsv"; label "$@"; }
# eval_folder <name> <ID> <key> [noscore|alone]: an eval folder of the run with keys.md, scores.tsv, and labels.tsv.
# The ID is in packet 1 of tag p7 with the ID E99 (a mixed packet); alone gives the ID only;
# noscore gives the labels.tsv rows and no scores.tsv line.
eval_folder() {
  mkdir -p "$run/$1"
  printf '## %s\n%s\n\n' "$2" "$3" >> "$run/$1/keys.md"
  if [[ "${4:-}" == noscore ]]; then label "$1" p7 "$2"; label "$1" p7 E99; return; fi
  score "$1" p7 "$2"
  [[ "${4:-}" == alone ]] || score "$1" p7 E99
}
# check <name> <want code> <want text> <args...>: run from the main checkout.
check() {
  local name="$1" want="$2" text="$3" out code
  out="$(cd "$main" && "$script" "${@:4}" 2>&1)"
  code=$?
  [[ $code -eq $want ]] || fail "$name: expected exit $want, got $code: $out"
  [[ -z "$text" || "$out" == *"$text"* ]] || fail "$name: no '$text' in the message: $out"
}

fresh
check 'a branch that changes no key' 0 '' main "$run"

fresh; branch_evals "$tmp/wt1" '(a) base.' "$(row E4 '(a) new.')"
check 'a new row with no eval folder' 1 'E4' main "$run"
check 'the refusal names the lead as the step that grades' 1 'the lead runs' main "$run"
eval_folder eval E4 '(a) other text.'
check 'a folder whose keys.md holds other text' 1 'E4' main "$run"
rm -rf "$run/eval"; eval_folder eval E4 '(a) new.' noscore
check 'a folder with the key text and no scores.tsv line of the ID' 1 'E4' main "$run"
rm -rf "$run/eval"; eval_folder eval E4 '(a) new.' alone
check 'a folder with the exact key text and a scores.tsv line of the ID alone in its packet' 1 'a mixed packet' main "$run"
check 'the alone refusal names the ID' 1 'E4' main "$run"
check 'the alone refusal names the grader packet' 1 'a grader packet that also holds another ID' main "$run"
score eval p7 E5
check 'the same folder with a line of E5 in packet 1 of tag p7' 0 '' main "$run"
rm -rf "$run/eval"; eval_folder eval E4 '(a) new.' alone; score eval p7 E5 2
check 'E4 and E5 in tag p7 in packets 1 and 2' 1 'a mixed packet' main "$run"
rm -rf "$run/eval"; eval_folder eval E4 '(a) new.' alone; score eval p8 E5
check 'E4 in tag p7 and E5 in tag p8 of one folder' 1 'a mixed packet' main "$run"
rm -rf "$run/eval"; eval_folder eval E4 '(a) new.' alone; score eval p7 E5 2; score eval p7 E6 2
check 'E4 alone in packet 1, E5 and E6 in packet 2 of tag p7' 1 'a mixed packet' main "$run"
rm -rf "$run/eval"; eval_folder eval E4 '(a) new.' alone; score eval p7 E5 2; score eval p7 E6 1
check 'E4 and E6 in packet 1, E5 alone in packet 2 of tag p7' 0 '' main "$run"
rm -rf "$run/eval"; eval_folder eval E4 '(a) new.'
check 'a folder with the exact key text and a mixed packet' 0 '' main "$run"
eval_folder eval-b E7 '(a) other.'
check 'a second folder for another ID' 0 '' main "$run"

# scripts/eval/run.sh writes keys.md in the eval folder that the caller names, at any depth of the run folder.
fresh; branch_evals "$tmp/wt1" '(a) base.' "$(row E4 '(a) new.')"
eval_folder logs/old/deep E4 '(a) new.'
check 'a graded folder nested in the run folder' 0 '' main "$run"
rm -rf "$run/logs"; eval_folder logs/a E4 '(a) new.' noscore; eval_folder logs/b E4 '(a) other.'
check 'keys.md and the scores.tsv line in two folders' 1 'E4' main "$run"

fresh; branch_evals "$tmp/wt1" '(b) re-keyed.'
check 'a re-keyed row with no eval folder' 1 'E1' main "$run"
eval_folder eval E1 '(b) re-keyed.'
check 'a re-keyed row with a graded folder' 0 '' main "$run"

fresh; branch_evals "$tmp/wt1" '(a) base \| and (b) bar.'
eval_folder eval E1 '(a) base | and (b) bar.'
check 'a key with an escaped bar is graded as the runner writes it' 0 '' main "$run"

fresh; branch_evals "$tmp/wt1" '(a) base.' "$(row H2 'In the run folder (holdout).')"$'\n'"$(row E8 '(a) the agent runs.' | sed 's/| policy |/| agent |/')"
check 'a holdout row of the table and a row of type agent are skipped' 0 '' main "$run"

# A rebased branch has other commit hashes and the same text.
fresh; branch_evals "$tmp/wt1" '(a) base.' "$(row E4 '(a) new.')"
eval_folder eval E4 '(a) new.'
printf 'b\n' > "$main/b.md"; g "$main" add b.md; g "$main" commit -q -m other
before="$(g "$tmp/wt1" rev-parse HEAD)"
g "$tmp/wt1" rebase -q main
[[ "$(g "$tmp/wt1" rev-parse HEAD)" != "$before" ]] || fail 'the rebase kept the commit hash'
check 'a rebased branch' 0 '' main "$run"

# The base changes a key after the branch point and the branch changes none.
fresh
evals_md '(a) the base moved on.' > "$main/docs/workflow/evals.md"; g "$main" add docs; g "$main" commit -q -m 'base re-keys E1'
check 'a key change that only the base made' 0 '' main "$run"

# The caller is the main checkout, whose own evals.md has no change: the branch tree decides.
fresh; branch_evals "$tmp/wt1" '(a) base.' "$(row E4 '(a) new.')"
[[ "$(grep -c E4 "$main/docs/workflow/evals.md")" -eq 0 ]] || fail 'the main checkout holds the branch row'
check 'a call from the main checkout sees the branch keys' 1 'E4' main "$run"

fresh; sed -i '' 's|feat/a|feat/none|' "$run/run.md"
check 'no worktree holds the run branch' 2 'feat/none' main "$run"
out="$(cd "$main" && "$script" main "$run" 2>&1)"
[[ "$out" != *'give the tree'* ]] || fail "the message offers a tree that log-decision.sh cannot give: $out"

fresh; printf '# Run r1\n\n- Branch: `feat/a`\n' > "$run/run.md"
check 'a branch name in backticks' 0 '' main "$run"

# A landed branch: a rebase merge puts its commits on main under other hashes, so no commit is off the base.
fresh; branch_evals "$tmp/wt1" '(a) base.' "$(row E4 '(a) new.')"
printf 'b\n' > "$main/b.md"; g "$main" add b.md; g "$main" commit -q -m other
g "$main" cherry-pick main..feat/a >/dev/null
[[ "$(g "$main" rev-parse HEAD)" != "$(g "$tmp/wt1" rev-parse HEAD)" ]] || fail 'the landing kept the commit hash'
check 'the last - Branch: line is landed' 2 'add the line of the next landing' main "$run"
check 'a landed branch, with the tree given' 1 'E4' main "$run" "$tmp/wt1"

# Two landings: the last - Branch: line is the default tree, and a tree argument picks another.
fresh; branch_evals "$tmp/wt1" '(a) base.' "$(row E4 '(a) new.')"
g "$main" worktree add -q -b feat/b "$tmp/wt2"; work "$tmp/wt2"
printf '# Run r1\n\n- Branch: feat/a\n- Branch: feat/b\n' > "$run/run.md"
check 'two branches, no tree: the last branch has no key change' 0 '' main "$run"
check 'two branches, the tree of the first branch' 1 'E4' main "$run" "$tmp/wt1"

# A holdout key line stands only in holdout-keys.md of the run folder. The keys here are made up.
hkey='(a) the made-up H30 key line.'
# holdout_new <ID> <key>: append the heading and the key line of the ID to holdout-keys.md of the run.
holdout_new() { printf '# Holdout keys\n\n## %s\n%s\n' "$1" "$2" >> "$run/holdout-keys.md"; }
# earlier <ID> <key>: the key of the ID in keys.md of an eval folder of a run folder that sorts before the run.
earlier() { mkdir -p "$main/.scratchpads/runs/2026-01-01-a/eval"; printf '## %s\n%s\n\n' "$1" "$2" >> "$main/.scratchpads/runs/2026-01-01-a/eval/keys.md"; }
# holdout <ID> <key>: holdout_new with the same key in the earlier run folder, so the key is not new or changed.
holdout() { holdout_new "$1" "$2"; earlier "$1" "$2"; }
# put <path> <text>: a file in the run folder.
put() { mkdir -p "$(dirname "$run/$1")"; printf '%s\n' "$2" > "$run/$1"; }

fresh; holdout H30 "$hkey"; put review-plan-1.md "Round 1: $hkey"
check 'a holdout key line copied in a review file' 1 'H30' main "$run"
check 'the refusal names the file' 1 'review-plan-1.md' main "$run"
check 'the refusal says to replace the holdout' 1 'replace the holdout' main "$run"
put review-plan-1.md 'Round 1: H30 (the key stays in holdout-keys.md)'
check 'a file that names only the ID' 0 '' main "$run"
put probes/p1/plan.md "$hkey"
check 'a copy in a file of a subfolder' 1 'probes/p1/plan.md' main "$run"

fresh; holdout H30 "$hkey"
check 'a key line only in holdout-keys.md' 0 '' main "$run"
eval_folder eval-g1 H30 "$hkey"; put eval-g1/grade/packet-g1-4.md "$hkey"
check 'a key line in an eval folder and its subfolder' 0 '' main "$run"
rm -rf "$run/eval-g1"; holdout E12 '(b) the public E key.'; put notes.md '(b) the public E key.'
check 'an E key of holdout-keys.md copied in notes.md' 0 '' main "$run"

fresh; put notes.md "$hkey"
check 'no holdout-keys.md' 0 '' main "$run"

fresh; holdout H30 "$hkey"
put probes/x/.build/a.md "$hkey"; put probes/y.app/a.md "$hkey"; put probes/z.dirigible/a.md "$hkey"; put take.wav "$hkey"
{ printf '%s\n' "$hkey"; head -c $((1048576 + 1 - ${#hkey} - 1)) /dev/zero | tr '\0' x; } > "$run/notes.txt"
[[ "$(wc -c < "$run/notes.txt")" -eq 1048577 ]] || fail 'the fixture over 1 MiB has another size'
printf '\377\376%s\n' "$hkey" > "$run/binary.md"
ln -s "$run/holdout-keys.md" "$run/link.md"
check 'a copy in a build folder, an app, a package, a wav, a file over 1 MiB, a file with no UTF-8 text, and a link' 0 '' main "$run"
{ printf '%s\n' "$hkey"; head -c $((1048576 - ${#hkey} - 1)) /dev/zero | tr '\0' x; } > "$run/notes.md"
[[ "$(wc -c < "$run/notes.md")" -eq 1048576 ]] || fail 'the fixture of 1 MiB has another size'
check 'a copy in a notes.md of exactly 1 MiB' 1 'notes.md' main "$run"

# One point of a key, and a copy that a line wrap splits, are copies. A short point is common text.
pkey='(a) the made-up H31 lens gives the question and the ID. (b) the made-up H31 lead keeps each point in one file. (c) the ID only.'
fresh; holdout H31 "$pkey"; put review-diff-1.md 'Lens: the made-up H31 lead keeps each point in one file.'
check 'one point of a holdout key' 1 'H31' main "$run"
check 'one point of a holdout key: the refusal names the file' 1 'review-diff-1.md' main "$run"
put review-diff-1.md $'Lens: (a) the made-up H31 lens gives the question\n   and the ID.'
check 'a key point that a line wrap splits' 1 'H31' main "$run"
put review-diff-1.md 'Name the ID only.'
check 'a short point of a holdout key' 0 '' main "$run"
# The limit is 40 characters: a point of 40 is a copy, a point of 39 is common text.
fresh; holdout H32 '(a) the made-up H32 lead keeps a point of 40. (b) the ID only.'
put review-diff-1.md 'Lens: the made-up H32 lead keeps a point of 40.'
check 'a key point of exactly 40 characters' 1 'H32' main "$run"
fresh; holdout H33 '(a) the made-up H33 lead keeps a point of 9. (b) the ID only.'
put review-diff-1.md 'Lens: the made-up H33 lead keeps a point of 9.'
check 'a key point of 39 characters' 0 '' main "$run"

# A file that the walk cannot read is skipped, with no key and with a key.
fresh; put notes.md 'x'; chmod 000 "$run/notes.md"
check 'an unreadable file and no holdout-keys.md' 0 '' main "$run"
holdout H30 "$hkey"
check 'an unreadable file' 0 '' main "$run"
put plan.md "$hkey"
check 'an unreadable file and a copy in plan.md' 1 'plan.md' main "$run"

fresh; holdout H30 "$hkey"; put plan.md "$hkey"
branch_evals "$tmp/wt1" '(a) base.' "$(row E4 '(a) new.')"
check 'a key copy and an ungraded key: the copy shows' 1 'H30' main "$run"
check 'a key copy and an ungraded key: the ungraded key shows' 1 'E4' main "$run"

# A holdout key of holdout-keys.md that is new or differs from the earlier run folder needs a mixed packet.
h5='(a) the made-up H5 key line.'
fresh; holdout_new H5 "$h5"
check 'a new holdout key with no eval folder' 1 'H5 has a new or changed key in holdout-keys.md' main "$run"
out="$(cd "$main" && "$script" main "$run" 2>&1)"
[[ "$out" != *'made-up H5'* ]] || fail "the refusal of a holdout key holds the key text: $out"
eval_folder eval H5 "$h5"
check 'a new holdout key graded in a mixed packet' 0 '' main "$run"
rm -rf "$run/eval"; eval_folder eval H5 "$h5" alone
check 'a new holdout key graded alone' 1 'a grader packet that also holds another ID' main "$run"
rm -rf "$run/eval"; eval_folder eval H5 '(a) another made-up H5 key line.'
check 'a holdout key whose eval folder holds other text' 1 'H5 has a new or changed key' main "$run"
fresh; holdout_new H5 "$h5"; earlier H5 "$h5"
check 'a holdout key equal to the key of the earlier run folder' 0 '' main "$run"
fresh; holdout_new H5 "$h5"; earlier H5 '(a) the older made-up H5 key line.'
check 'a changed holdout key with no eval folder' 1 'H5 has a new or changed key' main "$run"
eval_folder eval H5 "$h5" alone
check 'a changed holdout key graded alone' 1 'a grader packet that also holds another ID' main "$run"
fresh; holdout_new H5 "$h5"; earlier H5 "$h5"; mkdir -p "$main/.scratchpads/runs/2026-01-02-b/eval"
printf '## H5\n(a) a later made-up H5 key line.\n\n' > "$main/.scratchpads/runs/2026-01-02-b/eval/keys.md"
check 'the newest earlier run folder gives the earlier key' 1 'H5 has a new or changed key' main "$run"
fresh; holdout_new H5 "$h5"; mkdir -p "$main/.scratchpads/runs/zz-later/eval"; printf '## H5\n%s\n\n' "$h5" > "$main/.scratchpads/runs/zz-later/eval/keys.md"
check 'a run folder that sorts after the run gives no earlier key' 1 'H5 has a new or changed key' main "$run"

# Earlier means started earlier: the time of the first row of decisions.tsv, not the name. The sibling
# run folder 2026-02-01-aa started at 20:00 (key kA) and 2026-02-01-zz at 08:00 (key kZ).
kA='(a) the made-up H5 key of the evening run.'; kZ='(a) the made-up H5 key of the morning run.'
# sibling <slug> <start> <key>: a run folder of the scratch root with a first decisions.tsv row and an eval folder.
sibling() {
  local d="$main/.scratchpads/runs/$1"
  mkdir -p "$d/eval"
  printf 'ts\tphase\tdecision\twhy\tevidence\tresult\n%s\t1\tx\ty\tz\tdone\n' "$2" > "$d/decisions.tsv"
  printf '## H5\n%s\n\n' "$3" > "$d/eval/keys.md"
}
# start <time>: the first row of decisions.tsv of the run.
start() { printf 'ts\tphase\tdecision\twhy\tevidence\tresult\n%s\t0\tx\ty\tz\tdone\n' "$1" > "$run/decisions.tsv"; }
two_siblings() { fresh; sibling 2026-02-01-aa 2026-02-01T20:00 "$kA"; sibling 2026-02-01-zz 2026-02-01T08:00 "$kZ"; start "$1"; }
two_siblings 2026-02-02T09:00; holdout_new H5 "$kA"
check 'a holdout key equal to the key of the sibling that started later, which sorts first by name' 0 '' main "$run"
two_siblings 2026-02-02T09:00; holdout_new H5 "$kZ"
check 'a holdout key equal to the key of the sibling that started earlier, which sorts last by name' 1 'H5 has a new or changed key' main "$run"
two_siblings 2026-02-01T07:00; holdout_new H5 "$kZ"
check 'a holdout key equal to the key of a sibling that started after the run' 1 'H5 has a new or changed key' main "$run"
two_siblings 2026-02-01T12:00; holdout_new H5 "$kZ"
check 'a holdout key equal to the key of the only sibling that started before the run' 0 '' main "$run"

# Eval copies of the docs lack evals.md (scripts/eval/build-copy.sh), so E77 and H26 read this header.
[[ "$(sed -n '/^[^#]/q;p' "$script" | grep -c 'names only the ID')" -eq 1 ]] || fail 'the header of check-eval-keys.sh lacks the placement sentence'

fresh
check 'one argument' 2 'usage' main
check 'a bad base' 2 'merge base' nope "$run"

[[ $failures -eq 0 ]] && echo "check-eval-keys tests: all passed"
exit $((failures > 0))
