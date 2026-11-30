#!/bin/bash
# Check that check-string-swap.sh passes a tree whose calls of withStrings each sit in a suite of
# scripts/string-swap.suites (its declaration or an extension), and fails a call in an unlisted
# suite, a listed suite name of another module, or a call outside a type, with its path and line.
# Check that a commented line does not count, and that a list that cannot be read exits 2. Each
# case runs in a new tree in a temporary folder. Run by `make test-hooks`.
set -uo pipefail
check="$(cd "$(dirname "$0")" && pwd)/check-string-swap.sh"
failures=0
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# A new tree: the list names DirigibleTests.ATests, ATests.swift declares it and calls withStrings.
tree() {
  rm -rf "${tmp:?}"/*
  mkdir -p "$tmp/Tests/DirigibleTests" "$tmp/Tests/DirigibleAudioTests" "$tmp/scripts"
  printf '# A comment line.\nDirigibleTests.ATests\n' > "$tmp/scripts/string-swap.suites"
  printf 'struct ATests {\n    @Test func a() async throws {\n        try await withStrings("de") {}\n    }\n}\n' > "$tmp/Tests/DirigibleTests/ATests.swift"
}
# plant <path> <type line>: a file with the type line, a call of withStrings on line 3, and a brace.
plant() { printf '%s\n    @Test func b() async throws {\n        try await HeaderStateLineTests().withStrings("en") {}\n    }\n}\n' "$2" > "$tmp/$1"; }

# expect pass <name>, or expect fail <name> <message>. A fail is exit 1 and counts only with its
# message. A pass prints nothing.
expect() {
  local want="$1" name="$2" message="${3:-}" got output code
  output="$("$check" "$tmp" 2>&1)"
  code=$?
  case $code in 0) got=pass ;; 1) got=fail ;; *) got="exit $code" ;; esac
  if [[ "$got" == fail && "$want" == fail ]] && ! grep -qxF -- "check-string-swap: $message" <<<"$output"; then
    got="fail without '$message' in [$output]"
  elif [[ "$got" == pass && -n "$output" ]]; then
    got="pass with output [$output]"
  fi
  [[ "$got" == "$want" ]] || { echo "FAIL: expected $want, got $got: $name"; failures=$((failures + 1)); }
}

tree; expect pass 'a call in the declaration of a listed suite'
tree; plant 'Tests/DirigibleTests/ATests+More.swift' 'extension ATests {'
expect pass 'a call in an extension of a listed suite'
tree; plant 'Tests/DirigibleTests/BTests.swift' '@MainActor struct BTests {'
expect fail 'a call in an unlisted suite' 'Tests/DirigibleTests/BTests.swift:3: DirigibleTests.BTests calls withStrings; add it to scripts/string-swap.suites'
tree; plant 'Tests/DirigibleAudioTests/ATests+Other.swift' 'extension ATests {'
expect fail 'a listed suite name in another module' 'Tests/DirigibleAudioTests/ATests+Other.swift:3: DirigibleAudioTests.ATests calls withStrings; add it to scripts/string-swap.suites'
tree; printf 'struct CTests {}\n\n@Test func free() async throws {\n    try await HeaderStateLineTests().withStrings("en") {}\n}\n' > "$tmp/Tests/DirigibleTests/CTests.swift"
expect fail 'a call outside a type' 'Tests/DirigibleTests/CTests.swift:4: a call of withStrings outside a type'
tree; printf 'struct DTests {\n    // withStrings(language) gives the table.\n}\n' > "$tmp/Tests/DirigibleTests/DTests.swift"
expect pass 'a commented line'
tree; : > "$tmp/scripts/string-swap.suites"; expect fail 'an empty list' 'Tests/DirigibleTests/ATests.swift:3: DirigibleTests.ATests calls withStrings; add it to scripts/string-swap.suites'
tree; rm "$tmp/scripts/string-swap.suites"; expect 'exit 2' 'no list'
tree; rm -rf "$tmp/Tests"; expect pass 'a tree with no Tests folder'

[[ $failures -eq 0 ]] || { echo "check-string-swap.test.sh: $failures failures"; exit 1; }
echo "check-string-swap.test.sh: all passed"
