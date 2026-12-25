#!/bin/bash
# Check that no Swift file under Tests/ makes a fixture folder outside the folder of its test
# target: a DirigibleTestRun-<pid>-<UUID> folder, which scripts/sweep-test-temp.sh removes when the
# process is dead. A line with `temporaryDirectory`, `NSTemporaryDirectory`, or `dmcp-XXXXXX` fails,
# outside the TestTemp.swift files: a fixture uses `TestTemp.root`, and a socket folder carries the
# pid in its name. A folder in /tmp fails too, outside TestTemp.swift: a `"/tmp"` literal, or a
# `"/tmp/` literal with an interpolation (a name made at run time), unless the name starts
# `dmcp-\(getpid())-`, the form that the sweep matches. A fixed /tmp path passes: it names a file
# that the test does not make. The TestTemp.swift copies, one for each test target, must also be
# equal, because the targets share no code. The match is text, on one line: a use through another
# name passes.
# A committed shell script (*.sh or .githooks/) that runs mktemp inside the argument of cd fails too:
# after a failed mktemp, bash 3.2 stays in the current folder, and the EXIT trap of the script then
# deletes that folder.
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

status=0
hits="$(grep -rnE --include='*.swift' '"/tmp"|"/tmp/[^"]*\\\(' Tests)" || status=$?
[[ $status -le 1 ]] || { echo "check-test-temp: grep failed with status $status" >&2; exit 2; }
if [[ -n "$hits" ]]; then
  problems+="$(awk -F: '$1 !~ /(^|\/)TestTemp\.swift$/ {
    text = substr($0, length($1) + length($2) + 3)
    gsub(/"\/tmp\/dmcp-\\\(getpid\(\)\)-/, "", text)
    if (text ~ /"\/tmp"|"\/tmp\/[^"]*\\\(/) print $1 ":" $2 ": a /tmp folder takes a dmcp-<pid>- name"
  }' <<<"$hits")"$'\n'
fi

status=0
# Remove the flake-stats.test.sh exception when that file has the two steps.
hits="$(git grep -nE '(cd|pushd) [^;|&]*(\$\(|`)[^)`]*mktemp' -- '*.sh' .githooks ':!scripts/flake-stats.test.sh')" || status=$?
[[ $status -le 1 ]] || { echo "check-test-temp: git grep failed with status $status" >&2; exit 2; }
if [[ -n "$hits" ]]; then
  problems+="$(awk -F: '{ print $1 ":" $2 ": make the temp folder in its own step: tmp=\"$(mktemp -d)\" || exit 1" }' <<<"$hits")"$'\n'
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
