#!/bin/bash
# PreToolUse hook for the Skill tool: refuse a skill of this repo that a global skill of the same
# name hides, because the Skill tool then loads the global text with no warning. The message names
# the file to read. With no such global skill, the call passes and loads the repo skill. The hook is
# a pointer, not a safety guard: an input that it cannot read passes, and it does not see a skill
# that the user types as /<name>. Exit 2 blocks the call and shows the message to the agent.

# plutil reads JSON and ships with every macOS; jq does not ship with macOS 14.
name="$(plutil -extract tool_input.skill raw -o - - 2>/dev/null)" || exit 0
[[ $name =~ ^[A-Za-z0-9_-]+$ ]] || exit 0
root="$(cd "$(dirname "$0")/../.." && pwd)" || exit 0
own="$root/.claude/skills/$name/SKILL.md"
global="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/skills/$name/SKILL.md"
[[ -f $own && -f $global && ! $global -ef $own ]] || exit 0
echo "BLOCKED by .claude/hooks/skill-guard.sh: a global skill hides the $name skill of this repo. In place of this Skill call, read $own and follow it. Read it again after a compaction." >&2
exit 2
