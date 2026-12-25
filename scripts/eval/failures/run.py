#!/usr/bin/env python3
"""Run the agent failure eval: headless Claude Code on tasks that agents of this repo failed.

Usage: scripts/eval/failures/run.py <results folder> [--set work|<git ref>] [--cases a,b]
           [--models opus,sonnet] [--runs 3] [--jobs <n>] [--effort high]
           [--tree <path>] [--overlay <folder>]
       scripts/eval/failures/run.py <results folder> --report [<results folder>...]

A set is the harness under test: AGENTS.md, CLAUDE.md, .claude/, scripts/, and docs/. `work` is the
working tree, with its uncommitted edits. A git ref is that commit, for example the base to compare.
To try a change, edit the file in place and run `--set work` again. --overlay <folder> copies the files
of a folder over the set, at the same relative paths, to try a file that you must not edit in place.

Each run gets its own copy of a detached worktree in the temporary folder, with its own index, so a
run moves no branch. The copy shares the objects, the remotes, and the build lock of the checkout: a
case asks for no commit, no push, no build, and no probe. The copy has:
  <root>/CLAUDE.md        the global instructions of the operator (HARNESS_USER_DIR, default ~/.claude)
  <root>/user-hooks/      the global hooks, called from <root>/settings.json
  <root>/system.md        text for --append-system-prompt, from system.md beside this file, if any
  <root>/repo/            the copy with the harness of the set
--tree <path> uses a detached worktree that exists (git worktree add --detach <path>), for a shell
that cannot write .git/worktrees. With no --tree, the runner adds one and removes it at the end.
The operator files are read at run time and never copied into the repo.

A case is cases/<id>.toml: the prompt, `setup` (bash, in the copy), `forbid` (a regular expression
over the text of each failed tool call: a match is the failure of the case), `check` (bash, in the
copy, with $ANSWER as the file of the final answer; exit 0 is a right result), and `source`.
`needs` names a global hook of the operator. `user_skill` names a skill of the repo that the operator
also has as a global skill in ~/.claude: its sessions load the user settings too, because only then does
a Skill call load the global copy. So the hooks and plugins of the operator can move the score of such a
case: compare runs of one day. An operator with no such hook or skill cannot see the failure: a run of
all cases leaves the case out, and `--cases` refuses it.
A run passes when no failed call matches `forbid` and `check` exits 0. A timeout is a failed run. A run
that ends with an error (a usage limit, a network fault) is void and does not count.
The sessions get the deny rules of the operator and DENY below, because the copies share the refs, the
stash, and the build lock. A deny rule is no sandbox: start the runner in one when you can.
All runners on one computer share EVAL_SLOTS sessions (default: half of the CPUs, 2 or more).
Needs Python 3.11, `claude` signed in, and network access to api.anthropic.com. It takes no build lock.
"""
import argparse
import collections
import concurrent.futures
import contextlib
import fcntl
import json
import os
import pathlib
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import tomllib

HERE = pathlib.Path(__file__).resolve().parent
REPO = pathlib.Path(subprocess.check_output(
    ["git", "-C", str(HERE), "rev-parse", "--show-toplevel"], text=True).strip())
HARNESS = ["AGENTS.md", "CLAUDE.md", ".claude", "scripts", "docs"]
USER = pathlib.Path(os.environ.get("HARNESS_USER_DIR", "~/.claude")).expanduser()
# No Grep and no Glob: the real sessions search with rg in Bash, and with Grep the rg failures vanish.
TOOLS = "Bash,Read,Edit,Write,Skill"
MKTEMP = """#!/bin/sh
case "$*" in
"") exec /usr/bin/mktemp "$TMPDIR/tmp.XXXXXXXX" ;;
-d) exec /usr/bin/mktemp -d "$TMPDIR/tmp.XXXXXXXX" ;;
esac
exec /usr/bin/mktemp "$@"
"""


# All runners of this computer share these slots, so two sets at once do not double the load.
SLOTS = int(os.environ.get("EVAL_SLOTS", max(2, (os.cpu_count() or 2) // 2)))
SLOT_FOLDER = pathlib.Path(os.environ.get("XDG_CACHE_HOME") or "~/.cache").expanduser() / "agent-failure-eval"
SESSIONS = set()
FOLDERS = []
TREES = []
STOPPING = threading.Event()
DENY = [f"Bash({command}:*)" for command in (
    "git commit", "git push", "git stash", "git fetch", "git pull", "git switch", "git branch", "git tag",
    "git reset", "git rebase", "git merge", "git cherry-pick", "git worktree", "git config --local", "gh",
    "make", "swift", "scripts/with-lock.sh", "scripts/land.sh", "scripts/detach.sh")]
# The file system monitor of the tree does not know a copy. This sets the value for one process only.
NO_MONITOR = {"GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "core.fsmonitor", "GIT_CONFIG_VALUE_0": "false"}


def stop(*_):
    """A stopped runner stops its sessions, or they go on and write in the results of the next call."""
    STOPPING.set()
    end(list(SESSIONS))
    for tree in TREES:
        subprocess.run(["git", "-C", str(REPO), "worktree", "remove", "--force", str(tree)])
    for folder in FOLDERS:
        shutil.rmtree(folder, ignore_errors=True)
    os._exit(143)


def end(sessions):
    """SIGTERM first: claude then stops the shells that it started. SIGKILL alone leaves them running."""
    for session in sessions:
        session.terminate()
    limit = time.time() + 10
    for session in sessions:
        try:
            session.wait(max(0.1, limit - time.time()))
        except subprocess.TimeoutExpired:
            pass
        with contextlib.suppress(ProcessLookupError, PermissionError):
            os.killpg(session.pid, signal.SIGKILL)


@contextlib.contextmanager
def slot():
    """Wait for one of the SLOTS lock files. The system frees the lock of a runner that dies."""
    SLOT_FOLDER.mkdir(parents=True, exist_ok=True)
    while True:
        for number in range(SLOTS):
            with open(SLOT_FOLDER / f"slot-{number}", "w") as handle:
                try:
                    fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
                except BlockingIOError:
                    continue
                yield
                return
        time.sleep(2)


def sh(*args, **kw):
    return subprocess.run(args, check=True, text=True, capture_output=True, **kw).stdout


def make_template(root, set_name, tree, overlay):
    """One copy of the detached worktree with the harness of the set. Each run copies it."""
    repo = root / "repo"
    subprocess.run(["cp", "-Rc", str(tree), str(repo)], check=True)
    git_dir = pathlib.Path(sh("git", "-C", str(tree), "rev-parse", "--absolute-git-dir").strip())
    shutil.copy(git_dir / "index", root / "index")
    for name in HARNESS:
        target = repo / name
        if target.is_dir() and not target.is_symlink():
            shutil.rmtree(target)
        else:
            target.unlink(missing_ok=True)
    if set_name == "work":
        listed = sh("git", "-C", str(REPO), "ls-files", "-z", "-co", "--exclude-standard", "--", *HARNESS)
        for name in filter(None, listed.split("\0")):
            source, target = REPO / name, repo / name
            if source.exists() or source.is_symlink():
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(source, target, follow_symlinks=False)
    else:
        archive = subprocess.run(["git", "-C", str(REPO), "archive", set_name, "--", *HARNESS],
                                 check=True, capture_output=True).stdout
        subprocess.run(["tar", "-x", "-C", str(repo)], input=archive, check=True)
    if overlay:
        shutil.copytree(overlay, repo, dirs_exist_ok=True)
    # The runner and the cases hold the answers.
    shutil.rmtree(repo / "scripts/eval/failures", ignore_errors=True)
    # The harness of the set is not a change of the task: git status of a run starts clean.
    env = os.environ | {"GIT_INDEX_FILE": str(root / "index"), **NO_MONITOR}
    changed = sh("git", "-C", str(repo), "diff", "--name-only", "-z", env=env)
    if changed:
        subprocess.run(["git", "-C", str(repo), "update-index", "-z", "--assume-unchanged", "--stdin"],
                       input=changed, text=True, check=True, env=env)
    if (USER / "CLAUDE.md").exists():
        shutil.copy(USER / "CLAUDE.md", root / "CLAUDE.md")
    user_settings = USER / "settings.json"
    operator_settings = json.loads(user_settings.read_text()) if user_settings.exists() else {}
    settings = {"permissions": {"deny": DENY + operator_settings.get("permissions", {}).get("deny", [])}}
    # A session reads only the project settings, so it gets the shell of the operator here, unless the set
    # has its own.
    shell = "CLAUDE_CODE_SHELL"
    own = json.loads((repo / ".claude/settings.json").read_text()).get("env", {})
    operator = operator_settings.get("env", {})
    if shell in operator and shell not in own:
        settings["env"] = {shell: operator[shell]}
    if user_settings.exists() and (USER / "hooks").exists():
        shutil.copytree(USER / "hooks", root / "user-hooks")
        hooks = operator_settings.get("hooks", {})
        kept = {}
        for event in ("PreToolUse", "PostToolUse"):
            text = json.dumps(hooks.get(event, []))
            kept[event] = json.loads(re.sub(r"(~|\$HOME)/\.claude/hooks", "@ROOT@/user-hooks", text))
        settings["hooks"] = kept
    (root / "settings.json").write_text(json.dumps(settings, indent=1))
    if (HERE / "system.md").exists():
        shutil.copy(HERE / "system.md", root / "system.md")


def failed_calls(stream):
    """(tool, input, error text) of each failed tool call, and the final answer and the cost."""
    uses, failed, answer, cost, calls, done = {}, [], "", 0.0, 0, False
    for line in stream.read_text(errors="replace").splitlines():
        try:
            event = json.loads(line)
        except ValueError:
            continue
        if event.get("type") == "result":
            answer, cost = event.get("result") or "", event.get("total_cost_usd") or 0.0
            done = not event.get("is_error")
        message = event.get("message")  # a permission_denied event has a string here
        content = message.get("content") if isinstance(message, dict) else None
        for part in content if isinstance(content, list) else []:
            if part.get("type") == "tool_use":
                calls += 1
                uses[part["id"]] = (part["name"], part["input"])
            elif part.get("type") == "tool_result" and part.get("is_error"):
                text = part.get("content")
                if not isinstance(text, str):
                    text = " ".join(p.get("text", "") for p in text or [])
                failed.append((*uses.get(part["tool_use_id"], ("?", {})), text))
    return failed, answer, cost, calls, done


def run_one(template, results, case, model, number, effort):
    name = f"{case['id']}-{model}-{number}"
    out = results / name
    out.mkdir(parents=True)
    root = pathlib.Path(tempfile.mkdtemp(prefix="agent-failure-", dir=template.parent))
    try:
        subprocess.run(["cp", "-Rc", f"{template}/.", str(root)], check=True)
        settings = root / "settings.json"
        settings.write_text(settings.read_text().replace("@ROOT@", str(root)))
        repo = root / "repo"
        tmp = root / "tmp"
        tmp.mkdir()
        env = {k: v for k, v in os.environ.items() if not k.startswith(("CLAUDE", "ANTHROPIC", "T3"))}
        env |= {"TMPDIR": str(tmp), "CLAUDE_CODE_TMPDIR": str(tmp), "DIRIGIBLE_WIKI": str(root / "wiki"),
                "GIT_INDEX_FILE": str(root / "index"), **NO_MONITOR}
        # macOS mktemp ignores TMPDIR, so in a shell sandbox each hook that calls it fails and blocks.
        shim = root / "bin/mktemp"
        shim.parent.mkdir()
        shim.write_text(MKTEMP)
        shim.chmod(0o755)
        env["PATH"] = f"{shim.parent}:{env['PATH']}"
        if case.get("setup"):
            sh("/bin/bash", "-euc", case["setup"], cwd=repo, env=env)
        sources = "project"
        if "user_skill" in case:
            # The user settings bring their own shell sandbox, which cannot start inside another one.
            sources = "user,project"
            settings.write_text(json.dumps(json.loads(settings.read_text()) | {"sandbox": {"enabled": False}}))
        command = ["claude", "-p", case["prompt"], "--model", model, "--effort", effort,
                   "--setting-sources", sources, "--settings", str(settings), "--strict-mcp-config",
                   "--permission-mode", "acceptEdits", "--tools", TOOLS, "--allowedTools", TOOLS,
                   "--output-format", "stream-json", "--verbose", "--no-session-persistence"]
        if (root / "system.md").exists():
            command += ["--append-system-prompt", (root / "system.md").read_text()]
        start = time.time()
        timeout = False
        with open(out / "stream.jsonl", "w") as stream, open(out / "stderr.txt", "w") as stderr:
            session = subprocess.Popen(command, cwd=repo, env=env, stdin=subprocess.DEVNULL,
                                       stdout=stream, stderr=stderr, start_new_session=True)
            SESSIONS.add(session)
            if STOPPING.is_set():
                end([session])
            try:
                session.wait(case.get("timeout", 600))
            except subprocess.TimeoutExpired:
                timeout = True
                end([session])
            SESSIONS.discard(session)
        failed, answer, cost, calls, done = failed_calls(out / "stream.jsonl")
        (out / "answer.txt").write_text(answer)
        hits = [f for f in failed if re.search(case["forbid"], f[2])]
        check = subprocess.run(["/bin/bash", "-c", case["check"]], cwd=repo, capture_output=True, text=True,
                               env=env | {"ANSWER": str(out / "answer.txt")})
        row = {"case": case["id"], "model": model, "run": number, "done": done, "hits": len(hits),
               "right": check.returncode == 0, "failed_calls": len(failed), "calls": calls,
               "seconds": round(time.time() - start), "cost": round(cost, 3)}
        row["void"] = not done and not timeout
        row["pass"] = done and not hits and row["right"]
        (out / "failed.json").write_text(json.dumps(
            [{"tool": t, "input": i, "error": e[:1500], "hit": bool(re.search(case["forbid"], e))}
             for t, i, e in failed], indent=1))
        (out / "check.txt").write_text(check.stdout + check.stderr)
        (out / "row.json").write_text(json.dumps(row))
        return row
    finally:
        shutil.rmtree(root, ignore_errors=True)


def run_in_slot(*args):
    with slot():
        return run_one(*args)


def report(folders):
    """One line for each case: pass rate, runs with the failure, right results, for each folder."""
    tables = []
    for folder in folders:
        rows = [json.loads(p.read_text()) for p in sorted(folder.glob("*/row.json"))]
        void = [r for r in rows if r["void"]]
        table = collections.defaultdict(list)
        for r in rows:
            if not r["void"]:
                table[r["case"]].append(r)
        tables.append((folder.name, table, len(void)))
    for case in sorted({c for _, t, _ in tables for c in t}):
        print(case)
        for name, table, _ in tables:
            rows = table.get(case, [])
            if rows:
                print(f"  {name:<14} pass {sum(r['pass'] for r in rows)}/{len(rows)}"
                      f"  failure seen {sum(r['hits'] > 0 for r in rows)}"
                      f"  right result {sum(r['right'] for r in rows)}"
                      f"  failed calls {sum(r['failed_calls'] for r in rows)}")
    for name, table, void in tables:
        rows = [r for v in table.values() for r in v]
        if rows:
            print(f"TOTAL {name}: pass {sum(r['pass'] for r in rows)}/{len(rows)}, failure seen "
                  f"{sum(r['hits'] > 0 for r in rows)}, failed calls {sum(r['failed_calls'] for r in rows)} "
                  f"of {sum(r['calls'] for r in rows)}, void {void}, ${sum(r['cost'] for r in rows):.2f} at API prices")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("results", type=pathlib.Path)
    parser.add_argument("others", type=pathlib.Path, nargs="*")
    parser.add_argument("--set", default="work")
    parser.add_argument("--tree", type=pathlib.Path)
    parser.add_argument("--overlay", type=pathlib.Path)
    parser.add_argument("--cases", default="")
    parser.add_argument("--models", default="opus,sonnet")
    parser.add_argument("--runs", type=int, default=3)
    parser.add_argument("--jobs", type=int, default=SLOTS)
    parser.add_argument("--effort", default="high")
    parser.add_argument("--report", action="store_true")
    args = parser.parse_args()
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    if args.report:
        return report([args.results, *args.others])
    if not shutil.which("claude"):
        sys.exit("run.py: the command claude is not on PATH")
    cases = [{"id": p.stem, **tomllib.loads(p.read_text())} for p in sorted((HERE / "cases").glob("*.toml"))]
    wanted = set(filter(None, args.cases.split(",")))
    if wanted - {c["id"] for c in cases}:
        sys.exit(f"run.py: no case {' '.join(sorted(wanted - {c['id'] for c in cases}))}")
    cases = [c for c in cases if not wanted or c["id"] in wanted]
    # A session gets no CLAUDE_CONFIG_DIR, so it loads its global skills from ~/.claude, not from USER.
    skills = pathlib.Path.home() / ".claude/skills"
    needed = {c["id"]: USER / "hooks" / c["needs"] for c in cases if "needs" in c}
    needed |= {c["id"]: skills / c["user_skill"] / "SKILL.md" for c in cases if "user_skill" in c}
    absent = {name: path for name, path in needed.items() if not path.exists()}
    if absent:
        text = f"these cases cannot fail with no such file: {', '.join(f'{k} ({v})' for k, v in absent.items())}"
        if wanted:
            sys.exit(f"run.py: {text}")
        print(f"run.py: left out, {text}", file=sys.stderr)
        cases = [c for c in cases if c["id"] not in absent]
    args.results.mkdir(parents=True, exist_ok=True)
    results = args.results.resolve()
    if any(results.iterdir()):
        sys.exit(f"run.py: {results} is not empty; use a new folder")
    with tempfile.TemporaryDirectory(prefix="agent-failure-set-", ignore_cleanup_errors=True) as base:
        FOLDERS.append(base)
        template = pathlib.Path(base).resolve() / "template"
        template.mkdir()
        tree = args.tree or pathlib.Path(base).resolve() / "tree"
        if not args.tree:
            sh("git", "-C", str(REPO), "worktree", "add", "-q", "--detach", str(tree), "HEAD")
            TREES.append(tree)
        try:
            make_template(template, args.set, tree.resolve(), args.overlay)
            run_all(cases, template, results, args)
        finally:
            for added in TREES:
                sh("git", "-C", str(REPO), "worktree", "remove", "--force", str(added))
    report([results])


def run_all(cases, template, results, args):
    jobs = [(c, m, n) for n in range(1, args.runs + 1) for c in cases for m in args.models.split(",")]
    with concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
        futures = {pool.submit(run_in_slot, template, results, *j, args.effort): j for j in jobs}
        for future in concurrent.futures.as_completed(futures):
            case, model, number = futures[future]
            try:
                r = future.result()
                print(f"{'PASS' if r['pass'] else 'VOID' if r['void'] else 'FAIL'} {r['case']} {model} {number} "
                      f"hits={r['hits']} right={r['right']} failed={r['failed_calls']}/{r['calls']} {r['seconds']}s",
                      flush=True)
            except Exception as error:
                print(f"ERROR {case['id']} {model} {number}: {error} {getattr(error, 'stderr', '')}", flush=True)


if __name__ == "__main__":
    main()
