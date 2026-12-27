#!/bin/bash
# Check that check-warnings.sh passes a good manifest and fails each manifest that lets a warning
# through. Run by `make check`. dump-package reads only the manifest, so the fixtures need no
# build and no network. Only the C and C++ cases make a source folder with a source file.
set -uo pipefail
check="$(cd "$(dirname "$0")" && pwd)/check-warnings.sh"
failures=0
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# Writes a manifest with a library target A and a test target B, with these Swift settings, and
# optional C and C++ settings for A.
manifest() {
  printf '// swift-tools-version: 6.2\nimport PackageDescription\nlet package = Package(\n    name: "F",\n    targets: [\n        .target(name: "A", cSettings: [%s], cxxSettings: [%s], swiftSettings: [%s]),\n        .testTarget(name: "B", swiftSettings: [%s]),\n    ])\n' \
    "${3:-}" "${4:-}" "$1" "$2" > "$tmp/Package.swift"
}

# expect pass <name>, or expect fail <name> <message>. A failure counts only with its rule
# message, so a manifest that does not compile cannot pass as a refused one.
expect() {
  local want="$1" name="$2" message="${3:-}" got output
  output="$("$check" "$tmp" 2>&1 >/dev/null)" && got=pass || got=fail
  if [[ "$got" == fail && "$want" == fail ]] && ! grep -qF "$message" <<<"$output"; then
    got="fail without '$message'"
  fi
  [[ "$got" == "$want" ]] || { echo "FAIL: expected $want, got $got: $name"; failures=$((failures + 1)); }
}

strict='.treatAllWarnings(as: .error)'
manifest "$strict" "$strict"; expect pass 'each target treats warnings as errors'
missing='B: no treatAllWarnings(as: .error) for every configuration'
manifest "$strict" ''; expect fail 'a test target without the setting' "$missing"
manifest '' "$strict"; expect fail 'a library target without the setting' "${missing/B:/A:}"
manifest '' "$strict" "$strict"; expect fail 'the setting only for C' "${missing/B:/A:}"
manifest '.treatAllWarnings(as: .error, .when(configuration: .debug))' "$strict"
expect fail 'the setting only in debug' "${missing/B:/A:}"
manifest "$strict, .treatWarning(\"DeprecatedDeclaration\", as: .warning)" "$strict"
expect fail 'an exception for one warning' 'A: the treatWarning setting'
manifest "$strict, .treatAllWarnings(as: .warning)" "$strict"; expect fail 'a second setting back to warnings' 'A: the treatAllWarnings setting'
manifest "$strict, .unsafeFlags([\"-suppress-warnings\"])" "$strict"; expect fail 'an unsafe flag' 'A: the unsafeFlags setting'
optimizer='"-O", "-Xfrontend", "-assert-config", "-Xfrontend", "Debug"'
manifest "$strict, .unsafeFlags([$optimizer], .when(configuration: .debug))" "$strict"
expect pass 'the optimizer in a debug build'
manifest "$strict, .unsafeFlags([$optimizer])" "$strict"
expect fail 'the optimizer flags in each build' 'A: the unsafeFlags setting'
manifest "$strict, .unsafeFlags([$optimizer, \"-suppress-warnings\"], .when(configuration: .debug))" "$strict"
expect fail 'a flag beside the optimizer flags' 'A: the unsafeFlags setting'

# A target with a .c file in its folder needs the setting for C too.
mkdir -p "$tmp/Sources/A" && touch "$tmp/Sources/A/a.c"
manifest "$strict" "$strict"; expect fail 'a C target with only the Swift setting' 'A: no treatAllWarnings(as: .error) for C'
manifest "$strict" "$strict" "$strict"; expect pass 'a C target with the C setting'
manifest "$strict" "$strict" "$strict, .disableWarning(\"shorten-64-to-32\")"
expect fail 'a disableWarning setting' 'A: the disableWarning setting'

# A target with a C++ or Objective-C++ file in its folder needs the setting for C++ too.
rm "$tmp/Sources/A/a.c"
for ext in cpp cc mm; do
  touch "$tmp/Sources/A/a.$ext"
  manifest "$strict" "$strict" "$strict"
  expect fail "a .$ext target with no C++ setting" 'A: no treatAllWarnings(as: .error) for C++'
  rm "$tmp/Sources/A/a.$ext"
done
touch "$tmp/Sources/A/a.cpp"
manifest "$strict" "$strict" '' "$strict"; expect pass 'a C++ target with the C++ setting'

[[ $failures -eq 0 ]] && echo "check-warnings tests: all passed"
exit $((failures > 0))
