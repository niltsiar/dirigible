#!/bin/bash
# The case blocks of a long script test, as in .claude/hooks/git-guardrails.test.sh. A test of scripts/
# sources this file before its first block. A block is `if case_block <label>; then`, its cases, and
# `fi # <label>`, with no indent. It must also run alone: what two blocks use stands before the first one.
# HOOK_CASES=<ERE> runs only the blocks whose label matches the whole value. Write it with no anchors:
# make drops a trailing $. A block prints its label when it starts. A value that matches no label exits 1.
cases_value="${HOOK_CASES:-.*}"
# A script under test gets no filter: test-hooks.sh refuses it in the hooks pass of a fixture repo.
unset HOOK_CASES
cases_labels="$(sed -n 's/^if case_block \([a-z-]*\); then$/\1/p' "$0")"
case_block() { # <label>: true when the block of the label runs
  [[ "$1" =~ ^($cases_value)$ ]] && echo "$1"
}
cases_hit=no
for label in $cases_labels; do case_block "$label" > /dev/null && cases_hit=yes; done
[[ $cases_hit == yes ]] || {
  echo "HOOK_CASES='$cases_value' matches no case block of scripts/${0##*/}. Labels: ${cases_labels//$'\n'/ }" >&2
  echo "Run one test with a label: scripts/with-lock.sh make test-hooks HOOK_TESTS=scripts/${0##*/} HOOK_CASES='<label>'" >&2
  exit 1
}
