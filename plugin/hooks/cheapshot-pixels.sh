#!/bin/sh
# UserPromptSubmit. Only a standalone keyword may use the last Read. SessionStart owns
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
# Explicit paths, pasted placeholders and attachment lines always go through
# unchanged. Use the attachment grammar for one literal path, so quotes, spaces
# and words inside a filename cannot become additional candidates.
last_image() {
  home=${CHEAPSHOT_HOME:-${HOME:-}/Library/Application Support/cheapshot}
  case "$home" in /*) ;; *) return 1 ;; esac
  recent="${home%/}/recent"
  file="$recent/last.$sid"
  [ -d "$recent" ] && [ ! -L "$recent" ] &&
    [ -n "$(find "$recent" -maxdepth 0 -type d -user "$(id -u)" -perm 700)" ] &&
    [ -f "$file" ] && [ ! -L "$file" ] || return 1
  record=$(jq -ces --arg sid "$sid" '
    select(length == 1) | .[0] | select(.sid == $sid and .at <= now and now - .at < 300)
    | select(.path | startswith("/") and (contains("]")|not) and (test("[[:cntrl:]]")|not))' "$file") || return 1
  path=$(printf %s "$record" | jq -er '.path') || return 1
  [ -f "$path" ] || return 1
  # Leave room for the 40-second masker inside the 50-second prompt hook.
  # exec preserves the alarm across shasum (including a stall opening the
  # file). No timeout(1) on macOS. Any failure leaves the prompt unchanged.
  digest=$(perl -e 'alarm 5; exec @ARGV or die' shasum -a 256 "$path") || return 1
  # A newer Read may have invalidated this selection during the hash.
  [ -f "$file" ] && [ ! -L "$file" ] &&
    jq -es --argjson saved "$record" --arg hash "${digest%% *}" '
      length == 1 and .[0] == $saved and $saved.hash == $hash and now - $saved.at < 300' "$file" >/dev/null || return 1
}
bound=""
if keyword=$(printf '%s' "$input" | jq -er '.prompt | strings | ascii_downcase |
    select(test("\\A[ \\t\\r\\n]*#pixels([ \\t\\r\\n]+raw)?[ \\t\\r\\n]*\\z")) |
    if contains("raw") then "#pixels raw" else "#pixels" end' 2>/dev/null) &&
    last_image 2>/dev/null; then
  bound=$path
fi
prompt_text() {
  if [ -n "$bound" ]; then
    printf '%s\n[Attached image "Read" is saved at: %s]' "$keyword" "$bound"
  else
    printf '%s' "$input" | jq -j '.prompt | strings' 2>/dev/null
  fi
}
reply=$(prompt_text |
  cheapshot prompt-pixels --cwd "$cwd" --session "$sid" --tool Read 2>/dev/null) || exit 0
# Buffer one complete reply. Never show a person-only rules warning to the model.
# Swift names the original in its context. For bare requests, keep that
# name on the person side only, retaining the masked copy path for Read.
out=$(printf '%s' "$reply" | jq -ces --arg bound "$bound" '
  select(length == 1) | .[0] | select((.context | type) == "string" and (.notice | type) == "string")
  | select(.context != "" or .notice != "")
  | if $bound != "" and .images[0].status != "refused" then
      (.images[0].source // $bound) as $source
      | .context |= (split($source) | join("the last image"))
      | .notice = (["cheapshot: #pixels used \($bound | split("/") | last) from the last Read.", .notice]
          | map(select(. != "")) | join("\n"))
    else . end
  | (if .notice == "" then {} else {systemMessage: .notice} end)
    + (if .context == "" then {} else {hookSpecificOutput: {hookEventName: "UserPromptSubmit", additionalContext: .context}} end)' 2>/dev/null) || exit 0
printf '%s\n' "$out"
