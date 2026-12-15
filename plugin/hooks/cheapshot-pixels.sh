#!/bin/sh
# UserPromptSubmit. Only the prompt goes to the parser. SessionStart owns
# the handoff, so a session without a stamp cannot run two prompt handlers.
set -u
[ "${CHEAPSHOT_NO_PIXELS:-0}" != 1 ] || exit 0
[ "${CHEAPSHOT_PASSTHROUGH:-0}" != 1 ] || exit 0
command -v jq >/dev/null 2>&1 && command -v cheapshot >/dev/null 2>&1 || exit 0
input=$(cat) || exit 0
sid=$(printf '%s' "$input" | jq -er '.session_id | strings | select(test("^[A-Za-z0-9._][A-Za-z0-9._-]*\\z"))' 2>/dev/null) || exit 0
base=${TMPDIR:-/tmp}
dir="${base%/}/cheapshot-$(id -u)"
[ -d "$dir" ] && [ ! -L "$dir" ] && [ -O "$dir" ] &&
  [ -n "$(find "$dir" -maxdepth 0 -type d -perm 700 2>/dev/null)" ] &&
  [ -f "$dir/pixels.$sid" ] && [ ! -L "$dir/pixels.$sid" ] || exit 0
cwd=$(printf '%s' "$input" | jq -er '.cwd | strings | select(startswith("/"))' 2>/dev/null) || exit 0
reply=$(printf '%s' "$input" | jq -j '.prompt | strings' 2>/dev/null |
  cheapshot prompt-pixels --cwd "$cwd" --session "$sid" --tool Read 2>/dev/null) || exit 0
# Buffer one complete reply. Never show a person-only rules warning to the model.
out=$(printf '%s' "$reply" | jq -ces '
  select(length == 1) | .[0] | select((.context | type) == "string" and (.notice | type) == "string")
  | select(.context != "" or .notice != "")
  | (if .notice == "" then {} else {systemMessage: .notice} end)
    + (if .context == "" then {} else {hookSpecificOutput: {hookEventName: "UserPromptSubmit", additionalContext: .context}} end)' 2>/dev/null) || exit 0
printf '%s\n' "$out"
