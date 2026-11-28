#!/bin/bash
# Check that sweep-test-temp.sh removes the folder of a test process that is gone (DirigibleTestRun-<pid>
# and dmcp-<pid>-*) and no other folder. A pid with no process is dead. A live pid whose process
# started after the folder was made is a reused pid, so its folder is dead too. A folder that holds
# a read-only folder, a folder with mode 0000, or a folder with the flag uchg still goes. A name
# with no pid, a symlink, and a missing temp folder are no error. A folder that stays prints
# "cannot remove" and the exit is 0. Under another locale the sweep still reads the start time, and
# a failure of ps or date keeps a live root. The sweep reads its two temp folders from
# SWEEP_USER_TEMP and SWEEP_SHORT_TEMP. make test-hooks runs it.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
sweep="$here/sweep-test-temp.sh"
failures=0
tmp="$(mktemp -d)"
trap 'chmod -R u+rwx "$tmp"; chflags -R nouchg "$tmp"; rm -rf "$tmp"; kill "$late" 2>/dev/null' EXIT
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }

user="$tmp/user" short="$tmp/short" outside="$tmp/outside"
mkdir -p "$user" "$short" "$outside"
echo keep > "$outside/file"

# The pid of a process that ran and ended (ps rejects a pid past the range, so 999999 would pass for
# the wrong reason).
/bin/sleep 0 &
dead=$!
wait "$dead"
ps -p "$dead" > /dev/null 2>&1 && { echo "FAIL: pid $dead still runs"; exit 1; }

# A dead root with a read-only folder, a folder with mode 0000, and a folder with the flag uchg.
dirty() {
    mkdir -p "$1/ro/sub" "$1/closed" "$1/locked"
    echo x > "$1/ro/sub/file"
    echo x > "$1/closed/file"
    echo x > "$1/locked/file"
    chmod 0500 "$1/ro"
    chmod 0000 "$1/closed"
    chflags uchg "$1/locked"
}
dirty "$user/DirigibleTestRun-$dead"
mkdir -p "$user/DirigibleTestRun-$dead-ABCD/inner" "$short/dmcp-$dead-abcdef" "$short/dmcp-$dead-xyz123/inner"
# The test shell is live and started before each folder below.
mkdir -p "$user/DirigibleTestRun-$$" "$user/DirigibleTestRun-$$-ABCD" "$short/dmcp-$$-abcdef"
# Names with no pid, and a name that is no root.
mkdir -p "$user/DirigibleTestRun-notapid" "$user/DirigibleTestRun-" "$user/DirigibleTestRun-12x" "$user/SessionFileTests-AAAA" "$short/dmcp-XXXXXX" "$short/dmcp-notapid-abc"
# A live process that started after its folder: the pid is reused. The folder is made, then the
# process starts, then the folder takes the pid in its name (a rename keeps the birth time).
mkdir "$user/DirigibleTestRun-pending"
mkdir "$short/dmcp-pending"
mkdir -p "$tmp/locale/DirigibleTestRun-pending"
sleep 2
/bin/sleep 30 &
late=$!
mv "$user/DirigibleTestRun-pending" "$user/DirigibleTestRun-$late"
mv "$short/dmcp-pending" "$short/dmcp-$late-abcdef"
mv "$tmp/locale/DirigibleTestRun-pending" "$tmp/locale/DirigibleTestRun-$late-ABCD"
# A dead name that is a symlink to a folder: the link may go, its target stays.
ln -s "$outside" "$user/DirigibleTestRun-$dead-link"

out="$(SWEEP_USER_TEMP="$user" SWEEP_SHORT_TEMP="$short" "$sweep" 2>&1)"
code=$?
[[ $code -eq 0 ]] || fail "exit $code: $out"
for gone in "$user/DirigibleTestRun-$dead" "$user/DirigibleTestRun-$dead-ABCD" "$short/dmcp-$dead-abcdef" "$short/dmcp-$dead-xyz123" "$user/DirigibleTestRun-$late" "$short/dmcp-$late-abcdef"; do
    [[ ! -e "$gone" ]] || fail "stays: ${gone#"$tmp"/}"
    grep -qxF "sweep-test-temp: removed ${gone##*/}" <<<"$out" || fail "no removed line for ${gone##*/}: $out"
done
for kept in "$user/DirigibleTestRun-$$" "$user/DirigibleTestRun-$$-ABCD" "$short/dmcp-$$-abcdef" "$user/DirigibleTestRun-notapid" "$user/DirigibleTestRun-" "$user/DirigibleTestRun-12x" "$user/SessionFileTests-AAAA" "$short/dmcp-XXXXXX" "$short/dmcp-notapid-abc"; do
    [[ -d "$kept" ]] || fail "removed: ${kept#"$tmp"/}"
done
# Each line of the output names a removed folder; the kept names have no line of their own.
for kept in "DirigibleTestRun-$$" "DirigibleTestRun-$$-ABCD" "dmcp-$$-abcdef" DirigibleTestRun-notapid DirigibleTestRun- DirigibleTestRun-12x SessionFileTests-AAAA dmcp-XXXXXX dmcp-notapid-abc; do
    ! grep -qE "^sweep-test-temp: [a-z ]+ ${kept}\$" <<<"$out" || fail "a line names the kept $kept: $out"
done
# A symlink with a dead-pid name is not followed: its target stays, and the sweep prints no line.
[[ -f "$outside/file" ]] || fail "the target of a symlink is gone"
! grep -qF "DirigibleTestRun-$dead-link" <<<"$out" || fail "a line names the symlink: $out"

# A second sweep finds nothing to remove.
out="$(SWEEP_USER_TEMP="$user" SWEEP_SHORT_TEMP="$short" "$sweep" 2>&1)"
[[ $? -eq 0 && "$out" != *removed* ]] || fail "second sweep: $out"

# A missing temp folder is no error and prints nothing.
out="$(SWEEP_USER_TEMP="$tmp/none" SWEEP_SHORT_TEMP="$tmp/none-too" "$sweep" 2>&1)"
[[ $? -eq 0 && -z "$out" ]] || fail "missing folders: exit $?: $out"

# A dead root that cannot go (its parent is read-only) prints "cannot remove", stays, and exits 0.
mkdir "$tmp/ro-user"
mkdir "$tmp/ro-user/DirigibleTestRun-$dead"
chmod 0500 "$tmp/ro-user"
out="$(SWEEP_USER_TEMP="$tmp/ro-user" SWEEP_SHORT_TEMP="$tmp/none" "$sweep" 2>&1)"
code=$?
chmod 0700 "$tmp/ro-user"
[[ $code -eq 0 && "$out" == *"sweep-test-temp: cannot remove DirigibleTestRun-$dead"* && -d "$tmp/ro-user/DirigibleTestRun-$dead" ]] ||
    fail "cannot remove: exit $code, folder $(ls "$tmp/ro-user"): $out"

# Under another locale ps prints the start time in other words ("sáb 28 nov"). The sweep still reads
# it: a live root stays, and a root older than its live process and a dead root go.
locale -a | grep -x es_ES.UTF-8 > /dev/null || fail "no es_ES.UTF-8 locale for the locale case"
mkdir -p "$tmp/locale/DirigibleTestRun-$$-ABCD" "$tmp/locale/DirigibleTestRun-$dead-ABCD"
out="$(LC_ALL=es_ES.UTF-8 SWEEP_USER_TEMP="$tmp/locale" SWEEP_SHORT_TEMP="$tmp/none" "$sweep" 2>&1)"
[[ -d "$tmp/locale/DirigibleTestRun-$$-ABCD" ]] || fail "es_ES: the live root is removed: $out"
for gone in "DirigibleTestRun-$late-ABCD" "DirigibleTestRun-$dead-ABCD"; do
    [[ ! -e "$tmp/locale/$gone" ]] || fail "es_ES: stays: $gone"
done

# A failure of date or ps proves no death, so a live root stays. With a failing date, a dead root
# still goes, because ps finds no process for its pid.
mkdir -p "$tmp/bin-date" "$tmp/bin-ps"
printf '#!/bin/bash\nexit 1\n' > "$tmp/bin-date/date"
printf '#!/bin/bash\nexit 2\n' > "$tmp/bin-ps/ps"
chmod +x "$tmp/bin-date/date" "$tmp/bin-ps/ps"
mkdir -p "$tmp/bin-date-user/DirigibleTestRun-$dead-ABCD"
for bin in bin-date bin-ps; do
    mkdir -p "$tmp/$bin-user/DirigibleTestRun-$$-ABCD"
    out="$(PATH="$tmp/$bin:$PATH" SWEEP_USER_TEMP="$tmp/$bin-user" SWEEP_SHORT_TEMP="$tmp/none" "$sweep" 2>&1)"
    [[ -d "$tmp/$bin-user/DirigibleTestRun-$$-ABCD" ]] || fail "$bin: the live root is removed: $out"
done
[[ ! -e "$tmp/bin-date-user/DirigibleTestRun-$dead-ABCD" ]] || fail "bin-date: the dead root stays"

[[ $failures -eq 0 ]] && echo "sweep-test-temp tests: all passed"
exit $((failures > 0))
