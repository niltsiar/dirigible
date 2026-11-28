#!/bin/bash
# Check that no Swift file under Tests/ makes a fixture folder outside the folder of its test
# target: a DirigibleTestRun-<pid>-<UUID> folder, which scripts/sweep-test-temp.sh removes when the
# process is dead. A line with `temporaryDirectory`, `NSTemporaryDirectory`, or `dmcp-XXXXXX` fails,
# outside the TestTemp.swift files: a fixture uses `TestTemp.root`, and a socket folder carries the
# pid in its name. The TestTemp.swift copies, one for each test target, must also be equal, because
# the targets share no code. The match is text, on one line: a use through another name passes.
# Exit 1 with a `check-test-temp:` line for each problem; exit 2 when a pass fails to run.
# Usage: scripts/check-test-temp.sh [root]. `make check-slow-gates` and the pre-commit hook run it.
set -euo pipefail
root="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
[[ -d "$root/Tests" ]] || exit 0
cd "$root"
problems=""

status=0
hits="$(grep -rnE --include='*.swift' 'temporaryDirectory|NSTemporaryDirectory|dmcp-XXXXXX' Tests)" || status=$?
[[ $status -le 1 ]] || { echo "check-test-temp: grep failed with status $status" >&2; exit 2; }
if [[ -n "$hits" ]]; then
  problems+="$(awk -F: '$1 !~ /(^|\/)TestTemp\.swift$/ { print $1 ":" $2 ": use TestTemp.root" }' <<<"$hits")"$'\n'
fi

first=""
firstsum=""
while IFS= read -r file; do
  sum="$(shasum < "$file")"
  if [[ -z "$first" ]]; then
    first="$file"
    firstsum="$sum"
  elif [[ "$sum" != "$firstsum" ]]; then
    problems+="$file: differs from $first"$'\n'
  fi
done < <(find Tests -type f -name TestTemp.swift | LC_ALL=C sort)

[[ -n "${problems//[[:space:]]/}" ]] || exit 0
while IFS= read -r line; do
  [[ -z "$line" ]] || echo "check-test-temp: $line"
done <<<"$problems"
exit 1
