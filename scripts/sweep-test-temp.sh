#!/bin/bash
# Remove the temp folders of test processes that are gone: DirigibleTestRun-<pid> and
# DirigibleTestRun-<pid>-* in the user temp folder (the fixture root of each test target), and
# dmcp-<pid>-* in /tmp (the short socket and /tmp folders of the tests). A kill leaves such a folder
# because the test process removes it at a normal exit only.
# A folder is live only while the process that made it runs: its pid has a process, and that
# process started at or before the birth time of the folder (`ps -o lstart=` against `stat -f %B`,
# the pid-plus-start-time rule of .githooks/pre-commit). A reused pid is dead for a folder that is
# older than its process. ps and date run with LC_ALL=C TZ=UTC0, as pstart of scripts/with-lock.sh
# does, so the start time parses under any LANG or TZ. A folder is dead only when ps finds no
# process (exit 1, no output) or the start time is after the birth; any other failure of ps, date,
# or stat keeps the folder. A dead folder gets `chflags -R nouchg` and `chmod -R u+rwx` first, because
# a test that a kill ended can leave a flag or a mode that stops rm. A symlink is no folder.
# Prints "sweep-test-temp: removed <name>" or "sweep-test-temp: cannot remove <name>" for each dead
# folder. The exit is 0 whatever happens, so a test run never stops on a sweep.
# Usage: scripts/sweep-test-temp.sh
# SWEEP_USER_TEMP (default: getconf DARWIN_USER_TEMP_DIR) and SWEEP_SHORT_TEMP (default: /tmp) name
# the two temp folders. scripts/swift-test.sh, scripts/test-helper.sh, and scripts/bench.sh call it
# before a test process starts. scripts/sweep-test-temp.test.sh tests it.
set -uo pipefail

live() {
    local out status=0 start birth
    out="$(LC_ALL=C TZ=UTC0 ps -o lstart= -p "$1" 2>/dev/null)" || status=$?
    [[ $status -eq 1 && -z "$out" ]] && return 1
    read -r start <<<"$out"
    start="$(LC_ALL=C TZ=UTC0 date -j -f '%a %b %e %T %Y' "$start" +%s 2>/dev/null)" || return 0
    birth="$(stat -f %B "$2" 2>/dev/null)" || return 0
    [[ "$start" -le "$birth" ]]
}

sweep() {
    local dir="$1" pattern="$2" folder name pid
    for folder in "$dir"/*; do
        name="${folder##*/}"
        [[ "$name" =~ $pattern ]] || continue
        [[ -d "$folder" && ! -L "$folder" ]] || continue
        pid="${BASH_REMATCH[1]}"
        ! live "$pid" "$folder" || continue
        chflags -R nouchg "$folder" 2>/dev/null
        chmod -R u+rwx "$folder" 2>/dev/null
        rm -rf "$folder" 2>/dev/null
        if [[ -e "$folder" ]]; then
            echo "sweep-test-temp: cannot remove $name"
        else
            echo "sweep-test-temp: removed $name"
        fi
    done
}

sweep "${SWEEP_USER_TEMP:-$(getconf DARWIN_USER_TEMP_DIR)}" '^DirigibleTestRun-([0-9]+)(-.*)?$'
sweep "${SWEEP_SHORT_TEMP:-/tmp}" '^dmcp-([0-9]+)-.*$'
exit 0
