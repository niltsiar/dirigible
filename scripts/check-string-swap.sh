#!/bin/bash
# Check that each call of withStrings (HeaderStateLineTests) in a Swift file under Tests/ sits in a
# suite that scripts/string-swap.suites names as <module>.<suite>. The swap gives its table to each
# thread of the process, so test-shards.sh and test-filter.sh run the listed suites in a process of
# their own with --no-parallel: an unlisted caller runs beside other tests and changes their strings.
# The suite of a call is the top-level type, a declaration or an extension (the decl parser of
# swift-suites.sh), that holds its line, and the module is the folder under Tests/. A line that
# starts with // does not count.
# Exit 1 with a `check-string-swap:` line for each problem; exit 2 when the list cannot be read.
# Usage: scripts/check-string-swap.sh [root]. `make check-slow-gates` runs it.
# scripts/check-string-swap.test.sh tests it.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="${1:-$(cd "$here/.." && pwd)}"
[[ -d "$root/Tests" ]] || exit 0
cd "$root"
list=scripts/string-swap.suites
[[ -r "$list" ]] || { echo "check-string-swap: $list cannot be read" >&2; exit 2; }
source "$here/swift-suites.sh"
problems="$(find Tests -type f -name '*.swift' -exec awk -v list="$list" "$decl_awk"'
    FILENAME == list { if ($0 !~ /^(#|$)/) listed[$0] = 1; next }
    FNR == 1 { m = FILENAME; sub(/^Tests\//, "", m); sub(/\/.*/, "", m); cur = "" }
    { d = decl($0); if (d != "") cur = ($0 ~ /\{.*\}[ \t]*$/) ? "" : m "." d; else if ($0 ~ /^\}/) cur = "" }
    $0 !~ /^[ \t]*\/\// && /withStrings\(/ {
        if (cur == "") print FILENAME ":" FNR ": a call of withStrings outside a type"
        else if (!(cur in listed)) print FILENAME ":" FNR ": " cur " calls withStrings; add it to " list
    }' "$list" {} +)"
[[ -n "$problems" ]] || exit 0
sed 's/^/check-string-swap: /' <<<"$problems"
exit 1
