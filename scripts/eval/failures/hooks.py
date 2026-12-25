#!/usr/bin/env python3
"""Replay commands of the agent history through the guard hook, with no model call.

Usage: scripts/eval/failures/hooks.py [--hook <path of git-guardrails.sh>] [--jobs 4]

hooks.jsonl has one command for each line: `command`, `want` (allow or block), and `why`. The allow
lines are harmless commands of real agents that the guard refused. The block lines are the writes
that each rule is for, so a wider read rule that also lets a write pass fails here. The hook only
reads its input: no command of the file runs. Exit 1 when a verdict is not the wanted one.
"""
import argparse
import concurrent.futures
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import time

sys.dont_write_bytecode = True
from run import MKTEMP

HERE = pathlib.Path(__file__).resolve().parent
parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
parser.add_argument("--hook", type=pathlib.Path, default=HERE.parents[2] / ".claude/hooks/git-guardrails.sh")
parser.add_argument("--jobs", type=int, default=4)
args = parser.parse_args()
hook = args.hook.resolve()
repo = HERE.parents[2]


def verdict(row, tmp):
    event = {"tool_name": "Bash", "tool_input": {"command": row["command"]}, "cwd": str(repo)}
    env = os.environ | {"CLAUDE_PROJECT_DIR": str(repo), "TMPDIR": str(tmp), "PATH": f"{tmp}/bin:{os.environ['PATH']}"}
    start = time.time()
    done = subprocess.run([str(hook)], input=json.dumps(event), text=True, capture_output=True, env=env, cwd=repo)
    return "block" if done.returncode == 2 else "allow" if done.returncode == 0 else f"exit {done.returncode}", \
        done.stderr, time.time() - start


with tempfile.TemporaryDirectory(prefix="hook-replay-") as folder:
    tmp = pathlib.Path(folder)
    (tmp / "bin").mkdir()
    (tmp / "bin/mktemp").write_text(MKTEMP)
    (tmp / "bin/mktemp").chmod(0o755)
    rows = [json.loads(line) for line in (HERE / "hooks.jsonl").read_text().splitlines() if line]
    with concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
        results = list(pool.map(lambda r: verdict(r, tmp), rows))
wrong = 0
for row, (got, error, seconds) in zip(rows, results):
    ok = got == row["want"]
    wrong += not ok
    print(f"{'ok  ' if ok else 'FAIL'} want {row['want']:<5} got {got:<5} {seconds:4.1f}s  {row['why']}")
    if "cannot be checked" in error:
        sys.exit(f"hooks.py: the hook could not run: {error[:300]}")
print(f"{len(rows) - wrong} of {len(rows)} verdicts right")
sys.exit(wrong > 0)
