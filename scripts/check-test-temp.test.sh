#!/bin/bash
# Check that check-test-temp.sh passes a tree with no direct use of the user temp folder in Tests/,
# and fails a line with `temporaryDirectory`, `NSTemporaryDirectory`, or `dmcp-XXXXXX` in a Swift file
# of Tests/ other than TestTemp.swift, with its path and line. A `"/tmp"` folder literal and a `/tmp/`
# literal with an interpolation fail, unless the name starts `dmcp-\(getpid())-`; a fixed /tmp path
# passes. Check that two TestTemp.swift copies that differ fail, and that a use inside TestTemp.swift
# passes. Check that a committed shell script with cd and mktemp in one step fails. Each case runs in
# a new tree in a temporary git repo. Run by `make test-hooks`.
set -uo pipefail
check="$(cd "$(dirname "$0")" && pwd)/check-test-temp.sh"
failures=0
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE
tmp="$(mktemp -d)" || exit 1
trap 'rm -rf "$tmp"' EXIT
git -C "$tmp" init -q

# A new tree with two equal TestTemp.swift copies and one test file with no match.
tree() {
  rm -rf "${tmp:?}"/* "$tmp/.claude" "$tmp/.githooks"
  mkdir -p "$tmp/Tests/A" "$tmp/Tests/B" "$tmp/Sources/S"
  echo 'enum TestTemp { static let root = URL(filePath: "/tmp") }' | tee "$tmp/Tests/A/TestTemp.swift" > "$tmp/Tests/B/TestTemp.swift"
  printf 'import Foundation\n\nlet folder = TestTemp.root\n' > "$tmp/Tests/A/a.swift"
}
# plant <path> <line>: write the line as the third line of a file.
plant() { printf 'import Foundation\n\n%s\n' "$2" > "$tmp/$1"; }

# expect pass <name>, or expect fail <name> <message>. A fail is exit 1 and counts only with its
# message. A pass prints nothing.
expect() {
  local want="$1" name="$2" message="${3:-}" got output code
  git -C "$tmp" add -A
  output="$("$check" "$tmp" 2>&1)"
  code=$?
  case $code in 0) got=pass ;; 1) got=fail ;; *) got="exit $code" ;; esac
  if [[ "$got" == fail && "$want" == fail ]] && ! grep -qF -- "check-test-temp: $message" <<<"$output"; then
    got="fail without '$message' in [$output]"
  elif [[ "$got" == pass && -n "$output" ]]; then
    got="pass with output [$output]"
  fi
  [[ "$got" == "$want" ]] || { echo "FAIL: expected $want, got $got: $name"; failures=$((failures + 1)); }
}

tree; expect pass 'a clean tree'
tree; rm -rf "$tmp/Tests"; expect pass 'a tree with no Tests folder'
tree; plant Tests/A/a.swift 'let folder = FileManager.default.temporaryDirectory.appending(path: "x")'
expect fail 'a temporaryDirectory line' 'Tests/A/a.swift:3: use TestTemp.root'
tree; plant Tests/B/b.swift 'let folder = NSTemporaryDirectory()'
expect fail 'an NSTemporaryDirectory line' 'Tests/B/b.swift:3: use TestTemp.root'
tree; plant Tests/B/b.swift 'var template = Array("/tmp/dmcp-XXXXXX".utf8CString)'
expect fail 'a dmcp-XXXXXX template' 'Tests/B/b.swift:3: use TestTemp.root'
tree; plant Tests/B/b.swift 'var template = Array("/tmp/dmcp-\(getpid())-XXXXXX".utf8CString)'
expect pass 'a socket folder template with the pid'
tree; plant Tests/B/b.swift 'let tmp = try TemporaryFolder(in: URL(filePath: "/tmp"))'
expect fail 'a fixture in the /tmp folder' 'Tests/B/b.swift:3: a /tmp folder takes a dmcp-<pid>- name'
tree; plant Tests/B/b.swift 'URL(filePath: "/tmp/dapp-\(UUID().uuidString.prefix(8))/mcp.sock")'
expect fail 'a /tmp folder name with no pid' 'Tests/B/b.swift:3: a /tmp folder takes a dmcp-<pid>- name'
tree; plant Tests/B/b.swift 'let a = "/tmp/dmcp-\(getpid())-x", b = "/tmp/x-\(UUID())"'
expect fail 'a /tmp folder name with no pid beside one with the pid' 'Tests/B/b.swift:3: a /tmp folder takes a dmcp-<pid>- name'
tree; plant Tests/B/b.swift 'let package = "/tmp/Show.dirigible", long = "/tmp/" + String(repeating: "s", count: 9)'
expect pass 'a fixed /tmp path'
tree; plant Tests/A/TestTemp.swift 'let url = FileManager.default.temporaryDirectory'; cp "$tmp/Tests/A/TestTemp.swift" "$tmp/Tests/B/TestTemp.swift"
expect pass 'a temporaryDirectory line inside TestTemp.swift'
tree; echo '// changed' >> "$tmp/Tests/B/TestTemp.swift"
expect fail 'two TestTemp.swift copies that differ' 'Tests/B/TestTemp.swift: differs from Tests/A/TestTemp.swift'
tree; plant Sources/S/s.swift 'let folder = FileManager.default.temporaryDirectory'
expect pass 'a temporaryDirectory line outside Tests/'
tree; plant Tests/A/notes.md 'FileManager.default.temporaryDirectory'
expect pass 'a file that is not Swift'

# The make variable keeps the refused text out of this file, which the check reads too.
make='$(mktemp -d)'
for path in scripts/a.test.sh .claude/skills/s/scripts/b.sh .githooks/pre-x; do
  tree; mkdir -p "$tmp/${path%/*}"; plant "$path" "tmp=\"\$(cd \"$make\" && pwd -P)\""
  expect fail "cd and mktemp in one step in $path" "$path:3: make the temp folder in its own step"
done
tree; mkdir -p "$tmp/scripts"; plant scripts/a.sh "cd $make"
expect fail 'cd to an unquoted mktemp' 'scripts/a.sh:3: make the temp folder in its own step'
for form in "cd -- \"$make\"" "cd  \"$make\"" "cd \"\$(TMPDIR=/x /usr/bin/${make#??}\"" "cd \"\`${make:2:9}\`\"" "pushd \"$make\""; do
  tree; mkdir -p "$tmp/scripts"; plant scripts/a.sh "$form"
  expect fail "the form $form" 'scripts/a.sh:3: make the temp folder in its own step'
done
tree; mkdir -p "$tmp/scripts"; plant scripts/a.sh "cd \"\$1\" && tmp=\"$make\" || exit 1"
expect pass 'mktemp after a cd to another folder'
tree; mkdir -p "$tmp/scripts"; plant scripts/a.sh "tmp=\"$make\" || exit 1; tmp=\"\$(cd \"\$tmp\" && pwd -P)\" || exit 1"
expect pass 'mktemp and cd in two steps'

[[ $failures -eq 0 ]] || { echo "check-test-temp.test.sh: $failures failed"; exit 1; }
