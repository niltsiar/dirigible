#!/bin/bash
# PreToolUse hook for each tool: refuse the tool calls of a subagent after 90 active minutes
# (AGENT_CLOCK_MIN sets the limit for tests), and after a commit at 60 active minutes or more. A long
# agent costs most of its tokens in replies with a large context, and the lead cannot see its age.
# Exit 2 blocks the call and shows the message to the agent, which writes its handoff in run.md and
# calls SubagentHandback.
# Active minutes are the sum of the gaps between the `timestamp` values of the subagent transcript
# (<session transcript without .jsonl>/subagents/agent-<agent_id>.jsonl), each gap at most 15 min,
# so an idle night counts 15 min. Each gap starts at the greatest timestamp before it, so a line
# with an earlier timestamp (a queued notification) adds no time. The sum is a substring scan of
# each line, not a JSON parse of each line. The hook exits 0 in bash, before Python starts, when
# the input has no "agent_id": the lead never gets a refusal.
# The commit trigger: a Bash call with a git commit segment at 60 or more active minutes, after
# which the HEAD history of its work tree (the cwd of the entry, moved by each `cd <path>` segment
# before the commit and then by the `-C <path>`, `--work-tree=`, or `--git-dir=` of the segment; an
# absolute path wins) holds a commit whose committer time is from 2 s before the call to 2 s after
# its result, and whose author time is within 2 s of that (`--amend`, or a command that sets the
# author date, which is `--date`, GIT_AUTHOR_DATE, or a commit given to `-C`, `-c`,
# `--reuse-message`, or `--reedit-message`: the committer time only). The segment may start with
# `(`, `env`, `time`, `command`, and NAME=value words, and may have `--no-pager` and `-c` after
# `git`. One `git log -n 20` call reads the history, and a failed call gives no trigger. The output
# text and the is_error flag of the command do not decide. A coordinator message (a user entry that
# starts with `The coordinator sent a message`) after the commit clears the trigger. The scan is the
# same pass as the sum: before 60 active minutes a line gets no more than its timestamp, and it
# skips api-request-blob lines.
# Past the limit, or after the trigger, these calls pass, so the agent can write its handoff and
# hand back:
#   - the tools Read, ToolSearch, TaskStop, and SubagentHandback;
#   - Edit and Write when `file_path` has a `/.scratchpads/` part (run.md, commit-msg.txt), so an
#     agent past the limit writes only its handoff files;
#   - Monitor and TaskOutput while the transcript has a running background task (background-tasks.py,
#     the parser that handback-guard.sh also uses), so a check that started before the limit can
#     finish and be read;
#   - a Bash command in which each segment is `cd <path>`, only NAME=value words, git status, diff,
#     log, add, or commit (`git -C <path>` and `git -c <key=value>` dropped, as git-guardrails.sh does),
#     or log-decision.sh by a path that ends in .claude/skills/deliver/scripts/log-decision.sh, or
#     echo with no word that holds > or <, or tail, head, cut, or wc with no word that holds > or <
#     (for tail, also no follow word, because a follow read does not end on its own: a short flag
#     cluster that holds f or F, or --follow, also abbreviated, with or without =<mode>), or
#     scripts/wiki.py lesson or move (the word scripts/wiki.py, or an absolute path, that
#     resolves to the scripts/wiki.py of the repo of this hook from the cwd of the hook input after
#     the `cd <path>` segments; a cd before or after a | is not tracked).
#     Segments split on &&, ||, ;, |, and new lines; each leading NAME=value word of a segment is
#     dropped, also for the cd tracking. A command with $(, a backtick, <(, >(, or a lone & is refused.
#     The refusal of a Bash call names the first refused segment (or that form).
# The hook passes every input that it cannot read: input that is not JSON, no transcript file, or
# no timestamp.
# `agent-clock.sh --minutes <transcript>` reads no stdin, prints the active minutes of the file with
# one decimal, and exits 0; a file that it cannot read prints nothing and exits 1. agent-guard.sh
# reads it for a resume.
here="$(cd "$(dirname "$0")" && pwd)"
if [[ "${1:-}" == --minutes ]]; then
  input=--minutes
else
  input="$(cat)"
  [[ "$input" == *'"agent_id"'* ]] || exit 0
fi
python3 -I -c '
import importlib.util
import json
import os
import re
import subprocess
import sys
from datetime import datetime

GAP_MAX = 15 * 60
COMMIT_MIN = 60
WINDOW = 2.0
BLOB = "{\"type\":\"api-request-blob\""
COORDINATOR = "The coordinator sent a message"
PASS_TOOLS = {"Read", "ToolSearch", "TaskStop", "SubagentHandback"}
GIT_PASS = {"status", "diff", "log", "add", "commit"}
LOG_DECISION = ".claude/skills/deliver/scripts/log-decision.sh"
WIKI = os.path.realpath(os.path.join(os.path.dirname(sys.argv[2]), "..", "..", "scripts", "wiki.py"))


def line_time(line):
    start = line.find("\"timestamp\":\"")
    if start < 0:
        return None
    start += len("\"timestamp\":\"")
    try:
        return datetime.fromisoformat(line[start:line.index("\"", start)].replace("Z", "+00:00")).timestamp()
    except ValueError:
        return None


def resolve(base, path):
    """A path against a base folder: an absolute path wins."""
    return os.path.join(base or "", os.path.expanduser(path))


def commit_segment(command, cwd):
    """The work tree and the author-time flag of the first git commit segment of a command, else None.
    The flag is true for --amend and for a command that sets the author date."""
    tree, dated = cwd if isinstance(cwd, str) else None, False
    for segment in re.split(r"&&|\|\||;|\||\n", command):
        words = segment.strip().lstrip("(").rstrip(")").split()
        while words and (words[0] in ("env", "time", "command") or re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*=\S*", words[0])):
            dated = dated or words[0].startswith("GIT_AUTHOR_DATE=")
            words.pop(0)
        if not words:
            continue
        if words[0] == "cd":
            if len(words) == 2:
                tree = resolve(tree, words[1])
            continue
        if words[0] != "git":
            continue
        rest, base, git_dir, work_tree = words[1:], tree, None, None
        while rest:
            if rest[0] in ("-C", "-c") and len(rest) >= 2:
                if rest[0] == "-C":
                    base = resolve(base, rest[1])
                rest = rest[2:]
            elif rest[0].startswith("--git-dir="):
                git_dir = resolve(base, rest[0].partition("=")[2])
                rest = rest[1:]
            elif rest[0].startswith("--work-tree="):
                work_tree = resolve(base, rest[0].partition("=")[2])
                rest = rest[1:]
            elif rest[0] == "--no-pager":
                rest = rest[1:]
            else:
                break
        if rest and rest[0] == "commit":
            where = git_dir or work_tree or base
            if not where:
                return None
            sets_date = any(re.fullmatch(r"--date(=.*)?|--(reuse|reedit)-message(=.*)?|-[Cc].*", w) for w in rest[1:])
            return where, "--amend" in rest or dated or sets_date
    return None


def bash_calls(line):
    try:
        entry = json.loads(line)
        cwd = entry.get("cwd")
        return [
            (block["id"], block["input"]["command"], cwd)
            for block in entry["message"]["content"]
            if isinstance(block, dict) and block.get("type") == "tool_use" and block.get("name") == "Bash"
            and isinstance(block.get("input", {}).get("command"), str)
        ]
    except (ValueError, KeyError, TypeError, AttributeError):
        return []


def coordinator_entry(line):
    try:
        content = json.loads(line)["message"]["content"]
    except (ValueError, KeyError, TypeError):
        return False
    if isinstance(content, list):
        content = "".join(b.get("text", "") for b in content if isinstance(b, dict))
    return isinstance(content, str) and content.startswith(COORDINATOR)


def scan(path):
    """The active minutes of the transcript, and the Bash commit calls at COMMIT_MIN active minutes
    or more after the last coordinator message, each (time of the call, time of its result, work
    tree, skip-author flag). One pass: a line before COMMIT_MIN gets no more than its timestamp."""
    total, prev = 0.0, None
    pending, done = {}, []
    with open(path, encoding="utf-8", errors="replace") as handle:
        for line in handle:
            at = line_time(line)
            if at is None:
                continue
            if prev is not None:
                total += min(max(at - prev, 0.0), GAP_MAX)
            prev = at if prev is None else max(prev, at)
            if total < COMMIT_MIN * 60 or line.startswith(BLOB):
                continue
            if COORDINATOR in line and "\"type\":\"user\"" in line and coordinator_entry(line):
                pending.clear()
                done.clear()
            elif pending and "\"tool_use_id\":\"" in line:
                for key in [k for k in pending if "\"tool_use_id\":\"" + k + "\"" in line]:
                    start, tree, skip_author = pending.pop(key)
                    done.append((start, at, tree, skip_author))
            elif "\"name\":\"Bash\"" in line and "commit" in line and "\"type\":\"assistant\"" in line:
                for key, command, cwd in bash_calls(line):
                    found = commit_segment(command, cwd)
                    if found:
                        pending[key] = (at, found[0], found[1])
    return total / 60, done


def committed_in_window(calls):
    """True when the HEAD history of the work tree of a call holds a commit that the call made."""
    env = {k: v for k, v in os.environ.items() if k not in ("GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE")}
    history = {}
    for start, end, tree, skip_author in calls:
        if tree not in history:
            try:
                out = subprocess.run(
                    ["git", "-C", tree, "log", "-n", "20", "--format=%ct %at", "HEAD"],
                    capture_output=True, text=True, timeout=10, env=env,
                )
                history[tree] = out.stdout.splitlines() if out.returncode == 0 else []
            except (OSError, subprocess.SubprocessError):
                history[tree] = []
        for row in history[tree]:
            try:
                committed, authored = (float(w) for w in row.split())
            except ValueError:
                continue
            if start - WINDOW <= committed <= end + WINDOW and (skip_author or abs(committed - authored) <= WINDOW):
                return True
    return False


def command_words(segment):
    """The words of a segment without its leading NAME=value words."""
    words = segment.split()
    while words and re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*=\S*", words[0]):
        words.pop(0)
    return words


def segment_passes(segment, tree):
    """Whether one segment passes. `tree` is the folder that the cd segments before it give."""
    words = command_words(segment)
    if not words:
        return True
    if words[0] == "cd":
        return len(words) <= 2
    if words[0].endswith(LOG_DECISION):
        return True
    if words[0] == "echo":
        return not any(">" in w or "<" in w for w in words)
    if words[0] == "scripts/wiki.py" or words[0].startswith("/"):
        return os.path.realpath(resolve(tree, words[0])) == WIKI and len(words) > 1 and words[1] in ("lesson", "move")
    if words[0] in ("tail", "head", "cut", "wc"):
        if words[0] == "tail" and any(re.fullmatch(r"-[^-]*[fF].*|--(?:f|fo|fol|foll|follo|follow)(?:=.*)?", w) for w in words[1:]):
            return False
        return not any(">" in w or "<" in w for w in words)
    if words[0] == "git":
        rest = words[1:]
        while len(rest) >= 2 and rest[0] in ("-C", "-c"):
            rest = rest[2:]
        return bool(rest) and rest[0] in GIT_PASS
    return False


def first_refused(command, cwd):
    """The first refused part of a command (a substitution form, a lone &, or a segment), else None."""
    for form, name in (("$(", "$("), ("`", "a backtick"), ("<(", "<("), (">(", ">(")):
        if form in command:
            return name
    joined = re.sub(r"[0-9]*>&[0-9-]*|&>>?|>&", "", command.replace("&&", ""))
    if "&" in joined:
        return "a lone &"
    parts = re.split(r"(&&|\|\||;|\||\n)", command)
    tree = cwd if isinstance(cwd, str) else os.getcwd()
    for i in range(0, len(parts), 2):
        segment = parts[i]
        if not segment.strip():
            continue
        if not segment_passes(segment, tree):
            return segment.strip()
        words = command_words(segment)
        piped = "|" in (parts[i - 1] if i else "", parts[i + 1] if i + 1 < len(parts) else "")
        if words[:1] == ["cd"] and len(words) <= 2 and not piped:
            tree = resolve(tree, words[1] if len(words) == 2 else "~")
    return None


def command_passes(command, cwd):
    return first_refused(command, cwd) is None


def main():
    if sys.argv[1] == "--minutes":
        print(f"{scan(sys.argv[4])[0]:.1f}")
        return
    try:
        hook = json.loads(sys.argv[1])
    except ValueError:
        return
    if not isinstance(hook, dict) or not hook.get("agent_id"):
        return
    sys.dont_write_bytecode = True
    spec = importlib.util.spec_from_file_location("background_tasks", sys.argv[2])
    tasks = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(tasks)
    path = tasks.subagent_path(hook)
    try:
        limit = float(sys.argv[3])
    except ValueError:
        limit = 90.0
    try:
        minutes, calls = scan(path) if path else (0.0, [])
        over = minutes > limit
        if not over and (minutes < COMMIT_MIN or not committed_in_window(calls)):
            return
    except OSError:
        return
    tool = hook.get("tool_name")
    if tool in PASS_TOOLS:
        return
    if tool in ("Edit", "Write"):
        tool_input = hook.get("tool_input")
        file_path = tool_input.get("file_path") if isinstance(tool_input, dict) else None
        if isinstance(file_path, str) and "/.scratchpads/" in file_path:
            return
    if tool in ("Monitor", "TaskOutput") and tasks.running_tasks(path):
        return
    hint = ""
    if tool == "Bash":
        tool_input = hook.get("tool_input")
        command = tool_input.get("command") if isinstance(tool_input, dict) else None
        if isinstance(command, str):
            part = first_refused(command, hook.get("cwd"))
            if part is None:
                return
            hint = f"The first refused segment: {part}. "
            if "log-decision.sh" in command:
                hint += "Send each log-decision.sh call as a command of its own. "
    if over:
        reason = f"this agent has run {minutes:.0f} active minutes, over the limit of {limit:g} "
    else:
        reason = f"this agent made a commit after {COMMIT_MIN} active minutes (commit hand-off, {minutes:.0f} active minutes now) "
    print(
        f"BLOCKED by .claude/hooks/agent-clock.sh: {reason}(docs/workflow/model-routing.md). {hint}"
        "Write the handoff in run.md (next step, each check result from its log), "
        "Log each pending decisions.tsv row with .claude/skills/deliver/scripts/log-decision.sh <run folder> --from <file in .scratchpads/> "
        "(write that file under .scratchpads/ with the Write tool). "
        "Then commit with git add <paths> && git commit -F .scratchpads/commit-msg.txt, or leave the working tree as it is. "
        "Then call SubagentHandback.",
        file=sys.stderr,
    )
    sys.exit(2)


try:
    main()
except Exception:
    sys.exit(1 if sys.argv[1] == "--minutes" else 0)
' "$input" "$here/background-tasks.py" "${AGENT_CLOCK_MIN:-90}" "${2:-}"
code=$?
[[ "$input" == --minutes ]] && exit $code
[[ $code -eq 2 ]] && exit 2
exit 0
