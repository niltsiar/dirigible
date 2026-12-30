#!/bin/bash
# Test scripts/eval/run.sh: the search for a holdout key in the run folders. A stub stands for claude, and no session starts.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd -P)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/dirigible-eval-run-XXXXXX")" || exit 1
trap 'rm -rf "$tmp"' EXIT
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE
g() { git -C "$tmp/repo" -c core.fsmonitor=false -c user.name=t -c user.email=t@example.com "$@"; }

repo="$tmp/repo"
mkdir -p "$repo/scripts/eval" "$repo/docs/workflow" "$tmp/bin"
cp "$here/run.sh" "$repo/scripts/eval/"
printf '## Scenarios\n\n| H1 | retention | s | q | In the run folder (holdout). | `a.md` | - | - |\n' > "$repo/docs/workflow/evals.md"
printf '#!/bin/bash\nexit 1\n' > "$tmp/bin/claude"
chmod +x "$tmp/bin/claude"
g init -q && g add . && g commit -q -m base || exit 1

# bash 3.2 keeps the pipe of a process substitution open until its function returns. The limit makes the leak an error.
runs="$repo/.scratchpads/runs"
for ((i = 1000; i < 1300; i++)); do mkdir -p "$runs/$i/eval"; done
out="$(ulimit -n 128; PATH="$tmp/bin:$PATH" "$repo/scripts/eval/run.sh" "$tmp/out" HEAD HEAD H1 a 2>&1)"
code=$?
if [[ $code -ne 2 || $out != *'H1 is a holdout with no key'* || $out == *'Too many open files'* ]]; then
  echo "FAIL: a search of 300 run folders with no key: exit $code, output [${out:0:300}]"
  exit 1
fi
echo "eval/run.sh: ok"
