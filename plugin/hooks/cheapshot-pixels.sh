#!/bin/sh
# UserPromptSubmit. Ordinary prompts start a fresh batch. Bare #pixels pages
# through the preceding Reads, using the existing masking and ticket path.
set -u
command -v jq >/dev/null 2>&1 || exit 0
input=$(cat) || exit 0
sid=$(printf '%s' "$input" | jq -er '.session_id | strings | select(test("^[A-Za-z0-9._][A-Za-z0-9._-]*\\z"))' 2>/dev/null) || exit 0
home=${CHEAPSHOT_HOME:-${HOME:-}/Library/Application Support/cheapshot}
recent="${home%/}/recent"
batch() {
  case "$home" in /*) ;; *) return 1 ;; esac
  [ -d "$recent" ] && perl "${0%/*}/pixels-batch.pl" "$1" "$recent" "$sid" 2>/dev/null
}
keyword=$(printf '%s' "$input" | jq -er '.prompt | strings | ascii_downcase |
  select(test("\\A[ \\t\\r\\n]*#pixels([ \\t\\r\\n]+raw)?[ \\t\\r\\n]*\\z")) |
  if contains("raw") then "#pixels raw" else "#pixels" end' 2>/dev/null) || keyword=""
# Reset even if masking is temporarily disabled or the marker is gone.
[ -n "$keyword" ] || batch reset
[ "${CHEAPSHOT_NO_PIXELS:-0}" != 1 ] || exit 0
[ "${CHEAPSHOT_PASSTHROUGH:-0}" != 1 ] || exit 0
command -v cheapshot >/dev/null 2>&1 || exit 0
base=${TMPDIR:-/tmp}
dir="${base%/}/cheapshot-$(id -u)"
[ -d "$dir" ] && [ ! -L "$dir" ] && [ -O "$dir" ] &&
  [ -n "$(find "$dir" -maxdepth 0 -type d -perm 700 2>/dev/null)" ] &&
  [ -f "$dir/pixels.$sid" ] && [ ! -L "$dir/pixels.$sid" ] || exit 0
cwd=$(printf '%s' "$input" | jq -er '.cwd | strings | select(startswith("/"))' 2>/dev/null) || exit 0

page=""
case "$keyword" in
  '#pixels') page=$(batch take) || page="" ;;
  '#pixels raw') page=$(batch raw) || page="" ;;
esac
[ -n "$page" ] || page='{"paths":[],"remaining":0}'
prompt_text() {
  # An attachment line gives Swift exactly one literal path, including spaces.
  if printf '%s' "$page" | jq -ej --arg keyword "$keyword" '
    select(.paths|length > 0) | $keyword, (.paths[] | "\n[Attached image \"Read\" is saved at: \(.)]")'
  then return; fi
  printf '%s' "$input" | jq -j '.prompt | strings' 2>/dev/null
}
reply=$(prompt_text |
  cheapshot prompt-pixels --cwd "$cwd" --session "$sid" --tool Read 2>/dev/null) || exit 0
# Only the person sees original names and rules warnings. Preserve masked
# paths and one-view instructions. Report only actual successes as shown.
out=$(printf '%s' "$reply" | jq -ces --argjson page "$page" '
  select(length == 1) | .[0] | select((.context | type) == "string" and (.notice | type) == "string")
  | select(.context != "" or .notice != "")
  | if ($page.paths | length) > 0 then
      ([.images[].source | strings | select(length > 0)] + $page.paths | unique | sort_by(length) | reverse) as $sources
      | .context |= (reduce $sources[] as $path (.; split($path) | join("a selected image")))
      | [.images[] | select(.status == "masked") | .source | strings | split("/") | last] as $names
      | ($page.remaining) as $left
      | (if ($names|length) == 0 then "" else "cheapshot: showing " + ($names|join(", ")) end) as $shown
      | (if $left > 0 then
           $shown + (if $shown == "" then "cheapshot:" else " (\($names|length) of \($left + ($page.paths|length)))." end)
           + " Type #pixels again for the next 4. \($left) remaining."
         else $shown end) as $summary
      | .notice = ([$summary, .notice] | map(select(. != "")) | join("\n"))
    else . end
  | (if .notice == "" then {} else {systemMessage: .notice} end)
    + (if .context == "" then {} else {hookSpecificOutput: {hookEventName: "UserPromptSubmit", additionalContext: .context}} end)' 2>/dev/null) || exit 0
printf '%s\n' "$out"
