#!/usr/bin/env python3
"""Print the findings of a review-panel Workflow output file.

Usage: panel-read.py <output file>
The file holds the result of .claude/workflows/review-panel.js in one of these shapes: a task
output object whose `result` is the result object, the same with `result` as a JSON string, or the
bare result object. Text may come before the object. The script tries json.JSONDecoder().raw_decode
at each `{` in turn and takes the first JSON object that has a `result` or a `panel` key.
Output, one line each (a line break inside a finding text becomes a space):
  <lens>: raised <n>, survived <n>, refuted <n>, nits <n>, out of scope <n>
  survived|refuted|nit [<severity>, <weight>] <title>
  out of scope <lens> [<severity>, <weight>] <title>
  missing: none | missing: <lens keys>
A finding line ends with " | suggestion: <text>" when the finding has a suggestion, and a refuted
line then with " | skeptic: <reason>".
Exit 0: no lens is missing. Exit 1: a lens is missing, and nothing else (the line "missing: <keys>":
run each missing lens again). Exit 2: a fault of the input or of the result shape, with one stderr
line and no traceback: no file, an empty file, no JSON object with a `result` or `panel` key, a
failed run (`result` null, with its `error`), a `result` string that is no JSON, or a result with
no `panel` list, a panel entry with no `lens`, or another missing field. A defect of this script
gives exit 2 too. review-panel.test.sh tests it.
"""
import json
import sys


class Fault(Exception):
    pass


def find_object(text):
    decoder = json.JSONDecoder()
    start = text.find("{")
    while start != -1:
        try:
            obj, _ = decoder.raw_decode(text, start)
        except ValueError:
            obj = None
        if isinstance(obj, dict) and ("result" in obj or "panel" in obj):
            return obj
        start = text.find("{", start + 1)
    raise Fault("no JSON object with a result or panel key")


def result_of(obj):
    result = obj.get("result", obj)
    if result is None:
        raise Fault("the run failed: %s" % obj.get("error", "no error text"))
    if isinstance(result, str):
        try:
            result = json.loads(result)
        except ValueError:
            raise Fault("result is a string that is no JSON")
    if not isinstance(result, dict) or not isinstance(result.get("panel"), list):
        raise Fault("the result has no panel list")
    if not isinstance(result.get("missing"), list):
        raise Fault("the result has no missing list")
    return result


def flat(value):
    return " ".join(str(value).split())


def line(head, finding, tail=""):
    suggestion = finding.get("suggestion")
    text = "%s [%s, %s] %s" % (head, finding["severity"], finding["weight"], flat(finding["title"]))
    if suggestion:
        text += " | suggestion: %s" % flat(suggestion)
    return text + tail


def render(result):
    out = []
    for entry in result["panel"]:
        lens = entry["lens"]
        survived, refuted = entry["survived"], entry["refuted"]
        nits, outside = entry["nits"], entry["outOfScope"]
        out.append(
            "%s: raised %d, survived %d, refuted %d, nits %d, out of scope %d"
            % (lens, entry["raised"], len(survived), len(refuted), len(nits), len(outside))
        )
        out += [line("survived", f) for f in survived]
        out += [line("refuted", f, " | skeptic: %s" % flat(f["skeptic"]["reason"])) for f in refuted]
        out += [line("nit", f) for f in nits]
        out += [line("out of scope %s" % lens, f) for f in outside]
    missing = result["missing"]
    out.append("missing: %s" % (", ".join(missing) if missing else "none"))
    return out, bool(missing)


def main():
    if len(sys.argv) != 2:
        print("usage: panel-read.py <output file>", file=sys.stderr)
        return 2
    try:
        with open(sys.argv[1], encoding="utf-8") as handle:
            text = handle.read()
        out, missing = render(result_of(find_object(text)))
    except Fault as fault:
        print("panel-read: %s" % fault, file=sys.stderr)
        return 2
    except Exception as error:
        message = flat("%s: %s" % (type(error).__name__, error))
        print("panel-read: unexpected result shape (%s)" % message, file=sys.stderr)
        return 2
    print("\n".join(out))
    return 1 if missing else 0


if __name__ == "__main__":
    sys.exit(main())
