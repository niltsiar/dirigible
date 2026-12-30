#!/bin/bash
# Check that check-async-frames.py refuses two objects with other frame sizes for one shared async function (an
# optimized one and a plain one), names both targets, passes one object alone, and refuses a folder with no object.
# swiftc makes the objects. make test-hooks runs it.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
failures=0
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }
run() { code=0; "$here/check-async-frames.py" "$tmp/$1" > "$tmp/out" 2>&1 || code=$?; }

cat > "$tmp/call.swift" <<'EOF'
public func pass<T: Sendable>(_ value: T) async -> T { await withCheckedContinuation { $0.resume(returning: value) } }
EOF
mkdir -p "$tmp/one/Plain.build" "$tmp/two/Plain.build" "$tmp/two/Fast.build" "$tmp/none"
# The library has the function from macOS 15, so an older target gets the copy.
compile() { xcrun swiftc -parse-as-library -target "$(uname -m)-apple-macos14.0" "$1" -module-name "$2" -c "$tmp/call.swift" -o "$tmp/$3"; }
compile -Onone Plain one/Plain.build/call.o && compile -O Fast two/Fast.build/call.o || fail "swiftc made no object"
cp "$tmp/one/Plain.build/call.o" "$tmp/two/Plain.build/call.o"

run two
[[ $code -eq 1 ]] || fail "two sizes: exit $code"
grep -q 'withCheckedContinuation.* bytes in Fast; .* bytes in Plain' "$tmp/out" || fail "two sizes: $(cat "$tmp/out")"
run one
[[ $code -eq 0 && ! -s "$tmp/out" ]] || fail "one size: exit $code: $(cat "$tmp/out")"
run none
[[ $code -eq 1 ]] && grep -q 'no object in' "$tmp/out" || fail "no object: exit $code: $(cat "$tmp/out")"

[[ $failures -eq 0 ]] && echo "check-async-frames.test.sh: all passed"
exit "$((failures > 0))"
