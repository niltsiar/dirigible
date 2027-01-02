#!/usr/bin/env python3
"""Compares the failures of a Swift Testing log with the plan of a red run or a control run. It runs no test.

Use: scripts/red-log.py <red log> [<green log>] <<'PLAN'
     <test name> <text of one planned failure>
     PLAN
The text is a part of the failure: an argument (`length → .fixed`), an expression, a value, or a place
(`PassageTests.swift:40`). Spaces do not count. A name with no text stands for each failure of the test, and the text
`crash` for a test that started and did not end. A plan of lines `compile-error <text>` is for the red of a new
function: the log has a compile error with each text.
Exit 1, with one line for each fault: a compile error, a crash that is not planned, a planned failure that the log does
not have, and a planned failure that the green log also has, or whose test did not pass there. Exit 0: none of these. A
failure that no line plans gives a note, `not planned: <test>`. Exit 2: no Swift Testing run in the log, no log, no
plan, a `compile-error` with no text, or a plan that has one beside a test failure.
"""
import re
import sys

# The build prints absolute paths. Lint and the type check print relative ones, and their logs are no test run.
COMPILE_ERROR = re.compile(r"^/.*\.swift:\d+:\d+: error: .*", re.MULTILINE)
STARTED = re.compile(r'^◇ Test (?!run |case )"?([^("]+).* started\.', re.MULTILINE)
ISSUE = re.compile(r'✘ Test "?([^("]+).*? recorded an issue')


class NoRun(Exception):
    """The log has no test run to compare."""


def event(log, mark, name, ending):
    return re.search(rf'^{mark} Test "?{re.escape(name)}\b.* {ending}', log, re.MULTILINE)


def read(path):
    """The log, its failures (a name and a whole text each), and the fault of a run that did not end."""
    with open(path, encoding="utf-8", errors="replace") as file:
        log = file.read()
    # Each test process has its own start and end. A crash leaves a start with no end.
    started = log.count("◇ Test run started.")
    ended = re.findall(r"^[✔✘] Test run with (\d+) tests?", log, re.MULTILINE)
    if not started:
        if error := COMPILE_ERROR.search(log):
            return log, [], f"compile error: {error[0]}"
        raise NoRun(f"no Swift Testing run in this log: {path}")
    # A failure goes on over more lines (an argument, a value, a comment) up to the next event.
    texts = re.split(r"^(?=[◇✔✘➜] )", log, flags=re.MULTILINE)
    failures = [(match[1].strip(), "".join(text.split())) for text in texts if (match := ISSUE.match(text))]
    return log, failures, "crash" if len(ended) < started else "" if any(map(int, ended)) else "no test ran"


def main(red, green=None):
    plan = [(name, *rest) for name, *rest in (line.split(maxsplit=1) for line in sys.stdin if line.strip())]
    if not plan:
        raise NoRun("no planned failure on stdin")
    compile_texts = ["".join(rest).strip() for name, *rest in plan if name == "compile-error"]
    if compile_texts and len(compile_texts) < len(plan):
        raise NoRun("a plan has compile errors or test failures, not both")
    if not all(compile_texts):
        raise NoRun("a compile-error line needs a text")
    log, failures, stop = read(red)
    if compile_texts:
        errors = COMPILE_ERROR.findall(log)
        missing = [f"red-log: {red} has no compile error: {text}" for text in compile_texts
                   if not any(text in error for error in errors)]
        if missing and stop:
            missing.append(f"red-log: {red}: {stop}")
        print("\n".join(missing) or f"red-log: {red}: ok, {len(plan)} planned")
        return 1 if missing else 0
    crashed = [name for name, *rest in plan if rest and rest[0].strip() == "crash" and stop == "crash"
               and event(log, "◇", name, "started") and not event(log, "[✔✘]", name, "(passed|failed) after")]

    def has(line, failure):
        return line[0] == failure[0] and "".join("".join(line[1:]).split()) in failure[1]

    if stop == "crash":
        names = dict.fromkeys(name.strip() for name in STARTED.findall(log))
        stop += ", with no end of: " + ", ".join(name for name in names if not event(log, "[✔✘]", name, "(passed|failed) after"))
    faults = [f"{red}: {stop}"] if stop and not crashed else []
    if not stop or crashed:
        faults += [f"{red} does not have the planned failure: {' '.join(line).strip()}" for line in plan
                   if line[0] not in crashed and not any(has(line, failure) for failure in failures)]
    if green:
        log, later, stop = read(green)
        faults += [f"{green}: {stop}"] if stop else []
        for line in plan:
            if any(has(line, failure) for failure in later):
                faults.append(f"{green} also has the planned failure: {' '.join(line).strip()}")
            elif not event(log, "✔", line[0], "passed after"):
                faults.append(f"{green} has no pass of {line[0]}")
    for name in sorted({name for name, text in failures if not any(has(line, (name, text)) for line in plan)}):
        print(f"red-log: not planned: {name}")
    print("\n".join(f"red-log: {fault}" for fault in faults) or f"red-log: {red}: ok, {len(plan)} planned")
    return 1 if faults else 0


if __name__ == "__main__":
    try:
        if len(sys.argv) not in (2, 3):
            raise NoRun("use: scripts/red-log.py <red log> [<green log>], with the plan on stdin")
        sys.exit(main(*sys.argv[1:]))
    except (NoRun, OSError) as fault:
        print(f"red-log: {fault}", file=sys.stderr)
        sys.exit(2)
