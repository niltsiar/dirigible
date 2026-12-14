#!/bin/bash
# Run a long job outside the Bash call that starts it, so the 2 h limit of a Bash call (it counts the
# lock wait) cannot stop it. The lead runs it for a push check, a land, a loop, or a step over 10 min.
# Usage: scripts/detach.sh <log> <command> [<argument>...]
# The command runs as it is, through env, so NAME=value words can lead. env reads each word after
# them as the command or its arguments, never as an env option. It does not run inside a new
# scripts/with-lock.sh call: a script that takes the lock itself keeps its own hold rules. To queue
# for the lock, make with-lock.sh the command. WITH_LOCK_MAX_WAIT is 0 for the command when unset.
# <log> becomes an absolute path (the real path of its folder plus the file name) before anything
# else, so each line below and each file name the same file from any folder.
# The command has stdin on /dev/null, and stdout and stderr in <log>. It runs in a process group of
# its own (the wrapper leads it), so a signal to the group of the caller (a session end) never
# reaches it. Only the wrapper ignores HUP, TERM, and INT; the command starts with HUP, INT, QUIT,
# and TERM at their defaults (perl resets them, as in scripts/test-hooks.sh), so its traps run.
# The status of the command goes to <log>.exit (one line, written by a rename) at each end of the
# command, also after a TERM or INT to the wrapper alone. A KILL of the wrapper leaves no file.
# <log>.pid holds the pid of the wrapper, which is the id of the process group, and on line 2 the
# start time of the wrapper (ps lstart in the C locale and UTC, with no spaces). The job lives while
# its group lives and the group leader has that start time, or has no process (after a KILL of the
# wrapper). A leader with another start time is a new process with a reused pid (after a reboot or a
# KILL of the wrapper): the pid file is stale.
# The launcher prints three lines, each with the absolute log, and returns:
#   detach: pid <pid>; log <log>; exit status in <log>.exit
#   stop: <job test> && kill -TERM -- -<pid>
#                                   (run it to end the job: the status is then 143)
#   wait: <command>                 (run it in a Monitor; it polls each 30 s and ends with the line
#                                   `detach: <log> exit <n>`, or with `detach: pid <pid> ended with
#                                   no exit file; read <log>` when the job does not live. It tests
#                                   the job, so it waits while the command lives.)
# The launcher refuses (exit 2, one stderr line, no job, no write) in these cases: fewer than two
# arguments; NAME=value words with no command after them; a folder of <log> that does not exist;
# DIRIGIBLE_BUILD_LOCK set (a locked process tree must not start a job that outlives its lock);
# another launch on <log> (it holds <log>.lockdir); a <log>.pid whose job lives while <log>.exit is
# missing (the job runs: stop it or wait for it).
# The pid check and the start run while the launcher holds <log>.lockdir (mkdir is atomic), so two
# launches on one log start one job. A KILL of the launcher in that short time leaves the folder.
# Else it removes a stale <log>.exit, empties <log>, starts the job, and exits 0.
# scripts/detach.test.sh tests it.
set -uo pipefail
[[ $# -ge 2 ]] || { echo "usage: scripts/detach.sh <log> <command> [<argument>...]" >&2; exit 2; }
log="$1"
shift
[[ -z "${DIRIGIBLE_BUILD_LOCK:-}" ]] || { echo "detach: refused: this call runs in a locked process tree (DIRIGIBLE_BUILD_LOCK is set)" >&2; exit 2; }
names=0
for w; do
    [[ "$w" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]] || break
    names=$((names + 1))
done
((names < $#)) || { echo "detach: no command after the NAME=value words" >&2; exit 2; }
dir="$(dirname -- "$log")"
[[ -d "$dir" ]] || { echo "detach: the folder of the log does not exist: $dir" >&2; exit 2; }
dir="$(cd -- "$dir" && pwd -P)" || exit 2
log="$dir/$(basename -- "$log")"
# start_of <pid>: the start time of the process, empty when no process has the pid.
start_of() { LC_ALL=C TZ=UTC0 ps -o lstart= -p "$1" 2> /dev/null | tr -d ' '; }
mkdir -- "$log.lockdir" 2> /dev/null || { echo "detach: another launch on $log runs now: try again (a killed launch leaves $log.lockdir: remove it)" >&2; exit 2; }
trap 'rmdir -- "$log.lockdir"' EXIT
if [[ -f "$log.pid" && ! -e "$log.exit" ]]; then
    old="" old_start=""
    { read -r old; read -r old_start; } < "$log.pid"
    if [[ "$old" =~ ^[0-9]+$ ]]; then
        s="$(start_of "$old")"
        if [[ "$s" == "$old_start" || -z "$s" ]] && kill -0 -- "-$old" 2> /dev/null; then
            echo "detach: a job of $log runs (pid $old). Wait for it, or end it with: kill -TERM -- -$old" >&2
            exit 2
        fi
    fi
fi
rm -f "$log.exit" "$log.exit.part"
: > "$log" || { echo "detach: cannot write $log" >&2; exit 2; }
export WITH_LOCK_MAX_WAIT="${WITH_LOCK_MAX_WAIT:-0}"
set -m
(
    trap '' HUP TERM INT
    perl -e '$SIG{HUP} = $SIG{INT} = $SIG{QUIT} = $SIG{TERM} = "DEFAULT"; exec { $ARGV[0] } @ARGV or die "detach: exec: $!\n"' env -- "$@" < /dev/null > "$log" 2>&1 &
    child=$!
    wait "$child"
    s=$?
    printf '%s\n' "$s" > "$log.exit.part" && mv -f "$log.exit.part" "$log.exit"
) < /dev/null > /dev/null 2>&1 &
pid=$!
set +m
start="$(start_of "$pid")"
printf '%s\n%s\n' "$pid" "$start" > "$log.pid"
q="$(printf '%q' "$log")"
# The job test of the printed lines, as the pid check above.
job="{ s=\"\$(LC_ALL=C TZ=UTC0 ps -o lstart= -p $pid 2>/dev/null | tr -d ' ')\"; [ \"\$s\" = '$start' ] || [ -z \"\$s\" ]; } && kill -0 -- -$pid 2>/dev/null"
echo "detach: pid $pid; log $log; exit status in $log.exit"
echo "stop: $job && kill -TERM -- -$pid"
echo "wait: until [ -e $q.exit ] || ! { $job; }; do sleep 30; done; if [ -e $q.exit ]; then echo detach: $q exit \"\$(cat $q.exit)\"; else echo detach: pid $pid ended with no exit file\\; read $q; fi"
