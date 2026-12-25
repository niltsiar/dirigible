#!/bin/bash
# Check that skill-guard.sh refuses a Skill call only when a global skill hides a skill of the repo,
# and that .claude/settings.json registers it. Each case uses a fixture repo and a fixture HOME.
# Run by `make test-hooks`.
# Runs: .claude/hooks/skill-guard.sh .claude/settings.json
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
failures=0
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }
tmp="$(mktemp -d)" || exit 1
trap 'rm -rf "$tmp"' EXIT
unset CLAUDE_CONFIG_DIR

# The hook finds its repo from its own path, so the fixture repo holds a copy of it.
repo="$tmp/repo" home="$tmp/home"
hook="$repo/.claude/hooks/skill-guard.sh"
skill() { mkdir -p "$1/skills/$2" && echo "$1" > "$1/skills/$2/SKILL.md"; }
mkdir -p "$repo/.claude/hooks" "$home/.claude/skills"
cp "$here/skill-guard.sh" "$hook" || exit 1
skill "$repo/.claude" hidden
skill "$home/.claude" hidden
skill "$repo/.claude" repo-only
skill "$home/.claude" global-only
skill "$repo/.claude" linked
ln -s "$repo/.claude/skills/linked" "$home/.claude/skills/linked"
skill "$repo/.claude" hidden-by-link
skill "$tmp/shared" hidden-by-link
ln -s "$tmp/shared/skills/hidden-by-link" "$home/.claude/skills/hidden-by-link"

expect() { # <exit> <input> <case>
  printf '%s' "$2" | HOME="$home" "$hook" > "$tmp/out" 2> "$tmp/err"
  local code=$?
  [[ $code -eq $1 ]] || fail "$3: expected exit $1, got $code: $(cat "$tmp/err")"
}
call() { printf '{"tool_name":"Skill","tool_input":{"skill":"%s","args":"a \\"b\\""}}' "$1"; }

expect 2 "$(call hidden)" 'a skill that a global skill hides'
grep -qF "$repo/.claude/skills/hidden/SKILL.md" "$tmp/err" || fail "the message does not name the repo file: $(cat "$tmp/err")"
[[ "$(wc -l < "$tmp/err")" -eq 1 ]] || fail "the message is not one line: $(cat "$tmp/err")"
expect 2 "$(call hidden-by-link)" 'a global skill that is a link to another folder'
expect 0 "$(call linked)" 'a global skill that is a link to the repo skill'
expect 0 "$(call repo-only)" 'a skill that only the repo has'
expect 0 "$(call global-only)" 'a skill that only the user has'
expect 0 "$(call plugin:hidden)" 'a plugin skill with the name of a repo skill'
expect 0 "$(call ../skills/hidden)" 'a name that is a path'
expect 0 'not json' 'an input that is not JSON'
expect 0 '{"tool_input":{}}' 'an input with no skill name'

# CLAUDE_CONFIG_DIR replaces ~/.claude.
export CLAUDE_CONFIG_DIR="$tmp/config"
expect 0 "$(call hidden)" 'a config folder with no global skill'
skill "$tmp/config" repo-only
expect 2 "$(call repo-only)" 'a skill that the config folder hides'

matcher="$(jq -r '.hooks.PreToolUse[] | select(any(.hooks[]; .command | endswith("/skill-guard.sh"))) | .matcher' "$here/../settings.json")"
[[ $matcher == Skill ]] || fail ".claude/settings.json does not register skill-guard.sh for Skill: '$matcher'"

[[ $failures -eq 0 ]] || { echo "$failures failure(s)"; exit 1; }
echo "skill-guard: all cases pass"
