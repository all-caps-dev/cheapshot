# CHE-903 #originals, sourced by cheapshot-pixels.sh (POSIX sh) with $input,
# $sid, $recent, $originals ("list" or the 4-digit code) and batch() set.
#
# Step 1 (#originals) blocks the prompt, so the model gets nothing, and shows
# the person what cheapshot held back in each recent image (names and counts,
# never values) and a 4-digit code the model is never sent. Step 2
# (#originals <code>) spends the offer: the prompt goes through with one
# unredacted view per listed image, which the Read hook hands out once.
#
# Fail closed: from here on every exit blocks the prompt unless a reply was
# printed, so a live code never reaches the model, and an approval that was
# made but not delivered is revoked.
replied=0
approved=0
o_block() {
  # $1: the reason the person sees. The prompt itself is left out of it.
  jq -cn --arg r "$1" '{decision: "block", reason: $r,
    hookSpecificOutput: {hookEventName: "UserPromptSubmit", suppressOriginalPrompt: true}}' 2>/dev/null ||
    printf '%s\n' '{"decision":"block","reason":"cheapturn: something failed, so nothing was sent. Type #originals for a new list.","hookSpecificOutput":{"hookEventName":"UserPromptSubmit","suppressOriginalPrompt":true}}'
  replied=1
}
o_exit() {
  if [ "$replied" != 1 ]; then
    [ "$approved" = 1 ] && batch revoke
    printf '%s\n' '{"decision":"block","reason":"cheapturn: something failed, so nothing was sent. Type #originals for a new list.","hookSpecificOutput":{"hookEventName":"UserPromptSubmit","suppressOriginalPrompt":true}}'
  fi
  # Claude Code reads a hook's JSON only on exit 0; any other status is a
  # non-blocking error that lets the prompt through. Every path here has
  # printed its JSON by now.
  exit 0
}
trap o_exit EXIT
trap 'exit 1' HUP INT TERM

# Strict mode promises that only a terminal allow or CHEAPSHOT_PASSTHROUGH=1
# releases pixels, and a hook cannot prove a person typed this.
if [ "${CHEAPSHOT_STRICT:-0}" = 1 ]; then
  cli=cheapshot; command -v cheapturn >/dev/null 2>&1 && cli=cheapturn
  o_block "cheapturn: #originals is off under CHEAPSHOT_STRICT=1. To send an original, run $cli allow <path> in a terminal."
  exit 0
fi
if [ "${CHEAPSHOT_PASSTHROUGH:-0}" = 1 ]; then
  o_block "cheapturn: CHEAPSHOT_PASSTHROUGH=1 is on, so images already go out unredacted; #originals has nothing to do."
  exit 0
fi
no_image="cheapturn: no recent image to list. Ask the agent to read it again, then type #originals."
command -v cheapshot >/dev/null 2>&1 || { o_block "cheapturn: the cheapturn binary is not on PATH, so nothing was listed or sent."; exit 0; }
o_base=${TMPDIR:-/tmp}
o_dir="${o_base%/}/cheapshot-$(id -u)"
[ -d "$o_dir" ] && [ ! -L "$o_dir" ] && [ -O "$o_dir" ] &&
  [ -n "$(find "$o_dir" -maxdepth 0 -type d -perm 700 2>/dev/null)" ] &&
  [ -f "$o_dir/pixels.$sid" ] && [ ! -L "$o_dir/pixels.$sid" ] || {
    old_binary && no_image="cheapturn: this cheapturn binary is older than the plugin, so nothing was listed or sent. Update it: brew update && brew upgrade all-caps-dev/tap/cheapturn, then start a new session."
    o_block "$no_image"; exit 0; }

if [ "$originals" != list ]; then
  # Step 2. One try per code: approve deletes the offer on anything but a match.
  # Armed before the call: an approval the helper saved but this script could
  # not deliver is revoked on the way out.
  approved=1
  res=$(printf '' | batch approve "$originals") || exit 1
  status=$(printf '%s' "$res" | jq -er '.status | strings' 2>/dev/null) || exit 1
  if [ "$status" != ok ]; then
    approved=0
    if [ "$status" = expired ]; then
      o_block "cheapturn: that code expired, so nothing was sent. Type #originals for a new list."
    else
      o_block "cheapturn: that code does not match, so nothing was sent. Type #originals for a new list."
    fi
    exit 0
  fi
  out=$(printf '%s' "$res" | jq -ce '
    .paths as $p | select(($p | length) > 0) |
    {systemMessage: ("cheapturn: the agent can see \($p | length) original" + (if ($p | length) > 1 then "s" else "" end) + " once."),
     hookSpecificOutput: {hookEventName: "UserPromptSubmit",
       additionalContext: ("The person approved one unredacted view of each of these images. Use the Read tool once on each path, within 5 minutes: "
         + ($p | map(tojson) | join(" ")))}}' 2>/dev/null) || exit 1
  printf '%s\n' "$out" || exit 1
  replied=1
  exit 0
fi

# Step 1. The same page bare #pixels would show: up to 4 newest, each checked
# against the hash its Read saved.
page=$(batch take) || { o_block "$no_image"; exit 0; }
count=$(printf '%s' "$page" | jq -er '.paths | length' 2>/dev/null) || exit 1
if [ "$count" = 0 ]; then o_block "$no_image"; exit 0; fi
listing=$(printf '%s' "$page" | jq -c '{paths}' | cheapshot prompt-originals --list 2>/dev/null)
rc=$?
if [ "$rc" = 2 ]; then
  o_block "cheapturn: this cheapturn binary is older than the plugin and cannot list originals. Update it: brew update && brew upgrade all-caps-dev/tap/cheapturn"
  exit 0
fi
[ "$rc" = 0 ] || exit 1
# What can be offered: checked, something held back, and the bytes listed are
# the bytes the Read saved.
want=$(printf '%s' "$listing" | jq -ce --argjson page "$page" '
  ([$page.paths, $page.hashes] | transpose | map({key: .[0], value: .[1]}) | from_entries) as $h
  | {generation: $page.generation,
     files: [.files[] | select(.status == "checked" and $h[.path] == .sha256
       and ((.tags | length) > 0 or .hidden_lines > 0 or .low_confidence_lines > 0))
       | {path, hash: .sha256}]}' 2>/dev/null) || exit 1
offer=$(printf '%s' "$want" | batch offer) || exit 1
code=$(printf '%s' "$offer" | jq -er '.code | strings' 2>/dev/null) || exit 1
# The list shows what the helper accepted, not what was asked for: an image
# whose queue entry expired or changed while the masker ran is not offered.
reason=$(printf '%s' "$listing" | jq -er --argjson page "$page" --argjson offer "$offer" --arg code "$code" '
  def name: split("/") | last
    | gsub("[\u0001-\u001f\u007f-\u009f\u200e\u200f\u2028\u2029\u202a-\u202e\u2066-\u2069]"; "?")
    | if length > 40 then .[:39] + "\u2026" else . end;
  def times($n): if $n != null and $n > 1 then " x\($n)" else "" end;
  def lines($n): " x\($n) line" + (if $n > 1 then "s" else "" end);
  ([$page.paths, $page.hashes] | transpose | map({key: .[0], value: .[1]}) | from_entries) as $h
  | (if $code == "" then [] else $offer.offered end) as $offered
  | [.files[] |
      (.path | name) + ": " +
      if .status != "checked" then "[UNCHECKED] cheapturn could not read all of it, so it may hold more"
      elif $h[.path] != .sha256 or (.path | IN($offer.changed[])) then "changed or expired since the agent read it, so it is not offered"
      elif (.path | IN($offered[]) | not) then "nothing was held back"
      else
        ([.tags[] | "[\(.name)]" + times(.count)]
         + (if (.tags | length) == 0 and .hidden_lines > .low_confidence_lines
            then ["[POSSIBLE_SECRET]" + lines(.hidden_lines - .low_confidence_lines)] else [] end)
         + (if .low_confidence_lines > 0 then ["[LOW_CONFIDENCE]" + lines(.low_confidence_lines)] else [] end)
         | join(" "))
        + (if .hidden_lines > 0 then " (at least \(.hidden_lines) lines hidden)" else "" end)
      end] as $lines
  | ($offered | length) as $n
  | ([.files[] | select(.path | IN($offered[])) | .tags[] | select(.key)] | length > 0) as $keys
  | if $n == 0 and ([.files[] | select(.status != "checked")] | length) == 0
      and ([.files[] | select($h[.path] != .sha256)] | length) == 0 and ($offer.changed | length) == 0 then
      "cheapturn: nothing was held back. Type #pixels to show the agent the picture."
    elif $n == 0 then
      (["cheapturn: nothing can be sent:"] + ($lines | map("  " + .))) | join("\n")
    else
      (["cheapturn: these would be sent out:"] + ($lines | map("  " + .))
       + (if $keys then ["This list includes keys or passwords."] else [] end)
       + ["To send \(if $n == 1 then "this image" else "these \($n) images" end) once, type #originals \($code) within 5 minutes. Any other message cancels."])
      | join("\n")
    end' 2>/dev/null) || exit 1
o_block "$reason"
exit 0
