#!/bin/bash
# Check typecheck.py with a fake swiftc, swift, and git: which modules it checks, what it prints,
# where it writes, and which tree gives the compile flags. Run by `make test-hooks`.
set -uo pipefail
failures=0
tmp="$(mktemp -d)" || exit 1
trap 'rm -rf "$tmp"' EXIT
# The script prints real paths.
tmp="$(cd "$tmp" && pwd -P)"
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }

# The oldest python3 that the script supports is the one of macOS.
py=/usr/bin/python3
[[ -x $py ]] || py=python3
script="$(cd "$(dirname "$0")" && pwd)/typecheck.py"

export FAKE="$tmp/fake" TMPDIR="$tmp/t"
mkdir -p "$FAKE" "$TMPDIR" "$tmp/bin"
PATH="$tmp/bin:$PATH"

# A source line is a directive, and a module file is the text of its sources. `fail` is an error of
# a declaration, `body` is an error that only -emit-sil finds.
cat > "$tmp/bin/swiftc" <<'EOF'
#!/bin/bash
echo "$*" >> "$FAKE/swiftc.log"
dirs=() module="" sil="" list=""
while (($#)); do
  case "$1" in
    -emit-module-path) module=$2; shift ;;
    -emit-sil) sil=1 ;;
    -I) dirs+=("$2"); shift ;;
    @*) list=${1#@} ;;
  esac
  shift
done
if [[ -n ${FAKE_SLEEP:-} ]]; then echo $$ > "$FAKE/started"; exec sleep 30; fi
[[ -z ${FAKE_DROP:-} ]] || rm -rf "$FAKE_DROP"
code=0 seen=""
say() { echo "$1" >&2; code=1; }
[[ -z $module ]] || : > "$module"
while IFS= read -r file; do
  file=${file#\'} file=${file%\'}
  [[ -z $module ]] || cat "$file" >> "$module"
  while read -r word a b rest; do
    case "$word" in
      import)
        found=""
        for d in "${dirs[@]}"; do [[ ! -f $d/$a.swiftmodule ]] || { found=$d/$a.swiftmodule; break; }; done
        if [[ -n $found ]]; then seen+=" $found"; else say "$file:1:8: error: no such module '$a'"; fi ;;
      needs) grep -qxF "symbol $a" $seen /dev/null || say "$file:3:1: error: cannot find '$a' in scope" ;;
      fail) say "$file:$a:$b: error: $rest" ;;
      body) [[ -z $sil ]] || say "$file:$a:$b: error: $rest" ;;
      raw) say "$a $b $rest" ;;
      macro)
        printf 'macro expansion #expect:1:22: error: %s\n`- %s:%s:%s: note: expanded code originates here\n' \
          "$rest" "$file" "$a" "$b" >&2
        code=1 ;;
    esac
  done < "$file"
done < "$list"
exit $code
EOF
cat > "$tmp/bin/swift" <<'EOF'
#!/bin/bash
echo "$*" > "$FAKE/swift.log"
while (($#)); do [[ $1 != --package-path ]] || package=$2; shift; done
cat "$package/dump.json"
EOF
# The files of $FAKE give the changes and the worktrees. A renamed file has its old path only with
# --no-renames, as in git.
cat > "$tmp/bin/git" <<'EOF'
#!/bin/bash
[[ $1 != -C ]] || shift 2
echo "$*" >> "$FAKE/git.log"
list() { [[ ! -f $FAKE/$1 ]] || tr '\n' '\0' < "$FAKE/$1"; }
case "$1 $2" in
  "merge-base missing") exit 128 ;;
  merge-base\ *) echo 0123abc ;;
  diff\ *)
    [[ " $* " == *' 0123abc '* && $* != *HEAD* ]] || exit 0
    list changed
    [[ -f $FAKE/renamed ]] || exit 0
    read -r old new < "$FAKE/renamed"
    [[ " $* " != *' --no-renames '* ]] || printf '%s\0' "$old"
    printf '%s\0' "$new" ;;
  "ls-files --others") [[ " $* " != *' --exclude-standard '* ]] || list untracked ;;
  "worktree list") while read -r t; do printf 'worktree %s\nHEAD 0\n\n' "$t"; done < "$FAKE/worktrees" ;;
esac
EOF
chmod +x "$tmp/bin/swiftc" "$tmp/bin/swift" "$tmp/bin/git"

# Core <- Audio <- App, with the C target CShim and the outside product Atomics under Audio, then
# TestSupport and two test targets.
package() { # package <tree>
  local r="$1"
  rm -rf "$r"
  mkdir -p "$r/Sources/Core" "$r/Sources/CShim/include" "$r/Sources/Audio" "$r/Sources/App" \
    "$r/Tests/TestSupport" "$r/Tests/CoreTests" "$r/Tests/AudioTests/Fixtures" "$r/scripts"
  echo 'manifest 1' > "$r/Package.swift"
  echo 'pins 1' > "$r/Package.resolved"
  echo 'int shim(void);' > "$r/Sources/CShim/include/shim.h"
  echo 'symbol CoreNew' > "$r/Sources/Core/Core.swift"
  printf 'import Core\nimport Atomics\nneeds CoreNew\n' > "$r/Sources/Audio/Audio.swift"
  echo 'import Audio' > "$r/Sources/App/App.swift"
  echo 'import Core' > "$r/Tests/TestSupport/Support.swift"
  printf 'import Core\nimport TestSupport\n' > "$r/Tests/CoreTests/CoreTests.swift"
  echo 'import Audio' > "$r/Tests/AudioTests/AudioTests.swift"
  echo 'fail 1 1 an excluded file is compiled' > "$r/Tests/AudioTests/Fixtures/Sample.swift"
  cat > "$r/dump.json" <<'EOF'
{"targets": [
 {"name": "App", "type": "executable", "dependencies": [{"byName": ["Audio", null]}]},
 {"name": "Audio", "type": "regular", "dependencies": [{"byName": ["Core", null]}, {"byName": ["CShim", null]},
   {"product": ["Atomics", "swift-atomics", null, null]}]},
 {"name": "AudioTests", "type": "test", "exclude": ["Fixtures"],
   "dependencies": [{"byName": ["Audio", null]}, {"target": ["CShim", null]}]},
 {"name": "CShim", "type": "regular", "dependencies": []},
 {"name": "Core", "type": "regular", "dependencies": []},
 {"name": "CoreTests", "type": "test", "dependencies": [{"byName": ["Core", null]}, {"byName": ["TestSupport", null]}]},
 {"name": "TestSupport", "type": "regular", "path": "Tests/TestSupport", "dependencies": [{"byName": ["Core", null]}]}
]}
EOF
}

# The build of a tree: a manifest call and a module file of an old version for each module.
built() { # built <tree> <module>...
  local r="$1" m="$1/.build/arch/debug/Modules" n
  shift
  rm -rf "$r/.build"
  mkdir -p "$m"
  for n in "$@"; do
    local owner=own
    [[ $n != Atomics ]] || owner=swift_atomics
    printf '    args: ["%s","-module-name","%s","-emit-module","-emit-module-path","%s","-c","@%s","-I","%s","-incremental","-Onone","-index-store-path","%s","-module-cache-path","%s","-package-name","%s"]\n' \
      "$tmp/bin/swiftc" "$n" "$m/$n.swiftmodule" "$r/.build/$n.sources" "$m" "$r/.build/index" "$r/.build/cache" "$owner" >> "$r/.build/debug.yaml"
    echo "symbol ${n}Old" > "$m/$n.swiftmodule"
  done
}
# PackageTests is a module that SwiftPM makes for the package: no target names it.
all=(App Audio AudioTests Core CoreTests TestSupport Atomics PackageTests)
tree="$tmp/tree" donor="$tmp/donor"
# fresh: a tree with no build, and one other worktree with a good build. It holds a stale module
# file with no call in its manifest.
fresh() {
  package "$tree"
  cp "$script" "$tree/scripts/"
  package "$donor"
  built "$donor" "${all[@]}"
  echo 'symbol Gone' > "$donor/.build/arch/debug/Modules/Gone.swiftmodule"
  rm -f "$FAKE"/*
  printf '%s\n' "$tree" "$donor" > "$FAKE/worktrees"
}

# run <changed path>...: the check of the tree with the paths on stdin. gitrun: the paths from git.
run() { out="$(printf '%s\n' "$@" | "$py" "$tree/scripts/typecheck.py" --paths 2>&1)"; code=$?; }
gitrun() { out="$("$py" "$tree/scripts/typecheck.py" 2>&1)"; code=$?; }
checked() { sed -n 's/^\([A-Za-z]*\) check: exit .*/\1/p' <<< "$out" | sort | tr '\n' ' '; }
has() { grep -qF -- "$1" <<< "$out" || fail "$2: no '$1' in: exit $code: $out"; }
is() { [[ $code -eq $1 ]] || fail "$3: exit $code, not $1: $out"; [[ "$(checked)" == "$2" ]] || fail "$3: checked '$(checked)', not '$2': $out"; }
folders() { find "$TMPDIR" -maxdepth 1 -name 'dirigible-typecheck-*' | wc -l | tr -d ' '; }

# C1: no changed file.
fresh
gitrun
is 0 "" "no change"
has 'no changed file' "no change"
[[ ! -f $FAKE/swiftc.log ]] || fail "no change starts no compiler"
grep -qx 'merge-base origin/main HEAD' "$FAKE/git.log" || fail "the default base is origin/main"

# C1: the changed files of git. An untracked file as the only change.
echo 'fail 2 5 the new file is checked' > "$tree/Sources/Core/New.swift"
echo Sources/Core/New.swift > "$FAKE/untracked"
gitrun
[[ $code -eq 1 ]] || fail "an untracked file: exit $code: $out"
has 'Sources/Core/New.swift:2:5: error: the new file is checked' "an untracked file"

# A deleted file.
fresh
echo Sources/App/Deleted.swift > "$FAKE/changed"
gitrun
is 0 "App " "a deleted file"

# A renamed file counts for both modules.
fresh
echo 'Sources/Core/Moved.swift Sources/App/Moved.swift' > "$FAKE/renamed"
gitrun
is 0 "App Audio Core " "a renamed file"

fresh
BASE=other gitrun
grep -qx 'merge-base other HEAD' "$FAKE/git.log" || fail "BASE gives the merge base"
BASE=missing gitrun
[[ $code -eq 2 ]] || fail "a base with no merge base: exit $code: $out"
has 'missing' "a base with no merge base"

# C1: a change of one Core file checks the product modules, and names the test modules.
fresh
run Sources/Core/Core.swift
is 0 "App Audio Core " "a Core change"
has 'not checked: AudioTests, TestSupport, CoreTests' "a Core change"
ALL=1 run Sources/Core/Core.swift
is 0 "App Audio AudioTests Core CoreTests TestSupport " "ALL=1"
ALL=1 run ''
is 0 "App Audio AudioTests Core CoreTests TestSupport " "ALL=1 with no change"
run Tests/CoreTests/CoreTests.swift
is 0 "CoreTests " "a test file"
run Tests/TestSupport/Support.swift
is 0 "TestSupport " "a TestSupport file"
has 'not checked: CoreTests' "a TestSupport file"
echo 2 >> "$tree/Package.swift"
run Package.swift
[[ $code -eq 2 ]] || fail "a changed Package.swift and no tree that built it: exit $code: $out"
has 'Package.swift differs' "a changed Package.swift"
built "$tree" "${all[@]}"
run Package.swift
is 0 "App Audio Core " "a changed Package.swift"
run docs/notes.md Tests/AudioTests/Fixtures/tokens.json
is 0 "" "a file of no module"
has 'no changed file' "a file of no module"

# C1: each local module comes from this tree. The other tree has an old Core.
fresh
run Sources/Audio/Audio.swift
is 0 "App Audio " "an old module in the other tree"
has 'Core module: exit 0' "an old module in the other tree"
! grep -qF -- "-I $donor" "$FAKE/swiftc.log" || fail "the module folder of the other tree is searched"
echo 'import Gone' >> "$tree/Sources/App/App.swift"
run Sources/App/App.swift
[[ $code -eq 1 ]] || fail "a stale module of the other tree: exit $code: $out"
has "no such module 'Gone'" "a stale module of the other tree"
fresh
echo 'import PackageTests' >> "$tree/Sources/App/App.swift"
run Sources/App/App.swift
has "no such module 'PackageTests'" "a module of this package with no target"

# C2: the errors, with paths relative to the tree.
fresh
echo 'body 7 3 a data race' >> "$tree/Sources/App/App.swift"
run Sources/App/App.swift
[[ $code -eq 1 ]] || fail "an error of a body: exit $code: $out"
grep -qx 'Sources/App/App.swift:7:3: error: a data race' <<< "$out" || fail "an error of a body: $out"

fresh
echo 'macro 139 13 errors thrown from here are not handled' >> "$tree/Tests/CoreTests/CoreTests.swift"
run Tests/CoreTests/CoreTests.swift
grep -qx 'Tests/CoreTests/CoreTests.swift:139:13: error: errors thrown from here are not handled' <<< "$out" ||
  fail "an error in a macro expansion: exit $code: $out"

fresh
echo 'raw <unknown>:0: error: a fault with no place' >> "$tree/Sources/App/App.swift"
run Sources/App/App.swift
[[ $code -eq 2 ]] || fail "an error with no place is no fault of the code: exit $code: $out"
grep -qx '<unknown>:0: error: a fault with no place' <<< "$out" || fail "an error with no place: $out"

fresh
printf 'raw the compiler crashed here\nraw error: compile command failed due to signal 6\n' >> "$tree/Sources/App/App.swift"
run Sources/App/App.swift
[[ $code -eq 2 ]] || fail "a compiler crash: exit $code: $out"
has 'the compiler crashed here' "a compiler crash"
echo 'fail 9 1 a real error' >> "$tree/Sources/Audio/Audio.swift"
run Sources/App/App.swift Sources/Audio/Audio.swift
[[ $code -eq 1 ]] || fail "an error of the code beside a crash: exit $code: $out"

# The module of an outside package is from another compiler than the one of today.
fresh
echo 'fail 2 8 module compiled with Swift 6.1 cannot be imported by the Swift 6.2 compiler: Atomics' >> "$tree/Sources/Audio/Audio.swift"
run Sources/Audio/Audio.swift
[[ $code -eq 2 ]] || fail "a module of another compiler: exit $code: $out"

# Another run removes the other tree during the check.
fresh
FAKE_DROP="$donor" run Sources/Audio/Audio.swift
[[ $code -eq 2 ]] || fail "the other tree goes during the check: exit $code: $out"
has "$donor changed during the check" "the other tree goes during the check"

fresh
echo 'fail 4 2 a duplicate type' >> "$tree/Sources/Core/Core.swift"
run Sources/Core/Core.swift
[[ $code -eq 1 ]] || fail "a dependency with an error: exit $code: $out"
[[ $(grep -cx 'Sources/Core/Core.swift:4:2: error: a duplicate type' <<< "$out") -eq 1 ]] || fail "one line for one error: $out"
has 'not checked, a module that they need failed: Audio, App' "a dependency with an error"

# C3: writes go to a folder of the run only, and the folder goes at the end.
fresh
built "$tree" "${all[@]}"
snapshot() { find "$tree" "$donor" -type f -exec cksum {} + | sort; }
before="$(snapshot)"
run Sources/Core/Core.swift
is 0 "App Audio Core " "the build of this tree"
has "flags from $tree" "the build of this tree"
[[ "$(snapshot)" == "$before" ]] || fail "a run changes a file of a tree"
[[ "$(folders)" == 0 ]] || fail "a folder stays after a run"
[[ -s $FAKE/swiftc.log ]] || fail "no compiler call"
while read -r call; do
  for flag in -emit-module-path -module-cache-path; do
    [[ $call != *"$flag "* || $call == *"$flag $TMPDIR/dirigible-typecheck-"* ]] || fail "$flag outside the folder of the run: $call"
  done
  [[ $call != *-index-store-path* ]] || fail "an index store: $call"
done < "$FAKE/swiftc.log"
grep -qF -- '--manifest-cache none' "$FAKE/swift.log" || fail "the manifest goes to the cache of the user"

mkdir "$TMPDIR/dirigible-typecheck-99999999-a" "$TMPDIR/dirigible-typecheck-$$-b" "$TMPDIR/other-99999999"
run Sources/App/App.swift
[[ ! -d $TMPDIR/dirigible-typecheck-99999999-a ]] || fail "the folder of a dead process stays"
[[ -d $TMPDIR/dirigible-typecheck-$$-b ]] || fail "the folder of a live process goes"
[[ -d $TMPDIR/other-99999999 ]] || fail "a folder of another name goes"
rmdir "$TMPDIR/dirigible-typecheck-$$-b" "$TMPDIR/other-99999999"

for signal in TERM HUP; do
  rm -f "$FAKE/started"
  FAKE_SLEEP=1 "$py" "$tree/scripts/typecheck.py" --paths <<< Sources/Core/Core.swift > "$tmp/signal.log" 2>&1 &
  pid=$!
  for _ in $(seq 100); do [[ ! -s $FAKE/started ]] || break; sleep 0.1; done
  [[ "$(folders)" == 1 ]] || fail "$signal: no folder while the compiler runs: $(cat "$tmp/signal.log")"
  kill -"$signal" "$pid" 2> /dev/null
  wait "$pid"
  code=$?
  [[ $code -ne 0 ]] || fail "$signal: exit 0"
  [[ "$(folders)" == 0 ]] || fail "$signal: the folder stays"
  ! kill -0 "$(cat "$FAKE/started" 2> /dev/null)" 2> /dev/null || fail "$signal: the compiler still runs"
done

# C4: which tree gives the flags.
fresh
bad="$tmp/bad"
package "$bad"
built "$bad" App Audio AudioTests Core CoreTests Atomics
printf '%s\n' "$tree" "$bad" "$donor" > "$FAKE/worktrees"
run Sources/Core/Core.swift
is 0 "App Audio Core " "a manifest without one target, then a good one"
has "flags from $donor" "a manifest without one target, then a good one"
printf '%s\n' "$tree" "$bad" > "$FAKE/worktrees"
run Sources/Core/Core.swift
is 2 "" "a manifest without one target"
has "$bad: no call for target TestSupport" "a manifest without one target"

for file in Package.swift Package.resolved; do
  fresh
  echo 2 >> "$donor/$file"
  run Sources/Core/Core.swift
  is 2 "" "another $file"
  has "$donor: $file differs" "another $file"
done

# A manifest from before the last edit of the package has old flags, also in this tree.
for file in Package.swift Package.resolved; do
  fresh
  built "$tree" "${all[@]}"
  touch -t 200001010000 "$tree/.build/debug.yaml" "$tree/Package.swift" "$tree/Package.resolved"
  touch -t 200001010001 "$tree/$file"
  run Sources/Core/Core.swift
  is 0 "App Audio Core " "a manifest older than $file, then a good one"
  has "flags from $donor" "a manifest older than $file, then a good one"
  echo "$tree" > "$FAKE/worktrees"
  run Sources/Core/Core.swift
  is 2 "" "a manifest older than $file"
  has "$tree: the manifest is older than $file" "a manifest older than $file"
done

fresh
rm "$donor/.build/arch/debug/Modules/Atomics.swiftmodule"
run Sources/Core/Core.swift
is 2 "" "no module of an outside package"
has 'Atomics.swiftmodule' "no module of an outside package"

fresh
rm -rf "$donor/.build"
run Sources/Core/Core.swift
is 2 "" "no manifest"
has '.build/debug.yaml' "no manifest"

# A changed C header counts for the modules that depend on its target, and needs a tree with an
# equal one.
fresh
echo 'int shim(void) { return 1; }' > "$donor/Sources/CShim/shim.c"
run Sources/Core/Core.swift
is 0 "App Audio Core " "another C source with equal headers"
fresh
echo 'int more(void);' >> "$tree/Sources/CShim/include/shim.h"
run Sources/CShim/include/shim.h
is 2 "" "a changed header"
has "$donor: folder Sources/CShim differs" "a changed header"
cp "$tree/Sources/CShim/include/shim.h" "$donor/Sources/CShim/include/shim.h"
run Sources/CShim/include/shim.h
is 0 "App Audio AudioTests " "a changed header that the other tree has"
has 'not checked, no Swift code: CShim' "a changed header that the other tree has"

# The line of the header for a hand-back file, in a file with no `set -e`, in the bash of macOS.
# --patch: each patch is checked alone against the modules of the tree, and the tree keeps its bytes.
fresh
patch_of() { # patch_of <file> <line>: a patch that adds one line at the end of a one-line file
  printf -- '--- a/%s\n+++ b/%s\n@@ -1 +1,2 @@\n %s\n+%s\n' "$1" "$1" "$(cat "$tree/$1")" "$2"
}
patch_of Sources/App/App.swift 'body 7 3 a value that is never used' > "$tmp/bad.patch"
patch_of Sources/Core/Core.swift 'symbol CoreNewer' > "$tmp/good.patch"
printf -- '--- /dev/null\n+++ b/Sources/App/New.swift\n@@ -0,0 +1 @@\n+fail 1 2 the new file is checked\n' > "$tmp/new.patch"
bytes() { (cd "$tree" && find . -type f -exec shasum {} + | sort); }
patches() { out="$(cd "$tmp" && "$py" "$tree/scripts/typecheck.py" --patch "$@" 2>&1)"; code=$?; }
before="$(bytes)"
patches bad.patch good.patch new.patch
[[ $code -eq 1 ]] || fail "--patch with a fault: exit $code: $out"
[[ "$(grep -E '^[a-z]+\.patch: ' <<< "$out" | tr '\n' ' ')" == 'bad.patch: FAULT good.patch: ok new.patch: FAULT ' ]] ||
  fail "--patch: no line for each patch: $out"
has 'Sources/App/App.swift:7:3: error: a value that is never used' "--patch"
has 'Sources/App/New.swift:1:2: error: the new file is checked' "--patch with a new file"
[[ "$(grep -c '^Core module' <<< "$out")" == 1 ]] || fail "--patch makes a module file more than one time: $out"
[[ "$(bytes)" == "$before" ]] || fail "--patch changed the tree"
patches good.patch
[[ $code -eq 0 ]] || fail "--patch with no fault: exit $code: $out"

# Git makes other prefixes with diff.mnemonicPrefix and --no-index.
for pair in i/w c/i c/w o/w 1/2; do
  sed -e "s|^--- a/|--- ${pair%/*}/|" -e "s|^+++ b/|+++ ${pair#*/}/|" "$tmp/bad.patch" > "$tmp/pre.patch"
  patches pre.patch
  [[ $code -eq 1 ]] || fail "the prefixes $pair: exit $code: $out"
  has 'pre.patch: FAULT' "the prefixes $pair"
done

# A patch that the script cannot check has its own line, and the other patches are checked. The module files have no patch
# in them, so a symbol that one module adds and another one uses is no fault.
both() { patch_of Sources/Core/Core.swift 'symbol CoreNewer'; patch_of "$1" "$2"; }
both Sources/App/App.swift 'needs CoreNewer' > "$tmp/both.patch"
{ printf -- '--- a/%s\n+++ b/%s\n@@ -1 +1,2 @@\n int shim(void);\n+int more(void);\n' Sources/CShim/include/shim.h Sources/CShim/include/shim.h
  patch_of Sources/App/App.swift 'body 1 1 more is not in scope'; } > "$tmp/header.patch"
sed -e 's|^--- a/|--- |' -e 's|^+++ b/|+++ |' "$tmp/good.patch" > "$tmp/plain.patch"
{ cat "$tmp/good.patch"; printf -- '--- a/Package.swift\n+++ b/Package.swift\n@@ -1 +1,2 @@\n %s\n+new flags\n' "$(head -1 "$tree/Package.swift")"; } > "$tmp/manifest.patch"
for given in both.patch header.patch plain.patch manifest.patch no.patch; do
  patches "$given" good.patch
  [[ $code -eq 2 && "$out" != *FAULT* ]] || fail "$given and a good patch: exit $code: $out"
  has "$given: not checked: " "$given and a good patch"
  has 'good.patch: ok' "$given and a good patch"
  patches "$given" bad.patch
  [[ $code -eq 1 ]] || fail "$given and a bad patch: exit $code: $out"
done
patches both.patch
[[ $code -eq 2 ]] || fail "only a patch that the script cannot check: exit $code: $out"
has 'both.patch: not checked: it changes Core and App, and App needs Core' "a patch of two modules"
patch_of Tests/TestSupport/Support.swift 'symbol Helper' > "$tmp/apart.patch"
patch_of Sources/App/App.swift 'symbol AppNew' >> "$tmp/apart.patch"
patches apart.patch
[[ $code -eq 0 ]] || fail "a patch of two modules that do not need each other: exit $code: $out"
echo 'other text' > "$tree/Sources/Core/Core.swift"
patches good.patch
[[ $code -eq 2 ]] || fail "a patch that does not apply: exit $code: $out"
grep -qi 'hunk' <<< "$out" || fail "a patch that does not apply: no reason from patch: $out"
patches no.patch
[[ $code -eq 2 ]] || fail "--patch with no such file: exit $code: $out"
patches
[[ $code -eq 2 ]] || fail "--patch with no file name: exit $code: $out"

mkdir -p "$tmp/hand/scripts"
printf '#!/bin/bash\nexit "$FAKE_CODE"\n' > "$tmp/hand/scripts/with-lock.sh"
chmod +x "$tmp/hand/scripts/with-lock.sh"
line="$(sed -n 's/^ *\(WITH_LOCK_NO_CAP=1 .*typecheck\.py ||.*\)$/\1/p' "$script")"
[[ -n $line ]] || fail "the header has no line for a hand-back file"
printf 'cd "%s"\n%s\necho the build\n' "$tmp/hand" "$line" > "$tmp/hand/file.sh"
for given in 0 1 2 75; do
  want='' got="$(FAKE_CODE=$given /bin/bash "$tmp/hand/file.sh")"
  [[ $given != [02] ]] || want='the build'
  [[ $got == "$want" ]] || fail "a hand-back file after exit $given: '$got', not '$want'"
done

((failures == 0)) || { echo "$failures failures"; exit 1; }
echo "typecheck.test.sh: all cases pass"
