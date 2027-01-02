#!/usr/bin/env python3
"""Type-checks the changed Swift modules of the package, and builds nothing.

Use: WITH_LOCK_NO_CAP=1 scripts/with-lock.sh make typecheck   (it takes no lock itself)
Changed files: the working tree against the merge base of HEAD and BASE (default origin/main),
untracked and deleted files too, or with --paths those on stdin. It checks each changed module, each
product module that depends on one, and with ALL=1 each module. With --patch <file>..., it checks each
patch by itself on a copy of its files, and prints one line for each: only the modules that the patch
changes, against the other modules with no patch. So it does not check a patch that changes two modules
when one of them needs the other, or a patch that it cannot read: the line says so, and the other patches
are checked. The compile flags come from the build manifest of this tree, else of another worktree.
Exit 0: no error. 1: an error. 2: it cannot check, or not each patch.
A hand-back file must stop at 1 and go on to the build at 2, and make gives 2 for both. Its line, after
the source line of scripts/proof-steps.sh, with --patch <file>... for its patches (bash 3.2 needs the exit, also with set -e):
  WITH_LOCK_NO_CAP=1 scripts/with-lock.sh python3 scripts/typecheck.py || [ $? -eq 2 ] || exit 1
"""
import glob
import json
import os
import pathlib
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time

TREE = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
PREFIX = "dirigible-typecheck-"
WITH_VALUE = {"-emit-module-path", "-output-file-map", "-index-store-path", "-emit-objc-header-path", "-module-cache-path"}
# -emit-sil also finds the data races, which -typecheck does not. Its output goes nowhere.
SIL = ["-emit-sil", "-enable-batch-mode"]
ALONE = {"-emit-dependencies", "-emit-module", "-incremental", "-c", "-serialize-diagnostics", "-parseable-output",
         "-emit-objc-header", "-O", "-g", "-enable-batch-mode"}
# An error line of swiftc starts with its place. A source line of a snippet starts with a digit or a space.
ERROR = re.compile(r"([^\s\d|+`].*?):(\d+):(\d+): (?:fatal )?error: (.*)")
OTHER_COMPILER = re.compile(r"by an? \w+ version of the compiler|cannot be imported by the .* compiler")
ORIGIN = re.compile(r"(/.*?):(\d+):(\d+): note: expanded code originates here")


class Cannot(Exception):
    """The check cannot run. The message names what is missing."""


def command(*args):
    try:
        done = subprocess.run(args, capture_output=True, text=True)
    except FileNotFoundError:
        raise Cannot(f"{args[0]} is missing")
    if done.returncode:
        raise Cannot(f"`{' '.join(args)}` failed: {(done.stderr.strip() or done.stdout.strip())[-2000:]}")
    return done.stdout


def changed_paths():
    if "--paths" in sys.argv[1:]:
        return [line for line in sys.stdin.read().splitlines() if line]
    fork = command("git", "-C", TREE, "merge-base", os.environ.get("BASE") or "origin/main", "HEAD").strip()
    # --no-renames gives the old path of a moved file too, so both of its modules count.
    names = command("git", "-C", TREE, "diff", "--name-only", "--no-renames", "-z", fork)
    names += command("git", "-C", TREE, "ls-files", "--others", "--exclude-standard", "-z")
    return [name for name in names.split("\0") if name]


def has(target, path):
    """If the file, a path relative to the tree, is a part of the target."""
    return path.startswith(target["folder"] + "/") and not (path + "/").startswith(target["exclude"])


def package_targets(out):
    """The targets of the package, each after the targets that it needs. A C target has no sources."""
    text = command("swift", "package", "--disable-sandbox", "--package-path", TREE, "--scratch-path", f"{out}/scratch",
                   "--manifest-cache", "none", "--disable-automatic-resolution", "dump-package")
    described = {target["name"]: target for target in json.loads(text)["targets"]}
    targets = {}

    def add(name):
        if name in targets:
            return
        target = described[name]
        needs = [next(iter(entry.values()))[0] for entry in target["dependencies"]]
        local = [n for n in needs if n in described]
        for other in local:
            add(other)
        folder = target.get("path") or ("Tests/" if target["type"] == "test" else "Sources/") + name
        place = {"folder": folder, "exclude": tuple(f"{folder}/{path}/" for path in target.get("exclude", []))}
        # glob leaves out hidden files, as the build does.
        found = glob.glob(f"{glob.escape(os.path.join(TREE, folder))}/**/*.swift", recursive=True)
        targets[name] = {
            **place,
            "sources": sorted(path for path in found if has(place, os.path.relpath(path, TREE))),
            "needs": local,
            "outside": [n for n in needs if n not in described],
            # Each local target that it needs, also through another one.
            "reach": set(local).union(*(targets[n]["reach"] for n in local)),
        }

    for name in described:
        add(name)
    return targets


def select(targets, paths, check_all):
    """The modules to check, those that depend on a changed one and are not checked, and the changed C targets."""
    swift = {name for name, target in targets.items() if target["sources"]}
    hit = {name for name, target in targets.items() if any(has(target, path) for path in paths)}
    own = (hit & swift) | {name for name in swift if set(targets[name]["needs"]) & (hit - swift)}
    affected = {name for name in swift if name in hit or targets[name]["reach"] & hit}
    if {"Package.swift", "Package.resolved"} & set(paths):
        affected = swift
    product = {name for name in affected if not targets[name]["folder"].startswith("Tests/")}
    check = swift if check_all else own | product
    return check, [name for name in targets if name in affected - check], sorted(hit - swift)


def read(path):
    return pathlib.Path(path).read_bytes() if os.path.isfile(path) else None


def headers(folder):
    return {os.path.relpath(os.path.join(root, name), folder): read(os.path.join(root, name))
            for root, _, files in os.walk(folder) for name in files if name.endswith((".h", ".hpp", ".modulemap"))}


def build_of(tree, targets):
    """The compiler calls of the manifest of `tree` and its module folder, or why they do not serve."""
    manifest = read(f"{tree}/.build/debug.yaml")
    if manifest is None:
        return "no .build/debug.yaml"
    for name in ("Package.swift", "Package.resolved"):
        if read(f"{TREE}/{name}") != read(f"{tree}/{name}"):
            return f"{name} differs"
        if os.path.getmtime(f"{tree}/{name}") > os.path.getmtime(f"{tree}/.build/debug.yaml"):
            return f"the manifest is older than {name}"
    calls = {}
    for match in re.finditer(r"^ *args: (\[.*\])$", manifest.decode(), re.MULTILINE):
        args = json.loads(match[1])
        if args[0].endswith("/swiftc") and "-module-name" in args and "-emit-module-path" in args:
            calls[args[args.index("-module-name") + 1]] = args
    swift = [name for name, target in targets.items() if target["sources"]]
    missing = [name for name in swift if name not in calls]
    if missing:
        return f"no call for target {', '.join(missing)}"
    # The check reads the C headers of `tree`.
    for target in targets.values():
        folder = target["folder"]
        if not target["sources"] and headers(f"{TREE}/{folder}") != headers(f"{tree}/{folder}"):
            return f"folder {folder} differs"
    first = calls[swift[0]]
    modules = os.path.dirname(first[first.index("-emit-module-path") + 1])
    needed = [first[0]] + [f"{modules}/{name}.swiftmodule" for t in targets.values() for name in t["outside"]]
    for path in needed:
        if not os.path.exists(path):
            return f"no file {path}"
    return calls, modules


def checked_build(tree, targets):
    try:
        return build_of(tree, targets)
    except OSError as gone:  # another run removes its worktree
        return str(gone)


def trees():
    yield TREE
    for line in command("git", "-C", TREE, "worktree", "list", "--porcelain").splitlines():
        if line.startswith("worktree ") and os.path.realpath(line[9:]) != TREE:
            yield os.path.realpath(line[9:])


def find_build(targets):
    refused = []
    for tree in trees():
        build = checked_build(tree, targets)
        if not isinstance(build, str):
            return (tree, *build)
        if build != "no .build/debug.yaml":
            refused.append(f"\n  {tree}: {build}")
    raise Cannot("no tree has a build manifest (.build/debug.yaml) that serves this tree. Build one tree with this "
                 "Package.swift." + "".join(refused))


def flags(call, donor_modules, out):
    """The flags of a manifest call, with no output of its build and no module of the other tree."""
    kept, args = [], iter(call[1:])
    for arg in args:
        if arg in ("-Xcc", "-Xfrontend", "-Xlinker"):
            kept += [arg, next(args)]
        elif arg in WITH_VALUE:
            next(args)
        elif arg == "-I":
            folder = next(args)
            kept += [arg, folder] if folder != donor_modules else []
        elif not (arg in ALONE or arg.startswith("@") or arg.endswith(".swift")):
            kept.append(arg)
    return ["-I", f"{out}/modules", *kept, "-disable-sandbox", "-module-cache-path", f"{out}/cache"]


def errors(lines):
    """The errors in the files of this tree. None of them counts when a module is from another compiler."""
    found = []
    for at, line in enumerate(lines):
        match = ERROR.fullmatch(line)
        if not match:
            continue
        place = match.group(1, 2, 3)
        if not place[0].startswith(("/", "<")):
            # An error in a macro expansion: a later note gives the line of the source.
            for later in lines[at + 1:]:
                note = ORIGIN.search(later)
                if note or ERROR.fullmatch(later):
                    place = note.group(1, 2, 3) if note else place
                    break
        if OTHER_COMPILER.search(match[4]):
            return []
        if place[0].startswith(TREE + "/"):
            found.append(f"{':'.join(place)}: error: {match[4]}".replace(f"{TREE}/", ""))
    return found


def patched(patch, folder, targets):
    """Applies a patch to copies of its files in `folder`. Returns the source list of each module that it changes."""
    text = read(patch)
    if text is None:
        raise Cannot("no such file")
    # The prefixes of git: a b, i w c o with diff.mnemonicPrefix, and 1 2 with --no-index. A tab can end a name.
    names = set(re.findall(r"^(?:---|\+\+\+) [abciow12]/([^\t\n]+)", text.decode(errors="replace"), re.MULTILINE))
    if names & {"Package.swift", "Package.resolved"}:
        raise Cannot("it changes the package, and the flags come from a build with no patch")
    # A target with no Swift source is a C target, and its headers count.
    changed = {}
    for target, place in targets.items():
        own = {name for name in names if has(place, name) and (name.endswith(".swift") or not place["sources"])}
        if own:
            changed[target] = own
    if not any(targets[target]["sources"] for target in changed):
        raise Cannot("no Swift file of a module in it")
    for target in changed:
        for other in changed:
            if other in targets[target]["reach"]:
                raise Cannot(f"it changes {other} and {target}, and {target} needs {other}")
    for name in names:
        os.makedirs(os.path.dirname(f"{folder}/{name}"), exist_ok=True)
        if os.path.exists(f"{TREE}/{name}"):
            shutil.copy(f"{TREE}/{name}", f"{folder}/{name}")
    command("patch", "-p1", "-s", "-f", "-d", folder, "-i", os.path.abspath(patch))
    sources = {}
    for target, own in changed.items():
        if targets[target]["sources"]:
            kept = [path for path in targets[target]["sources"] if os.path.relpath(path, TREE) not in own]
            sources[target] = kept + sorted(f"{folder}/{name}" for name in own if os.path.exists(f"{folder}/{name}"))
    return sources


def compile_module(out, name, kind, call, sources):
    """Runs one compiler call. Returns the lines of its log, or None for exit 0."""
    folder = f"{out}/{name}-{kind}"
    os.mkdir(folder)
    quoted = ("'" + s.replace("\\", "\\\\").replace("'", "\\'") + "'\n" for s in sources)
    pathlib.Path(f"{folder}/sources").write_text("".join(quoted), encoding="utf-8")
    started = time.time()
    with open(f"{folder}/log", "w") as log:
        code = subprocess.run([*call, f"@{folder}/sources"], cwd=folder, stdout=subprocess.DEVNULL, stderr=log,
                              env=dict(os.environ, TMPDIR=out)).returncode
    print(f"{name} {kind}: exit {code}, {time.time() - started:.0f} s, {len(sources)} files", flush=True)
    return read(f"{folder}/log").decode(errors="replace").splitlines() if code else None


def check(out, paths, check_all, patches):
    targets = package_targets(out)
    checked, left, no_swift = select(targets, paths, check_all)
    changes = {}
    for at, patch in enumerate(patches):
        try:
            changes[at] = patched(patch, f"{out}/patch-{at}", targets)
        except Cannot as fault:
            print(f"{patch}: not checked: {fault}", flush=True)
    if patches and not changes:
        return 2
    if patches:
        checked, left, no_swift = set().union(*changes.values()), [], []
    if no_swift:
        print(f"typecheck: not checked, no Swift code: {', '.join(no_swift)}")
    if not checked:
        print("typecheck: no changed file in a module")
        return 0
    donor, calls, donor_modules = find_build(targets)
    print(f"typecheck: flags from {donor}", flush=True)
    os.mkdir(f"{out}/modules")
    # A module of this package has the -package-name of the tree that built it. Link only the others.
    package = calls[min(checked)][calls[min(checked)].index("-package-name") + 1]
    for name, call in calls.items():
        module = f"{donor_modules}/{name}.swiftmodule"
        if call[call.index("-package-name") + 1] != package and os.path.exists(module):
            os.symlink(module, f"{out}/modules/{name}.swiftmodule")
    # Each module file of a local dependency comes from this tree.
    emit = set().union(*(targets[name]["reach"] for name in checked))
    broken, skipped, printed, unclear = set(), [], set(), False

    def report(name, kind, call, sources, at=None):
        """Compiles and prints the errors. Returns False for a failed call."""
        nonlocal unclear
        log = compile_module(out, name, kind, call, sources)
        if log is None:
            return True
        found = errors([line.replace(f"{out}/patch-{at}", TREE) for line in log])
        if not found:
            unclear = True
            print("\n".join(log[-20:]), flush=True)
        for line in found:
            if line not in printed or at is not None:
                printed.add(line)
                print(line, flush=True)
        return False

    for name, target in targets.items():
        if not target["sources"] or name not in checked | emit:
            continue
        if target["reach"] & broken:
            skipped += [name] if name in checked else []
            continue
        call = [calls[name][0], *flags(calls[name], donor_modules, out), "-Onone"]
        module = ["-emit-module", "-emit-module-path", f"{out}/modules/{name}.swiftmodule",
                  "-Xfrontend", "-experimental-skip-all-function-bodies"]
        for kind, wanted, extra in (("module", emit, module), ("check", set() if patches else checked, SIL)):
            if name not in wanted:
                continue
            if not report(name, kind, call + extra, target["sources"]) and kind == "module":
                broken.add(name)
    for at, sources in changes.items():
        good = not skipped and all([
            report(name, f"patch-{at}-check", [calls[name][0], *flags(calls[name], donor_modules, out), "-Onone", *SIL],
                   files, at) for name, files in sources.items()])
        print(f"{patches[at]}: {'ok' if good else 'FAULT'}", flush=True)
    if skipped:
        print(f"typecheck: not checked, a module that they need failed: {', '.join(skipped)}")
    if left:
        print(f"typecheck: not checked: {', '.join(left)} (ALL=1 checks each module)")
    if printed or unclear:
        again = checked_build(donor, targets)
        if isinstance(again, str):
            raise Cannot(f"{donor} changed during the check: {again}")
    if unclear and not printed:
        raise Cannot("the compiler failed, and no error is in a file of this tree")
    return 1 if printed else 2 if len(changes) < len(patches) else 0


def sweep():
    """Removes the folder of each run whose process is dead."""
    for folder in glob.glob(f"{glob.escape(tempfile.gettempdir())}/{PREFIX}*"):
        match = re.match(PREFIX + r"(\d+)-", os.path.basename(folder))
        if match:
            try:
                os.kill(int(match[1]), 0)
            except ProcessLookupError:
                shutil.rmtree(folder, ignore_errors=True)
            except PermissionError:
                pass


def main():
    # An exit through the `finally` below, which also stops the compiler.
    for number in (signal.SIGTERM, signal.SIGHUP):
        signal.signal(number, lambda number, _: sys.exit(128 + number))
    sweep()
    patches = sys.argv[2:] if sys.argv[1:2] == ["--patch"] else []
    paths = [] if patches else changed_paths()
    check_all = os.environ.get("ALL") == "1"
    if "--patch" in sys.argv and not patches:
        raise Cannot("--patch needs a patch file")
    if not paths and not check_all and not patches:
        print("typecheck: no changed file")
        return 0
    out = tempfile.mkdtemp(prefix=f"{PREFIX}{os.getpid()}-")
    try:
        return check(out, paths, check_all, patches)
    finally:
        shutil.rmtree(out, ignore_errors=True)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Cannot as fault:
        print(f"typecheck: {fault}", file=sys.stderr)
        sys.exit(2)
