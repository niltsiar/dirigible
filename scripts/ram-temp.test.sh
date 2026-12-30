#!/bin/bash
# Check that ram-temp.sh gives its command a folder on a RAM disk with a Trash in DIRIGIBLE_TEST_TEMP, passes the
# arguments and the exit code, removes the disk at the end and at a TERM, removes the disk of a dead
# process, runs the command as it is with DIRIGIBLE_TEST_TEMP set, and falls back to the user temp
# folder when hdiutil fails. It makes real RAM disks. make test-hooks runs it.
set -uo pipefail
script="$(cd "$(dirname "$0")" && pwd)/ram-temp.sh"
failures=0
tmp="$(mktemp -d)" || exit 1
trap 'rm -rf "$tmp"' EXIT
unset DIRIGIBLE_TEST_TEMP
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }
# ram_images: the disks of the RAM images, sorted.
ram_images() { hdiutil info | awk '/^image-path/ { ram = $NF ~ /^ram:/ } ram && /^\/dev\/disk[0-9]+[[:space:]]*$/ { print $1 }' | sort; }
mounted() { mount | grep -qF " on /private$1 ("; }
# started <file>: waits until the call $pid wrote the file. On a busy Mac, macOS can take minutes to make a disk.
started() {
  local end=$((SECONDS + 900))
  until [[ -s "$1" ]]; do
    if ! kill -0 "$pid" 2>/dev/null || ((SECONDS > end)); then
      echo "FAIL: the call ended or took over 900 s before it wrote $1"
      kill -TERM "$pid" 2>/dev/null
      wait "$pid"
      exit 1
    fi
    /bin/sleep 0.1
  done
}

# This call removes the disk of an earlier dead process.
"$script" true
images="$(ram_images)"
out="$("$script" bash -c 'echo "$DIRIGIBLE_TEST_TEMP"; mount | grep -F " on /private$DIRIGIBLE_TEST_TEMP ("; echo "$1"; echo x > "$DIRIGIBLE_TEST_TEMP/file" || exit 9; [[ -d "$DIRIGIBLE_TEST_TEMP/.Trashes/$UID" ]] || exit 8; exit 7' _ 'two words' 2>&1)"
code=$?
at="$(head -n 1 <<<"$out")"
[[ $code -eq 7 ]] || fail "exit $code, want 7: $out"
[[ "$at" =~ ^"$(getconf DARWIN_USER_TEMP_DIR)"dirigible-ram-[0-9]+$ && "$out" == *"$at (apfs"*nobrowse* && "$out" == *'two words'* ]] || fail "no RAM disk or argument: $out"
[[ ! -e "$at" ]] && ! mounted "$at" || fail "the disk stays: $at"

"$script" bash -c 'echo "$DIRIGIBLE_TEST_TEMP" > "$1"; exec /bin/sleep 3600' _ "$tmp/at" &
pid=$!
started "$tmp/at"
at="$(cat "$tmp/at")"
mounted "$at" || fail "TERM: no RAM disk at [$at]"
kill -TERM "$pid"
wait "$pid"
code=$?
[[ $code -eq 143 && ! -e "$at" ]] || fail "TERM: exit $code, want 143, or the disk stays"

image="$(ram_images)"
[[ "$image" == "$images" ]] || fail "the RAM disks after the runs: [$image], before: [$images]"

# A TERM while hdiutil makes the disk: no command starts.
mkdir "$tmp/slow"
printf '#!/bin/bash\necho > "%s"\n/bin/sleep 1\nexit 1\n' "$tmp/making" > "$tmp/slow/hdiutil"
chmod +x "$tmp/slow/hdiutil"
PATH="$tmp/slow:$PATH" "$script" touch "$tmp/ran" 2>/dev/null &
pid=$!
started "$tmp/making"
kill -TERM "$pid"
wait "$pid"
code=$?
[[ $code -eq 143 && ! -e "$tmp/ran" ]] || fail "TERM before the command: exit $code, want 143, or the command ran"

# A KILL leaves the disk, and the next call removes it.
"$script" bash -c 'echo "$DIRIGIBLE_TEST_TEMP $$" > "$1"; exec /bin/sleep 3600' _ "$tmp/killed" 2>/dev/null &
pid=$!
started "$tmp/killed"
read -r at child < "$tmp/killed"
kill -KILL "$pid" "$child"
wait "$pid" 2>/dev/null
mounted "$at" || fail "KILL: the disk is gone before the next call"
"$script" true
[[ ! -e "$at" ]] || fail "KILL: the next call left $at"

out="$(DIRIGIBLE_TEST_TEMP="$tmp" "$script" bash -c 'echo "$DIRIGIBLE_TEST_TEMP"')"
[[ "$out" == "$tmp" ]] || fail "a set DIRIGIBLE_TEST_TEMP: $out"

mkdir "$tmp/bin"
printf '#!/bin/bash\necho "hdiutil: no disk" >&2\nexit 1\n' > "$tmp/bin/hdiutil"
chmod +x "$tmp/bin/hdiutil"
out="$(PATH="$tmp/bin:$PATH" "$script" bash -c 'echo "$DIRIGIBLE_TEST_TEMP"; exit 3' 2>&1)"
code=$?
[[ $code -eq 3 && "$out" == *'ram-temp: no RAM disk'*"$(getconf DARWIN_USER_TEMP_DIR)" ]] || fail "no hdiutil: exit $code: $out"

[[ $failures -eq 0 ]] || { echo "ram-temp.test.sh: $failures failures"; exit 1; }
echo "ram-temp.test.sh: all passed"
