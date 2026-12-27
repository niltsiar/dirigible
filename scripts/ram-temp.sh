#!/bin/bash
# Run a command with DIRIGIBLE_TEST_TEMP at a new RAM disk, the parent of the fixture root of each test
# process (Tests/TestSupport/TestTemp.swift). A session save flushes the drive cache, and the tests
# save and remove thousands of packages: on an SSD each flush takes 30 ms and more, on a RAM disk under 1 ms.
# The disk is dirigible-ram-<pid> in the user temp folder, with 6 GB of address space: a take needs 1 GB free, and the
# journal gets a line under 5 GB. It takes memory only for the blocks in use, and a freed block comes back.
# The disk goes when the command ends, or at INT or TERM, which also go to the command. A call first removes
# the disk of a dead process. With DIRIGIBLE_TEST_TEMP set, it only runs the command. When macOS gives no
# RAM disk, it prints the reason, and the tests use the user temp folder.
# Usage: scripts/ram-temp.sh <command> [<argument>...]
# scripts/ram-temp.test.sh tests it.
set -uo pipefail
[[ $# -gt 0 ]] || { echo "usage: ram-temp.sh <command> [<argument>...]" >&2; exit 2; }
[[ -z "${DIRIGIBLE_TEST_TEMP:-}" ]] || exec "$@"
prefix="$(getconf DARWIN_USER_TEMP_DIR)dirigible-ram-"

# device <mount point>: prints its disk. The mount table has the path with no symbolic link (/private/var).
device() { mount | awk -v at="$(cd "$1" 2>/dev/null && pwd -P)" '$3 == at { print $1; exit }'; }
# remove <mount point>: detaches the disk, and removes the empty folder. The mount point holds the pid of its
# call, so it never names another disk: macOS gives a free /dev/disk number to the next disk.
remove() {
    [[ -z "$(device "$1")" ]] || hdiutil detach "$1" -force > /dev/null 2>&1
    rmdir "$1" 2>/dev/null
}
for old in "$prefix"*; do
    pid="${old#"$prefix"}"
    [[ -d "$old" && "$pid" =~ ^[0-9]+$ ]] && ! kill -0 "$pid" 2>/dev/null && remove "$old"
done

at="$prefix$$"
disk="" child="" stopped="" status=0
# make_disk: mounts a RAM disk at $at. nobrowse keeps it out of the Finder.
make_disk() {
    local volume=""
    disk="$(hdiutil attach -nomount ram://$((6 * 2097152)) | tr -d '[:space:]')"
    [[ "$disk" == /dev/disk* ]] || return 1
    newfs_apfs -v "${at##*/}" "$disk" || return 1
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        volume="$(diskutil list | awk -v store="${disk##*/}" '/Physical Store/ { on = $NF == store } on && /APFS Volume/ { print $NF; exit }')"
        [[ -z "$volume" ]] || break
        /bin/sleep 0.5
    done
    [[ -n "$volume" ]] && mkdir -m 700 "$at" && diskutil mount nobrowse -mountPoint "$at" "$volume" || return 1
    # macOS sets up the Trash of a disk at the first move to it, and a move of another process at that time can
    # fail (-120). So the first move comes before the tests.
    : > "$at/first" && trash "$at/first"
}
clean() {
    # A disk that make_disk did not mount has no mount point.
    if [[ -n "$disk" && -z "$(device "$at")" ]]; then hdiutil detach "$disk" -force > /dev/null 2>&1; fi
    remove "$at"
}
trap clean EXIT
# stop <exit status>: a signal goes to the command. With no command yet, the call ends after make_disk.
stop() {
    stopped=$1
    [[ -z "$child" ]] || kill -TERM "$child" 2>/dev/null
}
trap 'stop 130' INT
trap 'stop 143' TERM
log="$(mktemp)" && make_disk > "$log" 2>&1 && [[ -n "$(device "$at")" ]] && export DIRIGIBLE_TEST_TEMP="$at"
if [[ -z "${DIRIGIBLE_TEST_TEMP:-}" ]]; then
    echo "ram-temp: no RAM disk, so the tests use the user temp folder: $(tail -n 1 "$log" 2>/dev/null)" >&2
    DIRIGIBLE_TEST_TEMP="$(getconf DARWIN_USER_TEMP_DIR)" && export DIRIGIBLE_TEST_TEMP
fi
rm -f "$log"
[[ -z "$stopped" ]] || exit "$stopped"
"$@" &
child=$!
# The signal can come between the check and the start.
[[ -z "$stopped" ]] || kill -TERM "$child" 2>/dev/null
# A signal ends the wait early: wait again until the command is gone.
while :; do
    wait "$child"
    status=$?
    kill -0 "$child" 2>/dev/null || break
done
exit "$status"
