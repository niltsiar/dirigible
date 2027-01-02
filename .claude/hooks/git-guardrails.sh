#!/bin/bash
# PreToolUse hook for Bash: block git commands that discard work, skip checks, or bypass
# the pull request flow. Permission rules in settings.json match only command prefixes;
# this hook matches the flag anywhere in the whole command text, quoted text too. A quoted
# rule is still a rule, so the message tells the agent how to write text that is only data.
# Exit 2 blocks the command and shows the message to the agent.

# At the time limit of a hook (600 s) the harness runs the command with no check. So perl runs the rules
# in a process group of their own, kills the group at hook_wall, and blocks each end that is no verdict
# (0 or 2). ulimit -t is no replacement: it counts for each process, so it ends a single $(...), and the
# rules then read an empty text and pass the command.
hook_wall=300
if [[ "${GUARDRAILS_PARENT:-}" != "$PPID" ]]; then
  shopt -s execfail
  GUARDRAILS_PARENT=$$ exec /usr/bin/perl -e '
    my ($wall, $hook) = @ARGV;
    my $stopped = 0;
    my $pid = fork;
    if (defined $pid && !$pid) { setpgrp; exec { $hook } $hook; exit 3 }
    if ($pid) {
      $SIG{$_} = sub { $stopped = 1; kill "KILL", -$pid, $pid } for qw(ALRM TERM INT HUP);
      alarm $wall;
      waitpid $pid, 0;
      kill "KILL", -$pid;
      exit $? >> 8 if !$stopped && ($? == 0 || $? == 2 << 8);
    }
    print STDERR "BLOCKED by .claude/hooks/git-guardrails.sh: the check of this command ended with no verdict (the limit is $wall seconds). Write long text with the Write tool, and split a long command.\n";
    exit 2' "$hook_wall" "$0"
  echo "BLOCKED by .claude/hooks/git-guardrails.sh: /usr/bin/perl did not start, so no rule checked this command." >&2
  exit 2
fi

# block <reason> [<way>]: with no way, the message names the deliver flow.
block() {
  echo "BLOCKED by .claude/hooks/git-guardrails.sh: '$COMMAND' $1. ${2:-This command can discard work or bypass the checks. Use the deliver flow: push the run branch and merge through a pull request.}" >&2
  echo "If the matched text is only data, write it with the Write tool, a decisions.tsv row with log-decision.sh --from <file>, or a commit message with git commit -F .scratchpads/commit-msg.txt." >&2
  exit 2
}

# block_merge: the merge block names the one route and has no data hint.
block_merge() {
  echo "BLOCKED by .claude/hooks/git-guardrails.sh: '$COMMAND' merges a pull request outside scripts/land.sh. Run scripts/land.sh \"<title>\" <body file>: it runs the governance check and the checks, then merges. If it stops, run the same command again." >&2
  exit 2
}

# matches <ere> <text>: 0 when a line of the text matches, as grep -qE does on a here-string. A
# pattern with ^ or $ anchors each line, so the text is read line by line.
matches() {
  local line
  while IFS= read -r line; do
    [[ "$line" =~ $1 ]] && return 0
  done <<< "$2"
  return 1
}

# plutil reads JSON and ships with every macOS; jq does not ship with macOS 14.
input="$(mktemp)"
trap 'rm -f "$input"' EXIT
cat > "$input"
# holdout-keys.md of a run folder holds the key points of the holdout evals, and an agent that reads
# a key burns the holdout (docs/workflow/evals.md). settings.json runs this hook for Read and Grep
# too: a Read of a file with that base name, or a Grep whose path or glob names holdout-keys, is
# refused, and each other Read or Grep passes with no other check. Each holdout-keys compare
# ignores case, because the default APFS volume opens Holdout-Keys.md as holdout-keys.md.
hk_reason="reads holdout-keys.md, the key points of the holdout evals (an agent that reads a key burns the holdout)"
hk_route="Read the headings with rg -n '^## ' <path>. To search for the name, use a pattern that is not the bare name (holdout-keys, holdout-keys[.]md), or search a folder with no holdout-keys.md."
case "$(plutil -extract tool_name raw -o - "$input" 2>/dev/null)" in
  Read)
    COMMAND="Read $(plutil -extract tool_input.file_path raw -o - "$input" 2>/dev/null)"
    shopt -s nocasematch
    [[ "${COMMAND##*/}" == holdout-keys.md ]] && block "$hk_reason" "$hk_route"
    exit 0 ;;
  Grep)
    COMMAND="Grep $(plutil -extract tool_input.path raw -o - "$input" 2>/dev/null) $(plutil -extract tool_input.glob raw -o - "$input" 2>/dev/null)"
    shopt -s nocasematch
    [[ "$COMMAND" == *holdout-keys* ]] && block "$hk_reason" "$hk_route"
    exit 0 ;;
esac
if ! COMMAND="$(plutil -extract tool_input.command raw -o - "$input" 2>/dev/null)"; then
  COMMAND="(unreadable hook input)"
  block "cannot be checked"
fi

# ${text//<pattern>/...} in bash 3.2 takes minutes on a command of 10 KB, so a replacement in a whole
# command or a line of it uses tr. LC_ALL=C lets tr take text that is not valid UTF-8. A caller adds
# || exit 3 (no verdict, so a block): with no text, a rule would pass each command.
no_quotes() { LC_ALL=C tr -d "'\"" <<< "$1"; }
no_quotes_or_backslashes() { LC_ALL=C tr -d "'\"\\\\" <<< "$1"; }
split_segments() { LC_ALL=C tr ';&|(`' '\n\n\n\n\n' <<< "$1"; }

# process_call_re: an ERE (bash and Python read it alike) for text that starts a process, so an
# interpreter body that matches can run a command: subprocess, child_process, Open3; system, popen,
# fork, a word that starts with exec or spawn, each before a (; system or exec before a space and a
# quote (Perl, Ruby); qx before a bracket or /; %x before a bracket or /; a backtick.
pc_ws=$' \t\n' pc_dq='"' pc_sq="'"
process_call_re="subprocess|child_process|Open3|(^|[^A-Za-z0-9])(system|popen|fork|exec[A-Za-z0-9_]*|spawn[A-Za-z0-9_]*)[$pc_ws]*\\(|(^|[^A-Za-z0-9_])(system|exec)[$pc_ws]+[$pc_dq$pc_sq]|(^|[^A-Za-z0-9_])qx[$pc_ws]*[({</[]|%x[({</[]|\`"
# cut_bodies <sink|all>: print $COMMAND without the body and the end line of each heredoc that is
# data. A body is data when the first line is `cat` or `tee` with a redirect or a file argument to a
# plain file, and only the marker (or the marker and one `> file`) ends that line. In mode all, the
# body of python3, node, perl, or ruby with no -c or -e goes too when it matches no process_call_re:
# the rules that read the cut (DATA_CUT: lock-value, log-decision, commit after make check, push,
# and through mask_quoted_data the commit message file and hook test rules) skip it, because such a
# body can not run a command (misses: a call name built from string parts, and a Perl or Ruby open
# with a pipe in its mode or path, which process_call_re does not name). The hooks-path rule
# and the file-guard rules read every body, because python3 can write the guarded file. A prefix
# before the first word is not part of that line: segments that each end with `;` or `&&` and hold
# `NAME=<word>` assignments with no name PATH in any case (a PATH value can make `cat` a stub, and
# zsh ties `path` to PATH), `cd <word>`, or `mkdir -p <word>...`. A PATH change on an earlier line is not
# checked. A body stays when the end line is missing or not exact, when the first line
# has a second marker, a here-string, a pipe, or another list, and when an unquoted marker has `$(`
# or a backtick in the body (the shell runs them). After a line that it can not read, it cuts no
# more.
cut_bodies() {
  local mode="$1" line head tail marker dash quoted body i j k n ones kind has_arg name w out="" cut
  local bt='`' lines=() ws=() rest
  local word="[^[:space:];&|<>()${bt}]+"
  local assign="[A-Za-z_][A-Za-z0-9_]*=$word"
  local prefix_re="^[[:space:]]*(($assign[[:space:]]+)*$assign|cd[[:space:]]+[^[:space:];&|<>]+|mkdir[[:space:]]+-p([[:space:]]+$word)+)[[:space:]]*(;|&&)(.*)$"
  local start_re='^(.*[^<])?<<(-?)[[:space:]]*(\\?[A-Za-z0-9_.-]+|'"'"'[A-Za-z0-9_.-]+'"'"'|"[A-Za-z0-9_.-]+")(.*)$'
  local sink_re="^[[:space:]]*(cat|tee)(([[:space:]]+$word)|([[:space:]]*>>?[[:space:]]*$word))*[[:space:]]*\$"
  local tail_re="^[[:space:]]*(>>?[[:space:]]*$word)?[[:space:]]*\$"
  local redirect_re="(^|[[:space:]])>>?[[:space:]]*$word"
  local interp_re='^[[:space:]]*(python3?([[:space:]]+-I)?|node|perl|ruby)([[:space:]]+-)?[[:space:]]*$'
  if [[ "$COMMAND" != *'<<'* ]]; then printf '%s' "$COMMAND"; return; fi
  while IFS= read -r line || [[ -n "$line" ]]; do lines+=("$line"); done <<< "$COMMAND"
  n=${#lines[@]}
  i=0
  while ((i < n)); do
    line="${lines[i]}"
    out+="$line"$'\n'
    i=$((i + 1))
    [[ "$line" == *'<<'* ]] || continue
    ones="$(LC_ALL=C tr -cd '<' <<< "$line")"
    if ((${#ones} != 2)) || ! [[ "$line" =~ $start_re ]]; then
      while ((i < n)); do out+="${lines[i]}"$'\n'; i=$((i + 1)); done
      break
    fi
    head="${BASH_REMATCH[1]}" dash="${BASH_REMATCH[2]}" marker="${BASH_REMATCH[3]}" tail="${BASH_REMATCH[4]}"
    quoted=0
    [[ "$marker" == [\\\'\"]* ]] && quoted=1
    marker="${marker#\\}"
    marker="${marker#[\'\"]}"
    marker="${marker%[\'\"]}"
    j=$i
    while ((j < n)); do
      w="${lines[j]}"
      [[ -n "$dash" ]] && w="${w#"${w%%[!$'\t']*}"}"
      [[ "$w" == "$marker" ]] && break
      j=$((j + 1))
    done
    if ((j >= n)); then
      while ((i < n)); do out+="${lines[i]}"$'\n'; i=$((i + 1)); done
      break
    fi
    kind=none
    while [[ "$head" =~ $prefix_re ]]; do
      rest="${BASH_REMATCH[5]}"
      [[ "${BASH_REMATCH[1]}" =~ (^|[[:space:]])[Pp][Aa][Tt][Hh]= ]] && break
      head="$rest"
    done
    if [[ "$head" =~ $sink_re ]]; then
      name="${BASH_REMATCH[1]}"
    else
      name=""
    fi
    if [[ -n "$name" && "$tail" =~ $tail_re ]]; then
      if [[ "$head $tail" =~ $redirect_re ]]; then
        kind=sink
      elif [[ "$name" == tee ]]; then
        has_arg=0
        read -ra ws <<< "$head"
        for w in "${ws[@]}"; do [[ "$w" == tee || "$w" == -* || "$w" == *'>'* ]] || has_arg=1; done
        ((has_arg)) && kind=sink
      fi
    elif [[ "$head" =~ $interp_re && "$tail" =~ ^[[:space:]]*$ && "$mode" == all ]]; then
      kind=interpreter
    fi
    cut=0
    if [[ "$kind" != none ]]; then
      body=""
      for ((k = i; k < j; k++)); do body+="${lines[k]}"$'\n'; done
      if ((quoted)) || [[ "$body" != *'$('* && "$body" != *"$bt"* ]]; then cut=1; fi
      [[ "$kind" == interpreter && "$body" =~ $process_call_re ]] && cut=0
    fi
    if ((cut)); then
      i=$((j + 1))
    else
      while ((i <= j)); do out+="${lines[i]}"$'\n'; i=$((i + 1)); done
    fi
  done
  printf '%s' "$out"
}
SINK_CUT="$(cut_bodies sink)"
DATA_CUT="$(cut_bodies all)"

# join_lines <text> [<sep>]: join a new line after an odd run of backslashes, as the shell does, with
# <sep> (default one space) in place of the backslash and the new line; after an even run the
# backslashes are literal and the new line ends the command. Each rule reads this join.
join_lines() {
  [[ "$1" == *\\$'\n'* ]] || { printf '%s' "$1"; return; }
  printf '%s' "$1" | awk -v sep="${2- }" '{ s[NR] = $0 } END {
    for (i = 1; i <= NR; i++) {
      n = match(s[i], /\\+$/) ? RLENGTH : 0
      if (i < NR && n % 2) printf "%s%s", substr(s[i], 1, length(s[i]) - 1), sep
      else printf "%s%s", s[i], (i < NR ? "\n" : "")
    } }'
}
joined="$(join_lines "$SINK_CUT")"
# Make each run of tabs and spaces one space, so the patterns match `git<TAB>push` and `git  push`
# too. Drop git global options (-C <path>, -c <key=value>) so `git -C repo reset` reads as `git reset`.
join_text() { tr -s '\t ' '  ' <<< "$(join_lines "$1")" | sed -E 's/git( +-[Cc] +[^ ]+)+/git/g'; }
# Put each command of a chain (&&, ||, ;, |) on its own line. grep matches one line at a time,
# so a pattern cannot match a word of the next command, for example `--base main` of gh.
split_chain() { awk '{ gsub(/&&|\|\||;|\|/, "\n"); print }' <<< "$1"; }
UNSPLIT="$(join_text "$SINK_CUT")"
NORMALIZED="$(split_chain "$UNSPLIT")"
# The push rules read the text with the data body of an interpreter cut too (DATA_CUT).
if [[ "$DATA_CUT" == "$SINK_CUT" ]]; then PUSH_TEXT="$NORMALIZED"; else PUSH_TEXT="$(split_chain "$(join_text "$DATA_CUT")")"; fi
# The patterns above cannot read shell quotes, so shell-words.pl gives a second reading: WORDS, with each
# quoted value as one word and git before its subcommand. GIT_LINES: each git command of it on its own line,
# with no redirect. The letters of git can have quote marks between them.
WORDS="" GIT_LINES=""
if [[ "$SINK_CUT" == *g*i*t* ]]; then
  WORDS="$(/usr/bin/perl "$(dirname "$0")/shell-words.pl" <<< "$SINK_CUT")" || exit 3
  GIT_LINES="$(LC_ALL=C tr ';&|()\f' '\n\n\n\n\n\n' <<< "$WORDS" | LC_ALL=C sed -n -e '/git /!d' -e 's/ [<>].*//' -e p)" || exit 3
fi

PUSH_PATTERNS=(
  'git push( .*)? (--force|-[a-zA-Z]*f|\+)'
  "git push .*[ :/'\"]main([^[:alnum:]_./-]|\$)"
)
DANGEROUS_PATTERNS=(
  'git reset --hard'
  'git clean -[a-z]*f'
  'git branch .*(-D|--delete --force|-d -f|-d --force|-f )'
  'git switch .*(--discard-changes|-f( |$)|--force)'
  'git checkout( [^ ]+)* (-[ac-zAC-Z]*f[A-Za-z]*|--f(o(r(c(e)?)?)?)?)([^[:alnum:]_./-]|$)'
  'git stash (drop|clear)'
  'git worktree remove .*(--force|-f( |$))'
  '--no-verify'
  '(^|[^[:alnum:]_-])--no-v(e(r(i(fy?)?)?)?)?([^[:alnum:]_-]|$)'
  'git commit( .*)? -n( |$)'
)
# An option at any place, in a cluster (-nm, -df), or as a prefix that git takes. These read only GIT_LINES,
# where a quoted message is one word.
OPTION_PATTERNS=(
  'git reset( .*)? --h(a(r(d)?)?)?( |$)'
  'git clean( .*)? (-[a-df-zA-Z]*f[a-zA-Z]*|--f(o(r(c(e)?)?)?)?)( |$)'
  'git branch( .*)? (-[dDrqvaifMmCc]*[Df][dDrqvaifMmCc]*|--forc(e)?)( |$)'
  'git switch( .*)? (-[qdtm]*f[a-zA-Z]*|--(di(s(c(a(r(d(-[a-z]*)?)?)?)?)?)?|forc(e)?))( |$)'
  'git worktree remove( .*)? (-f+|--f(o(r(c(e)?)?)?)?)( |$)'
  'git commit( .*)? -[apseiovqz]*n[apseiovqzn]*([mFCctuS][^ ]*)?( |$)'
  'git am( .*)? -[bikmcqrsu3]*n[bikmcqrsu3n]*([CpS][^ ]*)?( |$)'
)

# The only allowed change to the hooks path is the one `make setup` makes. A read with no value
# (`git [-C <dir>] config [get] [--local] [--worktree] [--get] [--get-all] [--show-origin]
# core.hooksPath [2>/dev/null]`, flags in any order) is allowed too, only as a whole command:
# `xargs git config core.hooksPath` is a write. The key matches in
# any case. Each command of a chain or a substitution is one line; a line that is not one of the
# two forms and names the key is a change. A separator inside a quote that closes on its line does
# not split the command only when the command is one line with no substitution, no `$'` or `$"`
# quote, and no backslash before a quote; each separator of any other command splits. A line whose
# command word (after NAME=value, time, env, command, and the shell keywords) is rg or grep is a
# search that names the key as a pattern, so it passes, unless it has --pre (rg runs that command;
# the check reads the line with each quote and backslash removed).
# A NAME=value word before rg or grep holds no quote, so `X='a rg ' git config ...` is no search.
# A pipe into sh, bash, zsh, dash, ksh, or xargs (with a path or env before it) runs the output of
# the search, so no line of that command is a search. The rule reads the text of join_lines. A
# command also blocks when its text with each ' and " removed names the key more times than its
# text does (`git config core.hooks""Path`).
# A direct write of .git/config is not checked.
hooks_key='[Cc][Oo][Rr][Ee]\.[Hh][Oo][Oo][Kk][Ss][Pp][Aa][Tt][Hh]'
hooks_search='^ *(((\{|!|if|then|do|else|while|time|env|command|[A-Za-z_][A-Za-z0-9_]*=[^ '\''"]*) +)*)(rg|grep)( |$)'
hooks_pipe='(^|[^|])\|&?[[:space:]]*(([^[:space:]]*/)?env([[:space:]]+(-[^[:space:]]*([[:space:]]+[^-[:space:]][^[:space:]]*)?|[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*))*[[:space:]]+)?([^[:space:]]*/)?(sh|bash|zsh|dash|ksh|xargs)([[:space:]]|$)'
hooks_pre='(^| )--pre([ =]|$)'
# command_lines <text>: each command of the text on its own line, with each run of tabs and spaces
# one space, split as the paragraph above says.
command_lines() {
  local split='{ gsub(/&&|\|\||[;&|()`]/, "\n"); print }'
  if [[ "$1" != *$'\n'* && "$1" != *'$('* && "$1" != *'${'* && "$1" != *"\$'"* &&
    "$1" != *'$"'* && "$1" != *'`'* && "$1" != *'<('* && "$1" != *'>('* &&
    "$1" != *"\\'"* && "$1" != *'\"'* ]]; then
    split='{
      s = $0; n = length(s); out = ""; e = 0
      for (k = 1; k <= n; k++) {
        c = substr(s, k, 1)
        if (k < e) { if (c ~ /[;&|()]/) c = " " }
        else if (k == e) e = 0
        else if (c == "\\") { c = c substr(s, k + 1, 1); k++ }
        else if (c == "\047" || c == "\"") { e = index(substr(s, k + 1), c); e = e ? k + e : 0 }
        else if (c ~ /[;&|()]/) c = "\n"
        out = out c
      }
      print out
    }'
  fi
  tr -s '\t ' '  ' <<< "$1" | awk "$split"
}
hooks_unquoted="$(no_quotes "$joined")" || exit 3
if [[ "$hooks_unquoted" != "$joined" && "$hooks_unquoted" =~ $hooks_key ]] &&
  (($(grep -oE "$hooks_key" <<< "$hooks_unquoted" | wc -l) > $(grep -oE "$hooks_key" <<< "$joined" | wc -l))); then
  block "changes core.hooksPath (the key is split by quotes)"
fi
if [[ "$joined" =~ $hooks_key ]]; then
  hooks_read='^ *git( +-C +[^ ]+)* +config( +get)?( +--(local|worktree|get|get-all|show-origin))* +core\.hookspath( +2>/dev/null)? *$'
  hooks_set='^ *git( +-C +[^ ]+)* +config( +--local)? +core\.hookspath +\.githooks *$'
  hooks_searches=1
  [[ "$joined" =~ $hooks_pipe ]] && hooks_searches=0
  while IFS= read -r line; do
    if ((hooks_searches)) && [[ "$line" =~ $hooks_search ]]; then
      hooks_line="$(no_quotes_or_backslashes "$line")" || exit 3
      [[ "$hooks_line" =~ $hooks_pre ]] || continue
    fi
    [[ "$line" == *core.hookspath* && ! "$line" =~ $hooks_read && ! "$line" =~ $hooks_set ]] && block "changes core.hooksPath"
  done < <(command_lines "$(sed -E "s/$hooks_key/core.hookspath/g" <<< "$joined")")
fi

# The joined text with one space for each run of tabs and spaces, the git global options removed,
# and the new lines kept, so `git -C <path>  commit` reads as `git commit` in the two chain rules.
chain_text() {
  tr -s '\t ' '  ' <<< "$(join_lines "$1")" | sed -E "s/git( +-[Cc] +('[^']*'|\"[^\"]*\"|[^ ]+))+/git/g"
}
chained="$(chain_text "$SINK_CUT")"
if [[ "$DATA_CUT" == "$SINK_CUT" ]]; then chained_data="$chained"; else chained_data="$(chain_text "$DATA_CUT")"; fi
# chains: the texts that the three chain rules read. Each part of WORDS is read alone, because a new shell runs it.
chains=("$chained_data")
while IFS= read -r -d $'\f' chain; do
  [[ "$chain" == *git\ commit* || "$chain" == *log-decision.sh* ]] && chains+=("$chain")
done <<< "$WORDS"$'\f'

# Put $1 without && and the redirects (2>&1, &>, >&), which are not background jobs, in $stripped.
# The x keeps a new line at the end, which $(...) drops.
drop_safe_joins() {
  stripped="$(LC_ALL=C sed -E 's/&&//g; s/[0-9]>&[0-9]//g; s/&>//g; s/>&//g' <<< "$1" && echo x)" || exit 3
  stripped="${stripped%$'\n'x}"
}

# A commit in the same command as a make check must run only when the check passed, so only
# && may join them. After `;`, `||`, a pipe, a background `&`, or a new line, a red check still commits.
# After a scripts/detach.sh launch of the check, no join is safe (the detach chain rule below).
# The text read keeps the body of an interpreter heredoc only when it names a process call.
for chain in "${chains[@]}"; do
  [[ "$chain" =~ make\ check(.*)git\ commit ]] || continue
  drop_safe_joins "${BASH_REMATCH[1]}"
  if [[ "$stripped" =~ [\;\|\&]|$'\n' ]]; then
    block "runs git commit after make check without && (a red check still commits)"
  fi
done

word="('[^']*'|\"[^\"]*\"|[^[:space:]]+)"

# A Bash call with a path word that names holdout-keys.md is refused, unless the whole command is one
# listed form. The words come from the joined text with each ', ", and \ removed, split at the class
# of the `word` of cut_bodies (space, ; & | < > ( ) and a backtick). A path word has a / and ends in
# /holdout-keys.md, or it is holdout-keys.md and the hook cwd holds that file or a word is cd.
# Listed forms, each a whole one-line command: rg [-n] '^## ' <path> (headings only); the eval call
# [cd <dir> &&] [NAME=<value> &&|;]... [NAME=<value>]... [[<dir>/]scripts/with-lock.sh]
# [<dir>/]scripts/eval/run.sh ... --holdout-keys <path> [<op> <log>]... [2>&1]..., with NAME one of
# R, RUNS, ANSWER_MODEL, GRADER_MODEL, and WITH_LOCK_MAX_WAIT, each other word free of holdout-keys,
# <op> one of >, >>, 1>, 1>>, 2>, and 2>>, and <log> a path that ends in .log with no * ? [ { (no
# glob or ${ } can expand it to the file); and
# the key-fix writes cat <file> >> <path> and mv [-f] <file> <path>, with no holdout-keys in <file>.
# The holdout-keys compares ignore case.
# Misses (no path word): a name that a variable or $( ) builds; a bare name after pushd, after a cd
# of an earlier call, or in a python3 -c body; a name that find -exec or xargs gets from another
# command; a recursive search or a glob that does not name the file; and the copy of each key in
# eval*/keys.md of a run folder. A bare-name pattern from a folder that holds the file is refused.
# Miss of the eval form: any script whose path ends in scripts/eval/run.sh passes, so a script that
# an agent writes at such a path can print the file.
hk_listed_form() {
  local bt='`' form rest
  local arg="([^[:space:];&|<>()${bt}'\"\\\\]+|\"[^\"()${bt}\\\\]*\"|'[^']*')"
  local heads="^rg( -n)? ('\\^## ?'|\"\\^## ?\"|\\^##) $arg\$"
  local name="(R|RUNS|ANSWER_MODEL|GRADER_MODEL|WITH_LOCK_MAX_WAIT)=$arg"
  local lead="((cd $arg|$name( $name)*) ?(&&|;) )*($name )*(($arg/)?scripts/with-lock\\.sh )?"
  local log="([^[:space:];&|<>()${bt}'\"\\\\*?[{]+\\.log|\"[^\"()${bt}\\\\*?[{]+\\.log\"|'[^'*?[{]+\\.log')"
  local run="^$lead($arg/)?scripts/eval/run\\.sh( $arg)*( [12]?>>? ?$log| 2>&1)*\$" pair=" --holdout-keys $arg"
  local append="^cat ($arg) >> ?$arg\$" move="^mv( -f)? ($arg) $arg\$"
  form="$(tr -s '\t ' '  ' <<< "$COMMAND")"
  form="${form# }"
  form="${form% }"
  [[ "$form" == *$'\n'* ]] && return 1
  [[ "$form" =~ $heads ]] && return 0
  if [[ "$form" =~ $run ]]; then
    rest="$form"
    while [[ "$rest" =~ $pair ]]; do rest="${rest%%"${BASH_REMATCH[0]}"*}${rest#*"${BASH_REMATCH[0]}"}"; done
    [[ "$rest" != *holdout-keys* ]]
    return
  fi
  [[ "$form" =~ $append && "${BASH_REMATCH[1]}" != *holdout-keys* ]] && return 0
  [[ "$form" =~ $move && "${BASH_REMATCH[2]}" != *holdout-keys* ]]
}
hk_text="$(no_quotes_or_backslashes "$joined")" || exit 3
shopt -s nocasematch
if [[ "$hk_text" == *holdout-keys.md* ]]; then
  hk_split="$(LC_ALL=C tr ';&|<>()`' '        ' <<< "$hk_text")" || exit 3
  IFS=$' \t\n' read -d '' -ra hk_words <<< "$hk_split"
  hk_cwd="$(plutil -extract cwd raw -o - "$input" 2>/dev/null)"
  hk_bare=0
  [[ -n "$hk_cwd" && -e "$hk_cwd/holdout-keys.md" ]] && hk_bare=1
  for hk_w in "${hk_words[@]}"; do [[ "$hk_w" == cd ]] && hk_bare=1; done
  for hk_w in "${hk_words[@]}"; do
    if [[ "$hk_w" == */holdout-keys.md || ( "$hk_w" == holdout-keys.md && $hk_bare -eq 1 ) ]] && ! hk_listed_form; then
      block "$hk_reason outside the listed forms: rg -n '^## ' <path>; [cd <dir> &&] [NAME=<value> &&|;]... [NAME=<value>]... [[<dir>/]scripts/with-lock.sh] [<dir>/]scripts/eval/run.sh ... --holdout-keys <path> [<op> <file>.log]... [2>&1]..., with NAME one of R, RUNS, ANSWER_MODEL, GRADER_MODEL, and WITH_LOCK_MAX_WAIT, <op> one of >, >>, 1>, 1>>, 2>, and 2>>, and <file>.log a literal path with no * ? [ {; cat <file> >> <path>; and mv [-f] <file> <path>" "$hk_route"
    fi
  done
fi
shopt -u nocasematch

# Only the check-changed recipe of the Makefile writes the pass stamp that land.sh reuses, so a
# direct write cannot skip the land check. A command that names the stamp file is blocked too.
if [[ "$NORMALIZED" == *dirigible-check-stamp* || "$NORMALIZED" == *'check-stamp.sh write'* ]]; then
  block "names the pass stamp or writes it (only make check-changed writes it; read it with scripts/check-stamp.sh read origin/main)"
fi
# Only a passing make test-slow or test-slow-push writes the slow-run date that
# scripts/check-changed.sh reads, so a direct write cannot skip the daily slow run. A command that
# names the date file is blocked too.
if [[ "$NORMALIZED" == *dirigible-slow-date* ]]; then
  block "names the slow-run date file (only a passing make test-slow or make test-slow-push writes it)"
fi
# mask_quoted_pipes <text>: print the text with each | inside single quotes as \003, so a quoted
# alternation (grep -E 'a|b') does not split a command. A single line with balanced quotes only; a
# substitution, $'..', and a new line keep the text as it is (the safe side: more splits).
mask_quoted_pipes() {
  if [[ "$1" != *\'* || "$1" != *'|'* || "$1" == *$'\n'* || "$1" == *'$('* || "$1" == *'`'* ||
    "$1" == *'<('* || "$1" == *'>('* || "$1" == *"\$'"* ]]; then
    printf '%s\n' "$1"
    return
  fi
  awk '{
    s = $0; n = length(s); out = ""; q = ""
    for (i = 1; i <= n; i++) {
      c = substr(s, i, 1)
      if (c == "\\" && q != "s") { out = out c substr(s, i + 1, 1); i++; continue }
      if (q == "") { if (c == "\047") q = "s"; else if (c == "\"") q = "d" }
      else if (q == "s") { if (c == "\047") q = ""; else if (c == "|") c = "\003" }
      else if (c == "\"") q = ""
      out = out c
    }
    print (q == "" ? out : s)
  }' <<< "$1"
}
# reads_only <name>: a command that names the file <name> must hold only reads. When no segment
# names <name>, the command is none of its business. Else each segment of the whole command (split
# on && || ; | a lone & and a new line; a \| or a quoted | does not split) is one of:
#   - the allowed assignment: one word NAME=VALUE, VALUE a path that holds <name>, with at most one
#     $(git rev-parse ...) and no other substitution, backtick, quote, ; & | < >;
#   - a `for X in ...` head, `do` (with or without a command after it), or `done`;
#   - a segment that names <name>: its first word is cat, grep, head, tail, wc, ls, stat, test, [,
#     rg, awk, sort (no -o), sed (with -n and no -i), or git grep, and no redirect path runs up to
#     the name (quotes and a $(...) part are part of the path, and the path stops at `*` and `[`);
#   - a segment that does not name <name>: `cd <one word>` with no redirect; one plain NAME=word
#     (word of letters, digits, and _./:@%+,=-) whose NAME is none of PATH, IFS, ENV, BASH_ENV,
#     CDPATH, SHELLOPTS, HOME, PAGER, RIPGREP_CONFIG_PATH, or a GIT_, LD_, or DYLD_ name, in any
#     case (the zsh arrays path and cdpath set PATH and CDPATH), because
#     such a name makes a read tool run another program; or a first word cat, ls, echo, test, [,
#     wc, grep, head, tail, or cut, with no < or > except 2>/dev/null and 2>&1.
# A substitution other than $(git rev-parse ...), $(cat ...), and $(ls ...), a backtick, <(, and >(
# block. An allowlist, because a list of write forms missed sed -i, dd of=, a variable, and a pipe
# into xargs. A path that starts with ../ or / and has no .git in it is a folder of that name (a
# worktree), not the file. The read tools awk, sed, rg, sort, and git grep can run a program.
reads_only() {
  local name="$1" line first second token named any=0 i rest assigned split sep=$'\002'
  local redirect=">[>|]?[[:space:]]*[\"']?(\\\$\\([^)]*\\))?[^;&|[:space:]*[]*$1"
  local value="[\"']?(\\\$\\(git rev-parse [^()\`<>&;|]*\\))?[^][:space:]()\`\$<>&;|\"']*$1[^][:space:]()\`\$<>&;|\"']*[\"']?"
  local cd_form='^cd[[:space:]]+[^[:space:]<>]+$'
  local plain_assign='^([A-Za-z_][A-Za-z0-9_]*)=[A-Za-z0-9_./:@%+,=-]*$'
  local program_names='^(path|ifs|env|bash_env|cdpath|shellopts|home|pager|ripgrep_config_path|git_.*|ld_.*|dyld_.*)$'
  local -a segs=() kinds=()
  local name_re="[^[:space:]]*$name([^A-Za-z0-9_.-]|\$)" flag_o='(^|[[:space:]])-[a-zA-Z]*o' flag_i='(^|[[:space:]])-[a-zA-Z]*i' flag_n='(^|[[:space:]])-[a-zA-Z]*n'
  [[ "$MASKED" == *"${name%%.*}"* ]] || return 0
  split="$(set -o pipefail; sed -E "s/\\\\\\|/ /g; s/&>/${sep}>/g; s/>&/>${sep}/g" <<< "$MASKED" | awk '{ gsub(/&&|\|\||;|\||&/, "\n"); print }' | LC_ALL=C tr '\002\003' '&|')" || exit 3
  while IFS= read -r line; do
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    [[ -n "$line" ]] && segs+=("$line")
  done <<< "$split"
  for line in "${segs[@]}"; do
    named=0
    rest="$line"
    while [[ "$rest" =~ $name_re ]]; do
      token="${BASH_REMATCH[0]}"
      rest="${rest#*"$token"}"
      token="${token#[\"\']}"
      [[ -n "$token" && "$token" =~ ^(\.\./|/) && "$token" != *.git* ]] || named=1
    done
    kinds+=("$named")
    any=$((any + named))
  done
  [[ $any -eq 0 ]] && return 0
  for i in "${!segs[@]}"; do
    line="${segs[$i]}" named="${kinds[$i]}"
    rest="$(sed -E 's/\$\((git rev-parse|cat|ls) [^()`<>]*\)//g' <<< "$line")"
    [[ "$rest" == *'$('* || "$rest" == *'`'* || "$rest" == *'<('* || "$rest" == *'>('* ]] && return 1
    [[ "$line" =~ ^[A-Za-z_][A-Za-z0-9_]*=$value$ ]] && continue
    [[ "$line" =~ ^for\ [A-Za-z_][A-Za-z0-9_]*\ in\  ]] && continue
    [[ "$line" == done || "$line" == do ]] && continue
    [[ "$line" == "do "* ]] && line="${line#do }"
    read -r first second _ <<< "$line"
    if [[ $named -eq 1 ]]; then
      case "$first" in
        cat | grep | head | tail | wc | ls | stat | test | '[' | rg | awk) ;;
        sort) [[ "$line" =~ $flag_o ]] && return 1 ;;
        sed) [[ "$line" =~ $flag_i ]] && return 1
          [[ "$line" =~ $flag_n ]] || return 1 ;;
        git) [[ "$second" == grep ]] || return 1 ;;
        *) return 1 ;;
      esac
      [[ "$line" =~ $redirect ]] && return 1
    else
      if [[ "$line" =~ $cd_form ]]; then
        continue
      elif [[ "$line" =~ $plain_assign ]]; then
        assigned="$(tr '[:upper:]' '[:lower:]' <<< "${BASH_REMATCH[1]}")"
        [[ "$assigned" =~ $program_names ]] && return 1
        continue
      fi
      case "$first" in
        cat | ls | echo | test | '[' | wc | grep | head | tail | cut) ;;
        *) return 1 ;;
      esac
      rest="$(LC_ALL=C sed -E 's/2>\/dev\/null//g; s/2>&1//g' <<< "$line")" || exit 3
      [[ "$rest" == *[\<\>]* ]] && return 1
    fi
  done
  return 0
}
MASKED="$(mask_quoted_pipes "$UNSPLIT")"
# Only scripts/run-checks.sh appends to dirigible-flakes, and only scripts/land.sh removes its
# lines after it writes their flake rows, so a direct change cannot erase a flake row. A read is
# allowed.
if ! reads_only dirigible-flakes; then
  block "names the flakes file in a command that is not a read: cat, grep, head, tail, wc, ls, stat, or test, with no -i and no redirect into it (only scripts/run-checks.sh appends to it; scripts/land.sh writes a flake row for each line; read it with scripts/run-checks.sh --flakes)"
fi
# Only scripts/run-checks.sh appends to dirigible-check-partial, so a hand-written line cannot
# narrow a push check to a rerun of chosen tests. A read is allowed.
if ! reads_only dirigible-check-partial; then
  block "names the partial stamp file in a command that is not a read (only scripts/run-checks.sh appends to it after a check whose only red targets are tests; read it with cat or grep)"
fi
# Only scripts/run-checks.sh writes and removes the run marks that .githooks/pre-commit reads, so
# a direct write, move, or remove cannot clear a mark to commit during a check. A read is allowed.
if ! reads_only dirigible-check-running; then
  block "names the run marks of make check-changed in a command that is not a read (only scripts/run-checks.sh writes them; the pre-commit hook skips a stale mark; read them with ls or cat)"
fi
# Only scripts/with-lock.sh takes and removes the build lock, and only after its own take, so a
# hand-written mkdir and rmdir chain cannot remove the lock of another agent. A read is allowed.
if ! reads_only dirigible-build.lock; then
  block "names the build lock in a command that is not a read (run the build or test through scripts/with-lock.sh, which takes the lock and removes only a lock that it took; read the lock with ls or cat, joined only with cd or a plain assignment)"
fi
# Only scripts/with-lock.sh writes and removes the timing markers and the files of the lock-free
# calls, so a hand-written remove cannot let a lock-free call run during a timing. A read is allowed.
if ! reads_only dirigible-bench-marks; then
  block "names the timing markers of scripts/with-lock.sh in a command that is not a read (only with-lock.sh writes and removes them, and a marker of a dead pid goes at the next call; read them with ls or cat)"
fi
if ! reads_only dirigible-lock-free; then
  block "names the lock-free call files of scripts/with-lock.sh in a command that is not a read (only with-lock.sh writes and removes them, and a file of a dead pid goes at the next call; read them with ls or cat)"
fi
# A long holder keeps a new hooks pass from starting with its mark, so a hand-written remove lets a
# pass start before it.
if ! reads_only dirigible-long-waiting; then
  block "names the waiting marks of the long holders of scripts/with-lock.sh in a command that is not a read (only with-lock.sh writes and removes them, and a mark of a dead pid goes at the next call; read them with ls or cat)"
fi
# Only scripts/verify-copy.sh start takes the screen lock and stop removes it, so a hand-written
# remove cannot free the screen for a second verify copy. A read is allowed.
if ! reads_only dirigible-screen; then
  block "names the screen lock of the verify copy in a command that is not a read (only scripts/verify-copy.sh start takes it and stop removes it; read it with ls or cat)"
fi
# Only scripts/test-hooks.sh appends to the hooks pass stamp, after a pass of the whole list, so a
# Bash command cannot write it to skip the hook tests. A read is allowed. This rule covers only the
# Bash tool, not the Edit and Write tools. The per-file pass record makes a stamp when each test of a
# whole-list run has a line, so it has the same guard.
if ! reads_only dirigible-hooks-stamp; then
  block "names the hooks pass stamp in a command that is not a read (only scripts/test-hooks.sh appends to it after a pass; read it with cat or grep)"
fi
if ! reads_only dirigible-hooks-files; then
  block "names the hooks per-file pass record in a command that is not a read (only scripts/test-hooks.sh appends to it after a passed test; read it with cat or grep)"
fi
# run.md, plan.md, and analysis.md of a run change only with the Edit tool (AGENTS.md, Run ledger).
# run_file_write prints the name and exits 2 when a segment of $SINK_CUT (split on && || ; | & and a
# new line, outside quotes; an interpreter heredoc body stays with its segment) names one of them and
# holds a write form. A segment names the file when (^|[/"'[:space:]=])<name>([^A-Za-z0-9_.-]|$)
# matches, or when it uses a variable whose assignment in the command holds the name. Write forms,
# read with each quoted string that holds a space blanked (a printf row is data): sed or perl with
# -i, -i<suffix>, or --in-place; a > or >> redirect into the name or into such a variable; tee; rm;
# truncate; dd of=<name>; mv or cp without -n onto the name; python with -c, -, or a heredoc; node,
# perl, or ruby with -e, --eval, -, or a heredoc. The command word of sed, perl, tee, rm, truncate, dd,
# mv, and cp counts only at the start of a segment, after a prefix word (time, env, sudo, command,
# exec, nohup, nice, xargs, builtin) with its options (sudo -u root, nice -n 5, xargs -I{}), an
# assignment, do, then, and the like, so rg -n tee run.md reads. A list of write forms, not of
# reads: the names occur in many data texts (rows, briefs, rg patterns). Out of scope: a script file
# that holds the name (python3 fix.py), a write inside $(...), a backtick, sh -c, bash -c, find -exec, mv of a
# guarded file to another name, git checkout or restore, awk -i inplace, ed, sponge, and a variable
# of an earlier Bash call. python3 runs only when the text holds a name.
run_file_write() {
  [[ "$SINK_CUT" =~ (run|plan|analysis)\.md ]] || return 0
  printf '%s' "$SINK_CUT" | python3 -I -c '
import re, sys
text = sys.stdin.read().replace("\\\n", " ")
name_rx = re.compile(r"(^|[/\"\x27\s=])(run|plan|analysis)\.md([^A-Za-z0-9_.-]|$)")
marker_rx = re.compile(r"<<-?\s*[\x27\"\\]?(\w+)[\x27\"]?")
interp_rx = re.compile(r"(^|[\s;&|(])(python3?(?:\.\d+)?|node|perl|ruby)(\s|$)")
prefix = r"(?:time|env|sudo|command|exec|nohup|nice|xargs|builtin)(?:\s+(?:-[uCDEgIhLnPSstTUad]\s+\S+|-\S+))*\s"
word = r"(^(?:[\s({]|(?:do|then|else|if|while|!|\{)\s|" + prefix + r"|[A-Za-z_]\w*=\S*\s)*)"
def split_ops(line):
    parts, cur, q, i = [], "", "", 0
    while i < len(line):
        c = line[i]
        if q:
            cur += c
            if c == q:
                q = ""
            elif c == "\\" and q == "\"" and i + 1 < len(line):
                cur += line[i + 1]
                i += 1
        elif c in "\x27\"":
            q = c
            cur += c
        elif c == "\\" and i + 1 < len(line):
            cur += c + line[i + 1]
            i += 1
        elif c in ";|&":
            if c == "&" and (line[i + 1:i + 2] == ">" or line[i - 1:i] in (">", "<")):
                cur += c
            else:
                parts.append(cur)
                cur = ""
                if line[i + 1:i + 2] == c and c != ";":
                    i += 1
        else:
            cur += c
        i += 1
    parts.append(cur)
    return parts
def segments(text):
    lines, segs, i = text.split("\n"), [], 0
    while i < len(lines):
        line, body = lines[i], ""
        i += 1
        m = marker_rx.search(line)
        if m:
            j = i
            while j < len(lines) and lines[j].strip() != m.group(1):
                j += 1
            if j < len(lines):
                body = "\n".join(lines[i:j])
                i = j + 1
        parts = split_ops(line)
        owner = next((k for k, p in enumerate(parts) if "<<" in p), len(parts) - 1)
        segs += [(p, body if k == owner else "") for k, p in enumerate(parts) if p.strip()]
    return segs
def blank(m):
    return " \"\" " if re.search(r"\s", m.group(0)[1:-1]) else m.group(0)
gvars = {}
for m in re.finditer(r"\b([A-Za-z_]\w*)=(\"[^\"]*\"|\x27[^\x27]*\x27|[^\s;&|]*)", text):
    n = name_rx.search("=" + m.group(2).strip("\"\x27") + " ")
    if n:
        gvars[m.group(1)] = n.group(2) + ".md"
var_rx = r"\$\{?(%s)\b" % "|".join(gvars) if gvars else None
def named(s):
    m = name_rx.search(s)
    if m:
        return m.group(2) + ".md"
    m = var_rx and re.search(var_rx, s)
    return m and gvars[m.group(1)]
def writes(seg):
    if re.search(word + r"(sed|perl)\s", seg) and re.search(r"\s(-[A-Za-z]*i\S*|--in-place\S*)(\s|$)", seg):
        return True
    redir = r"(?<![<>&0-9])>>?\|?\s*[\"\x27]?(?:[^\s;|&<>]*/)?(run|plan|analysis)\.md(?![A-Za-z0-9_.-])"
    if re.search(redir, seg) or (var_rx and re.search(r"(?<![<>&0-9])>>?\|?\s*[\"\x27]?" + var_rx, seg)):
        return True
    if re.search(word + r"(tee|rm|truncate)\s", seg):
        return True
    m = re.search(r"\bof=\S*", seg)
    if re.search(word + r"dd\s", seg) and m and (name_rx.search(m.group(0) + " ") or (var_rx and re.search(var_rx, m.group(0)))):
        return True
    m = re.search(word + r"(mv|cp)\s+([^\n]*)", seg)
    if m:
        words = m.group(3).split()
        args = [w for w in words if not w.startswith("-")]
        keep = any(re.fullmatch(r"-[A-Za-z]*n[A-Za-z]*", w) for w in words if w.startswith("-"))
        if args and not keep and (name_rx.search(" " + args[-1] + " ") or (var_rx and re.search(var_rx, args[-1]))):
            return True
    m = interp_rx.search(seg)
    if m:
        flag = r"\s-[A-Za-z]*c(\s|$)" if m.group(2).startswith("python") else r"\s(-[A-Za-z]*e|--eval)(\s|$)"
        return bool(re.search(flag, seg) or re.search(r"\s-(\s|$)", seg) or "<<" in seg)
    return False
for head, body in segments(text):
    name = named(head + "\n" + body)
    if name and writes(re.sub(r"\"[^\"]*\"|\x27[^\x27]*\x27", blank, head)):
        print(name)
        sys.exit(2)
'
}
run_file="$(run_file_write)"
case $? in
  0) ;;
  2) block "names $run_file in a command that can write it (sed -i, a redirect, tee, rm, truncate, dd, mv, cp, or an interpreter)" "Read it with rg, cat, or the Read tool, and change it with the Edit tool (AGENTS.md, Run ledger)." ;;
  *) block "cannot be checked for a write of run.md, plan.md, or analysis.md (python3 failed)" ;;
esac
# Only with-lock.sh, bench.sh, bench-pairs.sh, and sanitize.sh set the lock reuse values: a value
# set by hand runs a build beside the holder of the lock.
if [[ "$chained_data" == *DIRIGIBLE_BUILD_LOCK=* || "$chained_data" == *DIRIGIBLE_LOCKED_SCRIPT=* ]]; then
  block "sets a lock reuse value by hand (DIRIGIBLE_BUILD_LOCK or DIRIGIBLE_LOCKED_SCRIPT); run the command through scripts/with-lock.sh and wait for the lock"
fi

# A repo hook test runs in its lock-free form, scripts/with-lock.sh make test-hooks HOOK_TESTS='<names>'
# (header of scripts/with-lock.sh). That call takes no lock and also runs a test that the Makefile list
# does not hold. A bare run adds load to a push check (DLV-157/flake), also in the run-only mode of
# with-lock.sh, which takes no lock. A with-lock.sh call that takes the lock holds a slot of the 2-tree
# cap for 200 s or more (DLV-206/cost). Each segment of the chain (split on ; & | ( and a backtick) is
# read from its start, after the prefix words (NAME=value, time, env, probe.sh <folder>, with-lock.sh,
# and the like). It blocks a shell word (sh, bash, zsh, with a path) with flags other than -n and then
# a .test.sh path, a bare .test.sh path, and scripts/test-hooks.sh (any path), also after with-lock.sh.
# It blocks make test-hooks (with or without HOOK_TESTS) unless with-lock.sh is in the prefix and
# scripts/lock-words.sh, which with-lock.sh also sources, classes the call as free (lock_make_words, or
# hooks_pass for the hooks pass). The check runs those functions in a subshell on the words after the
# with-lock.sh word, with the BASE, MAKEFLAGS, and DIRIGIBLE_HOOKS_ALL words before it as their
# environment, and evals no command text. bash -n, make -n outside a with-lock.sh call, and a .test.sh
# path under .scratchpads/ pass. A segment of only NAME=value words, with an optional export, declare,
# typeset, local, or readonly word (and -<letters> flags), runs no command, so it passes; a later
# segment that runs $NAME (after an optional shell word) of a name set to a .test.sh path or to
# test-hooks.sh, or set to $NAME, "$NAME", or ${NAME} of such a name, blocks, across ;, &&, ||, and a new
# line. An export (or declare -x, typeset -x, local -x) of BASE, MAKEFLAGS, or DIRIGIBLE_HOOKS_ALL joins the
# environment of each later with-lock.sh segment; a plain BASE=x segment does not reach the child.
# Misses: a path that the command does not assign in one of those words (a for list, read, a command
# substitution), bash -c, a wrapper word that the prefix does not hold (nice, nohup, caffeinate), a
# quoted prefix value with a space (MAKEFLAGS="-s BASE=x"), which hides BASE from the hook, export
# BASE with no value, and a command in another worktree (the hook reads the lock-words.sh of the
# session checkout).
# The segments are read from the text with each separator inside a quoted string, and each data
# heredoc body, masked, so quoted data that names a test file after ( or ; is not a command. A
# heredoc body is data when no word before the marker is a shell or an interpreter (sh, bash, python3,
# node, ssh, make, source, and the like) and only a > file follows the marker; an unquoted body with
# $( or a backtick stays code. The text of a $(...) or a backtick pair inside double quotes stays code.
# The body of a bare python3, python3 -, node, perl, or ruby is data too when it matches no
# process_call_re (it can not run a command); with one, it stays code.
# A # at the start of a word, outside quotes, starts a comment that ends at the next new line: the mask
# blanks it, so a quote mark in a comment opens no string and hides no command on a later line.
# By then chain_text has made each run of tabs one space, so the end line of a <<- heredoc may have
# leading spaces.
# With the argument keep, the separators inside a quoted string stay, and each other character has the
# position that it has in the masked text.
mask_quoted_data() {
  python3 -I -c '
import re
import sys

text = sys.stdin.read()
n = len(text)
out = []
SQ = chr(39)
PROCESS = re.compile(sys.argv[1])
FREE = re.compile(r"[;&|()`\n]" if len(sys.argv) < 3 else r"(?!)")
INTERP = re.compile(r"(?:python3?|node|perl|ruby)")
CODE = re.compile(r"(?:(?:ba|z|da|k)?sh|python[0-9.]*|node|perl|ruby|php|osascript|eval|source|ssh|make|\.)")
TAIL = re.compile(r"\s*(>>?\s*[^\s;&|<>()`]+)?\s*")
HERE = re.compile(r"<<(-?)[ \t]*(\\?[A-Za-z0-9_.-]+|" + SQ + r"[A-Za-z0-9_.-]+" + SQ + r"|\"[A-Za-z0-9_.-]+\")")


def neutral(chunk):
    return FREE.sub(" ", chunk)


def single(i):
    j = text.find(SQ, i + 1)
    if j < 0:
        out.append(text[i:])
        return n
    out.append(SQ + neutral(text[i + 1 : j]) + SQ)
    return j + 1


def ansi(i):
    j = i + 2
    while j < n and text[j] != SQ:
        j += 2 if text[j] == "\\" else 1
    if j >= n:
        out.append(text[i:])
        return n
    out.append("$" + SQ + neutral(text[i + 2 : j]) + SQ)
    return j + 1


def double(start):
    mark = len(out)
    out.append("\"")
    i = start + 1
    while i < n:
        c = text[i]
        if c == "\\" and i + 1 < n:
            out.append(neutral(text[i : i + 2]))
            i += 2
        elif c == "\"":
            out.append(c)
            return i + 1
        elif text.startswith("$(", i):
            out.append("$(")
            i = scan(i + 2, ")")
            if i < n:
                out.append(")")
            i += 1
        elif c == "`":
            out.append(c)
            i = scan(i + 1, "`")
            if i < n:
                out.append(c)
            i += 1
        else:
            out.append(neutral(c))
            i += 1
    del out[mark:]
    out.append(text[start:])
    return n


def bodies(i, pending):
    for marker, dash, quoted, data, interp in pending:
        pos = i
        while True:
            end = text.find("\n", pos)
            end = n if end < 0 else end
            line = text[pos:end]
            if (line.lstrip(" ") if dash else line) == marker:
                break
            if end >= n:
                return i
            pos = end + 1
        after = min(end + 1, n)
        body = text[i:pos]
        if not (data and (quoted or ("$(" not in body and "`" not in body)) and not (interp and PROCESS.search(body))):
            out.append(text[i:after])
        i = after
    return i


def word_start(i):
    if i == 0:
        return True
    if text[i - 1] not in " \t\n;&|()<>`":
        return False
    k = i - 1
    while k > 0 and text[k - 1] == "\\":
        k -= 1
    return (i - 1 - k) % 2 == 0


def scan(i, end):
    depth = 0
    seg = ""
    pending = []
    while i < n:
        c = text[i]
        if c == "\\" and i + 1 < n:
            out.append(text[i : i + 2])
            seg += "x"
            i += 2
        elif c == SQ:
            i = single(i)
            seg += "x"
        elif c == "\"":
            i = double(i)
            seg += "x"
        elif text.startswith("$" + SQ, i):
            i = ansi(i)
            seg += "x"
        elif text.startswith("$(", i):
            out.append("$(")
            i = scan(i + 2, ")")
            if i < n:
                out.append(")")
            i += 1
            seg = ""
        elif text.startswith("<<", i) and not text.startswith("<<<", i) and HERE.match(text, i):
            m = HERE.match(text, i)
            raw = m.group(2)
            line_end = text.find("\n", m.end())
            rest = text[m.end() : n if line_end < 0 else line_end]
            words = seg.split()
            interp = bool(words) and bool(INTERP.fullmatch(words[0])) and (words[1:] in ([], ["-"]) or (words[0].startswith("python") and words[1:] in (["-I"], ["-I", "-"])))
            code = not interp and any(CODE.fullmatch(w.rsplit("/", 1)[-1]) for w in words)
            data = not code and bool(TAIL.fullmatch(rest))
            pending.append((raw.lstrip("\\").strip(SQ + "\""), bool(m.group(1)), raw[0] in "\\" + SQ + "\"", data, interp))
            out.append(m.group(0))
            seg += m.group(0)
            i = m.end()
        elif c == "#" and word_start(i):
            j = text.find("\n", i)
            j = n if j < 0 else j
            out.append("#" + " " * (j - i - 1))
            i = j
        elif c == "\n":
            out.append(c)
            seg = ""
            i += 1
            if pending:
                i = bodies(i, pending)
                pending = []
        elif c == end and depth == 0:
            return i
        elif c in ";&|()`":
            if end == ")" and c == "(":
                depth += 1
            elif end == ")" and c == ")":
                depth -= 1
            out.append(c)
            seg = ""
            i += 1
        else:
            out.append(c)
            seg += c
            i += 1
    return n


scan(0, None)
sys.stdout.write("".join(out))
' "$process_call_re" "$@" || block "cannot be checked for a hook test run (python3 failed)"
}

# A decisions.tsv row after a commit or a build must come after its status is read. After `;`, a
# new line, a pipe (no pipefail), or a background `&`, the row is written before that. && and ||
# pass the status, and a redirect (2>&1, &>, >&) is not a background job.
# [[:space:]] and not $: in [[ =~ ]], $ is the end of the text, not the end of a line.
# The rule matches git commit, make, or swift only at a command start: the text start, or after
# `;`, `|`, `&`, `(`, or a new line, then the prefix words `{`, `!`, if, then, do, else, while,
# NAME=value, time, env, bash, with-lock.sh, detach.sh <log>, and probe.sh <folder>, in any order.
# So the word make in row text is data. log-decision.sh also counts only at a command start, after
# the same prefix words, so a read of the script (cat, sed -n, head) after a commit or a build
# passes. A match is read again on the text of mask_quoted_data, where a separator inside a quoted
# string is blank: a printf row that quotes (make check-changed ...) passes. A command after another
# wrapper word (nice, nohup, caffeinate, xcrun) or after a quote character is not blocked.
start="(^|[;|&(]|"$'\n'") ?(\{ |! |if |then |do |else |while |[A-Za-z_][A-Za-z0-9_]*=$word |time |env |bash |[^[:space:]]*with-lock\.sh |[^[:space:]]*detach\.sh $word |[^[:space:]]*probe\.sh $word )*"
log_row_re="$start(git commit|make|swift)([[:space:]].*)?$start[^[:space:]]*log-decision\.sh"
for chain in "${chains[@]}"; do
  [[ "$chain" =~ $log_row_re ]] || continue
  log_masked="$(mask_quoted_data <<< "$chain")" || exit 2
  if [[ "$log_masked" =~ $log_row_re ]]; then
    # start holds five groups. Group 7 is optional, so the start before log-decision.sh can take a
    # new line right after make. Group 8 is that separator: it stays in the test below.
    middle="${BASH_REMATCH[7]}${BASH_REMATCH[8]}"
    middle="$(LC_ALL=C sed 's/||//g' <<< "$middle" && echo x)" || exit 3
    drop_safe_joins "${middle%$'\n'x}"
    if [[ "$stripped" =~ [\;\|\&]|$'\n' ]]; then
      block "logs a decisions.tsv row after git commit, make, or swift joined by ;, a new line, a pipe, or & (the row can come before the status). Run log-decision.sh in its own command after you read the status"
    fi
  fi
done

# A scripts/detach.sh launch exits 0 at once, so no join after it waits for the job: a log-decision.sh
# row or a git commit after the launch comes before the status of the job with each join, && and ||
# too. The match is read again on the text of mask_quoted_data, so a row or a commit in the quoted
# command of the job passes.
detach_launch="$start[^[:space:]]*detach\.sh[[:space:]]"
detach_row_re="$detach_launch.*$start[^[:space:]]*log-decision\.sh"
detach_commit_re="$detach_launch.*${start}git commit"
for chain in "${chains[@]}"; do
  [[ "$chain" == *detach.sh* ]] || continue
  if [[ "$chain" =~ $detach_row_re || "$chain" =~ $detach_commit_re ]]; then
    detach_masked="$(mask_quoted_data <<< "$chain")" || exit 2
    if [[ "$detach_masked" =~ $detach_row_re ]]; then
      block "logs a decisions.tsv row after a scripts/detach.sh launch (the launch exits 0 at once, so the row comes before the status of the job)" "Run log-decision.sh in its own command after the wait line of the launch prints the exit status."
    fi
    if [[ "$detach_masked" =~ $detach_commit_re ]]; then
      block "runs git commit after a scripts/detach.sh launch (the launch exits 0 at once, so the commit comes before the status of the job)" "Run git commit in its own command after the wait line of the launch prints exit 0."
    fi
  fi
done

# A background lock job with a Bash timeout under 7200000 blocks: the Bash tool stops a background
# call at 30 min by default and the result of a land, a push check, or a mutation pass is lost. The
# message sends the lead to scripts/detach.sh <log> <command> (AGENTS.md, Commands), which runs the
# job outside the Bash call. bg_pre has no detach.sh word: a background start of detach.sh waits for
# nothing. A string test for a lock word opens the rule, so a Bash call with no lock word makes no read
# of the two keys. Each segment of the chain (the masked text of the hook test rule below) is read from
# its start, after the prefix words (bg_pre, nohup and nice [-n N] included). A lock job has a
# with-lock.sh word in the prefix (also a lock-free call: it can wait for a long holder); or land.sh,
# mutation-pass.sh, swift-test.sh, test-shards.sh, bench.sh, bench-pairs.sh, sanitize.sh, loop.sh,
# test-stress.sh, make, or swift as the first word; or a shell word (sh, bash, zsh) with a file or a quoted command.
# make with one target that takes no lock (check-docs, check-fast, lint, format: AGENTS.md, Commands)
# and no other word but a redirection is no lock job. Misses: a
# wrapper word that the prefix does not hold (caffeinate) and a path in a variable.
# One background call runs one lock job: a second job of the call can wait for the lock behind other
# work until the 2 h limit of the call stops it. So a call with the flag true and two or more lock jobs
# blocks at any timeout. The count is the number of times the call takes the lock. A segment with a
# lock job counts 1, and a with-lock.sh prefix is one job whatever it runs, a shell -c body too. A
# segment counts 0 when it takes no lock: bench-pairs.sh --compare with no with-lock.sh prefix, and a
# with-lock.sh call that runs lock-free (WITH_LOCK_RUN_ONLY=1 before it, or make test-hooks with words
# that lock_make_words of scripts/lock-words.sh takes). With no with-lock.sh prefix, a shell word,
# flags with c, and a quoted body count the jobs of the body in place of the 1, one level deep. The
# body is read from the text with its separators (mask_quoted_data keep), with one level of \ quoting
# removed, and a single-quoted body joins its '\'' parts. Misses: a script file that runs two lock
# jobs, a loop body (one job in the text, one job each pass), and a quoted "scripts/with-lock.sh" word.
bg_gate='\.sh([^[:alnum:]]|$)|(^|[^[:alnum:]_.-])((ba|z|da)?sh|make|swift)([^[:alnum:]_.-]|$)'
bg_pre="(\{ |! |if |then |do |else |while |export |[A-Za-z_][A-Za-z0-9_]*=$word |time |env |nohup |nice( +-n +-?[0-9]+| +-[0-9]+)? |[^[:space:]]*probe\.sh $word |[^[:space:]]*with-lock\.sh )*"
bg_shell="^([^[:space:]]*/)?(ba|z|da)?sh(([[:space:]]+-[A-Za-z]+)*)[[:space:]]+[^-<[:space:]]"
bg_shell_c="^([^[:space:]]*/)?(ba|z|da)?sh([[:space:]]+-[A-Za-z]+)*[[:space:]]+-[A-Za-z]*c[A-Za-z]*[[:space:]]+[\"']"
# background holds tool_input.run_in_background, read only when the text matches bg_gate (hook
# latency, item 1222). The release wait reads this value too.
background=""
bg_free_make="^([^[:space:]]*/)?make[[:space:]]+(check-docs|check-fast|lint|format)(([[:space:]]+[0-9]*|[[:space:]]*)>>?[[:space:]]*[^[:space:]>)}\"]*)*[[:space:])}\"]*$"
# bg_lock_job <segment> <prefix re>: sets lock_job to 1 when the segment runs a lock job, else to "",
# and bg_prefix, bg_rest, and bg_words to the prefix words, the text after them, and its words.
bg_lock_job() {
  [[ "$1" =~ ^[[:space:]]?($2)(.*)$ ]]
  bg_prefix="${BASH_REMATCH[1]}" bg_rest="${BASH_REMATCH[${#BASH_REMATCH[@]}-1]}" bg_words=()
  read -ra bg_words <<< "$bg_rest"
  lock_job=""
  [[ "$bg_prefix" == *with-lock.sh* ]] && lock_job=1
  case "${bg_words[0]:+${bg_words[0]##*/}}" in
    land.sh|mutation-pass.sh|swift-test.sh|test-shards.sh|bench.sh|bench-pairs.sh|sanitize.sh|loop.sh|test-stress.sh|swift) lock_job=1 ;;
    make) [[ "$bg_rest" =~ $bg_free_make ]] || lock_job=1 ;;
  esac
  [[ "$bg_rest" =~ $bg_shell ]] && lock_job=1
}
quote_re="^([^'\"]*)('[^']*'|\"[^\"]*\")(.*)\$"
# unmask_lock_quotes <text>: sets lock_text to the text with each quoted string as with-lock.sh gets it:
# an empty value after = stays empty, a string with a space or a $ becomes one non-empty word (Q), and
# any other string becomes its text ('make' gives make).
unmask_lock_quotes() {
  local text="$1" head quoted inner
  lock_text=""
  while [[ "$text" =~ $quote_re ]]; do
    head="${BASH_REMATCH[1]}" quoted="${BASH_REMATCH[2]}" text="${BASH_REMATCH[3]}"
    inner="${quoted:1:${#quoted}-2}"
    if [[ -z "$inner" && "$head" != *= ]] || [[ "$inner" =~ [[:space:]\$] ]]; then inner=Q; fi
    lock_text+="$head$inner"
  done
  lock_text+="$text"
}
# bg_free: succeeds when the segment of bg_lock_job runs with-lock.sh lock-free (the header).
bg_free() {
  [[ "$bg_prefix" == *with-lock.sh* ]] || return 1
  [[ "$bg_prefix" =~ (^|[[:space:]])WITH_LOCK_RUN_ONLY=1[[:space:]].*with-lock\.sh ]] && return 0
  [[ "${bg_words[0]##*/}" == make && -f "$(dirname "$0")/../../scripts/lock-words.sh" ]] || return 1
  unmask_lock_quotes "$bg_prefix$bg_rest"
  lock_text="${lock_text%%[<>)\}]*}"
  [[ "$lock_text" =~ ^(.*[[:space:]])[0-9]+$ ]] && lock_text="${BASH_REMATCH[1]}"
  local w words=() env=() args=() seen=""
  read -ra words <<< "$lock_text"
  for w in "${words[@]}"; do
    if [[ -n "$seen" ]]; then args+=("$w")
    elif [[ "${w##*/}" == with-lock.sh ]]; then seen=1
    elif [[ "$w" =~ ^(BASE|MAKEFLAGS|DIRIGIBLE_HOOKS_ALL)= ]]; then env+=("$w")
    fi
  done
  (
    unset BASE MAKEFLAGS DIRIGIBLE_HOOKS_ALL
    for w in ${env[@]+"${env[@]}"}; do export "$w"; done
    . "$(dirname "$0")/../../scripts/lock-words.sh"
    lock_make_words ${args[@]+"${args[@]}"} && [[ "$lock_goal" == test-hooks ]]
  )
}
# bg_body <text>: the text starts at the quote mark of a shell -c body. Sets body to the quoted string
# with one level of \ quoting removed, and body_len to the length of the string with its quote marks.
# In double quotes, a quote mark inside $( ) does not end the string.
bg_body() {
  local text="$1" i=1 depth=0 c next part stop='[\\"$)]*'
  body=""
  if [[ "${text:0:1}" == "'" ]]; then
    while :; do
      part="${text:i}"
      part="${part%%\'*}"
      body+="$part"
      i=$((i + ${#part} + 1))
      [[ "${text:i:3}" == "\\''" ]] || break
      body+="'"
      i=$((i + 3))
    done
    body_len=$i
    return
  fi
  while ((i < ${#text})); do
    part="${text:i}"
    part="${part%%$stop}"
    if [[ -n "$part" ]]; then
      body+="$part"
      i=$((i + ${#part}))
      continue
    fi
    c="${text:i:1}" next="${text:i+1:1}"
    if [[ "$c" == '\' ]]; then
      case "$next" in '$' | '`' | '"' | '\') body+="$next" ;; $'\n') ;; *) body+="$c$next" ;; esac
      i=$((i + 2))
      continue
    fi
    ((depth > 0)) || [[ "$c" != '"' ]] || break
    if [[ "$c$next" == '$(' ]]; then
      depth=$((depth + 1))
    elif [[ "$c" == ')' ]] && ((depth > 0)); then
      depth=$((depth - 1))
    fi
    body+="$c"
    i=$((i + 1))
  done
  body_len=$((i + 1))
}
# bg_count <segments> <kept text>: sets bg_jobs to the lock-job count of the segments (masked text, one
# segment a line). The kept text is the keep mask of the same text; with "", a shell -c body counts 1.
# A segment that starts inside a counted body is part of that body.
bg_count() {
  local seg start off=0 skip=0 jobs=0 quote split
  while IFS= read -r seg; do
    start=$off off=$((off + ${#seg} + 1))
    ((start >= skip)) || continue
    bg_lock_job "$seg" "$bg_pre"
    if [[ -n "$2" && "$bg_rest" =~ $bg_shell_c ]]; then
      quote=$((start + ${#seg} - ${#bg_rest} + ${#BASH_REMATCH[0]} - 1))
      bg_body "${2:quote}"
      skip=$((quote + body_len))
      if [[ "$bg_prefix" != *with-lock.sh* ]]; then
        split="$(mask_quoted_data <<< "$body")" || exit 2
        split="$(split_segments "$split")" || exit 3
        bg_count "$split" ""
        jobs=$((jobs + bg_jobs))
        continue
      fi
    fi
    [[ -n "$lock_job" ]] || continue
    [[ "${bg_words[0]:-}" == *bench-pairs.sh && "${bg_words[1]:-}" == --compare && "$bg_prefix" != *with-lock.sh* ]] && continue
    bg_free && continue
    jobs=$((jobs + 1))
  done <<< "$1"
  bg_jobs=$jobs
}
if [[ "$chained" =~ $bg_gate ]]; then
  background="$(plutil -extract tool_input.run_in_background raw -o - "$input" 2>/dev/null)" || background=""
  limit="$(plutil -extract tool_input.timeout raw -o - "$input" 2>/dev/null)" || limit=""
  [[ "$limit" =~ ^[0-9]+$ ]] || limit=0
  if [[ "$background" == true ]]; then
    bg_masked="$(mask_quoted_data <<< "$chained")" || exit 2
    bg_segments="$(split_segments "$bg_masked")" || exit 3
    if ((10#$limit < 7200000)); then
      while IFS= read -r segment; do
        bg_lock_job "$segment" "$bg_pre"
        if [[ -n "$lock_job" ]]; then
          block "runs a lock job in the background with a Bash timeout under 2 h" "A background Bash call stops at 30 min by default. The lead: run it as scripts/detach.sh <log> <command> in the foreground (AGENTS.md, Commands). A subagent: run the step in the foreground for 10 min or less, or return to the lead."
        fi
      done <<< "$bg_segments"
    fi
    bg_kept=""
    if [[ "$bg_masked" =~ (^|[^[:alnum:]_.-])(ba|z|da)?sh([[:space:]]+-[A-Za-z]+)*[[:space:]]+-[A-Za-z]*c ]]; then
      bg_kept="$(mask_quoted_data keep <<< "$chained")" || exit 2
    fi
    bg_count "$bg_segments" "$bg_kept"
    if ((bg_jobs > 1)); then
      block "runs $bg_jobs lock jobs in one background Bash call" "A second job can wait for the lock behind other work until the 2 h limit of the call stops it. Start one background call per lock job, and start the next job after the first one ends (see 'One background call runs one lock job' in .claude/hooks/git-guardrails.sh)."
    fi
  fi
fi

test_path="[\"']?([^[:space:]\"']*)\.test\.sh[\"']?([[:space:])}<>]|\$)"
hooks_path="[\"']?([^[:space:]\"']*/)?test-hooks\.sh[\"']?([[:space:])}<>]|\$)"
make_hooks="^([^[:space:]]*/)?make(([[:space:]]+[^[:space:]]+)*)[[:space:]]+test-hooks([[:space:])}<>]|\$)"
test_pre="(\{ |! |if |then |do |else |while |[A-Za-z_][A-Za-z0-9_]*=$word |time |env |[^[:space:]]*probe\.sh $word |[^[:space:]]*detach\.sh $word |[^[:space:]]*with-lock\.sh (--bench-mark )?)*"
lock_way="The one form is scripts/with-lock.sh make test-hooks HOOK_TESTS='<names>', which takes no lock but waits while a long holder holds it (the header of scripts/with-lock.sh)."
if [[ "$chained" == *.test.sh* || "$chained" == *test-hooks* ]]; then
  test_segments="$(mask_quoted_data <<< "$chained")" || exit 2
  test_segments="$(split_segments "$test_segments")" || exit 3
  assign_kw="((export|declare|typeset|local|readonly)([[:space:]]+-[A-Za-z]+)*[[:space:]]+)?"
  assign_seg="^[[:space:]]*(\{ |! |if |then |do |else |while )*${assign_kw}([A-Za-z_][A-Za-z0-9_]*=($word)?[[:space:]]*)+\$"
  assign_word="(^|[[:space:]])(export|declare|typeset|local|readonly)(([[:space:]]+-[A-Za-z]+)*)[[:space:]]"
  copy_re='^\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?$'
  assigned="" lock_exports=()
  while IFS= read -r segment; do
    if [[ "$segment" =~ $assign_seg ]]; then
      akind="" aflags="" aexp=""
      if [[ "$segment" =~ $assign_word ]]; then akind="${BASH_REMATCH[2]}" aflags="${BASH_REMATCH[3]}"; fi
      case "$akind" in
        export) [[ "$aflags" =~ -[A-Za-z]*n ]] || aexp=1 ;;
        declare | typeset | local) [[ "$aflags" =~ -[A-Za-z]*x ]] && aexp=1 ;;
      esac
      rem="$segment"
      while [[ "$rem" =~ ([A-Za-z_][A-Za-z0-9_]*)=($word)?(.*)$ ]]; do
        aname="${BASH_REMATCH[1]}" aval="${BASH_REMATCH[2]}" rem="${BASH_REMATCH[${#BASH_REMATCH[@]}-1]}"
        acopy="${aval#\"}"
        acopy="${acopy%\"}"
        if [[ -n "$aexp" && "$aname" =~ ^(BASE|MAKEFLAGS|DIRIGIBLE_HOOKS_ALL)$ ]]; then
          unmask_lock_quotes "$aname=$aval"
          lock_exports+=("$lock_text")
        fi
        if [[ "$aval" =~ ^$test_path && "${BASH_REMATCH[1]}" != *.scratchpads/* ]]; then assigned+=" $aname:t"
        elif [[ "$aval" =~ ^$hooks_path ]]; then assigned+=" $aname:h"
        elif [[ "$acopy" =~ $copy_re ]]; then
          asrc="${BASH_REMATCH[1]}"
          for aent in $assigned; do
            [[ "${aent%:*}" == "$asrc" ]] && assigned+=" $aname:${aent##*:}"
          done
        fi
      done
      continue
    fi
    [[ "$segment" =~ ^[[:space:]]?($test_pre)(.*)$ ]] || continue
    prefix="${BASH_REMATCH[1]}" rest="${BASH_REMATCH[${#BASH_REMATCH[@]}-1]}"
    in_lock=""
    [[ "$prefix" == *with-lock.sh* ]] && in_lock=1
    if [[ "$rest" =~ ^([^[:space:]]*/)?(ba|z|da)?sh(([[:space:]]+-[A-Za-z]+)*)[[:space:]]+(.*)$ ]]; then
      [[ "${BASH_REMATCH[3]}" == *n* ]] && continue
      rest="${BASH_REMATCH[${#BASH_REMATCH[@]}-1]}"
    fi
    if [[ "$rest" =~ ^$test_path && "${BASH_REMATCH[1]}" != *.scratchpads/* ]]; then
      block "runs a repo hook test outside the key tree of scripts/test-hooks.sh" "$lock_way"
    fi
    if [[ "$rest" =~ ^$hooks_path ]]; then
      block "runs scripts/test-hooks.sh outside its lock-free form" "$lock_way"
    fi
    for aent in $assigned; do
      aname="${aent%:*}"
      use_re="^[\"']?[\$]([{]${aname}[}]|${aname})[\"']?([[:space:])}<>]|\$)"
      [[ "$rest" =~ $use_re ]] || continue
      [[ "$aent" == *:t ]] && block "runs a repo hook test outside the key tree of scripts/test-hooks.sh (through a variable)" "$lock_way"
      block "runs scripts/test-hooks.sh outside its lock-free form (through a variable)" "$lock_way"
    done
    if [[ -z "$in_lock" && "$rest" =~ $make_hooks ]]; then
      words=" ${BASH_REMATCH[2]} "
      [[ "$words" == *" -n "* || "$words" == *" --dry-run "* ]] && continue
      block "runs scripts/test-hooks.sh outside its lock-free form (make test-hooks)" "$lock_way"
    fi
    if [[ -n "$in_lock" && "$rest" =~ $make_hooks ]]; then
      lock_words_file="$(dirname "$0")/../../scripts/lock-words.sh"
      [[ -f "$lock_words_file" ]] ||
        block "cannot check a with-lock.sh make test-hooks call: scripts/lock-words.sh, the lock-free make words that scripts/with-lock.sh also reads, is missing" "$lock_way"
      unmask_lock_quotes "$segment"
      lock_text="${lock_text%%[<>)\}]*}"
      [[ "$lock_text" =~ ^(.*[[:space:]])[0-9]+$ ]] && lock_text="${BASH_REMATCH[1]}"
      read -ra lock_all <<< "$lock_text"
      lock_env=(${lock_exports[@]+"${lock_exports[@]}"}) lock_args=() lock_seen=""
      for lock_arg in "${lock_all[@]}"; do
        if [[ -n "$lock_seen" ]]; then [[ "$lock_arg" == --bench-mark && ${#lock_args[@]} -eq 0 ]] || lock_args+=("$lock_arg")
        elif [[ "${lock_arg##*/}" == with-lock.sh ]]; then lock_seen=1
        elif [[ "$lock_arg" =~ ^(BASE|MAKEFLAGS|DIRIGIBLE_HOOKS_ALL)= ]]; then lock_env+=("$lock_arg")
        fi
      done
      if [[ -z "$lock_seen" ]] || ! (
        unset BASE MAKEFLAGS DIRIGIBLE_HOOKS_ALL
        for lock_arg in ${lock_env[@]+"${lock_env[@]}"}; do export "$lock_arg"; done
        . "$lock_words_file"
        { lock_make_words "${lock_args[@]}" && [[ "$lock_goal" == test-hooks ]]; } || hooks_pass "${lock_args[@]}"
      ); then
        block "runs scripts/test-hooks.sh outside its lock-free form (make test-hooks with a word that takes the lock)" "$lock_way"
      fi
    fi
  done <<< "$test_segments"
fi

# A command that builds or tests runs as scripts/with-lock.sh <command> (AGENTS.md, Commands), so
# two work trees do not build at once. The rule reads each command of the chain from its start, on
# the masked text (quoted data and data heredocs are blank), after the prefix words (NAME=value,
# time, env, command, the shell keywords). A command with a with-lock.sh word in the prefix passes.
# It blocks swift build and swift test, make with a target that takes the lock (lock_targets of
# scripts/lock-words.sh) or with no target (the default goal is setup; make -n, --dry-run, --version,
# and --help pass), and scripts/probe.sh. The scripts that take the lock
# themselves, swift run (AGENTS.md tells agents to run swift run dirigible --help), swift format,
# and the make targets that take no lock pass. Misses: a wrapper word (nice, nohup, xargs), a shell
# -c string, and a path in a variable.
lock_gate='(^|[^[:alnum:]_.-])(swift|make)([^[:alnum:]_.-]|$)|probe\.sh'
lock_step_way="Run it as scripts/with-lock.sh <command>. A probe that only runs a built binary and times nothing runs as WITH_LOCK_RUN_ONLY=1 scripts/with-lock.sh scripts/probe.sh <folder> <absolute path of the binary> (AGENTS.md, Commands)."
lock_masked=""
if [[ "$chained" =~ $lock_gate ]]; then
  lock_pre="(\{ |! |if |then |do |else |elif |while |until |[A-Za-z_][A-Za-z0-9_]*=$word |time |env |command |[^[:space:]]*detach\.sh $word |[^[:space:]]*with-lock\.sh )*"
  lock_masked="$(mask_quoted_data <<< "$chained")" || exit 2
  lock_segments="$(split_segments "$lock_masked")" || exit 3
  lock_words_file="$(dirname "$0")/../../scripts/lock-words.sh"
  make_opt_arg='-[A-Za-z]*[CfIoW]([[:space:]]+[^[:space:]]+)?|-[A-Za-z]*[jl]([[:space:]]+[0-9]+)?|--(directory|file|makefile|include-dir|old-file|assume-old|what-if|new-file|assume-new)(=[^[:space:]]+|[[:space:]]+[^[:space:]]+)'
  make_redirect='[0-9]*[<>]+[[:space:]]*[^[:space:]]*'
  while IFS= read -r segment; do
    [[ "$segment" =~ ^[[:space:]]?($lock_pre)(.*)$ ]] || continue
    prefix="${BASH_REMATCH[1]}" rest="${BASH_REMATCH[${#BASH_REMATCH[@]}-1]}"
    [[ "$prefix" == *with-lock.sh* ]] && continue
    [[ "$rest" =~ ^([^[:space:]]*/)?(swift|make|probe\.sh)([[:space:]]|$) ]] || continue
    [[ -f "$lock_words_file" ]] ||
      block "cannot check a lock step: scripts/lock-words.sh, the lock-step lists, is missing" "$lock_step_way"
    lock_step=""
    case "${BASH_REMATCH[2]}" in
      swift) lock_step="$( . "$lock_words_file"; [[ "$rest" =~ ^([^[:space:]]*/)?swift[[:space:]]+(${lock_swift//|run/})([^A-Za-z0-9_-]|$) ]] && echo 1)" ;;
      probe.sh) lock_step=1 ;;
      make)
        [[ " $rest " == *" -n "* || " $rest " == *" --dry-run "* || " $rest " == *" --version "* || " $rest " == *" --help "* ]] && continue
        lock_step="$( . "$lock_words_file"
          [[ "$rest" =~ ^([^[:space:]]*/)?make([[:space:]]+($lock_make_opt|$lock_make_set|($lock_free_targets)))*[[:space:]]+($lock_targets)([^A-Za-z0-9_-]|$) ]] && echo 1
          # No target word: the default goal is setup, which writes core.hooksPath.
          make_bare_re="^([^[:space:]]*/)?make(([[:space:]]+($make_opt_arg|-[^[:space:]]*|$lock_make_set))|([[:space:]]*$make_redirect))*[[:space:]]*\$"
          [[ "$rest" =~ $make_bare_re ]] && echo 1)"
        ;;
    esac
    if [[ -n "$lock_step" ]]; then
      block "runs a build, a test, or a probe with no with-lock.sh" "$lock_step_way"
    fi
  done <<< "$lock_segments"
fi

# A command that writes a red log gives WAIT_LIMIT=<s> to each test call in it, <s> a whole number from
# 1 to 300 with no leading 0 and no suffix. A red test call is make (any path) with the target
# test-filter or check-changed, which takes the word after the make word (the Makefile drops a value in
# front of make or in the environment), or a command word that ends in test-filter.sh, which takes the
# value that bash (an assignment before the command word) or env gives it. A red log has a base name
# that matches RED (s5-red.log, red.log, s5-red-1.log). A command writes it with a redirect (>, >>, >|,
# &>, &>>, >&, <>), a tee operand, or the log of detach.sh. A $NAME or ${NAME} target takes the value of
# an earlier NAME=<path> assignment. A red step whose wait the old code does not end runs to the 600 s
# bound of each wait, and two waits reach the 1800 s hold of the lock with no verdict.
# One python3 pass reads the keep text of mask_quoted_data (no comment, no data heredoc body) in linear
# time. It removes the quotes of each word as bash does, and reads each $(...), backtick, <(...), and
# >(...) body as a command. Before the command word it skips the shell keywords, NAME=value words, and
# the wrappers of skip_wrappers in scripts/with-lock.sh (time, nice, xcrun, env) with their options,
# command, nohup, with-lock.sh, and detach.sh <log>. After a wrapper other than env, a NAME=value word is
# the command that the wrapper runs, so it gives no limit. make -n, --dry-run, --version, and --help
# pass. Misses: a call in a step file that bash <file> runs (later item 2254), a log path from an
# earlier Bash call or from a for list or read, a red log with no red word in its name, a shell -c
# string, bash scripts/test-filter.sh, and a case pattern with ) inside $(...).
red_way="Put WAIT_LIMIT=<s> after make, or in front of scripts/test-filter.sh, whole seconds from 1 to 300: a few times the longest green wait, else 60. A wait that the old code never ends then fails at <s>, not at the 1800 s hold of the lock. A WAIT_LIMIT in front of make or in the environment does not reach the tests (tdd SKILL.md, step 4)."
if [[ "$chained" == *red*.log* && "$chained" =~ test-filter|check-changed ]]; then
  red_kept="$(mask_quoted_data keep <<< "$chained")" || exit 2
  red_reason="$(python3 -I -c '
import re
import sys

text = sys.stdin.read()
n = len(text)
SQ = chr(39)
STOP = " \t\n;&|()<>"
RED = re.compile(r"(^|[-_])reds?[0-9]*([-_.][^/]*)?\.log$")
ASSIGN = re.compile(r"([A-Za-z_][A-Za-z0-9_]*)=")
VAR = re.compile(r"\$(?:([A-Za-z_][A-Za-z0-9_]*)|\{([A-Za-z_][A-Za-z0-9_]*)\})")
LIMIT = re.compile(r"[1-9][0-9]{0,2}")
OPS = ("&>>", "&>", ">>", ">|", ">&", "<<<", "<<-", "<<", "<&", "<>", ">", "<")
WRITES = ("&>>", "&>", ">>", ">|", ">&", "<>", ">")
KEYWORDS = ("{", "}", "!", "if", "then", "do", "else", "elif", "while", "until")
WRAPPERS = {"time": ("-o",), "nice": ("-n",), "xcrun": ("-sdk", "--sdk", "-toolchain", "--toolchain"),
            "env": ("-u", "-C", "-S", "-P"), "command": (), "nohup": ()}
MAKE_ARG = re.compile(r"-[A-Za-z]*[CfIoW]|--(directory|file|makefile|include-dir|old-file|assume-old|what-if|new-file|assume-new)")
MAKE_NUM = re.compile(r"-[A-Za-z]*[jl]")
commands = []


def brace(i):
    depth = 0
    while i < n:
        if text[i] == "\\":
            i += 1
        elif text[i] == "{":
            depth += 1
        elif text[i] == "}":
            depth -= 1
            if depth == 0:
                return i + 1
        i += 1
    return n


def nested(i, start, end, buf):
    k = lex(i, end)
    buf.append(text[start : k + 1])
    return k + 1


def double(i, buf):
    while i < n:
        c = text[i]
        if c == "\"":
            return i + 1
        if c == "\\" and i + 1 < n:
            d = text[i + 1]
            buf.append(d if d in "$`\"\\" else "" if d == "\n" else c + d)
            i += 2
        elif text.startswith("$(", i):
            i = nested(i + 2, i, ")", buf)
        elif c == "`":
            i = nested(i + 1, i, "`", buf)
        elif text.startswith("${", i):
            k = brace(i)
            buf.append(text[i:k])
            i = k
        else:
            buf.append(c)
            i += 1
    return n


def word(i, in_tick):
    # A word: (its value after quote removal, its text).
    start = i
    buf = []
    while i < n:
        c = text[i]
        if c in "<>" and i == start and text.startswith("(", i + 1):
            i = nested(i + 2, i, ")", buf)
        elif c in STOP or (c == "`" and in_tick):
            break
        elif c == "`":
            i = nested(i + 1, i, "`", buf)
        elif c == "\\":
            buf.append(text[i + 1 : i + 2].replace("\n", ""))
            i += 2
        elif c == SQ:
            k = text.find(SQ, i + 1)
            k = n if k < 0 else k
            buf.append(text[i + 1 : k])
            i = k + 1
        elif text.startswith("$" + SQ, i):
            i += 2
            while i < n and text[i] != SQ:
                if text[i] == "\\" and i + 1 < n:
                    buf.append({"n": "\n", "t": "\t"}.get(text[i + 1], text[i + 1]))
                    i += 2
                else:
                    buf.append(text[i])
                    i += 1
            i += 1
        elif c == "\"":
            i = double(i + 1, buf)
        elif text.startswith("$\"", i):
            i = double(i + 2, buf)
        elif text.startswith("$(", i):
            i = nested(i + 2, i, ")", buf)
        elif text.startswith("${", i):
            k = brace(i)
            buf.append(text[i:k])
            i = k
        else:
            buf.append(c)
            i += 1
    return ("".join(buf), text[start:i]), i


def lex(i, end):
    # Adds each command from i to the close of a $( or backtick body (end) to commands, as a list of
    # words and a list of redirects (operator, target word). Returns the index of the close.
    words, redirects = [], []
    depth = 0
    while i < n:
        c = text[i]
        if c in " \t":
            i += 1
        elif c == "#" and (i == 0 or text[i - 1] in STOP):
            k = text.find("\n", i)
            i = n if k < 0 else k
        elif (c == "`" and end == "`") or (c == ")" and end == ")" and depth == 0):
            break
        elif (c in "<>" and not text.startswith("(", i + 1)) or text.startswith("&>", i):
            op = next(o for o in OPS if text.startswith(o, i))
            i += len(op)
            while i < n and text[i] in " \t":
                i += 1
            target, i = word(i, end == "`")
            redirects.append((op, target))
        elif c in "\n;&|()":
            depth += 1 if c == "(" else -1 if c == ")" and depth else 0
            if words or redirects:
                commands.append((words, redirects))
                words, redirects = [], []
            i += 2 if text.startswith(("&&", "||", "|&", ";;", ";&"), i) else 1
        else:
            w, i = word(i, end == "`")
            if not (w[1].isdigit() and i < n and text[i] in "<>"):
                words.append(w)
    if words or redirects:
        commands.append((words, redirects))
    return i


lex(0, None)
assigned = {}
red_name = None
calls = []
for words, redirects in commands:
    targets = [w for op, w in redirects if op in WRITES and not (op == ">&" and (w[0].isdigit() or w[0] == "-"))]
    m = len(words)
    k = 0
    limit = None
    while k < m and (words[k][1] in KEYWORDS or words[k][1] == "time" or ASSIGN.match(words[k][1])):
        a = ASSIGN.match(words[k][1])
        if a and a.group(1) == "WAIT_LIMIT":
            limit = words[k][0][11:]
        k += 2 if words[k][1] == "time" and k + 1 < m and words[k + 1][1] == "-p" else 1
    if k == m:
        for w in words:
            a = ASSIGN.match(w[1])
            if a:
                assigned[a.group(1)] = w[0][a.end() :]
    while k < m:
        base = words[k][0].rsplit("/", 1)[-1]
        if base.endswith("detach.sh"):
            targets += words[k + 1 : k + 2]
            k += 2
            continue
        if base not in WRAPPERS and not base.endswith("with-lock.sh"):
            break
        k += 1
        while k < m and words[k][0].startswith("-"):
            opt = words[k][0]
            if base == "env" and (opt in ("-i", "-", "--ignore-environment") or (opt == "-u" and words[k + 1 : k + 2] and words[k + 1][0] == "WAIT_LIMIT")):
                limit = None
            k += 2 if opt in WRAPPERS.get(base, ()) else 1
        while k < m and ASSIGN.match(words[k][0]):
            if base == "env" and words[k][0].startswith("WAIT_LIMIT="):
                limit = words[k][0][11:]
            k += 1
    base = words[k][0].rsplit("/", 1)[-1] if k < m else ""
    if base == "tee":
        dashes = False
        for w in words[k + 1 :]:
            if dashes or not w[0].startswith("-") or w[0] == "-":
                targets.append(w)
            dashes = dashes or w[0] == "--"
    elif base == "make":
        call = dry = False
        limit = None
        j = k + 1
        while j < m:
            v = words[j][0]
            if v in ("-n", "--dry-run", "--version", "--help"):
                dry = True
            elif MAKE_ARG.fullmatch(v) or (MAKE_NUM.fullmatch(v) and j + 1 < m and words[j + 1][0].isdigit()):
                j += 1
            elif v.startswith("WAIT_LIMIT="):
                limit = v[11:]
            elif v in ("test-filter", "check-changed"):
                call = True
            j += 1
        if call and not dry:
            calls.append((limit, words[k:]))
    elif base.endswith("test-filter.sh"):
        calls.append((limit, words[k:]))
    elif base in ("export", "declare", "typeset", "local", "readonly"):
        for w in words[k + 1 :]:
            a = ASSIGN.match(w[0])
            if a:
                assigned[a.group(1)] = w[0][a.end() :]
    for w in targets:
        v = VAR.fullmatch(w[0])
        path = assigned.get(v.group(1) or v.group(2), w[0]) if v else w[0]
        if red_name is None and RED.search(path.rsplit("/", 1)[-1]):
            red_name = path.rsplit("/", 1)[-1]
missing = [c for c in calls if not (c[0] is not None and LIMIT.fullmatch(c[0]) and int(c[0]) <= 300)]
if red_name and missing:
    limit, call = missing[0]
    kind = "no WAIT_LIMIT=<s>" if limit is None else "a WAIT_LIMIT out of 1 to 300"
    reason = "writes a red log (" + red_name + ") with a test call that has " + kind + ": " + " ".join(w[1] for w in call)[:100]
    if len(calls) > 1:
        reason += ". Give it WAIT_LIMIT=<s>, or run the green call in its own command"
    print(reason)
' <<< "$red_kept")" || block "cannot be checked for a red-step WAIT_LIMIT (python3 failed)"
  [[ -z "$red_reason" ]] || block "$red_reason" "$red_way"
fi

release_shell_q="([^[:space:]]*/)?(ba|z|da)?sh( +-[A-Za-z]+)* +-[A-Za-z]*c +[\"']"
release_shell_c="$release_shell_q?"
release_pre_words="\{ |! |if |then |do |else |elif |while |until |export |[A-Za-z_][A-Za-z0-9_]*=$word |time |env |command |nohup |nice( +-n +-?[0-9]+| +-[0-9]+)? |[^[:space:]]*detach\.sh $word |[^[:space:]]*with-lock\.sh[\"']? "
release_pre="($release_pre_words|$release_shell_c)*"
# release_body_re: a segment from its start to the quote mark of its first shell -c body.
release_body_re="^[[:space:]]*($release_pre_words)*$release_shell_q"
release_words_file="$(dirname "$0")/../../scripts/lock-words.sh" release_loaded=""
# release_load: sources scripts/lock-words.sh once for each hook call (release_segments runs in one
# subshell, and a script file can hold hundreds of lines); it fails when the file is missing.
release_load() { [[ -n "$release_loaded" ]] || { . "$release_words_file" 2> /dev/null && release_loaded=1; }; }
# release_words <release_call|hooks_pass> <env word>... -- <command word>...: succeeds when that
# function of scripts/lock-words.sh takes the command with that environment (hooks_pass: the
# lock-free hooks pass, which only the lead runs).
release_words() {
  release_load || return 1
  (
    unset BASE MAKEFLAGS DIRIGIBLE_HOOKS_ALL
    local fn="$1"
    shift
    while [[ $# -gt 0 && "$1" != -- ]]; do export "$1"; shift; done
    shift
    "$fn" "$@"
  )
}
# plain_word <word>: set plain to the word with no quote marks, and marks to its quote marks. A replacement
# is fast on a short word, and a tr for each word is not. A long word (JSON) needs the tr. There, sed also drops
# the runs of marks that leave the state (no quote, in ', in ") as it was: a pair, and three pairs of "'.
plain_word() {
  if ((${#1} > 300)); then
    plain="$(no_quotes "$1")" && marks="$(LC_ALL=C tr -cd "'\"" <<< "$1" | sed -E -e :a -e "s/(\"\")+|('')+|(\"'\"'\"')+//g" -e ta)" || exit 3
  else
    plain="${1//[\"\']/}" marks="${1//[!\"\']/}"
  fi
}
# release_words_of <text>: set rw to the words of the text with the quote marks removed.
release_words_of() {
  local ws=() w
  rw=()
  read -ra ws <<< "$1"
  for w in ${ws[@]+"${ws[@]}"}; do
    plain_word "$w"
    [[ -z "$plain" ]] || rw+=("$plain")
  done
}
# release_env <text>: set renv to the BASE, MAKEFLAGS, and DIRIGIBLE_HOOKS_ALL words of the text, quotes removed.
release_env() {
  local w
  renv=(${release_exports[@]+"${release_exports[@]}"})
  local ws=()
  read -ra ws <<< "$1"
  for w in ${ws[@]+"${ws[@]}"}; do
    plain_word "$w"
    [[ "$plain" =~ ^(BASE|MAKEFLAGS|DIRIGIBLE_HOOKS_ALL)= ]] && renv+=("$plain")
  done
}
# release_cmd <text>: set rcmd to the shell words of the text up to a redirect, a ) or }, with the
# quote marks of each word removed, as with-lock.sh gets its argv. A bash or sh word with a file
# argument (options before it, no -c) gives the words from the file on. The parts of an open quote
# join with one space. One read -ra pass: a regex match per word is quadratic in bash 3.2.
release_cmd() {
  local t="${1%%[<>)\}]*}" ws=() w part="" open="" i
  [[ "$t" =~ ^(.*[[:space:]])[0-9]+$ ]] && t="${BASH_REMATCH[1]}"
  rcmd=()
  read -ra ws <<< "$t"
  for w in ${ws[@]+"${ws[@]}"}; do
    if [[ -z "$open" && "$w" != *[\"\']* ]]; then
      rcmd+=("$w")
      continue
    fi
    plain_word "$w"
    [[ -n "$open" ]] && part+=" $plain" || part="$plain"
    for ((i = 0; i < ${#marks}; i++)); do
      if [[ -z "$open" ]]; then open="${marks:i:1}"; elif [[ "$open" == "${marks:i:1}" ]]; then open=""; fi
    done
    [[ -n "$open" ]] && continue
    rcmd+=("$part")
    part=""
  done
  [[ -z "$open" ]] || rcmd+=("$part")
  [[ "${rcmd[0]:-}" =~ $release_script_re ]] || return 0
  for ((i = 1; i < ${#rcmd[@]}; i++)); do
    [[ "${rcmd[i]}" == -* ]] || break
    [[ "${rcmd[i]}" =~ ^-[A-Za-z]*c ]] && return 0
  done
  ((i < ${#rcmd[@]})) && rcmd=("${rcmd[@]:i}")
  return 0
}
sw_quoted_re="^(\"(.*)\"|'(.*)')\$"
sw_dir() { # <base> <dir>: the dir resolved against the base, empty when unknown
  local base="$1" dir="$2" bad='[]$`*?[]'
  [[ "$dir" =~ $sw_quoted_re ]] && dir="${BASH_REMATCH[2]}${BASH_REMATCH[3]}"
  [[ "$dir" == '~' || "$dir" == '~/'* ]] && dir="$HOME${dir#\~}"
  [[ -z "$dir" || "$dir" == - || "$dir" =~ $bad ]] && return 0
  if [[ "$dir" == /* ]]; then printf '%s' "$dir"; elif [[ -n "$base" ]]; then printf '%s/%s' "$base" "$dir"; fi
}
# release_expand <word>: the word with each $NAME and ${NAME} that rvars holds put in; it prints
# nothing when the word names another variable.
release_var_re='^(.*)[$]([{]([A-Za-z_][A-Za-z0-9_]*)[}]|([A-Za-z_][A-Za-z0-9_]*))(.*)$'
release_expand() {
  local w="$1" name val v found pre post
  while [[ "$w" =~ $release_var_re ]]; do
    pre="${BASH_REMATCH[1]}" name="${BASH_REMATCH[3]}${BASH_REMATCH[4]}" post="${BASH_REMATCH[5]}" found=""
    for v in ${rvars[@]+"${rvars[@]}"}; do [[ "${v%%=*}" == "$name" ]] && { val="${v#*=}"; found=1; }; done
    [[ -n "$found" ]] || return 0
    w="$pre$val$post"
  done
  printf '%s' "$w"
}
# release_long_cmd: succeeds when long_words of scripts/lock-words.sh takes rcmd (a long holder).
# release_segments loads lock-words.sh first when release_long is set.
release_long_cmd() {
  [[ "${rcmd[*]:-}" =~ $long_text_re ]] && long_words "${rcmd[@]}"
}
# release_body_long <shell -c body>: prints "long<TAB><command words>" for each command of the body that
# release_long_cmd takes. The mask of the body keeps its own separators, so `make build && echo bench`
# is two commands; a shell -c body inside it is read the same way.
release_body_long() {
  local masked kept="" seg off=0 start
  masked="$(mask_quoted_data <<< "$1")" || return 0
  [[ "$masked" =~ $long_text_re ]] || return 0
  while IFS= read -r seg; do
    start=$off off=$((off + ${#seg} + 1))
    [[ "$seg" =~ $long_text_re ]] || continue
    if [[ "$seg" =~ $release_body_re ]]; then
      start=$((start + ${#BASH_REMATCH[0]} - 1))
      [[ -n "$kept" ]] || kept="$(mask_quoted_data keep <<< "$1")" || return 0
      bg_body "${kept:start}"
      release_body_long "$body"
    elif [[ "$seg" =~ ^[[:space:]]*($release_pre)(.*)$ ]]; then
      release_cmd "${BASH_REMATCH[${#BASH_REMATCH[@]}-1]}"
      release_long_cmd && printf 'long\t%s\n' "${rcmd[*]}"
    fi
  done <<< "$(tr ';&|(`' '\n\n\n\n\n' <<< "$masked")"
}
release_assign_re='^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]*)+$'
release_script_re='^([^[:space:]]*/)?(ba|z|da)?sh$'
release_data_re="^[[:space:]]*((\"[^\"[:space:]]*|'[^'[:space:]]*)[[:space:]]|[A-Za-z_][A-Za-z0-9_]*=(\"[^\"]*\"|'[^']*')[[:space:]]*\$)"
# release_segments <masked text> [<dir> <depth> <kept text>]: print "lock<TAB><segment>" or "bare<TAB><segment>"
# for each release call of the text (release_call of scripts/lock-words.sh). Each segment of the chain
# is read from its start after the prefix words (release_pre); a with-lock.sh word in the prefix gives
# a lock call of the words after it, and a land.sh command word with no with-lock.sh a bare call. When
# release_long is set, a segment whose command release_long_cmd takes (bare or after a with-lock.sh
# word) prints "long<TAB><command words>"; with the kept text (mask_quoted_data keep of the same text),
# release_body_long reads a shell -c body in place of its masked segment. In a
# shell -c body (masked to one segment), each with-lock.sh word at a word start is a call too. A
# segment whose command word is bash, sh, zsh, or dash with a file argument runs a script: the file
# (a $NAME of an assignment or export of the chain put in, a relative path read from the last cd dir,
# else <dir>, the cwd of the hook input) is read when it exists and holds at most 64 KB, masked, and its lines
# are classified the same way, one level deep. A segment whose first word is one quoted string with
# a space in it is a list or array item (test data), and a segment that only sets NAME to a quoted
# string is an assignment: neither is a command. In a script file, only a segment with a with-lock.sh,
# land.sh, or export word is read, and, when release_long is set, a segment that long_text_re of
# lock-words.sh matches.
release_segments() {
  local text="$1" rdir="${2:-}" depth="${3:-0}" kept="${4:-}" seg prefix rest body head w i f fkept
  local release_exports=() rvars=() rw=() scripts="" off=0 start seg_long
  # long: the text can hold a long holder. One match for the whole text keeps a long script file with no
  # long-holder word from a regex match for each line (hook latency, item 1222).
  local long=""
  [[ -n "$release_long" ]] && release_load && [[ "$text" =~ $long_text_re ]] && long=1
  text="$(split_segments "$text")" || exit 3
  while IFS= read -r seg; do
    start=$off off=$((off + ${#seg} + 1))
    ((depth == 0)) || [[ "$seg" == *with-lock.sh* || "$seg" == *land.sh* || "$seg" == *export* ]] ||
      { [[ -n "$long" ]] && [[ "$seg" =~ $long_text_re ]]; } || continue
    if [[ "$seg" =~ $release_assign_re ]]; then
      release_words_of "$seg"
      for w in ${rw[@]+"${rw[@]}"}; do rvars+=("${w%%=*}=$(release_expand "${w#*=}")"); done
      continue
    fi
    if [[ "$seg" =~ ^[[:space:]]*export[[:space:]]+(.*)$ ]]; then
      read -ra rcmd <<< "${BASH_REMATCH[1]}"
      for w in ${rcmd[@]+"${rcmd[@]}"}; do
        plain_word "$w"
        w="$plain"
        [[ "$w" =~ ^(BASE|MAKEFLAGS|DIRIGIBLE_HOOKS_ALL)=. ]] && release_exports+=("$w")
        [[ "$w" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]] && rvars+=("${w%%=*}=$(release_expand "${w#*=}")")
      done
      continue
    fi
    [[ "$seg" =~ $release_data_re ]] && continue
    [[ "$seg" =~ ^[[:space:]]*($release_pre)(.*)$ ]] || continue
    prefix="${BASH_REMATCH[1]}" rest="${BASH_REMATCH[${#BASH_REMATCH[@]}-1]}"
    if [[ "$prefix" =~ (^|[[:space:]\"\'])[^[:space:]\"\']*with-lock\.sh[\"\']?[[:space:]] ]]; then
      release_env "$prefix"
      release_cmd "$rest"
      [[ ${#rcmd[@]} -gt 0 ]] && release_words release_call ${renv[@]+"${renv[@]}"} -- "${rcmd[@]}" && printf 'lock\t%s\n' "$seg"
      [[ ${#rcmd[@]} -gt 0 ]] && release_words hooks_pass ${renv[@]+"${renv[@]}"} -- "${rcmd[@]}" && printf 'hooks\t%s\n' "$seg"
    else
      release_cmd "$rest"
      [[ "${rcmd[0]:-}" == */land.sh ]] && printf 'bare\t%s\n' "$seg"
    fi
    seg_long="$long"
    if [[ -n "$long" && -n "$kept" && "$seg" =~ $long_text_re && "$seg" =~ $release_body_re ]]; then
      bg_body "${kept:start+${#BASH_REMATCH[0]}-1}"
      release_body_long "$body"
      seg_long=""
    fi
    [[ -n "$seg_long" ]] && release_long_cmd && printf 'long\t%s\n' "${rcmd[*]}"
    release_words_of "$rest"
    if [[ "${rw[0]:-}" == cd && -n "${rw[1]:-}" ]]; then
      rdir="$(sw_dir "$rdir" "$(release_expand "${rw[1]}")")"
    elif ((depth == 0)) && [[ "${rw[0]:-}" =~ $release_script_re ]]; then
      for ((i = 1; i < ${#rw[@]}; i++)); do
        [[ "${rw[i]}" == -* ]] || break
        [[ "${rw[i]}" =~ ^-[A-Za-z]*c ]] && i=${#rw[@]}
      done
      if ((i < ${#rw[@]})) && [[ ! "${rw[i]}" =~ ^[0-9]*[\<\>] ]]; then
        f="$(release_expand "${rw[i]}")"
        [[ -n "$f" ]] && f="$(sw_dir "$rdir" "$f")"
        [[ -n "$f" && -f "$f" ]] && (($(stat -f %z "$f") <= 65536)) && scripts+="$rdir"$'\t'"$f"$'\n'
      fi
    fi
    [[ "$prefix" =~ (^|[[:space:]])$release_shell_c ]] || continue
    body="$rest"
    while [[ "$body" == *with-lock.sh[[:space:]]* ]]; do
      head="${body%%with-lock.sh[[:space:]]*}"
      body="${body#*with-lock.sh[[:space:]]}"
      w="${head##*[[:space:]\"\']}"
      [[ -z "$w" || "$w" == */ ]] || continue
      release_env "$head"
      release_cmd "$body"
      [[ ${#rcmd[@]} -gt 0 ]] && release_words release_call ${renv[@]+"${renv[@]}"} -- "${rcmd[@]}" && printf 'lock\t%s\n' "$seg"
      [[ ${#rcmd[@]} -gt 0 ]] && release_words hooks_pass ${renv[@]+"${renv[@]}"} -- "${rcmd[@]}" && printf 'hooks\t%s\n' "$seg"
      [[ -n "$seg_long" ]] && release_long_cmd && printf 'long\t%s\n' "${rcmd[*]}"
    done
  done <<< "$text"
  while IFS=$'\t' read -r rdir f; do
    [[ -n "$f" ]] || continue
    body="$(mask_quoted_data < "$f")" || continue
    fkept=""
    [[ -n "$release_long" ]] && release_load && [[ "$body" =~ $long_text_re && "$body" =~ $release_shell_q ]] &&
      { fkept="$(mask_quoted_data keep < "$f")" || continue; }
    release_segments "$body" "$rdir" 1 "$fkept"
  done <<< "$scripts"
}
release_found="" release_masked="" release_long=""
# The long kind reads each background call of the lead, and each call of the lead with a detach.sh
# word at a command start (the detached job runs past the call): a subagent input holds agent_id. Each
# long holder has a .sh, shell, or make word, so bg_gate matches its text and background holds the flag.
detach_re="$start[^[:space:]]*detach\.sh[[:space:]]"
if [[ "$background" == true || "$chained" == *detach.sh* ]] &&
  ! plutil -extract agent_id raw -o - "$input" > /dev/null 2>&1; then
  if [[ "$background" == true ]]; then
    release_long=1
  else
    release_masked="$lock_masked"
    [[ -n "$release_masked" ]] || release_masked="$(mask_quoted_data <<< "$chained")" || exit 2
    [[ "$release_masked" =~ $detach_re ]] && release_long=1
  fi
fi
if [[ "$chained" == *with-lock.sh* || "$chained" == *land.sh* || -n "$release_long" || "$chained" =~ (^|[^A-Za-z0-9_.-])(ba|z|da)?sh[[:space:]] ]]; then
  [[ -n "$release_masked" ]] || release_masked="$lock_masked"
  [[ -n "$release_masked" ]] || release_masked="$(mask_quoted_data <<< "$chained")" || exit 2
  # bg_kept: the keep mask that the background block sets when the text has a shell -c body.
  release_found="$(release_segments "$release_masked" "$(plutil -extract cwd raw -o - "$input" 2> /dev/null)" 0 "${bg_kept:-}")"
  [[ $? -ne 3 ]] || exit 3
fi
# A hooks line is no release call: only the subagent rule reads it.
hooks_found=""
if [[ "$release_found" == *hooks$'\t'* ]]; then
  hooks_found=1
  release_found="$(grep -v $'^hooks\t' <<< "$release_found")"
fi

# A subagent never runs a lock wait with no limit: after a second exit 75 it writes the remaining
# locked steps as one bash file and returns its path to the lead, which runs the file with
# scripts/detach.sh (deliver Phase 7). The input of a subagent holds
# agent_id; the input of the lead does not. The wait has no limit with WITH_LOCK_MAX_WAIT set to
# zeros, with each with-lock.sh release call that release_segments finds (a land, a push check, make
# dmg, also in a shell -c body or a script file), and with mutation-pass.sh (it wraps itself) on the
# masked text, so text in a quote of rg or echo is data. Each WITH_LOCK_TURN value blocks too: a small
# one passes the queue and the cap of two building trees. A bench and a flake loop pass: a slice runs
# a bench in the foreground. Only the lead runs the hooks pass, detached, so a subagent call
# of it (a hooks line of release_segments, also from a script file) blocks too. A detach.sh word at a
# command start blocks too: the detached job outlives the agent and its clock. So the gate reads
# agent_id for a detach.sh word, also with no with-lock.sh word. A delegate_task child has no
# agent_id, so the hook reads its call as one of the lead.
agent=""
if [[ "$chained_data" == *WITH_LOCK_MAX_WAIT* || "$chained_data" == *WITH_LOCK_TURN* || "$chained_data" == *with-lock.sh* || "$chained_data" == *mutation-pass.sh* || "$chained_data" == *detach.sh* || "$release_found" == *lock$'\t'* || -n "$hooks_found" ]]; then
  agent="$(plutil -extract agent_id raw -o - "$input" 2>/dev/null)" || agent=""
fi
if [[ -n "$agent" ]]; then
  agent_way="After a second exit 75, write the remaining locked steps as one bash file in the run folder, then return to the lead with its path. The lead runs the file as scripts/detach.sh <log> bash <file> (deliver Phase 7)."
  shell_c="([^[:space:]]*/)?(ba|z|da)?sh( +-[A-Za-z]+)* +-[A-Za-z]*c +[\"']?"
  agent_pre="(\{ |! |if |then |do |else |while |export |[A-Za-z_][A-Za-z0-9_]*=$word |time |env |$shell_c|bash |[^[:space:]]*detach\.sh $word |[^[:space:]]*with-lock\.sh )*"
  agent_start="(^|[;|&(]|"$'\n'") ?$agent_pre"
  if [[ "$chained_data" =~ ${agent_start}WITH_LOCK_MAX_WAIT=[\"\']?0+[\"\']?([^0-9A-Za-z_.\"\'-]|$) ]]; then
    block "sets WITH_LOCK_MAX_WAIT=0 in a subagent" "$agent_way"
  fi
  if [[ "$chained_data" =~ ${agent_start}WITH_LOCK_TURN= ]]; then
    block "sets WITH_LOCK_TURN in a subagent: a small value passes the queue and the cap of two building trees" "Run the command with no WITH_LOCK_TURN."
  fi
  agent_masked="$release_masked"
  [[ -n "$agent_masked" ]] || agent_masked="$(mask_quoted_data <<< "$chained")" || exit 2
  agent_mutation_re="${agent_start}([^[:space:]]*/)?mutation-pass\.sh([[:space:];&|)]|\$)"
  if [[ "$agent_masked" =~ $agent_mutation_re ]] || [[ "$release_found" == *lock$'\t'* ]]; then
    block "runs a with-lock.sh call with no wait limit in a subagent (a land, a push check, make dmg, or a mutation pass)" "$agent_way"
  fi
  if [[ -n "$hooks_found" ]]; then
    block "runs the hooks pass in a subagent: only the lead runs the hooks pass, detached" "Return to the lead and name the pass in the hand-back. The lead runs it, or a bash file of locked steps, with scripts/detach.sh (deliver Phase 7)."
  fi
  if [[ "$agent_masked" =~ ${agent_start}[^[:space:]]*detach\.sh([[:space:]]|$) ]]; then
    block "runs scripts/detach.sh in a subagent: a detached job outlives the agent and its clock" "Return to the lead and name the step in the hand-back."
  fi
fi

# A release call waits while an agent whose brief names a lock step runs (AGT-152), also after a
# detach.sh <log> prefix. A long background step of the lead (input with no agent_id and with
# run_in_background true or a detach.sh word at a command start; a command that long_words of
# scripts/lock-words.sh takes: a bench, a mutation pass, a flake loop, or a stress lane, bare, after a
# with-lock.sh word, or as a line of a script file) waits the same way: the agent would wait behind its
# lock hold on its 90 min clock. The message names the first such step. agent-guard.sh
# writes a record of each Agent, SendMessage, or delegate_task brief that names a lock step in
# dirigible-lock-agents of the git common dir (or $DIRIGIBLE_LOCK_AGENTS), and removes it after 24 h.
# A delegate_task record has no meta file. delegate-record.sh puts the taskId of the call in its key,
# and removes it at a call result in the state completed or failed (mode wait), at the end text of
# the child (Delegated task <taskId> (<title>) [completed]: or [failed]: in a prompt), or at a
# task_cancel of the taskId. The record is live while it has a taskId
# and is under 90 min old, or has no taskId and is under 5 min old; a note names a record with no
# taskId 5 to 90 min old (the call returned none, or delegate-record.sh is not active in the
# session). Each other record names an
# agent and its meta file (<transcript_path without .jsonl>/subagents/agent-<id>.meta.json): an
# Agent record by the toolUseId in the meta, a SendMessage record by the agent id in its to. A run
# or a resume writes the meta with no finished at its start and with finished true at its end. An
# agent with a record is live while its meta has no finished true and an mtime under 90 min old
# (also a resume whose message names no lock step), or while its newest record is under 5 min old
# and no meta write came after it (start latency). The id of a live agent is its agent id, or the
# record id when no meta file exists. The command passes when a RELEASE_PAST=<id>[,<id>] word (in
# any segment, an export, or a shell -c body; one pair of quotes removed) names each live agent and
# no other id. Failure directions: an agent with no meta file holds release calls for 5 min after
# its newest record; a meta that never says finished holds them up to 90 min after its run started
# (RELEASE_PAST passes it); a change of the meta layout ends each agent at 5 min (fail open), and a
# note names each Agent record 5 to 90 min old with no meta file. Misses: a wrapper word other than
# nohup and nice, a land.sh with no path or inside a shell -c body, a script that a script runs, a
# script over 64 KB or at a path with an unknown variable, a release command kept in a quoted variable
# and run as bash -c "$NAME" or eval, a quoted NAME='a b' word before the command word, an end text
# that reaches the lead inside a running turn, and a child thread that runs again after its end text
# (a retry of its thread). A python3 heredoc body with a process call or a backtick stays code to the
# mask, so a release text in its quotes can block. Long-step misses: a foreground call of the lead
# with no detach.sh word; a background step of a delegate_task child, which has no agent_id, so its
# own record holds it until RELEASE_PAST=<id>; and scripts/eval/agent-tasks.sh, which long_words
# does not list.
release_note=""
release_past_re="(^|[[:space:];&|(\`\"'])RELEASE_PAST=(\"[^\"]*\"|'[^']*'|[^[:space:];&|()\`\"']*)(.*)\$"
if [[ -n "$release_found" ]]; then
  if [[ -n "${DIRIGIBLE_LOCK_AGENTS:-}" ]]; then rec_dir="$DIRIGIBLE_LOCK_AGENTS"
  else rec_dir="$(git -C "$(dirname "$0")" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/dirigible-lock-agents"; fi
  now="$(date +%s)" live_ids="" live_lines="" note_lines="" rlist="" last=""
  for rec in "$rec_dir"/*; do
    [[ -f "$rec" ]] || continue
    IFS=$'\t' read -r r_time r_tool r_key r_path r_desc < "$rec" || true
    [[ "$r_time" =~ ^[0-9]+$ ]] || { note_lines+=$'\n'"note: $rec is not a record line; the hook skips it."; continue; }
    ((now - r_time < 86400)) || continue
    sub="${r_path%.jsonl}/subagents" meta=""
    if [[ "$r_tool" == SendMessage ]]; then
      [[ -f "$sub/agent-$r_key.meta.json" ]] && meta="$sub/agent-$r_key.meta.json"
    elif [[ "$r_tool" != mcp__t3-code__delegate_task ]]; then
      meta="$(grep -l -F "\"toolUseId\":\"$r_key\"" "$sub"/agent-*.meta.json 2>/dev/null | head -n 1)"
    fi
    rlist+="${meta:-$r_tool $r_key}"$'\t'"$r_time"$'\t'"${rec##*/}"$'\t'"$r_tool"$'\t'"${meta:--}"$'\t'"$sub"$'\t'"$r_desc"$'\n'
  done
  # One line per agent, from its newest record.
  while IFS=$'\t' read -r agent r_time r_id r_tool meta sub r_desc; do
    [[ -n "$agent" && "$agent" != "$last" ]] || continue
    last="$agent" age=$((now - r_time)) state="" id="$r_id"
    [[ "$meta" == - ]] && meta=""
    detail="meta: ${meta:-none under $sub}"
    if [[ "$r_tool" == mcp__t3-code__delegate_task ]]; then
      r_key="${agent#* }"
      if [[ "$r_key" != "$r_id" ]]; then
        detail="taskId: $r_key"
        ((age < 5400)) && state="a delegate_task child with no end text or task_cancel yet"
      elif ((age < 300)); then
        detail="no taskId"
        state="its delegate_task call returned no taskId yet"
      elif ((age < 5400)); then
        note_lines+=$'\n'"note: record $r_id ($r_desc) is $((age / 60)) min old and has no taskId, so the hook treats it as ended: its delegate_task call returned no taskId, or delegate-record.sh is not active in this session (the hook entries of .claude/settings.json load at session start: restart the session)."
      fi
    elif [[ -n "$meta" ]]; then
      id="${meta##*/agent-}" id="${id%.meta.json}"
      m_time="$(stat -f %m "$meta")"
      fin="$(plutil -extract finished raw -o - "$meta" 2>/dev/null)" || fin=""
      if [[ "$fin" != true ]] && ((now - m_time < 5400)); then
        state="its meta has no finished true, and its run started $(date -r "$m_time" +%H:%M)"
      elif ((m_time < r_time && age < 300)); then
        state="no meta write since its newest record"
      fi
    elif ((age < 300)); then
      state="no meta file yet"
    elif [[ "$r_tool" == Agent ]] && ((age < 5400)); then
      note_lines+=$'\n'"note: record $r_id ($r_desc) is $((age / 60)) min old and $sub has no meta file for it, so the hook treats it as ended. If each record shows this, the meta layout of the harness changed."
    fi
    [[ -n "$state" ]] || continue
    live_ids+=" $id"
    live_lines+=$'\n'"- $id: $r_tool \"$r_desc\", newest record at $(date -r "$r_time" +%H:%M) ($((age / 60)) min ago), $state ($detail)"
  done < <(printf '%s' "$rlist" | sort -t $'\t' -k1,1 -k2,2nr)
  if [[ -n "$live_ids" ]]; then
    past="" ptext="$release_masked"
    while [[ "$ptext" =~ $release_past_re ]]; do
      v="${BASH_REMATCH[2]}" ptext="${BASH_REMATCH[3]}"
      [[ "$v" =~ ^\"(.*)\"$ || "$v" =~ ^\'(.*)\'$ ]] && v="${BASH_REMATCH[1]}"
      past+=" ${v//,/ }"
    done
    missing="" unknown=""
    for id in $live_ids; do [[ " $past " == *" $id "* ]] || missing+=" $id"; done
    for id in $past; do [[ " $live_ids " == *" $id "* ]] || unknown+=" $id"; done
    if [[ -n "$missing" || -n "$unknown" ]]; then
      release_step=""
      while IFS=$'\t' read -r kind text; do [[ "$kind" == long ]] && { release_step="$text"; break; }; done <<< "$release_found"
      block "is a release call (a push check, a land, or make dmg) or a long background step of the lead (a bench, a mutation pass, a flake loop, or a stress lane) while an agent whose brief names a lock step runs; that agent would wait for the lock on its 90 min clock${unknown:+ (RELEASE_PAST names$unknown, which is no live agent)}.${release_step:+ Step: $release_step.} Live agents:$live_lines$note_lines
An agent stops being live when its meta file says finished true (the end of its run), 90 min after its run started, or 5 min after its newest record when no meta write follows it. A SendMessage resume makes it live again while one of its records is under 24 h old. A delegate_task record ends at the end text of its child (Delegated task <taskId> (<title>) [completed]: or [failed]:) or at a task_cancel of its taskId, and at the latest 90 min after its brief (5 min when its call returned no taskId)" \
        "Start the release call after that agent hands back, and run lock-free work meanwhile; for a delegate_task child, that is after its end text. For a delegate_task child that handed back while the hook still names it, a dead agent, or a brief with no lock step, pass RELEASE_PAST=<id>[,<id>] before the release call, with the id of each live agent. A brief with no with-lock.sh step needs the line Build lock: none."
    fi
  fi
  release_note="${note_lines#$'\n'}"
fi

osascript_re='[Oo][Ss][Aa][Ss][Cc][Rr][Ii][Pp][Tt]'
# A new Finder window opens as a tab of the window group of the user, so a bounds, position, or
# size change of a Finder window moves the windows of the user. The rule reads the whole command
# with each new line as a space and in lower case, so a heredoc, a multi-line -e, and the three -e
# form match too. A clause starts at each tell app, tell application, tell process, or osascript
# word, and runs to the next one (not to an end tell, which can close a nested tell). It blocks a
# clause with (a) a set of bounds, position, or size in a tell of app "Finder" (or id
# "com.apple.finder", or process or application process "Finder" in System Events, quotes plain
# or escaped); or (b) a set of bounds, position, or size
# "of ... process "Finder"" with no quote in the gap. A set after the end tell of a Finder tell
# also blocks: the safe side. A text rule does not see a script file (osascript <file>), JXA, or
# a window name with quotes before 'of process "Finder"' in rule (b).
if [[ "$COMMAND" =~ $osascript_re ]] && tr '\n\t' '  ' <<< "$COMMAND" | tr -s ' ' | tr '[:upper:]' '[:lower:]' |
  awk '{ gsub(/osascript|tell (app|application|process) /, "\n&"); print }' | awk '
  /set (the )?(bounds|position|size) of [^"\047]*process \\?"finder/ { found = 1 }
  /^tell (app|application|(application )?process) (id )?\\?"(com\.apple\.)?finder\\?"/ && /set (the )?(bounds|position|size)([^a-z0-9_]|$)/ { found = 1 }
  END { exit !found }'; then
  block "changes the bounds, position, or size of a Finder window (a new Finder window opens as a tab of the window group of the user, so the change moves the windows of the user)" \
    "Read where the Finder window is through System Events (get position of window 1 of process \"Finder\"), and move only the window of the verify copy."
fi

# An Apple Event to an app other than System Events makes macOS show an Automation prompt for the
# terminal app: the call waits until it times out (-1712), and an agent that answers the prompt
# changes a privacy setting of the user. The rule reads the command as the Finder rule does, and
# blocks each app or application "<name>" (or id "<id>") that is not System Events, with a verb
# (tell, quit, activate, run) or as a reference (window 1 of application "Finder"). An
# application process "<name>" in System Events does not match. A text rule does not see a script
# file (osascript <file>), JXA, or an app name that is not a string. A data string with "app" and
# then a space and a quote (display dialog "Quit the app " & x) also blocks: the safe side; such a
# script goes in a file.
if [[ "$COMMAND" =~ $osascript_re ]] && tr '\n\t' '  ' <<< "$COMMAND" | tr -s ' ' | tr '[:upper:]' '[:lower:]' | awk '
  { s = $0
    while (match(s, /(^|[^a-z0-9_.-])(app|application) (id )?\\?"[^"\\]*/)) {
      name = substr(s, RSTART, RLENGTH)
      sub(/^[^"]*"/, "", name)
      if (name != "system events" && name != "com.apple.systemevents") found = 1
      s = substr(s, RSTART + RLENGTH)
    } }
  END { exit !found }'; then
  block "sends an Apple Event to an app other than System Events (macOS shows an Automation prompt for the terminal app, and the call waits until it times out)" \
    "Drive another app through System Events (tell process). An Automation prompt is the user's: leave it, and name it in the report."
fi

# A quit by name (killall, pkill -x) also quits the copy of the user, with its unsaved work
# (AGT-120). A bare pkill -f (the mutation stop of deliver Phase 7) stays allowed. A text rule does
# not see a quit in a script file.
if matches '(^|[^[:alnum:]_.-])(killall( |$)|pkill( +-[^ ]+)* +-[a-zA-Z]*x)' "$NORMALIZED"; then
  block "quits each process with a name (killall, pkill -x), so it also quits the copy of the user, with its unsaved work" \
    "Find the PID with pgrep, record the PID of the process that the probe started, and quit only that PID (kill <pid>)."
fi

# Only .scratchpads/commit-msg.txt and - (stdin from a heredoc) pass as a message source. Any other
# path (absolute, relative, ~, $HOME, a run folder file) can name the file of another work tree, so a
# commit takes the message of another agent; git -C changes the directory first, so the relative path
# is per tree. A - whose stdin is a < file or a pipe is such a file too. commit-files.awk reads the
# text (the rules of the match are in its header), after mask_quoted_data has cut each data heredoc
# body (a commit message that quotes a rule is data) and masked the separators in quoted strings.
commit_files() {
  awk -v brief=0 -f "$(dirname "$0")/commit-files.awk"
}
if [[ "$NORMALIZED$GIT_LINES" == *"git commit"* ]]; then
  masked="$(mask_quoted_data <<< "$UNSPLIT")" || exit 2
  while IFS= read -r file; do
    if [[ "$file" == $'\001' ]]; then
      block "has more than one message file option, and git reads the last one" \
        "Pass one message file: write .scratchpads/commit-msg.txt in the work tree that commits and run git commit -F .scratchpads/commit-msg.txt (or git commit -F - with a heredoc)."
    fi
    if [[ "$file" == $'\002' ]]; then
      block "reads the commit message from stdin with a < file, a pipe, or no heredoc, and the file can belong to another work tree" \
        "Write .scratchpads/commit-msg.txt in the work tree that commits and run git commit -F .scratchpads/commit-msg.txt, or pass the text in a heredoc on the commit: git commit -F - <<'EOF'."
    fi
    [[ "$file" == "'" || "$file" == '"' ]] && continue
    file="${file#[\'\"]}"
    file="${file%[\'\"]}"
    if [[ "$file" != .scratchpads/commit-msg.txt && "$file" != - ]]; then
      block "reads a commit message file other than .scratchpads/commit-msg.txt, which can be the file of another work tree" \
        "Write .scratchpads/commit-msg.txt in the work tree that commits and pass that relative path (git commit -F .scratchpads/commit-msg.txt), or pass the message on stdin (git commit -F - with a heredoc)."
    fi
  done < <(commit_files <<< "$masked"; commit_files <<< "$WORDS")
fi

# tccutil_user_id <text>: 0 when a line with tccutil reset still names the app ID of the user after
# each verify copy ID is cut (one pass, as sed s///g).
tccutil_user_id() {
  local line rest out copy_re='com\.delineas\.dirigible\.verify-[0-9a-f]+' tccutil_re='(^|[^[:alnum:]_.-])tccutil +reset( |$)'
  while IFS= read -r line; do
    [[ "$line" =~ $tccutil_re ]] || continue
    out="" rest="$line"
    while [[ "$rest" =~ $copy_re ]]; do
      out+="${rest%%"${BASH_REMATCH[0]}"*}"
      rest="${rest#*"${BASH_REMATCH[0]}"}"
    done
    [[ "$out$rest" == *com.delineas.dirigible* ]] && return 0
  done <<< "$1"
  return 1
}
# A privacy reset of com.delineas.dirigible removes the grants of each build of the user (VER-084:
# one reset removed 11 records). Only the ID of the verify copy, com.delineas.dirigible.verify-<hash>,
# may be reset.
if tccutil_user_id "$NORMALIZED"; then
  block "resets the privacy grants of the app ID of the user (com.delineas.dirigible), and so of each build of the user" \
    "Reset only the copy of the check: scripts/verify-copy.sh stop runs tccutil reset All with the copy ID, and scripts/verify-copy.sh id prints it."
fi

# A reset with no bundle ID removes the grants of every app (Zoom and Teams too), and a bundle ID
# from a variable or a substitution can name the ID of the user. Both block.
if [[ "$NORMALIZED" == *tccutil* ]]; then
  reset_re='(^|[^[:alnum:]_.-])tccutil +reset( [^;&|]*)?($|[;&|])'
  while IFS= read -r line; do
    while [[ "$line" =~ $reset_re ]]; do
      reset="${BASH_REMATCH[0]}"
      # The leading "a" stands for the text already read, so ^ and the character before tccutil
      # match as in grep -o.
      line="a${line#*"$reset"}"
      rest="${reset#*reset}"
      read -ra words <<< "${rest%[;&|]}"
      if [[ ${#words[@]} -lt 2 || "${words[1]}" == *[\$\`]* ]]; then
        block "resets the privacy grants of every app (tccutil reset with no bundle ID, or with a bundle ID that holds \$ or a backtick)" \
          "Reset only the copy of the check: scripts/verify-copy.sh stop runs tccutil reset All with the copy ID, and scripts/verify-copy.sh id prints it."
      fi
    done
  done < <(sed -E 's/[0-9]*>&[0-9-]*//g' <<< "$NORMALIZED")
fi

for pattern in "${PUSH_PATTERNS[@]}"; do
  if matches "$pattern" "$PUSH_TEXT" || matches "$pattern" "$GIT_LINES"; then
    block "matches '$pattern'"
  fi
done
for pattern in "${DANGEROUS_PATTERNS[@]}"; do
  if matches "$pattern" "$NORMALIZED" || matches "$pattern" "$GIT_LINES"; then
    block "matches '$pattern'"
  fi
done
for pattern in "${OPTION_PATTERNS[@]}"; do
  if matches "$pattern" "$GIT_LINES"; then
    block "matches '$pattern'"
  fi
done
# Only the user writes git config, and the user rule allows no signing bypass. The rule reads the
# whole command text, heredoc bodies included, joined as the shell joins it (join_lines with no
# space). A command of the chain blocks when, with each quote and backslash removed, it names
# commit.gpgsign or tag.gpgsign (any case) and is not a search (rg or grep with no --pre, as the
# core.hooksPath rule passes it) or a git config read with no value. The read form matches the line
# with its quotes, so a quoted word after the key is a value; it may end in redirects, and >&N and &>
# lose their & before the split. A command also blocks when it removes or renames the commit or tag
# section (a space or a redirect ends the option word). A prefix of --no-gpg-sign from --no-g on
# blocks anywhere in the text, quoted data and heredoc bodies included.
sign_raw="$(join_lines "$COMMAND" '')"
sign_flat="$(no_quotes_or_backslashes "$sign_raw")" || exit 3
if [[ "$sign_flat" == *[Gg][Pp][Gg][Ss][Ii][Gg][Nn]* || "$sign_flat" == *--no-g* || "$sign_flat" == *-section* ]]; then
  sign_key='([Cc][Oo][Mm][Mm][Ii][Tt]|[Tt][Aa][Gg])\.[Gg][Pp][Gg][Ss][Ii][Gg][Nn]'
  sign_opt='(^|[^[:alnum:]_-])--no-g(p(g(-(s(i(g(n)?)?)?)?)?)?)?([^[:alnum:]_-]|$)'
  sign_section='re(move|name)-section([<>][^ ]*)?( +[^ ]+)* +([Cc][Oo][Mm][Mm][Ii][Tt]|[Tt][Aa][Gg])([^[:alnum:]_.-]|$)'
  sign_redir=' +[0-9]*(>>?|<) *[^] ;&|<>()`$\'\''"]+'
  sign_read="^ *git( +-C +[^ ]+)* +config( +get)?( +--(local|global|worktree|get|get-all|show-origin))* +($sign_key|\"$sign_key\"|'$sign_key')($sign_redir)* *\$"
  sign_searches=1
  [[ "$sign_raw" =~ $hooks_pipe ]] && sign_searches=0
  sign_hit=0
  [[ "$sign_flat" =~ $sign_opt ]] && sign_hit=1
  while ((!sign_hit)) && IFS= read -r line; do
    sign_line="$line"
    if [[ "$line" == *[\'\"\\]* ]]; then sign_line="$(no_quotes_or_backslashes "$line")" || exit 3; fi
    ((sign_searches)) && [[ "$line" =~ $hooks_search && ! "$sign_line" =~ $hooks_pre ]] && continue
    [[ ( "$sign_line" =~ $sign_key && ! "$line" =~ $sign_read ) || "$sign_line" =~ $sign_section ]] && sign_hit=1
  done < <(command_lines "$(sed -E 's/[0-9]*>&[0-9-]*//g; s/(^|[^&])&>/\1>/g' <<< "$sign_raw")")
  ((sign_hit)) && block "names commit.gpgsign or tag.gpgsign outside a search or a git config read, removes or renames the commit or tag section, or has a prefix of --no-gpg-sign" \
    "The user rule allows no form that turns off commit or tag signing, whatever the signing state of the repo, and only the user writes git config. If a commit fails to sign, stop and report the error. To read the key, use git config --get commit.gpgsign. To search for it, use rg 'commit[.]gpgsign'."
fi
# A '.' or './' path after any unquoted words resets each file of the tree. Misses: the pathspec :/, a
# glob, .., a quoted word before the '.', and a '.' before ) or a lone &.
dot_re="git (checkout|restore)( [^ '\"]+)* \\./?( |\$)"
if matches "$dot_re" "$NORMALIZED" || matches "$dot_re" "$GIT_LINES"; then
  block "resets each file of the tree (the path '.')" "Name each file: git restore --staged <path> unstages it, and git checkout HEAD -- <path> resets it."
fi
# All worktrees share one stash list, and no agent can drop an entry (drop and clear block above), so
# each form that applies an entry or makes one blocks (AGT-154). stash_git: git, its global options
# (-C <path>, --no-pager, --git-dir=<path>, a quoted path too), and the stash word.
stash_opt="[[:space:]]+((-[Cc]|--(git-dir|work-tree|namespace|config-env))[[:space:]]+(\"[^\"]*\"|'[^']*'|[^[:space:]]+)|-[^[:space:]]+)"
stash_git="(^|[^[:alnum:]_.-])git($stash_opt)*[[:space:]]+stash"
stash_route="To check the base, use the base argument of the script or a detached worktree (git worktree add --detach <run>/base origin/main), and remove it after the check with git worktree remove <run>/base. To save a change, write git diff --binary HEAD -- <path> > <run>/x.patch and copy each untracked file. Then reset the file to HEAD with git checkout HEAD -- <path> (a staged new file: git restore --source=HEAD --staged --worktree -- <path>), do the work, then apply the patch with git apply (a staged change comes back unstaged). Name each file, never '.'. To search for a stash form, use a pattern that is not the bare form (git stash[ ]push)."
# The entry that pop, apply, or branch takes can hold the work of another worktree. As the rows
# above, the rule matches quoted text too, and a quoted subcommand (git stash "pop"). It also reads
# the chain text, which keeps a quoted -C path whole (git -C "/a b" stash pop).
stash_apply_re="$stash_git [\"']?(pop|apply|branch)([^A-Za-z0-9_-]|\$)"
if matches "$stash_apply_re" "$NORMALIZED" || matches "$stash_apply_re" "$chained" || matches "$stash_apply_re" "$GIT_LINES"; then
  block "applies a stash entry, and all worktrees share one stash list" "$stash_route"
fi
# A form makes an entry when stash ends the command or comes before a flag, a redirect, or push, save,
# store, or import (quoted too). The rule reads the chain text with each separator inside a quoted
# string masked, so a search for "git stash|x" passes and git stash|cat blocks, and it reads each
# shell -c body again. echo 'git stash' passes; quoted text that names a subcommand (echo 'git stash push')
# blocks. An autostash keeps its entry at a conflict, so these block too: --autostash after git, and
# each prefix that git takes for it (from --au after merge or pull, from --autost after any other word;
# rebase refuses --au to --autos as ambiguous with --autosquash), and a true rebase.autoStash,
# merge.autoStash, or pull.autoStash in -c or git config (-f <file> too, any case). The autostash rule
# reads each command of the chain text with the quoted separators masked and each ' and " removed, so
# -c rebase.autoStash="true" blocks. Only a search outside git passes (rg -- --autostash); git grep,
# git log -S, and a -m text that name the flag block.
# Misses: a script file (bash <file>), an interpreter call, eval, xargs, GIT_CONFIG_PARAMETERS,
# --config-env of an autoStash key, git stash show -p into git apply, a stash ref as the source of
# checkout, restore, or cherry-pick, an alias whose value is stash, and each caller that is not a
# Claude tool call.
stash_entry_re="$stash_git([[:space:]]*(\$|[;&|)}>\`])|[[:space:]]+([0-9]*[<>]|-|[\"']?(push|save|store|import)([^A-Za-z0-9_-]|\$)))"
stash_shell_c="(^|[^[:alnum:]_.-])([^[:space:]]*/)?(ba|z|da|k)?sh([[:space:]]+-[A-Za-z]+)*[[:space:]]+-[A-Za-z]*c[A-Za-z]*[[:space:]]+[\"']"
# stash_makes_entry <text>: 0 when a command of the text, or of a shell -c body in it, makes an entry.
stash_makes_entry() {
  local masked kept head at=0 len
  masked="$(mask_quoted_data <<< "$1")" || exit 2
  matches "$stash_entry_re" "$masked" && return 0
  [[ "$masked" =~ $stash_shell_c ]] || return 1
  kept="$(mask_quoted_data keep <<< "$1")" || exit 2
  while [[ "${kept:at}" =~ $stash_shell_c ]]; do
    head="${kept:at}"
    head="${head%%"${BASH_REMATCH[0]}"*}"
    at=$((at + ${#head} + ${#BASH_REMATCH[0]} - 1))
    bg_body "${kept:at}"
    len=$body_len
    stash_makes_entry "$body" && return 0
    at=$((at + len))
  done
  return 1
}
stash_key="([Rr][Ee][Bb][Aa][Ss][Ee]|[Mm][Ee][Rr][Gg][Ee]|[Pp][Uu][Ll][Ll])\.[Aa][Uu][Tt][Oo][Ss][Tt][Aa][Ss][Hh]"
stash_true="([Tt][Rr][Uu][Ee]|[Yy][Ee][Ss]|[Oo][Nn]|1)"
stash_au="--au(t(o(s(t(a(s(h)?)?)?)?)?)?)?([^A-Za-z0-9_-]|\$)"
autostash_re="(^|[^[:alnum:]_.-])git([[:space:]].*)?[[:space:]](--autost(a(s(h)?)?)?([^A-Za-z0-9_-]|\$)|(merge|pull)([[:space:]].*)?[[:space:]]$stash_au|-c[[:space:]]+$stash_key(=$stash_true)?([[:space:]]|\$)|config([[:space:]]+(set|(-f|--file)[[:space:]]+[^[:space:]]+|-[^[:space:]]+))*[[:space:]]+$stash_key[[:space:]]+$stash_true([[:space:]]|\$))"
if [[ "$chained" == *stash* ]] && { stash_makes_entry "$chained" || matches "$stash_entry_re" "$GIT_LINES"; }; then
  block "makes a stash entry that no agent can drop, and all worktrees share one stash list" "$stash_route"
fi
auto_hint="--[Aa][Uu]|[Aa][Uu][Tt][Oo][Ss]"
if [[ "$joined" =~ $auto_hint ]]; then
  auto_text="$(split_chain "$(mask_quoted_data <<< "$(tr -s '\t ' '  ' <<< "$joined")")")"
  auto_text="$(no_quotes "$auto_text")" || exit 3
  if matches "$autostash_re" "$auto_text"; then
    block "makes a stash entry at a conflict (autostash) that no agent can drop, and all worktrees share one stash list" \
      "Commit or save the change first, then run the command again with no --autostash and no autoStash key. $stash_route"
  fi
fi

# The main checkout stays on main: a second agent that finds another branch there commits to it by
# mistake. A git checkout or git switch in a main checkout (its git dir is its common git dir)
# blocks when it makes a branch (-b, -B, --orphan; -c, -C for switch), detaches (--detach; -d for
# switch), tracks (-t, --track), goes to -, or goes to a local branch other than main. A name that
# only a remote has blocks too (git makes the local branch), unless --no-guess is set. A git checkout
# of another commit (a sha, a tag, origin/<b>, HEAD~1) detaches, so it blocks; git switch refuses
# such a name and passes. gh pr checkout and gh co (also gh -R <repo> pr checkout) block. A -- , -p,
# or a second word is a file restore. The tree is the last -C dir of the git command, else the last
# cd dir before it, else the cwd of the hook input. A dir with a variable, a substitution, or a glob
# leaves the tree unknown, and an unknown tree passes. The text read is the joined command, so the
# -C drop of join_text does not hide the tree. The gh call blocks only at the start of a command.
# Misses: a name or a dir from a variable, a gh alias other than co, a wrapper word (nice, xargs),
# a shell -c string, and a command that moves HEAD with no checkout or switch word (git
# symbolic-ref HEAD, git reset to another branch, git rebase). sw_dir is defined above the release rule.
sw_is_main_checkout() { # <dir>
  local git_dir common_dir
  { read -r git_dir && read -r common_dir; } < <(git -C "$1" rev-parse --path-format=absolute --git-dir --git-common-dir 2> /dev/null)
  [[ -n "$git_dir" && "$git_dir" == "$common_dir" ]]
}
sw_moves_branch() { # <tree> <checkout|switch> <words after the command>: 0 when the branch moves
  local tree="$1" kind="$2" w name pos=() make=0 detach=0 restore=0 guess=1
  shift 2
  for w in "$@"; do
    [[ "$w" =~ ^[0-9]*[\<\>] || "$w" == '&>'* ]] && continue
    [[ "$w" =~ $sw_quoted_re ]] && w="${BASH_REMATCH[2]}${BASH_REMATCH[3]}"
    case "$w" in
      -- | -p | --patch) restore=1 ;;
      --orphan* | -t | --track | --track=*) make=1 ;;
      --no-guess) guess=0 ;;
      -b* | -B*) [[ "$kind" == checkout ]] && make=1 ;;
      -c* | -C* | --create* | --force-create*) [[ "$kind" == switch ]] && make=1 ;;
      --detach) detach=1 ;;
      -d) [[ "$kind" == switch ]] && detach=1 ;;
      -) pos+=(-) ;;
      -*) ;;
      *) pos+=("$w") ;;
    esac
  done
  ((make || detach)) && return 0
  ((restore || ${#pos[@]} != 1)) && return 1
  name="${pos[0]}"
  [[ "$name" == - ]] && return 0
  [[ "$name" =~ ^[A-Za-z0-9._/@+~^{}-]+$ && "$name" != main && "$name" != HEAD && "$name" != @ ]] || return 1
  git -C "$tree" rev-parse --verify -q "refs/heads/$name" > /dev/null 2>&1 && return 0
  # A name that only a remote has: git makes the local branch and switches to it.
  ((guess)) && [[ -n "$(git -C "$tree" for-each-ref --count=1 --format=x "refs/remotes/*/$name" 2> /dev/null)" ]] && return 0
  # git checkout of any other commit (a sha, a tag, origin/<b>, HEAD~1) detaches; git switch refuses it.
  [[ "$kind" == checkout ]] && git -C "$tree" rev-parse --verify -q "$name^{commit}" > /dev/null 2>&1
}
if [[ "$joined" == *checkout* || "$joined" == *switch* || "$joined" == *'gh '* ]]; then
  sw_gh_flag=' +(-R|--repo) +[^ ]+| +--repo=[^ ]+'
  sw_gh_re="^[[:space:]({]*([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]+ +|env +|time +|command +|! +|(if|then|do|else|elif|while|until) +)*gh($sw_gh_flag)* +(pr($sw_gh_flag)* +checkout|co)( |\$)"
  sw_git_re='(^|[^[:alnum:]_.-])git((( +-C +[^ ]+)|( +-c +[^ ]+))*) +(checkout|switch)( +(.*))?$'
  sw_cd_re='^[ ({]*cd +([^ ]+)( |$)'
  sw_way="The main checkout stays on main. Make a worktree for the branch with git worktree add -b <branch> ../<folder> <base>, and work in that folder."
  sw_cwd="$(plutil -extract cwd raw -o - "$input" 2> /dev/null)"
  sw_base="$sw_cwd"
  while IFS= read -r line; do
    if [[ "$line" == ')' ]]; then
      sw_base="$sw_cwd"
    elif [[ "$line" =~ $sw_cd_re ]]; then
      sw_base="$(sw_dir "$sw_base" "${BASH_REMATCH[1]}")"
    elif [[ "$line" =~ $sw_gh_re ]]; then
      if [[ -n "$sw_base" ]] && sw_is_main_checkout "$sw_base"; then
        block "changes the branch of the main checkout (gh pr checkout makes a local branch and switches to it)" "$sw_way"
      fi
    elif [[ "$line" =~ $sw_git_re ]]; then
      sw_tree="$sw_base" sw_kind="${BASH_REMATCH[6]}"
      read -ra sw_opts <<< "${BASH_REMATCH[2]}"
      read -ra sw_args <<< "${BASH_REMATCH[8]}"
      for ((i = 0; i + 1 < ${#sw_opts[@]}; i++)); do
        [[ "${sw_opts[i]}" == -C ]] && sw_tree="$(sw_dir "$sw_tree" "${sw_opts[i + 1]}")"
      done
      if [[ -n "$sw_tree" ]] && sw_is_main_checkout "$sw_tree" &&
        sw_moves_branch "$sw_tree" "$sw_kind" "${sw_args[@]}"; then
        block "changes the branch of the main checkout" "$sw_way"
      fi
    fi
  done < <(tr -s '\t ' '  ' <<< "$joined" | awk '{ gsub(/&&|\|\||[;|&]/, "\n"); gsub(/\)/, "\n)\n"); print }')
fi

# A pull request merges only through scripts/land.sh. The hook sees only the Bash command text, so
# the gh call inside land.sh passes. The api path blocks with a PUT only (the GET is a read); a query
# or an alias can hold ; or |, so those two forms read the text before the chain split. The route
# (a command that starts with scripts/land.sh or git commit, after NAME=value, env, and with-lock.sh
# words) may hold merge words in its title or message, so the rule skips it, unless it has a
# substitution. A ; or | inside its quotes splits it, and the rest blocks.
route='^ *(\{ )?([A-Za-z_][A-Za-z0-9_]*=[^ ]+ |env |[^ ]*with-lock\.sh )*(\./)?(scripts/land\.sh|git commit)( |$)'
is_route() { [[ "$1" =~ $route && "$1" != *'$('* && "$1" != *'`'* && "$1" != *'<('* ]]; }
merge_text=""
while IFS= read -r line; do is_route "$line" || merge_text+="$line"$'\n'; done <<< "$NORMALIZED"
flat="$(printf '%s' "$UNSPLIT" | LC_ALL=C tr '\n' ' ')" || exit 3
if [[ "$NORMALIZED" != *$'\n'* ]] && is_route "$UNSPLIT"; then flat=""; fi
# Drop the repo flags of gh (-R <repo>, --repo <repo>) before or after pr, api, or alias, so
# `gh -R o/r pr merge` reads as `gh pr merge`. One pass drops the flags of one position.
drop_repo_flags() {
  local text="$1" next
  [[ "$text" == *gh* ]] || { printf '%s\n' "$text"; return; }
  while next="$(sed -E 's/(^|[^[:alnum:]_-])(gh( +(pr|api|alias))?)( +(-R[ =]?|--repo[ =])[^ ]+)+/\1\2/g' <<< "$text")"; [[ "$next" != "$text" ]]; do text="$next"; done
  printf '%s\n' "$text"
}
merge_text="$(drop_repo_flags "$merge_text")"
flat="$(drop_repo_flags "$flat")"
# merge_put <text>: 0 when a line is a gh api call to a pulls/<n>/merge path with a PUT (any case).
merge_put() {
  local line api_re='gh api .*pulls/[^/ ]+/merge' put_re='(-[Xx] ?[Pp][Uu][Tt]|--[Mm][Ee][Tt][Hh][Oo][Dd][ =][Pp][Uu][Tt])'
  while IFS= read -r line; do
    [[ "$line" =~ $api_re && "$line" =~ $put_re ]] && return 0
  done <<< "$1"
  return 1
}
if matches 'gh pr merge( |$)' "$merge_text" ||
  merge_put "$merge_text" ||
  matches 'gh api .*(mergePullRequest|enablePullRequestAutoMerge)' "$flat" ||
  matches 'gh alias set .*(pr merge|pulls/[^/ ]+/merge|mergePullRequest|enablePullRequestAutoMerge)' "$flat"; then
  block_merge
fi

# A release tag comes only from scripts/tag-release.sh, which checks the version order against the
# tags of origin and removes its own stale local tag. A git tag command at a command start with an
# argument blocks, unless it lists or verifies the tags (tag_reads) and makes, deletes, or moves
# none. A push of --tags, refs/tags/, or a v<digit> name blocks.
tag_way="Tag a release with scripts/tag-release.sh <version> <commit> <message>: only the tags of origin decide a refusal, and the script removes its own stale local tag."
# tag_reads <arguments of git tag>: 0 when they only list or verify tags. -l, --list, --points-at,
# --contains, --merged, -n, and -v list or verify with a name too. --sort, --format, and --column
# make a tag when a name follows and no list flag does, so they read only with no name.
tag_reads() {
  local rest="$1" word
  local change_re='(^| )(-[a-zA-Z]*[adsfmF][a-zA-Z]*|--delete|--annotate|--sign|--force|--message|--file)( |=|$)'
  local list_re='(^| )(-l[n0-9]*|--list|--points-at|--contains|--no-contains|--merged|--no-merged|-n[0-9]*|-v|--verify)( |=|$)'
  local format_re='(^| )--(sort|format|column)( |=|$)'
  [[ "$rest" =~ $change_re ]] && return 1
  [[ "$rest" =~ $list_re ]] && return 0
  rest="$(sed -E "s/--(sort|format)=(\"[^\"]*\"|'[^']*')//g" <<< "$rest")"
  for word in $rest; do [[ "$word" == -* ]] || return 1; done
  [[ "$rest" =~ $format_re ]]
}
tag_push_re="(^|[ (])git push( .*)? (--tags|[^ ]*refs/tags/|[\"']?v[0-9])"
while IFS= read -r line; do
  if [[ "$line" =~ (^|[ \(])git\ tag(\ |$)(.*) ]]; then
    rest="${BASH_REMATCH[3]}"
    if [[ "$rest" == *[!\ ]* ]] && ! tag_reads "$rest"; then
      block "makes, deletes, or moves a tag by hand" "$tag_way"
    fi
  fi
  if [[ "$line" =~ $tag_push_re ]]; then
    block "pushes a tag by hand" "$tag_way"
  fi
done <<< "$NORMALIZED"$'\n'"$(LC_ALL=C sed -nE '/git (tag|push)/p' <<< "$GIT_LINES")"

# A note of the release rule reaches the model only as additionalContext: stderr at exit 0 does not.
if [[ -n "$release_note" ]]; then
  t="${release_note//\\/\\\\}" t="${t//\"/\\\"}" t="${t//$'\n'/\\n}"
  # A description can hold any control byte (a CR too), and JSON allows none of them raw.
  for c in {1..31}; do
    ((c == 10)) && continue
    ch="$(printf "\\$(printf %03o "$c")")"
    t="${t//"$ch"/$(printf '\\u%04x' "$c")}"
  done
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":"%s"}}\n' "$t"
fi
exit 0
