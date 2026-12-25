#!/bin/bash
# Check that scripts/detach.sh starts a long job outside the Bash call of the caller and gives the
# caller the way to stop it and to wait for it. Cases: the launch (it returns at once, three lines
# with the absolute log, no command output on stdout); the own process group and the settle
# stand-in (a TERM or a HUP to the process group of a session shell leaves the job, and a plain
# nohup job of that group dies of the TERM); the signal dispositions (only the wrapper ignores HUP,
# the command and its child start with HUP, INT, and QUIT at their defaults, so their traps run);
# the exit file on each end of the command, also after a TERM storm to the wrapper; a stale exit
# file; the printed stop and wait lines, also after a KILL of the wrapper; the environment of the
# command; the refusals (exit 2, no job); a stale pid file and two launches at once on one log; and
# detached with-lock.sh jobs on a temporary repo (two jobs queue, --builders, --long-holder, the wait
# limit, the hold limit, the stop line, a HUP).
# Each wait is a poll with the limit $poll, so a regression fails its case and never hangs the test.
# The limit holds under a load average of 200.
# Run by make test-hooks.
set -uo pipefail
script="$(cd "$(dirname "$0")" && pwd)/detach.sh"
lock_script="${script%/*}/with-lock.sh"
failures=0
tmp="$(mktemp -d)" || exit 1
tmp="$(cd "$tmp" && pwd -P)" || exit 1
started=()
# A wrapper that a failed case leaves is still a detach.sh process: stop its process group.
cleanup() {
  local p
  for p in ${started[@]+"${started[@]}"}; do
    [[ "$(ps -o command= -p "$p" 2>/dev/null)" == *detach.sh* ]] && kill -KILL -- "-$p" 2>/dev/null
  done
  rm -rf "$tmp"
}
trap cleanup EXIT
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE DIRIGIBLE_BUILD_LOCK DIRIGIBLE_BENCH_MARK WITH_LOCK_MAX_WAIT WITH_LOCK_MAX_HOLD WITH_LOCK_HOLD_GRACE WITH_LOCK_BUILDERS_MIN WITH_LOCK_BUILDERS_FLOOR WITH_LOCK_RUN_ONLY BASE MAKEFLAGS SINCE
export WITH_LOCK_RETRY=0.1
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }
is() { [[ "$2" == "$3" ]] || fail "$1: [$2], want [$3]"; }
# The limit of each poll, in tenths of a second.
poll=300
# until_true <limit in tenths of a second> <command...>: 0 when the command passes in the limit.
until_true() {
  local n="$1"
  shift
  while ((n-- > 0)); do "$@" && return 0; sleep 0.1; done
  return 1
}
alive() { kill -0 "$1" 2>/dev/null; }
dead() { ! kill -0 "$1" 2>/dev/null; }
group_live() { kill -0 -- "-$1" 2>/dev/null; }
group_gone() { ! kill -0 -- "-$1" 2>/dev/null; }
pgid_of() { ps -o pgid= -p "$1" 2>/dev/null | tr -d ' '; }
ppid_of() { ps -o ppid= -p "$1" 2>/dev/null | tr -d ' '; }
have() { [[ -e "$1" ]]; }
# exit_of <log>: the content of <log>.exit once it is there, else "none".
exit_of() {
  if until_true "$poll" have "$1.exit"; then cat "$1.exit"; else echo none; fi
}
# A holder file: a command can start it in its own process, so a signal trap of the command runs at
# once (bash runs a trap after a foreground child ends).
hold="$tmp/hold"
printf '#!/bin/bash\nexec sleep "$1"\n' > "$hold"
chmod +x "$hold"
# longcmd <pidfile> <seconds>: writes "started" to its stdout and its pid to the file, then becomes a
# hold of that many seconds.
longcmd=(bash -c 'echo started; echo $$ > "$1"; exec "$2" "$3"' _)
# trapper <pidfile> <signal> <code> <hold> <seconds>: exits <code> at the signal.
trapper=(bash -c 'trap "exit $3" "$2"; echo $$ > "$1"; "$4" "$5" & wait' _)
sigpl="$tmp/sig.pl"
cat > "$sigpl" << 'EOF'
print join(" ", map { "$_=" . (defined $SIG{$_} && $SIG{$_} ne "" ? $SIG{$_} : "DEFAULT") } qw(HUP INT QUIT TERM)), "\n";
EOF

# launch <log> <command...>: runs the launcher; sets rc, wpid (the printed pid), and the files
# $tmp/launch.out and $tmp/launch.err.
rc=0 wpid=""
launch() {
  "$script" "$@" > "$tmp/launch.out" 2> "$tmp/launch.err"
  rc=$?
  wpid="$(sed -n 's/^detach: pid \([0-9]*\);.*/\1/p' "$tmp/launch.out")"
  [[ -z "$wpid" ]] || started+=("$wpid")
}
# start_long <name> <seconds>: starts a long command with its log in $log, and waits for its pid,
# which goes to $cpid. The wrapper pid is in $wpid.
log="" cpid=""
start_long() {
  log="$tmp/$1.log"
  rm -f "$tmp/$1.cpid"
  launch "$log" "${longcmd[@]}" "$tmp/$1.cpid" "$hold" "$2"
  [[ $rc -eq 0 ]] || fail "$1: the launcher exits $rc: $(cat "$tmp/launch.err")"
  until_true "$poll" have "$tmp/$1.cpid" || fail "$1: the command did not start"
  cpid="$(cat "$tmp/$1.cpid" 2>/dev/null)"
}
# line <n> prints line n of the last launch.
line() { sed -n "${1}p" "$tmp/launch.out"; }
# fast_wait <wait line>: the line with a poll of 0.2 s in place of the 30 s that the launcher prints.
fast_wait() { echo "${1//sleep 30/sleep 0.2}"; }

# C1: the launcher returns at once, the job lives, and the three lines name the absolute log.
d="$tmp/c1"
mkdir -p "$d" "$tmp/elsewhere"
t0=$SECONDS
(cd "$d" && "$script" a.log sleep 60 > "$tmp/launch.out" 2> "$tmp/launch.err")
rc=$?
elapsed=$((SECONDS - t0))
wpid="$(sed -n 's/^detach: pid \([0-9]*\);.*/\1/p' "$tmp/launch.out")"
[[ -z "$wpid" ]] || started+=("$wpid")
[[ $rc -eq 0 && $elapsed -lt 60 ]] || fail "launch: exit $rc after $elapsed s (want 0 before the 60 s job ends): $(cat "$tmp/launch.err")"
is 'launch: first line' "$(line 1)" "detach: pid $wpid; log $d/a.log; exit status in $d/a.log.exit"
[[ "$(line 2)" == 'stop: '*"kill -TERM -- -$wpid" ]] || fail "launch: the stop line does not end in the kill of the group: $(line 2)"
[[ "$(line 3)" == wait:\ * && "$(wc -l < "$tmp/launch.out" | tr -d ' ')" == 3 ]] || fail "launch: the output is not three lines with a wait line: $(cat "$tmp/launch.out")"
[[ -n "$wpid" ]] && alive "$wpid" || fail 'launch: the job does not live after the launcher returns'
[[ "$(head -n 1 "$d/a.log.pid" 2>/dev/null)" == "$wpid" ]] || fail 'launch: the pid file does not hold the printed pid'
# The wait line, run from another folder, ends on this job. The stop line, run from another
# folder, ends the job.
waitline="$(fast_wait "$(line 3)")"
(cd "$tmp/elsewhere" && bash -c "${waitline#wait: }" > "$tmp/c1.wait" 2>&1 &)
bash -c "$(line 2 | sed 's/^stop: //')"
is 'launch: exit file after the stop line' "$(exit_of "$d/a.log")" 143
until_true "$poll" test -s "$tmp/c1.wait" || fail 'launch: the wait line, run from another folder, does not end'
is 'launch: wait line output, relative log' "$(cat "$tmp/c1.wait" 2>/dev/null)" "detach: $d/a.log exit 143"
# An absolute log prints as given. The command output goes to the log, never to the launcher.
launch "$tmp/abs.log" bash -c 'echo to-the-log; echo to-stderr >&2'
is 'launch, absolute log: first line' "$(line 1)" "detach: pid $wpid; log $tmp/abs.log; exit status in $tmp/abs.log.exit"
is 'launch: the lines of a command with output' "$(wc -l < "$tmp/launch.out" | tr -d ' ')" 3
exit_of "$tmp/abs.log" > /dev/null
is 'launch: stdout and stderr of the command in the log' "$(sort "$tmp/abs.log" | paste -sd, -)" 'to-stderr,to-the-log'

# C2: the wrapper leads its own process group, and its parent is init after the launcher ends.
start_long group 3
is 'own group: pgid of the wrapper' "$(pgid_of "$wpid")" "$wpid"
[[ "$(pgid_of "$wpid")" != "$(pgid_of $$)" ]] || fail 'own group: the wrapper is in the group of the launcher'
is 'own group: ppid of the wrapper' "$(ppid_of "$wpid")" 1
is 'own group: pgid of the command' "$(pgid_of "$cpid")" "$wpid"
exit_of "$log" > /dev/null

# The settle stand-in: a session shell in its own group starts the job, and a signal goes to that
# group. The session shell dies, and so does a plain nohup job of the group after a TERM (a HUP
# does not stop nohup). The wrapper and the command live on, and the exit file holds 0.
cat > "$tmp/session.sh" << 'EOF'
#!/bin/bash
"$1" "$2" bash -c 'echo $$ > "$1"; exec "$2" "$3"' _ "$3" "$5" 4 > "$2.launch"
nohup bash -c 'echo $$ > "$1"; exec "$2" 30' _ "$4" "$5" > /dev/null 2>&1 &
sleep 60
EOF
for sig in TERM HUP; do
  slog="$tmp/settle-$sig.log"
  rm -f "$tmp/settle-$sig.cpid" "$tmp/settle-$sig.ctl"
  set -m
  bash "$tmp/session.sh" "$script" "$slog" "$tmp/settle-$sig.cpid" "$tmp/settle-$sig.ctl" "$hold" &
  session=$!
  set +m
  until_true "$poll" have "$tmp/settle-$sig.cpid" || fail "settle, $sig: the job did not start"
  until_true "$poll" have "$tmp/settle-$sig.ctl" || fail "settle, $sig: the nohup job did not start"
  swpid="$(sed -n 's/^detach: pid \([0-9]*\);.*/\1/p' "$slog.launch")"
  [[ -z "$swpid" ]] || started+=("$swpid")
  scpid="$(cat "$tmp/settle-$sig.cpid" 2>/dev/null)" sctl="$(cat "$tmp/settle-$sig.ctl" 2>/dev/null)"
  kill "-$sig" -- "-$session"
  wait "$session" 2> /dev/null
  [[ -n "$swpid" ]] && alive "$swpid" || fail "settle, $sig: the wrapper does not live after the signal to the session group"
  [[ -n "$scpid" ]] && alive "$scpid" || fail "settle, $sig: the command does not live after the signal to the session group"
  if [[ $sig == TERM ]]; then
    until_true "$poll" dead "$sctl" || fail 'settle, TERM: the nohup job of the session group lives (the control does not show the signal)'
  fi
  is "settle, $sig: exit file" "$(exit_of "$slog")" 0
  kill "$sctl" 2>/dev/null
done

# C3: only the wrapper ignores HUP. The command and its child start with HUP, INT, and QUIT at their
# defaults. The near input is the start form that ignores HUP before the command starts: its
# command sees HUP, INT, and QUIT as IGNORE.
want='HUP=DEFAULT INT=DEFAULT QUIT=DEFAULT TERM=DEFAULT'
launch "$tmp/disp.log" perl "$sigpl"
exit_of "$tmp/disp.log" > /dev/null
is 'dispositions of the command' "$(cat "$tmp/disp.log")" "$want"
launch "$tmp/disp-child.log" bash -c 'perl "$1"; exit 0' _ "$sigpl"
exit_of "$tmp/disp-child.log" > /dev/null
is 'dispositions of a child of the command' "$(cat "$tmp/disp-child.log")" "$want"
bash -c 'trap "" HUP; perl "$1" < /dev/null > "$2" 2>&1 & wait' _ "$sigpl" "$tmp/disp-old.log"
is 'dispositions with HUP ignored before the start (near input)' "$(cat "$tmp/disp-old.log")" 'HUP=IGNORE INT=IGNORE QUIT=IGNORE TERM=DEFAULT'
for stop in HUP:129 INT:130; do
  sig="${stop%:*}"
  rm -f "$tmp/trap-$sig.cpid"
  log="$tmp/trap-$sig.log"
  launch "$log" "${trapper[@]}" "$tmp/trap-$sig.cpid" "$sig" "${stop#*:}" "$hold" 5
  until_true "$poll" have "$tmp/trap-$sig.cpid" || fail "$sig trap: the command did not start"
  kill "-$sig" "$(cat "$tmp/trap-$sig.cpid" 2>/dev/null)"
  is "$sig to the command with a trap exit ${stop#*:}: exit file" "$(exit_of "$log")" "${stop#*:}"
done
start_long hup-wrapper 2
kill -HUP "$wpid"
sleep 0.3
{ alive "$wpid" && alive "$cpid"; } || fail 'HUP to the wrapper alone: the wrapper or the command died'
is 'HUP to the wrapper alone: exit file' "$(exit_of "$log")" 0
start_long hup-group 5
kill -HUP -- "-$wpid"
is 'HUP to the job group: exit file' "$(exit_of "$log")" 129

# C4: the exit file on each end of the command.
launch "$tmp/e-true.log" true
is 'exit file, true' "$(exit_of "$tmp/e-true.log")" 0
exit_file="$tmp/e-true.log.exit"
[[ "$(cat "$exit_file")" =~ ^[0-9]+$ && "$(wc -l < "$exit_file" | tr -d ' ')" == 1 && ! -e "$exit_file.part" ]] || fail 'exit file: not one number on one line, or a .part file stays'
launch "$tmp/e-3.log" bash -c 'exit 3'
is 'exit file, exit 3' "$(exit_of "$tmp/e-3.log")" 3
launch "$tmp/e-127.log" "$tmp/no-such-command"
is 'exit file, a command that does not exist' "$(exit_of "$tmp/e-127.log")" 127
rm -f "$tmp/e-trap.cpid"
log="$tmp/e-trap.log"
launch "$log" "${trapper[@]}" "$tmp/e-trap.cpid" TERM 143 "$hold" 5
until_true "$poll" have "$tmp/e-trap.cpid" || fail 'TERM trap: the command did not start'
kill -TERM -- "-$wpid"
is 'TERM to the group, command trap exit 143: exit file' "$(exit_of "$log")" 143
start_long e-group 20
kill -TERM -- "-$wpid"
is 'TERM to the job group: exit file' "$(exit_of "$log")" 143
start_long e-term 20
kill -TERM "$cpid"
is 'TERM to the command alone: exit file' "$(exit_of "$log")" 143
start_long e-kill 20
kill -KILL "$cpid"
is 'KILL of the command: exit file' "$(exit_of "$log")" 137
start_long e-wterm 2
kill -TERM "$wpid"
sleep 0.3
{ alive "$wpid" && alive "$cpid"; } || fail 'TERM to the wrapper alone: the wrapper or the command died'
is 'TERM to the wrapper alone: exit file' "$(exit_of "$log")" 0
# A TERM to the wrapper each 50 ms while the command ends: the file holds the status of the command.
start_long e-storm 1
n=0
while [[ ! -e "$log.exit" ]] && ((n++ < 100)); do
  kill -TERM "$wpid" 2> /dev/null
  sleep 0.05
done
is 'a TERM storm to the wrapper while the command ends: exit file' "$(exit_of "$log")" 0
# The printed stop line, run by bash -c.
start_long e-stop 20
bash -c "$(line 2 | sed 's/^stop: //')"
is 'the printed stop line: exit file' "$(exit_of "$log")" 143
until_true "$poll" dead "$cpid" || fail 'the printed stop line: the command still lives'
until_true "$poll" group_gone "$wpid" || fail 'the printed stop line: the group still lives'

# C5: a stale exit file is gone when the launcher returns, and the new job writes its own.
log="$tmp/stale.log"
echo 99 > "$log.exit"
launch "$log" "$hold" 1
[[ ! -e "$log.exit" ]] || fail 'stale exit file: it stays after the launch'
is 'stale exit file: the new job exit file' "$(exit_of "$log")" 0

# C6: the wait line, run by bash -c, ends after the job with one line. The sleep of the line is
# 30 s, so the case runs a copy with a short poll and checks that the printed line has the 30 s.
start_long w-ok 3
[[ "$(line 3)" == *'sleep 30'* ]] || fail "wait line: no 30 s poll: $(line 3)"
w="$(fast_wait "$(line 3)")"
bash -c "${w#wait: }" > "$tmp/w-ok.out" 2>&1 &
waiter=$!
sleep 0.5
alive "$waiter" || fail 'wait line: it ended 0.5 s into a job of 3 s'
until_true "$poll" dead "$waiter" || { fail 'wait line: it does not end after the job'; kill "$waiter" 2> /dev/null; }
wait "$waiter" 2> /dev/null
is 'wait line: output' "$(cat "$tmp/w-ok.out")" "detach: $log exit 0"
launch "$tmp/w-3.log" bash -c 'exit 3'
w="$(fast_wait "$(line 3)")"
is 'wait line, exit 3' "$(bash -c "${w#wait: }" 2>&1)" "detach: $tmp/w-3.log exit 3"
# A KILL of the wrapper leaves no exit file: the line waits for the group and then names the log.
start_long w-kill 3
w="$(fast_wait "$(line 3)")"
kill -KILL "$wpid"
sleep 0.2
alive "$wpid" && fail 'wait line: the KILL did not stop the wrapper'
bash -c "${w#wait: }" > "$tmp/w-kill.out" 2>&1 &
waiter=$!
sleep 0.5
alive "$waiter" || fail 'wait line, KILL of the wrapper: it ended while the command lives'
until_true "$poll" dead "$waiter" || { fail 'wait line, KILL of the wrapper: it does not end after the command'; kill "$waiter" 2> /dev/null; }
wait "$waiter" 2> /dev/null
[[ "$(cat "$tmp/w-kill.out")" == "detach: pid $wpid ended with no exit file; read $log" ]] || fail "wait line, KILL of the wrapper: [$(cat "$tmp/w-kill.out")]"
[[ ! -e "$log.exit" ]] || fail 'wait line, KILL of the wrapper: an exit file appeared'

# C7: the environment of the command.
launch "$tmp/env0.log" bash -c 'echo "$WITH_LOCK_MAX_WAIT"'
exit_of "$tmp/env0.log" > /dev/null
is 'WITH_LOCK_MAX_WAIT unset: the command sees' "$(cat "$tmp/env0.log")" 0
WITH_LOCK_MAX_WAIT=5 launch "$tmp/env5.log" bash -c 'echo "$WITH_LOCK_MAX_WAIT"'
exit_of "$tmp/env5.log" > /dev/null
is 'WITH_LOCK_MAX_WAIT=5: the command sees' "$(cat "$tmp/env5.log")" 5
launch "$tmp/envfoo.log" FOO=1 sh -c 'echo "$FOO"'
exit_of "$tmp/envfoo.log" > /dev/null
is 'a NAME=value word before the command' "$(cat "$tmp/envfoo.log")" 1
launch "$tmp/envdash.log" -u HOME sh -c 'echo "${HOME-unset}"'
is 'a command word that starts with -: env reads it as the command, not as an option' "$(exit_of "$tmp/envdash.log")" 127

# C8: a refusal exits 2 with one stderr line, no stdout, and no job.
# refuses <label> <text of the line> <launcher argument...>
refuses() {
  local label="$1" want="$2" code
  shift 2
  "$script" "$@" > "$tmp/r.out" 2> "$tmp/r.err"
  code=$?
  [[ $code -eq 2 ]] || fail "refusal, $label: exit $code (want 2)"
  is "refusal, $label: stderr lines" "$(wc -l < "$tmp/r.err" | tr -d ' ')" 1
  [[ "$(cat "$tmp/r.err")" == *"$want"* ]] || fail "refusal, $label: stderr [$(cat "$tmp/r.err")] has no [$want]"
  [[ ! -s "$tmp/r.out" ]] || fail "refusal, $label: stdout [$(cat "$tmp/r.out")]"
}
no_files() { [[ -z "$(ls "$1"* 2> /dev/null)" ]] || fail "refusal, $2: files [$(ls "$1"*)]"; }
refuses 'no argument' 'usage:'
refuses 'a log and no command' 'usage:' "$tmp/r1.log"
no_files "$tmp/r1.log" 'a log and no command'
refuses 'NAME=value words and no command' 'no command' "$tmp/r4.log" WITH_LOCK_MAX_WAIT=0
no_files "$tmp/r4.log" 'NAME=value words and no command'
refuses 'a folder that does not exist' 'does not exist' "$tmp/no-folder/r2.log" true
[[ ! -e "$tmp/no-folder" ]] || fail 'refusal, no folder: the launcher made the folder'
DIRIGIBLE_BUILD_LOCK=4242 refuses 'a locked process tree' 'locked process tree' "$tmp/r3.log" true
no_files "$tmp/r3.log" 'a locked process tree'
# A live job: a second launch on its log refuses, names the pid and the stop line, and keeps the log.
start_long r-live 3
first_log="$(cat "$log")"
refuses 'a live job' "kill -TERM -- -$wpid" "$log" true
is 'refusal, a live job: the log' "$(cat "$log")" "$first_log"
is 'refusal, a live job: the pid file' "$(head -n 1 "$log.pid")" "$wpid"
[[ ! -e "$log.exit" ]] || fail 'refusal, a live job: an exit file appeared'
is 'a live job ends with its own status' "$(exit_of "$log")" 0
# Near input: the pid file of an ended job, with its exit file, starts a job.
launch "$log" "$hold" 1
[[ $rc -eq 0 ]] || fail "relaunch after an ended job: exit $rc: $(cat "$tmp/launch.err")"
is 'relaunch after an ended job: exit file' "$(exit_of "$log")" 0
# After a KILL of the wrapper the command lives, so the group refuses a launch. Near input: once the
# command ended (no exit file, no live group), the launch starts a job.
start_long r-kill 3
old="$wpid"
kill -KILL "$old"
until_true "$poll" dead "$old" || fail 'refusal, KILL: the wrapper lives'
group_live "$old" || fail 'refusal, KILL: the group is gone with the wrapper'
first_log="$(cat "$log")"
refuses 'the group of a killed wrapper' "kill -TERM -- -$old" "$log" true
is 'refusal, a killed wrapper: the log' "$(cat "$log")" "$first_log"
until_true "$poll" group_gone "$old" || fail 'refusal, KILL: the command does not end'
launch "$log" "$hold" 1
[[ $rc -eq 0 && -n "$wpid" && "$wpid" != "$old" ]] || fail "launch after a killed wrapper whose command ended: exit $rc: $(cat "$tmp/launch.err")"
is 'launch after a killed wrapper: exit file' "$(exit_of "$log")" 0

# C10: a stale pid file. After a KILL of the wrapper or a reboot, a new process can get the pid and
# lead a group. The decoy leads a live group with a start time that is not the start time of the
# wrapper. A pid file with its pid and no exit file is stale: the printed wait line ends, the printed
# stop line leaves the decoy, and a launch starts a job and prints no kill line for the decoy.
set -m
"$hold" 120 &
decoy=$!
set +m
sleep 1.1
log="$tmp/reuse.log"
launch "$log" "$hold" 1
exit_of "$log" > /dev/null
stop_line="$(line 2)" wait_line="$(fast_wait "$(line 3)")"
rm -f "$log.exit"
# as_decoy <line>: the line with the pid of the decoy in place of the pid of the ended wrapper.
as_decoy() {
  local s="${1//-p $wpid /-p $decoy }"
  s="${s//-- -$wpid/-- -$decoy}"
  echo "${s//pid $wpid /pid $decoy }"
}
bash -c "$(as_decoy "${wait_line#wait: }")" > "$tmp/reuse.wait" 2>&1 &
waiter=$!
until_true "$poll" dead "$waiter" || { fail 'stale pid: the printed wait line does not end on a group with another start time'; kill "$waiter" 2> /dev/null; }
wait "$waiter" 2> /dev/null
is 'stale pid: the printed wait line output' "$(cat "$tmp/reuse.wait")" "detach: pid $decoy ended with no exit file; read $log"
bash -c "$(as_decoy "${stop_line#stop: }")" 2> /dev/null
sleep 0.3
alive "$decoy" || fail 'stale pid: the printed stop line ends a group with another start time'
{ echo "$decoy"; sed -n '2,$p' "$log.pid"; } > "$log.pid.new" && mv -f "$log.pid.new" "$log.pid"
launch "$log" "$hold" 1
[[ $rc -eq 0 && -n "$wpid" && "$wpid" != "$decoy" ]] || fail "stale pid: a pid file whose pid lives with another start time does not start a job: exit $rc: $(cat "$tmp/launch.err")"
[[ "$(cat "$tmp/launch.out" "$tmp/launch.err")" != *"-$decoy"* ]] || fail 'stale pid: the launch prints a kill line for the pid of the decoy'
alive "$decoy" || fail 'stale pid: the launch ends the decoy'
is 'stale pid: the new job exit file' "$(exit_of "$log")" 0
kill -KILL -- "-$decoy" 2> /dev/null
wait "$decoy" 2> /dev/null

# Two launches at once on one log start one job: the other refuses with exit 2.
for try in 1 2 3; do
  log="$tmp/race-$try.log"
  "$script" "$log" "$hold" 2 > "$tmp/race-a.out" 2> "$tmp/race-a.err" &
  a=$!
  "$script" "$log" "$hold" 2 > "$tmp/race-b.out" 2> "$tmp/race-b.err" &
  b=$!
  wait "$a"
  ra=$?
  wait "$b"
  rb=$?
  for f in a b; do
    p="$(sed -n 's/^detach: pid \([0-9]*\);.*/\1/p' "$tmp/race-$f.out")"
    [[ -z "$p" ]] || started+=("$p")
  done
  is "two launches at once on one log, try $try: the exit codes" "$(printf '%s\n' "$ra" "$rb" | sort | paste -sd, -)" '0,2'
  exit_of "$log" > /dev/null
done

# C9: detached with-lock.sh jobs on a temporary repo, so the lock of this checkout is never touched.
repo="$tmp/repo" lock="$tmp/repo/.git/dirigible-build.lock" holds="$tmp/repo/.git/dirigible-build-holds.log"
mkdir -p "$repo/scripts"
cp "$lock_script" "$repo/scripts/with-lock.sh" && cp "${script%/*}/lock-words.sh" "$repo/scripts/lock-words.sh"
printf '#!/bin/bash\nexec sleep 3\n' > "$repo/scripts/bench.sh"
chmod +x "$repo/scripts/bench.sh"
git init -q "$repo"
repo_tree="$(git -C "$repo" rev-parse --show-toplevel)"
cd "$repo" || exit 2
wl="$repo/scripts/with-lock.sh"
# free_lock: the lock folder is gone.
free_lock() { [[ ! -e "$lock" ]]; }
holding() { [[ -s "$lock/child" ]]; }
# Two jobs queue: the second waits behind the first with no wait limit, and both end 0.
launch "$tmp/q1.log" "$wl" "$hold" 3
q1="$wpid"
until_true "$poll" holding || fail 'queue: the first job did not take the lock'
launch "$tmp/q2.log" "$wl" bash -c 'echo ran'
q2="$wpid"
is 'queue: first job' "$(exit_of "$tmp/q1.log")" 0
is 'queue: second job' "$(exit_of "$tmp/q2.log")" 0
[[ "$(cat "$tmp/q2.log")" == *'is held by pid'* && "$(cat "$tmp/q2.log")" == *ran* ]] || fail "queue: the log of the second job: [$(cat "$tmp/q2.log")]"
# --builders and --long-holder while a detached job holds the lock.
launch "$tmp/b.log" "$wl" "$hold" 4
b="$wpid"
until_true "$poll" holding || fail 'builders: the job did not take the lock'
out="$("$wl" --builders 2>&1)"
[[ "$out" == *"holder: $repo_tree held"* ]] || fail "--builders, a detached holder: [$out]"
out="$(WITH_LOCK_MAX_WAIT=2 "$wl" --long-holder 2> /dev/null)"
code=$?
[[ $code -eq 1 && -z "$out" ]] || fail "--long-holder, a detached ordinary holder: exit $code [$out]"
is 'builders job: exit file' "$(exit_of "$tmp/b.log")" 0
launch "$tmp/lh.log" "$wl" scripts/bench.sh
lh="$wpid"
until_true "$poll" holding || fail 'long holder: the job did not take the lock'
out="$(WITH_LOCK_MAX_WAIT=2 "$wl" --long-holder 2> /dev/null)"
code=$?
[[ $code -eq 0 && "$out" == 'holder: scripts/bench.sh' ]] || fail "--long-holder, a detached bench: exit $code [$out]"
is 'long holder job: exit file' "$(exit_of "$tmp/lh.log")" 0
# The wait limit: behind a holder, WITH_LOCK_MAX_WAIT=1 gives 75.
launch "$tmp/h.log" "$wl" "$hold" 4
h="$wpid"
until_true "$poll" holding || fail 'wait limit: the holder did not take the lock'
WITH_LOCK_MAX_WAIT=1 launch "$tmp/w75.log" "$wl" bash -c 'echo ran'
w75="$wpid"
is 'WITH_LOCK_MAX_WAIT=1 behind a holder: exit file' "$(exit_of "$tmp/w75.log")" 75
is 'wait limit: the holder exit file' "$(exit_of "$tmp/h.log")" 0
# The hold limit: 124, and the hold line has the column limit.
WITH_LOCK_MAX_HOLD=1 WITH_LOCK_HOLD_GRACE=1 launch "$tmp/hl.log" "$wl" "$hold" 20
hl="$wpid"
is 'WITH_LOCK_MAX_HOLD=1: exit file' "$(exit_of "$tmp/hl.log")" 124
is 'WITH_LOCK_MAX_HOLD=1: hold line column' "$(tail -n 1 "$holds" 2> /dev/null | awk -F'\t' '{ print $5 }')" limit
# The printed stop line of a detached holder gives 143 and frees the lock.
launch "$tmp/st.log" "$wl" "$hold" 30
st="$wpid"
until_true "$poll" holding || fail 'stop line: the holder did not take the lock'
bash -c "$(line 2 | sed 's/^stop: //')"
is 'stop line of a detached holder: exit file' "$(exit_of "$tmp/st.log")" 143
until_true "$poll" free_lock || fail 'stop line of a detached holder: the lock stays'
# A HUP to the with-lock.sh pid runs its HUP trap: 129, and the lock goes.
launch "$tmp/hu.log" "$wl" "$hold" 20
hu="$wpid"
until_true "$poll" holding || fail 'HUP: the holder did not take the lock'
holder_pid="$(cat "$lock/pid" 2> /dev/null)"
kill -HUP "$holder_pid"
is 'HUP to a detached with-lock.sh: exit file' "$(exit_of "$tmp/hu.log")" 129
until_true "$poll" free_lock || fail 'HUP to a detached with-lock.sh: the lock stays'
# Near input: a start form that ignores HUP before the command starts gives 0 after the command ends.
bash -c 'trap "" HUP; exec "$@"' _ "$wl" "$hold" 2 < /dev/null > "$tmp/old-hup.log" 2>&1 &
old_pid=$!
until_true "$poll" holding || fail 'HUP near input: the holder did not take the lock'
kill -HUP "$(cat "$lock/pid" 2> /dev/null)"
wait "$old_pid"
is 'HUP to with-lock.sh with HUP ignored at the start (near input): exit' "$?" 0
until_true "$poll" free_lock || fail 'HUP near input: the lock stays'

[[ $failures -eq 0 ]] && echo 'detach.test.sh: all cases pass'
exit $((failures > 0))
