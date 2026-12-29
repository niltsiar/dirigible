#!/usr/bin/env python3
"""Print the findings of a review-panel Workflow output file.

Usage: panel-read.py <output file>
The file holds the result of .claude/workflows/review-panel.js in one of these shapes: a task
output object whose `result` is the result object, the same with `result` as a JSON string, or the
bare result object. Text may come before the object. The script tries json.JSONDecoder().raw_decode
at each `{` in turn, from the end of each object it decodes, and takes the first JSON object whose
`result` is a panel object (or a JSON string of one), or that is a bare object with a `panel` list;
it skips other objects. A failed run is an empty file, or an object whose `result` is null, with its
`error`.
Output, one line each (a line break inside a finding text becomes a space):
  <lens>: raised <n>, survived <n>, refuted <n>, nits <n>, out of scope <n>
  survived|refuted|nit [<severity>, <weight>] <title>
  out of scope <lens> [<severity>, <weight>] <title>
  missing: none | missing: <lens keys>
A finding line ends with " | suggestion: <text>" when the finding has a suggestion that is not
blank, and a refuted line then with
" | ground: <ground>, source: <source> | skeptic: <reason>". A survived line ends with
" | overruled: <why>; skeptic: <reason>" when review-panel.js did not accept the refutation.
Exit 0: no lens is missing. Exit 1: a lens is missing, and nothing else (the line "missing: <keys>":
run each missing lens again). Exit 3: the run wrote no result, with the stderr line "panel-read: the
run wrote no result: <error text, or: read the error of the task notification>". Exit 2: a defect of
this script or an unexpected shape, with one stderr line and no traceback: no file, no panel object,
or a field that is missing or of the wrong type. review-panel.test.sh tests it.
"""
import json
import sys

HINT = "read the error of the task notification"
LISTS = ("survived", "refuted", "nits", "outOfScope")


class Fault(Exception):
    pass


class NoResult(Exception):
    pass


def flat(value):
    return " ".join(str(value).split())


def panel_of(value):
    if isinstance(value, str):
        try:
            value = json.loads(value)
        except ValueError:
            return None
    return value if isinstance(value, dict) and "panel" in value else None


def find_result(text):
    if not text.strip():
        raise NoResult(HINT)
    decoder = json.JSONDecoder()
    start = text.find("{")
    while start != -1:
        try:
            obj, end = decoder.raw_decode(text, start)
        except ValueError:
            obj, end = None, start + 1
        if isinstance(obj, dict) and "result" in obj:
            if obj["result"] is None:
                raise NoResult(flat(obj.get("error") or "") or HINT)
            result = panel_of(obj["result"])
            if result is not None:
                return result
        elif isinstance(obj, dict) and isinstance(obj.get("panel"), list):
            return obj
        start = text.find("{", end)
    raise Fault("no JSON object with a panel result")


def checked(result):
    if not isinstance(result["panel"], list):
        raise Fault("the result has no panel list")
    if not isinstance(result.get("missing"), list):
        raise Fault("the result has no missing list")
    for entry in result["panel"]:
        for key in LISTS:
            if not isinstance(entry.get(key), list):
                raise Fault("the %s field of a panel entry is no list" % key)
    return result


def line(head, finding, tail=""):
    suggestion = flat(finding.get("suggestion") or "")
    text = "%s [%s, %s] %s" % (head, finding["severity"], finding["weight"], flat(finding["title"]))
    if suggestion:
        text += " | suggestion: %s" % suggestion
    return text + tail


def render(result):
    out = []
    for entry in result["panel"]:
        lens = entry["lens"]
        survived, refuted, nits, outside = (entry[key] for key in LISTS)
        out.append(
            "%s: raised %d, survived %d, refuted %d, nits %d, out of scope %d"
            % (lens, entry["raised"], len(survived), len(refuted), len(nits), len(outside))
        )
        out += [line("survived", f, " | overruled: %s" % flat(f["overruled"]) if f.get("overruled") else "") for f in survived]
        for f in refuted:
            verdict = tuple(flat(f["skeptic"][key]) for key in ("ground", "source", "reason"))
            out.append(line("refuted", f, " | ground: %s, source: %s | skeptic: %s" % verdict))
        out += [line("nit", f) for f in nits]
        out += [line("out of scope %s" % lens, f) for f in outside]
    missing = result["missing"]
    out.append("missing: %s" % (", ".join(missing) if missing else "none"))
    return out, bool(missing)


def say(text):
    print("panel-read: %s" % flat(text), file=sys.stderr)


def main():
    if len(sys.argv) != 2:
        say("usage: panel-read.py <output file>")
        return 2
    try:
        try:
            with open(sys.argv[1], encoding="utf-8") as handle:
                text = handle.read()
        except FileNotFoundError:
            raise Fault("no file %s" % sys.argv[1])
        out, missing = render(checked(find_result(text)))
    except NoResult as error:
        say("the run wrote no result: %s" % error)
        return 3
    except Fault as fault:
        say(fault)
        return 2
    except Exception as error:
        say("unexpected result shape (%s: %s)" % (type(error).__name__, error))
        return 2
    print("\n".join(out))
    return 1 if missing else 0


if __name__ == "__main__":
    sys.exit(main())
