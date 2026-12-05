#!/bin/bash
# Refuse an ungraded eval key. A Scenarios row of docs/workflow/evals.md that the branch adds, or
# whose key points the branch changes, needs an eval folder in the run folder (at any depth: the
# folder that scripts/eval/run.sh wrote) with two parts: a keys.md that holds the exact key text
# under `## <ID>`, and a scores.tsv line of the ID in the same folder, with the ID in a labels.tsv
# packet of a tag. The packet must hold another ID: a key graded in a grader packet that also holds another ID
# (a mixed packet, the form of the eval pass) counts. The text counts, not a commit hash, so a rebased
# branch passes. A row of type agent is skipped. A holdout key of `holdout-keys.md` of the
# run folder that differs from the key of the newest keys.md of an earlier run folder, or that none
# holds, needs the same eval folder. Earlier run folders are the siblings of the run folder that
# started before it, newest start first, and in each the `eval*` folders, newest name first. The
# start of a run folder is the time of the first row of its decisions.tsv, else its name (also on
# a tie, the name decides).
# log-decision.sh (each row that enters phase 5, 6, or 7) and check-governance.sh (the land) run it.
# The lead grades a key: the refusal says so, and a run agent returns to the lead.
# A holdout key line stands only in holdout-keys.md of the run folder: each other file of the run
# folder (a review file, the analysis, the plan) names only the ID. Eval copies of the docs
# lack evals.md (scripts/eval/build-copy.sh), so this header holds the rule for them. The check
# also refuses a file that holds the key line of a `## H<n>` heading of holdout-keys.md (the line
# after the heading), or one point of it ((a), (b), ...) of 40 characters or more, with each run of
# whitespace read as one space (a line wrap), because an agent that read the copy has seen the key:
# replace the holdout. A shorter point is common text, so only the whole key line holds it.
# The walk runs only when holdout-keys.md has an H key. It skips holdout-keys.md, each eval folder
# (a subfolder that holds a keys.md, with its subfolders), each .build, *.app, and *.dirigible
# folder (as teardown-run.sh does), each link, each file that it cannot read, and each file that is
# no UTF-8 text of the extensions .md .tsv .txt .json .csv .log .xml or is over 1 MiB (1048576 bytes).
# Usage: scripts/check-eval-keys.sh <base> <run folder> [<tree>]
# The check diffs evals.md from `git merge-base <base> HEAD` to the HEAD of the run tree, so a key
# change that only the base made after the branch point is no fault of the branch. <tree> is that
# tree. With no <tree>, it is the worktree of the last `- Branch:` line of the run.md of the run
# folder (one line for each landing). A caller in another tree, for example the main checkout, sees
# the branch keys. With no such worktree the script exits 2 and names the branch. It also exits 2
# when that branch is landed (git cherry <base> HEAD prints no + line): the run needs the
# `- Branch:` line of the next landing. A <tree> argument skips this check.
# Exit: 0 pass, 1 an ungraded key or a holdout key copy, 2 bad input. scripts/check-eval-keys.test.sh tests it.
set -euo pipefail

die() { echo "check-eval-keys: $2" >&2; exit "$1"; }

[[ $# -eq 2 || $# -eq 3 ]] || die 2 "usage: scripts/check-eval-keys.sh <base> <run folder> [<tree>]"
base="$1" run="${2%/}" tree="${3:-}"
[[ -d $run ]] || die 2 "no run folder $run"

if [[ -z $tree ]]; then
    [[ -f $run/run.md ]] || die 2 "no run.md in $run: the run folder names the branch to check"
    line="$(grep '^- Branch:' "$run/run.md" | tail -n 1 || true)"
    [[ -n $line ]] || die 2 "$run/run.md has no '- Branch:' line"
    branch="$(sed -E 's/^- Branch: *//; s/[ ,].*$//; s/`//g' <<<"$line")"
    list="$(git -C "$run" worktree list --porcelain 2>/dev/null)" || die 2 "$run is not in a git repository"
    tree="$(awk -v ref="refs/heads/$branch" '/^worktree /{ p = substr($0, 10) } $1 == "branch" && $2 == ref { print p; exit }' <<<"$list")"
    [[ -n $tree ]] || die 2 "no worktree holds the branch $branch; check it out in a worktree"
    cherry="$(git -C "$tree" cherry "$base" HEAD 2>/dev/null)" || die 2 "no merge base of $base and HEAD in $tree"
    grep -q '^+' <<<"$cherry" || die 2 "the branch $branch of the last '- Branch:' line is landed: add the line of the next landing to $run/run.md"
fi

merge_base="$(git -C "$tree" merge-base "$base" HEAD 2>/dev/null)" || die 2 "no merge base of $base and HEAD in $tree"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
git -C "$tree" show "$merge_base:docs/workflow/evals.md" > "$tmp/old.md" 2>/dev/null || : > "$tmp/old.md"
git -C "$tree" show "HEAD:docs/workflow/evals.md" > "$tmp/new.md" 2>/dev/null || : > "$tmp/new.md"

python3 -I - "$tmp/old.md" "$tmp/new.md" "$run" <<'PY'
import os
import re
import stat
import sys

old_md, new_md, run = sys.argv[1:4]


def rows(path):
    """{ID: (type, key points)} of the Scenarios table, split as scripts/eval/run.sh splits it."""
    out, section = {}, ""
    for line in open(path, encoding="utf-8"):
        if line.startswith("## "):
            section = line[3:].strip()
        if section == "Scenarios" and re.match(r"\| [EH][0-9]+ \|", line):
            c = [x.strip().replace("\\|", "|") for x in re.split(r"(?<!\\)\|", line)]
            out[c[1]] = (c[2], c[5])
    return out


def key_lines(path):
    """{ID: key line} of each `## <ID>` heading of a keys file: the line after the heading."""
    if not os.path.isfile(path):
        return {}
    lines = open(path, encoding="utf-8").read().split("\n")
    return {
        line[3:].strip(): lines[i + 1].strip()
        for i, line in enumerate(lines[:-1])
        if line.startswith("## ")
    }


def graded(folder):
    """The key text of each ID of keys.md, and the scored IDs of each (tag, packet) of labels.tsv."""
    scored, packets = set(), {}
    if os.path.isfile(folder + "/scores.tsv"):
        for line in open(folder + "/scores.tsv", encoding="utf-8"):
            cells = line.rstrip("\n").split("\t")
            if len(cells) > 1 and cells[:2] != ["tag", "scenario"]:
                scored.add((cells[0], cells[1]))
    if os.path.isfile(folder + "/labels.tsv"):
        for line in open(folder + "/labels.tsv", encoding="utf-8"):
            cells = line.rstrip("\n").split("\t")
            if len(cells) > 3 and (cells[1], cells[3]) in scored:
                packets.setdefault((cells[1], cells[2]), set()).add(cells[3])
    return key_lines(folder + "/keys.md"), packets


def mixed(sid, key):
    """True when a folder holds the exact key text of the ID and one grader packet holds the ID and another ID."""
    return any(
        keys.get(sid) == key and any(sid in ids and len(ids) > 1 for ids in packets.values())
        for keys, packets in folders
    )


def started(runs, name):
    """The time of the first row of decisions.tsv of a run folder, or its name when it has none."""
    try:
        lines = open(os.path.join(runs, name, "decisions.tsv"), encoding="utf-8").read().split("\n")
    except (OSError, UnicodeDecodeError):
        return name
    return (lines[1].split("\t")[0] if len(lines) > 1 else "") or name


def earlier_key(sid):
    """The key line of the ID in the newest keys.md of an eval* folder of a run folder that started earlier."""
    runs, name = os.path.split(os.path.abspath(run))
    mine = (started(runs, name), name)
    starts = sorted(((started(runs, n), n) for n in os.listdir(runs) if n != name), reverse=True)
    for other in (n for s, n in starts if (s, n) < mine):
        path = os.path.join(runs, other)
        if not os.path.isdir(path):
            continue
        for ev in sorted((n for n in os.listdir(path) if n.startswith("eval")), reverse=True):
            key = key_lines(os.path.join(path, ev, "keys.md")).get(sid)
            if key is not None:
                return key
    return None


before, after = rows(old_md), rows(new_md)
folders = [graded(d) for d, _, names in sorted(os.walk(run)) if "keys.md" in names]
bad = 0
for sid, (kind, key) in after.items():
    if kind == "agent" or "(holdout)" in key or (sid in before and before[sid][1] == key):
        continue
    if not mixed(sid, key):
        print(
            f"check-eval-keys: {sid} has a new or changed key and no eval folder in {run} "
            "with its exact key text in keys.md and a scores.tsv line in "
            "a grader packet that also holds another ID (a mixed packet, the form of the eval pass); the lead runs "
            "scripts/eval/run.sh for it and at least one other ID in one call in the background, "
            "before the gates; a run agent returns to the lead",
            file=sys.stderr,
        )
        bad = 1

for sid, key in key_lines(run + "/holdout-keys.md").items():
    if re.fullmatch(r"H[0-9]+", sid) and key and key != earlier_key(sid) and not mixed(sid, key):
        print(
            f"check-eval-keys: {sid} has a new or changed key in holdout-keys.md and no eval folder "
            f"in {run} with that key text in keys.md and a scores.tsv line in "
            "a grader packet that also holds another ID; give run.sh "
            f"--holdout-keys {run}/holdout-keys.md with at least one other ID; a run agent returns to the lead",
            file=sys.stderr,
        )
        bad = 1

TEXT = (".md", ".tsv", ".txt", ".json", ".csv", ".log", ".xml")
CAP = 1048576
MIN_POINT = 40


def flat(text):
    return " ".join(text.split())


def holdout_keys(path):
    """{ID: parts} of each `## H<n>` heading of holdout-keys.md: the key line after the heading, and
    each point of it of MIN_POINT characters or more, flat and with no end punctuation."""
    if not os.path.isfile(path):
        return {}
    lines = open(path, encoding="utf-8").read().split("\n")
    out = {}
    for i, line in enumerate(lines[:-1]):
        key = flat(lines[i + 1])
        if re.match(r"## (H[0-9]+)\s*$", line) and key:
            points = (p.rstrip(".;, ") for p in re.split(r"\([a-z]\) ", key))
            out[line[3:].strip()] = {key} | {p for p in points if len(p) >= MIN_POINT}
    return out


def key_copies(folder, secrets):
    """(ID, run-relative path) of each file of the run folder that holds a part of a holdout key."""
    found = []
    for d, dirs, names in os.walk(folder):
        dirs[:] = sorted(
            n for n in dirs if n != ".build" and not n.endswith((".app", ".dirigible"))
        )
        if d != folder and "keys.md" in names:
            dirs[:] = []
            continue
        for name in sorted(names):
            path = os.path.join(d, name)
            rel = os.path.relpath(path, folder)
            if rel == "holdout-keys.md" or not name.endswith(TEXT):
                continue
            try:
                info = os.lstat(path)
                if not stat.S_ISREG(info.st_mode) or info.st_size > CAP:
                    continue
                text = flat(open(path, encoding="utf-8").read())
            except (OSError, UnicodeDecodeError):
                continue
            found += [(sid, rel) for sid, parts in secrets.items() if any(p in text for p in parts)]
    return found


secrets = holdout_keys(run + "/holdout-keys.md")
for sid, rel in key_copies(run, secrets) if secrets else []:
    print(
        f"check-eval-keys: the key of {sid} stands in {rel}; a holdout key stays only in "
        "holdout-keys.md; replace the holdout, because an agent that read the file has seen its key",
        file=sys.stderr,
    )
    bad = 1
sys.exit(bad)
PY
