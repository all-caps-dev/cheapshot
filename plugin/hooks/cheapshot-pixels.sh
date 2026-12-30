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
  [ -d "$recent" ] && perl "${0%/*}/pixels-batch.pl" "$1" "$recent" "$sid" ${2+"$2"} 2>/dev/null
}
# Is the binary older than this plugin needs? Asked only when a keyword was typed and the session
# has no marker. A --help that fails or takes over 4 s does not count as older.
old_binary() {
  ob_help=$(perl -e 'alarm 4; exec @ARGV' cheapshot --help 2>&1 </dev/null) || return 1
  case "$ob_help" in ''|*'[--sealed]'*) return 1 ;; esac
}
keyword=$(printf '%s' "$input" | jq -er '.prompt | strings | ascii_downcase |
  select(test("\\A[ \\t\\r\\n]*#pixels([ \\t\\r\\n]+raw)?[ \\t\\r\\n]*\\z")) |
  if contains("raw") then "#pixels raw" else "#pixels" end' 2>/dev/null) || keyword=""
# CHE-903 #originals: the whole prompt, matched before the reset so it never
# cancels its own batch. "list" for step 1, the 4 digits for step 2.
originals=$(printf '%s' "$input" | jq -er '.prompt | strings | ascii_downcase |
  select(test("\\A[ \\t\\r\\n]*#originals([ \\t]+[0-9]{4})?[ \\t\\r\\n]*\\z")) |
  (capture("(?<c>[0-9]{4})") | .c) // "list"' 2>/dev/null) || originals=""
if [ -n "$originals" ] && { [ "${CHEAPSHOT_NO_ORIGINALS:-0}" = 1 ] || [ "${CHEAPSHOT_NO_PIXELS:-0}" = 1 ]; }; then
  originals=""
fi
if [ -n "$originals" ]; then
  . "${0%/*}/cheapshot-originals.sh"
  exit 0
fi
# A prompt that starts with #originals but is more than the keyword is an
# ordinary prompt; the person is told why nothing was listed or sent.
near=$(printf '%s' "$input" | jq -er '.prompt | strings | ascii_downcase |
  select(test("\\A[ \\t\\r\\n]*#originals"))' 2>/dev/null) || near=""
# Reset even if masking is temporarily disabled or the marker is gone.
[ -n "$keyword" ] || batch reset
if [ -n "$near" ] && [ -z "$keyword" ] && [ "${CHEAPSHOT_NO_ORIGINALS:-0}" != 1 ] && [ "${CHEAPSHOT_NO_PIXELS:-0}" != 1 ]; then
  printf '%s\n' '{"systemMessage":"cheapturn: #originals must be the whole message, so nothing was listed or sent."}'
  exit 0
fi
[ "${CHEAPSHOT_NO_PIXELS:-0}" != 1 ] || exit 0
[ "${CHEAPSHOT_PASSTHROUGH:-0}" != 1 ] || exit 0
command -v cheapshot >/dev/null 2>&1 || exit 0
base=${TMPDIR:-/tmp}
dir="${base%/}/cheapshot-$(id -u)"
if ! { [ -d "$dir" ] && [ ! -L "$dir" ] && [ -O "$dir" ] &&
  [ -n "$(find "$dir" -maxdepth 0 -type d -perm 700 2>/dev/null)" ] &&
  [ -f "$dir/pixels.$sid" ] && [ ! -L "$dir/pixels.$sid" ]; }; then
  # No marker, so no masked copy. When #pixels was typed and an older binary is why, say so.
  if printf '%s' "$input" | jq -e '.prompt | strings | test("(\\A|[ \\t\\r\\n])#pixels([ \\t\\r\\n]|\\z)"; "i")' >/dev/null 2>&1 && old_binary; then
    printf '%s\n' '{"systemMessage":"cheapturn: this cheapturn binary is older than the plugin, so #pixels did nothing. Update it: brew update && brew upgrade all-caps-dev/tap/cheapturn, then start a new session."}'
  fi
  exit 0
fi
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
  # A picture named with @ (@shot.png, @"my shot.png") is the same file as its plain path.
  printf '%s' "$input" | jq -j '.prompt | strings | gsub("(?<s>\\A|[ \\t\\r\\n])@(?=[^ \\t\\r\\n])"; .s)' 2>/dev/null
}
reply=$(prompt_text |
  cheapshot prompt-pixels --cwd "$cwd" --session "$sid" --tool Read 2>/dev/null) || exit 0
# Build both the hook reply and the list of successfully masked references
# before consuming anything. Errors and empty replies leave the page queued.
result=$(printf '%s' "$reply" | jq -ces --argjson page "$page" '
  def hook_reply:
    (if .notice == "" then {} else {systemMessage: .notice} end)
    + (if .context == "" then {} else {hookSpecificOutput: {hookEventName: "UserPromptSubmit", additionalContext: .context}} end);
  select(length == 1) | .[0] | select((.context | type) == "string" and (.notice | type) == "string")
  | select(.context != "" or .notice != "")
  | if ($page.paths | length) > 0 then
      # Swift standardizes absolute paths before returning them. Preserve
      # the original spelling and Read timestamp for the queue transaction.
      def normalized: split("/") | map(select(. != "" and . != ".")) | join("/");
      [.images[] | select(.status == "masked" and (.masked | type == "string" and length > 0))
        | .source | strings] as $success
      | select(($success | length) == 0 or .context != "")
      | ($success | map(normalized)) as $keys
      | (reduce ($page.paths | keys[]) as $i ({};
           if ($keys | index($page.paths[$i] | normalized)) != null
           then .[$page.paths[$i]] = $page.times[$i] else . end)) as $shown
      | ([.images[].source | strings | select(length > 0)] + $page.paths | unique | sort_by(length) | reverse) as $sources
      | .context |= (reduce $sources[] as $path (.; split($path) | join("a selected image")))
      | ($success | map(split("/") | last)) as $names
      | (($page.paths|length) - ($shown|length)) as $failed
      | ($page.remaining + $failed) as $left
      | (if ($names|length) == 0 then "cheapturn:"
         else "cheapturn: showing " + ($names|join(", "))
           + (if $left > 0 then " (\($names|length) of \($left + ($names|length)))." else "" end)
         end
         + (if $failed > 0 then " \($failed) could not be shown." else "" end)
         + (if $failed > 0 and $page.raw == 1 then " Type #pixels raw again to retry."
            elif $left > 0 then " Type #pixels again for the next 4. \($left) remaining." else "" end)) as $summary
      | .notice = ([$summary, .notice] | map(select(. != "")) | join("\n"))
      | {output: hook_reply, receipt: {generation:$page.generation, started:$page.started, raw:$page.raw, shown:$shown}}
    else {output: hook_reply} end' 2>/dev/null) || exit 0
out=$(printf '%s' "$result" | jq -ce '.output' 2>/dev/null) || exit 0
if [ -n "$keyword" ]; then
  receipt=$(printf '%s' "$result" | jq -cr '.receipt // empty' 2>/dev/null) || exit 0
  if [ -n "$receipt" ]; then
    printf '%s' "$receipt" | batch commit || exit 0
  fi
fi
printf '%s\n' "$out"
