#!/bin/bash
# PreToolUse hook for the tools that brief an agent: Agent (field prompt), SendMessage (field
# message), and mcp__t3-code__delegate_task (field task). Exit 2 blocks the call and shows the
# message to the agent.
# - An Agent call with isolation "worktree" is refused. Such a worktree does not fit the file and
#   git layout of a deliver run, and its creation set the absolute hooks path of the main checkout
#   in the shared git config, so each commit in each worktree was refused until `make setup` ran
#   again. The isolation field of delegate_task is a T3 worktree, so it passes.
# - A delegate_task with role review, or with a title of three parts split by / (<run>/<gate>/<lens>),
#   is refused when its isolation is not worktree (absent or shared): the session would run in the
#   main checkout, where it can read the ledger and earlier reviews, and free-lens-reads.sh voids its
#   result (docs/workflow/model-routing.md, Free jobs).
# - The hook refuses a SendMessage resume of an agent of the session (meta file finished true) at 60
#   active minutes or more (agent-clock.sh --minutes) or over 150000 tokens of last context, because
#   such a resume costs more than a new agent (docs/workflow/model-routing.md). The files are
#   <transcript_path without .jsonl>/subagents/agent-<to>.jsonl and .meta.json, and the context is the
#   input, cache creation, and cache read tokens of the last assistant line with a usage object whose
#   model is not <synthetic> and whose sum is over 0 (Claude Code writes a <synthetic> line with
#   usage 0 after an API error, so the context of a full agent would read as 0). A to
#   with a character other than a letter, a digit, _, or -, a missing file, and a failed meta read
#   pass. Each limit stands on its own read: a failed minutes or context read turns off only its own
#   limit and prints a note, and so does a meta with no finished key whose agent transcript is over
#   15 min old, because the layout may have changed. A refusal holds its notes on stderr; with no
#   refusal, the notes go to stdout as one PreToolUse additionalContext object.
# - A brief whose text holds a git commit -F or --file path other than .scratchpads/commit-msg.txt
#   or - (stdin) is refused: the agent would commit with the message file of another work tree
#   (git-guardrails.sh blocks that path in a Bash command), also a file of the run folder or a
#   placeholder (-F <file>). The match is that of git-guardrails.sh (commit-files.awk, which has the
#   rules): the message-file option after each git commit of a line (-F in a short-option cluster
#   that ends in F, such as -aF, or --fil or --file with = or a space), so a later -F of another
#   command does not count, and text inside a quoted string is data; git -C <dir> and -c <key=value>
#   go first. A commit with more than one such option is refused, because git reads the last one,
#   and so is -F - with a < file or a pipe on its left. Then backticks, < and > go. An empty value
#   or a lone quote (`git commit -F` in backticks) passes. The leading quotes and the trailing
#   ) ; : . , and quotes go before the comparison, so -F "" is refused.
# - A brief that names a lock step is refused while a release call (a push check, a land, or make
#   dmg) holds the build lock or waits first for it, while a bench (bench.sh,
#   bench-pairs.sh, make bench), a mutation pass, a flake loop, or a stress lane
#   (scripts/test-stress.sh) holds the build lock, or while a bench marker is live, because the
#   agent would wait for the lock on its 90 min clock. A lock step is
#   with-lock.sh, a make target that takes the lock, a script that takes the lock itself, or swift
#   build, test, or run (AGENTS.md, Commands). The state comes from scripts/with-lock.sh
#   --long-holder. An exit other than 0 or 1 of that query refuses the brief too, and names the
#   status, because a pass would turn the guard off with no message. A line that starts with Build
#   lock: none (after spaces and one -, *, or > marker) passes a brief of an agent that runs no
#   with-lock.sh step, and the query is not asked. Misses: a bench that waits for the lock (a
#   waiting marker holds only the tree), and a foreground call of the lead or
#   scripts/eval/agent-tasks.sh that starts beside a live lock-step agent; the release-wait rule of
#   git-guardrails.sh reads only a background call of the lead, and long_words of
#   scripts/lock-words.sh does not list agent-tasks.sh.
# - A brief that tells the agent to run a hook test with bare bash is refused, because git-guardrails.sh
#   blocks bash <path>.test.sh outside .scratchpads/. Code form: the brief names a shell word of the
#   git-guardrails.sh block set (sh, bash, zsh, or dash, with an optional path and flags other than -n;
#   after a start or a character that is no letter, digit, _, ., /, or -) and then <path>.test.sh with a
#   path that has no < or > and is not under .scratchpads/. Sentence form: a line names .test.sh and the
#   words directly with bash. A match passes when no, not, or never comes before it in its clause, or
#   when is blocked or blocks is in its clause (a clause starts after ". ", ;, :, ,, (, or ), or at the
#   line start, and ends at the next of them), and a line that names with-lock.sh make test-hooks passes.
# - A delegate_task whose target providerInstanceId or model equals the name of a line of
#   dirigible-provider-limits in the git common dir is refused while now is before the reset of that
#   line. A line is <name><TAB><reset UTC, YYYY-MM-DDTHH:MM>, and scripts/provider-limit.sh writes
#   it. The reset is the start of that minute. PROVIDER_LIMIT_NOW (epoch seconds) sets now. A line
#   that is not in that form, and a missing file, let the call pass; the hook prints a note for the
#   line.
# - A brief that names a review-plan-<n>.md or review-diff-<n>.md file of the open run of the hook
#   cwd (open_run of open-run.py) is refused while scripts/check-plan.sh <run folder> exits 1, so no
#   fixer starts on review items with no Invariant or Siblings field. Each exit 1 of check-plan.sh
#   blocks, whatever rule it names; the block text prints each `check-plan:` line (the whole output
#   when none). The lead writes the review fields itself, so a repair brief is refused too. The folder of a name is its path (absolute, or
#   relative to the cwd); a bare name takes each .scratchpads/runs/<slug> folder of the same text. An
#   exit other than 0 or 1 of check-plan.sh lets the brief pass, with a note. This hook holds the plan
#   gate; at the code gate, log-decision.sh refuses the phase 6 row until check-plan.sh exits 0.
# - An Agent, SendMessage, or delegate_task brief that this hook passes and that names a lock step,
#   with no Build lock: none line, gets a record file in dirigible-lock-agents of the git common dir
#   (or $DIRIGIBLE_LOCK_AGENTS). Its name is the tool_use_id (<epoch>-<pid> when that is empty or
#   holds another character than a letter, a digit, _, or -), and its one line is <epoch> <tool> <key>
#   <transcript_path> <description>, tab-separated: the key is the tool_use_id of an Agent or
#   delegate_task call or the to of a SendMessage; the description of a delegate_task is its title.
#   delegate-record.sh puts the taskId of the call in the key, and removes the record at the end of
#   the child. Each write removes the record files over 24 h old. The release-wait rule of
#   git-guardrails.sh (AGT-152) reads them.

# plutil reads JSON and ships with every macOS; jq does not ship with macOS 14.
input="$(mktemp)"
trap 'rm -f "$input"' EXIT
cat > "$input"
tool="$(plutil -extract tool_name raw -o - "$input" 2>/dev/null)"
case "$tool" in
  SendMessage) field=message ;;
  mcp__t3-code__delegate_task) field=task ;;
  *) field=prompt ;;
esac
isolation="$(plutil -extract tool_input.isolation raw -o - "$input" 2>/dev/null)"
if [[ "$tool" != mcp__t3-code__delegate_task && "$isolation" == worktree ]]; then
  echo "BLOCKED by .claude/hooks/agent-guard.sh: an Agent call with isolation \"worktree\". Make the worktree yourself with git worktree add -b <branch> ../<folder> <base>, give the agent that folder in its brief, and call the agent with no isolation." >&2
  exit 2
fi
if [[ "$tool" == mcp__t3-code__delegate_task && "$isolation" != worktree ]]; then
  role="$(plutil -extract tool_input.role raw -o - "$input" 2>/dev/null)"
  title="$(plutil -extract tool_input.title raw -o - "$input" 2>/dev/null)"
  if [[ "$role" == review || "$title" =~ ^[^/]+/[^/]+/[^/]+$ ]]; then
    echo "BLOCKED by .claude/hooks/agent-guard.sh: a delegate_task with role \"review\" or a <run>/<gate>/<lens> title (here: role \"$role\", title \"$title\") needs isolation: \"worktree\". With no worktree the session runs in the main checkout, and free-lens-reads.sh voids its result. Call it again with isolation: \"worktree\" (docs/workflow/model-routing.md, Free jobs). A job that is no review takes a title that does not have three parts split by /." >&2
    exit 2
  fi
fi
if [[ "$tool" == SendMessage ]]; then
  to="$(plutil -extract tool_input.to raw -o - "$input" 2>/dev/null)"
  session="$(plutil -extract transcript_path raw -o - "$input" 2>/dev/null)"
  agent="${session%.jsonl}/subagents/agent-$to"
  notes=""
  if [[ "$to" =~ ^[A-Za-z0-9_-]+$ && "$session" == *.jsonl && -f "$agent.jsonl" && -f "$agent.meta.json" ]]; then
    if finished="$(plutil -extract finished raw -o - "$agent.meta.json" 2>/dev/null)"; then
      if [[ "$finished" == true ]]; then
        minutes="$("$(dirname "$0")/agent-clock.sh" --minutes "$agent.jsonl" < /dev/null)"
        context="$(python3 -I -c '
import json, sys
for line in reversed(open(sys.argv[1], encoding="utf-8", errors="replace").readlines()):
    if "\"usage\"" not in line or "\"type\":\"assistant\"" not in line:
        continue
    try:
        message = json.loads(line)["message"]
        tokens = sum(int(message["usage"].get(k) or 0) for k in ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"))
    except (ValueError, KeyError, TypeError, AttributeError):
        continue
    if message.get("model") != "<synthetic>" and tokens > 0:
        print(tokens)
        break
' "$agent.jsonl" 2>/dev/null)"
        over=""
        if [[ "$minutes" =~ ^[0-9]+\.[0-9]$ ]]; then
          minutes_text="agent $to has run $minutes active minutes"
          (( ${minutes%.*} >= 60 )) && over=1
        else
          minutes_text="the active minutes of agent $to cannot be read"
          notes+="agent-guard.sh could not check the resume of $to against the 60-minute limit: .claude/hooks/agent-clock.sh --minutes printed no active minutes for $agent.jsonl."$'\n'
        fi
        if [[ -n "$context" ]]; then
          context_text="its last context is $context tokens"
          (( context > 150000 )) && over=1
        else
          context_text="its last context cannot be read"
          notes+="agent-guard.sh could not check the resume of $to against the 150000-token limit: $agent.jsonl has no assistant line of a model reply with a usage object that the hook can read, so the transcript layout may have changed."$'\n'
        fi
        if [[ -n "$over" ]]; then
          { echo "BLOCKED by .claude/hooks/agent-guard.sh: $minutes_text (limit 60), and $context_text (limit 150000), so a resume costs more than a new agent (docs/workflow/model-routing.md). Do not resume it: the lead applies plan gate fixes, and a new agent of the slice model takes code gate fixes and slice work, with the handoff in run.md."
            printf '%s' "$notes"; } >&2
          exit 2
        fi
      fi
    elif [[ -n "$(find "$agent.jsonl" -mmin +15 2>/dev/null)" ]]; then
      notes="agent-guard.sh could not check the resume of $to: $agent.meta.json has no finished key, and the agent transcript is over 15 min old, so the meta layout may have changed."
    fi
    # A note reaches the model only as additionalContext: stderr at exit 0 does not.
    if [[ -n "$notes" ]]; then
      t="${notes%$'\n'}" t="${t//\\/\\\\}" t="${t//\"/\\\"}" t="${t//$'\n'/\\n}"
      for c in {1..31}; do
        ((c == 10)) && continue
        ch="$(printf "\\$(printf %03o "$c")")"
        t="${t//"$ch"/$(printf '\\u%04x' "$c")}"
      done
      printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":"%s"}}\n' "$t"
    fi
  fi
fi
if [[ "$tool" == mcp__t3-code__delegate_task ]] \
  && common="$(git -C "$(dirname "$0")" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" \
  && limits="$common/dirigible-provider-limits" && [[ -f "$limits" ]]; then
  provider="$(plutil -extract tool_input.target.providerInstanceId raw -o - "$input" 2>/dev/null)"
  model="$(plutil -extract tool_input.target.model raw -o - "$input" 2>/dev/null)"
  now="${PROVIDER_LIMIT_NOW:-$(date +%s)}"
  while IFS= read -r line || [[ -n "$line" ]]; do
    name="${line%%$'\t'*}"
    [[ -n "$name" && ( "$name" == "$provider" || "$name" == "$model" ) ]] || continue
    reset="${line#*$'\t'}"
    if [[ "$line" == *$'\t'* && "$reset" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}$ ]] \
      && reset_at="$(date -j -u -f %Y-%m-%dT%H:%M:%S "$reset:00" +%s 2>/dev/null)" \
      && [[ "$(date -u -r "$reset_at" +%Y-%m-%dT%H:%M)" == "$reset" ]]; then
      if (( now < reset_at )); then
        echo "BLOCKED by .claude/hooks/agent-guard.sh: the provider $name hit a rate limit, and its reset is at $reset UTC ($limits). This job has no result: log a decisions.tsv row with the result skipped: rate limit, and do not wait." >&2
        exit 2
      fi
    else
      echo "agent-guard.sh: $limits has a line for $name that is not <name><TAB><YYYY-MM-DDTHH:MM> of a real UTC time. The hook ignores it." >&2
    fi
  done < "$limits"
fi
text="$(plutil -extract "tool_input.$field" raw -o - "$input" 2>/dev/null)"
if grep -qE 'review-(plan|diff)-[0-9]+\.md' <<< "$text"; then
  # Prints "<open run folder><TAB><name>" for the first review file name of the text in the open run.
  named="$(python3 -I -c '
import importlib.util, os, re, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("open_run", os.path.join(sys.argv[1], "open-run.py"))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
cwd = sys.argv[2]
found = module.open_run(cwd) if cwd else None
if not found:
    sys.exit(0)
run = os.path.realpath(found[0])
text = sys.stdin.read()
word = r"[^\s`\x27\"()<>\[\]]"
folders = [f.rstrip(".,;:") for f in re.findall(word + r"*\.scratchpads/runs/[^\s/`\x27\"()<>\[\]]+", text)]
for name in re.finditer(r"(?<!" + word + r")((?:" + word + r"*/)?)(review-(?:plan|diff)-[0-9]+\.md)(?![A-Za-z0-9_-])", text):
    for folder in [name.group(1)] if name.group(1) else folders:
        if os.path.realpath(os.path.join(cwd, folder)) == run:
            print(run + "\t" + name.group(0))
            sys.exit(0)
' "$(dirname "$0")" "$(plutil -extract cwd raw -o - "$input" 2>/dev/null)" <<< "$text")"
  if [[ -n "$named" ]]; then
    folder="${named%%$'\t'*}"
    out="$("$(dirname "$0")/../../scripts/check-plan.sh" "$folder" 2>&1)"
    code=$?
    if [[ $code -eq 1 ]]; then
      { echo "BLOCKED by .claude/hooks/agent-guard.sh: the brief names ${named#*$'\t'} of the open run $folder, and scripts/check-plan.sh $folder exits 1:"
        grep '^check-plan:' <<< "$out" || echo "$out"
        echo "Fix what scripts/check-plan.sh names (the lead writes review fields itself, with no agent), then start the agent."; } >&2
      exit 2
    fi
    [[ $code -eq 0 ]] || echo "agent-guard.sh: scripts/check-plan.sh $folder exited $code, so the hook does not check the review fields of the brief." >&2
  fi
fi
# The lock-step lists are in scripts/lock-words.sh, which git-guardrails.sh reads too. They equal
# the Makefile .PHONY line minus the four targets that take no lock and the scripts that AGENTS.md
# says take the lock themselves; git-guardrails.test.sh keeps them equal.
. "$(dirname "$0")/../../scripts/lock-words.sh"
steps="$(sed -E 's/with-lock\.sh +--(builders|release-holder|long-holder)//g' <<< "$text")"
lock_re="with-lock\.sh|(^|[^A-Za-z0-9_-])make([[:space:]]+($lock_make_opt|$lock_make_set|($lock_free_targets)))*[[:space:]]+($lock_targets)([^A-Za-z0-9_-]|\$)|(^|[^A-Za-z0-9_-])($lock_scripts)\.sh|(^|[^A-Za-z0-9_-])swift +($lock_swift)([^A-Za-z0-9_-]|\$)"
lock_brief="" lock_none=""
grep -qE '^[[:space:]]*([-*>][[:space:]]+)?Build lock: none' <<< "$text" && lock_none=1
if grep -qE "$lock_re" <<< "$steps" && [[ -z "$lock_none" ]]; then
  lock_brief=1
  holder="$("$(dirname "$0")/../../scripts/with-lock.sh" --long-holder 2>/dev/null)"
  code=$?
  if [[ $code -eq 0 ]]; then
    echo "BLOCKED by .claude/hooks/agent-guard.sh: a release call (a push check, a land, or make dmg) holds the build lock or waits first for it, a bench, a mutation pass, or a flake loop holds it or has a live bench marker, or a stress lane holds it ($holder), and the brief names a lock step. The agent would wait for the lock on its 90 min clock. Start it after that call ends (scripts/with-lock.sh --builders shows the holder). If the agent runs no with-lock.sh step (a plan, a review, PR text), add the line Build lock: none to the brief, on a line of its own. A with-lock.sh call that prints no lock also waits while this call holds the lock." >&2
    exit 2
  elif [[ $code -ne 1 ]]; then
    echo "BLOCKED by .claude/hooks/agent-guard.sh: scripts/with-lock.sh --long-holder exited $code, so the hook cannot tell whether a long call holds the build lock, and the brief names a lock step. Fix scripts/with-lock.sh, then start the agent. If the agent runs no with-lock.sh step (a plan, a review, PR text), add the line Build lock: none to the brief, on a line of its own." >&2
    exit 2
  fi
fi
# Prints the first bare hook test form of the brief (header bullet). mention(line, pos, len): a no, not, or
# never before the text at pos in its clause, or is blocked or blocks in that clause.
bare="$(awk '
  function mention(line, pos, len,  pre, post, i) {
    pre = tolower(substr(line, 1, pos - 1)); gsub(/\. |[;:,()]/, "\n", pre); sub(/.*\n/, "", pre)
    post = tolower(substr(line, pos + len)); gsub(/\. |[;:,()]/, "\n", post)
    if ((i = index(post, "\n"))) post = substr(post, 1, i - 1)
    return pre ~ /(^|[^a-z])(no|not|never)([^a-z]|$)/ || (pre " " post) ~ /(^|[^a-z])(is blocked|blocks)([^a-z]|$)/
  }
  index($0, "with-lock.sh make test-hooks") { next }
  {
    p = index($0, "directly with bash")
    if (p && index($0, ".test.sh") && !mention($0, p, 18)) { print "directly with bash"; exit }
    rest = $0; off = 0
    while (match(rest, /(^|[^A-Za-z0-9_.\/-])([^ \t`"\047]*\/)?(ba|z|da)?sh([ \t]+-[A-Za-z]+)*[ \t]+[^ \t`"\047]*\.test\.sh/)) {
      m = substr(rest, RSTART, RLENGTH); s = off + RSTART
      if (substr(m, 1, 1) !~ /[A-Za-z0-9_.\/-]/) { m = substr(m, 2); s++ }
      path = m; sub(/^.*[ \t]/, "", path)
      if (m !~ /[ \t]-[A-Za-z]*n/ && path !~ /[<>]/ && path !~ /(^|\/)\.scratchpads\// && !mention($0, s, length(m))) { print m; exit }
      off += RSTART + RLENGTH - 1; rest = substr(rest, RSTART + RLENGTH)
    }
  }' <<< "$text")"
if [[ -n "$bare" ]]; then
  echo "BLOCKED by .claude/hooks/agent-guard.sh: the brief tells the agent to run a hook test with bare bash ($bare). git-guardrails.sh blocks a bare .test.sh run outside .scratchpads/. Tell the agent to run scripts/with-lock.sh make test-hooks HOOK_TESTS=<path>, which takes no build lock and waits behind a release call, or to hand back that exact command. A mention passes with a placeholder path (bash <path>.test.sh), with no, not, or never before it in its clause, or with is blocked or blocks in that clause." >&2
  exit 2
fi
commit_files() {
  awk -v brief=1 -f "$(dirname "$0")/commit-files.awk"
}
# Drop git -C <dir> and -c <key=value> as git-guardrails.sh does, so git -C wt commit reads as git commit.
text="$(sed -E 's/git( +-[Cc] +[^ ]+)+/git/g' <<< "$text")"
while IFS= read -r file; do
  if [[ "$file" == $'\001' ]]; then
    echo "BLOCKED by .claude/hooks/agent-guard.sh: the brief tells the agent to commit with more than one message file option, and git reads the last one. Tell it to write .scratchpads/commit-msg.txt in its work tree and run git commit -F .scratchpads/commit-msg.txt." >&2
    exit 2
  fi
  if [[ "$file" == $'\002' ]]; then
    echo "BLOCKED by .claude/hooks/agent-guard.sh: the brief tells the agent to commit with git commit -F - and a < file or a pipe on stdin, and the file can belong to another work tree. Tell it to write .scratchpads/commit-msg.txt in its work tree and run git commit -F .scratchpads/commit-msg.txt, or to pass the text in a heredoc." >&2
    exit 2
  fi
  file="$(sed -E "s/[\`<>]//g" <<< "$file")"
  [[ -z "$file" || "$file" == "'" || "$file" == '"' ]] && continue
  file="$(sed -E "s/^[\"']+//; s/[);:.,\"']+\$//" <<< "$file")"
  if [[ "$file" != .scratchpads/commit-msg.txt && "$file" != - ]]; then
    echo "BLOCKED by .claude/hooks/agent-guard.sh: the brief tells the agent to commit with git commit -F $file, which can be the message file of another work tree. Tell it to write .scratchpads/commit-msg.txt in its work tree and run git commit -F .scratchpads/commit-msg.txt (or git commit -F - with a heredoc). If the path is only quoted data, put the text in a file in the run folder and name that file in the brief." >&2
    exit 2
  fi
done < <(commit_files <<< "$text")
if [[ -n "$lock_brief" && ( "$tool" == Agent || "$tool" == SendMessage || "$tool" == mcp__t3-code__delegate_task ) ]]; then
  if [[ -n "${DIRIGIBLE_LOCK_AGENTS:-}" ]]; then rec_dir="$DIRIGIBLE_LOCK_AGENTS"
  else rec_dir="$(git -C "$(dirname "$0")" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/dirigible-lock-agents"; fi
  id="$(plutil -extract tool_use_id raw -o - "$input" 2>/dev/null)" || id=""
  [[ "$id" =~ ^[A-Za-z0-9_-]+$ ]] || id="$(date +%s)-$$"
  if [[ "$tool" == Agent ]]; then key="$id" desc="$(plutil -extract tool_input.description raw -o - "$input" 2>/dev/null)"
  elif [[ "$tool" == mcp__t3-code__delegate_task ]]; then key="$id" desc="$(plutil -extract tool_input.title raw -o - "$input" 2>/dev/null)"
  else key="$(plutil -extract tool_input.to raw -o - "$input" 2>/dev/null)" desc="resume $key"; fi
  path="$(plutil -extract transcript_path raw -o - "$input" 2>/dev/null)"
  mkdir -p "$rec_dir" && find "$rec_dir" -type f -mmin +1439 -delete 2>/dev/null
  printf '%s\t%s\t%s\t%s\t%s\n' "$(date +%s)" "$tool" "${key//[$'\t\n']/ }" "$path" "${desc//[$'\t\n']/ }" > "$rec_dir/.$id.tmp" && mv "$rec_dir/.$id.tmp" "$rec_dir/$id"
fi
exit 0
