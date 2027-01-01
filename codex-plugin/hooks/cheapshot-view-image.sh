#!/bin/sh
# POSIX sh. cheapshot PreToolUse hook for Codex's view_image tool.
#
# Input: the Codex hook JSON on stdin (tool_name, tool_input.path, cwd, session_id, ...).
# Output: always one JSON object on stdout and exit 0. It is one of two answers:
#   - deny, whose permissionDecisionReason is what the model sees: the redacted text of the image
#     plus one savings line, or why nothing was read. Codex hands that reason to the model in
#     place of the image, so a deny is how the text gets there.
#   - allow with updatedInput, only for a one-shot `cheapshot allow` or `cheapshot mask` entry
#     whose hash matches: view_image is pointed at a fresh private copy whose bytes were checked.
# Never an ask decision (Codex rejects it), never a bare allow (Codex rejects allow without updatedInput),
# never an empty reply (Codex runs the tool on exit 0 with empty stdout, so the pixels would go
# to the model unread). Every exit path prints a deny or that allow. If the script dies before it
# has replied, the EXIT trap prints a fixed deny; if even that cannot be written, it exits 2 with
# the reason on stderr, which Codex also treats as a block. hooks.json sets onFailure "block", so
# a crash or Codex's 120 s timeout blocks the call too.
#
# Ported from plugin/hooks/cheapshot-read.sh (the Claude Code Read hook). What differs:
#   - every failure denies: there is no pass-through mode, no blank-photo pass, no PDF leniency
#     and no ask. A .pdf name is denied without OCR and the model is told to use the
#     cheapshot_ocr MCP tool. Any other name that is not an image type is denied too.
#   - the model is never told to run cheapshot in a shell (Codex's shell is sandboxed, and the
#     binary needs Vision). `cheapshot allow` and `cheapshot mask` are named only to the user, in
#     systemMessage and on stderr, to run in a terminal on the host.
#   - a hit on the allowlist rewrites tool_input.path (Claude's Read used file_path).
#   - calls aimed at another environment (tool_target_is_remote, or tool_input.environment_id)
#     are denied: the hook can only read files on this Mac.
set -u

# The reply guard. replied flips to 1 just before the one reply is printed; the EXIT trap prints
# a fixed deny when the script ends without one (set -u on an unset name, a missing tool, a bug).
replied=0
errf=/dev/null
locked=0
allow_lock=/dev/null
fixed_deny='{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"cheapturn stopped before it could read this image, so view_image was denied. Tell the user."},"systemMessage":"cheapturn: the hook stopped early, so view_image was denied. See the hook stderr."}'
keep=""
nt_file=""
# claimed lists the entries this hook has claimed (below). give_back frees them while they are still in
# the allow file, so a hook that was stopped, or whose rewrite failed, leaves them for the next try.
# The list is cleared first: a claim is never given back twice, which could free a peer's.
# $keep is moved over the allow file, so once it is gone the entry is spent and its claim stays.
claimed=""
give_back() {
  gb=$claimed; claimed=""
  [ -e "$keep" ] || return 0
  for gb_h in $gb; do rm -f "$grants/used.$gb_h"; done
}
drop_dir() { rm -f "$1/owner"; rmdir "$1" 2>/dev/null; }
on_exit() {
  [ "$errf" = /dev/null ] || rm -f "$errf"
  [ -n "$nt_file" ] && rm -f "$nt_file"
  [ -n "$keep" ] && { give_back; rm -f "$keep"; }
  if [ "$locked" = 1 ]; then locked=0; drop_dir "$allow_lock"; fi
  if [ "$replied" != 1 ]; then
    replied=1
    if ! printf '%s\n' "$fixed_deny"; then
      echo "cheapturn: the hook stopped early and could not write its reply, so view_image was blocked." >&2
      exit 2
    fi
    exit 0
  fi
}
trap on_exit EXIT
trap 'replied=1; exit 129' HUP
trap 'replied=1; exit 130' INT
trap 'replied=1; exit 143' TERM

# Budget for every binary run together, counted from here. Codex kills the hook at the 120 s
# timeout in hooks.json and then blocks the call (onFailure "block"), so a timeout cannot leak
# pixels; the budget is there so the user gets a useful message instead of a bare failure. 90 s
# leaves room under 120 s for the poll, the kill and the reply. CHEAPSHOT_TEST_HOOK_BUDGET is for
# the tests and can only shrink it (a whole number from 1 to 89; anything else is ignored).
budget=90
case "${CHEAPSHOT_TEST_HOOK_BUDGET:-}" in
  ''|0*|*[!0-9]*) ;;
  *) [ "$CHEAPSHOT_TEST_HOOK_BUDGET" -lt "$budget" ] 2>/dev/null && budget=$CHEAPSHOT_TEST_HOOK_BUDGET ;;
esac
# The binary's opt-in longer read budget is for CLI use only: the hook never passes it on.
unset CHEAPSHOT_READ_BUDGET
start=$(date +%s)
deadline=$((start + budget))
input=$(cat)

# Prints the reply and marks it sent. $1 is a complete JSON object.
reply() {
  replied=1
  if ! printf '%s\n' "$1"; then
    echo "cheapturn: could not write the reply, so view_image was blocked." >&2
    exit 2
  fi
  exit 0
}

# The name to print in commands for a person. A program older than 0.8.0 has only the name
# cheapshot, which is also the one this hook runs.
cli=cheapshot
command -v cheapturn >/dev/null 2>&1 && cli=cheapturn

if ! command -v jq >/dev/null 2>&1; then
  # No jq means no JSON parsing. The matcher already limits this hook to view_image, so every
  # call is denied with a fixed reply. The model's reason names no fix; the user's does.
  echo "cheapturn: jq is missing, so view_image was denied. Install it: brew install jq" >&2
  reply '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"cheapturn: jq is missing, so this image was not read. Tell the user."},"systemMessage":"cheapturn: jq is missing, so view_image was denied. Install it: brew install jq"}'
fi

# A deny: $1 is what the model sees, $2 what the user sees (systemMessage and stderr). Built in a
# buffer, so a jq that fails part way prints nothing of it, and a fixed deny goes out instead.
# What the finished read said about redaction (redaction_word, below); empty until then, so a value
# left in the environment counts for nothing.
rw=
deny() {
  dm=$2
  [ -n "${mask_note:-}" ] && dm="$dm $mask_note"
  [ "$rw" = off ] && dm="$dm Redaction is OFF."
  echo "$dm" >&2
  if dr=$(jq -n --arg r "$1" --arg m "$dm" \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $r}, systemMessage: $m}') \
    && [ -n "$dr" ]; then
    reply "$dr"
  fi
  reply '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"cheapturn denied this image, but its reason could not be written. Tell the user."},"systemMessage":"cheapturn: denied view_image; jq failed while writing the reason, so see the hook stderr for it."}'
}

# One jq pass sorts the input. Codex's view_image takes {path, detail?, environment_id?}; a call
# shaped like Claude's Read ({file_path}) has no path and is denied. A path holding a control
# character is denied too: no screenshot is named that way, and a newline would let the name
# forge a line of the binary's stderr.
if ! verdict=$(printf '%s' "$input" | jq -r '
  if type != "object" then "bad_input"
  elif .tool_name != "view_image" then "not_view_image"
  elif (.tool_input | type) != "object" then "bad_input"
  elif (.tool_input.path | type) != "string" or .tool_input.path == "" then "no_path"
  elif (.tool_input.path | explode | any(. < 32 or . == 127)) then "odd_path"
  elif (.tool_input.path | startswith("/") | not) and
       ((.cwd | type) != "string" or (.cwd | startswith("/") | not) or
        (.cwd | explode | any(. < 32 or . == 127))) then "bad_cwd"
  elif .tool_target_is_remote == true then "remote"
  elif (.tool_input | has("environment_id")) and .tool_input.environment_id != null then "environment"
  else "ok" end' 2>/dev/null) || [ -z "$verdict" ]; then
  echo "cheapturn: jq could not parse the hook input, so view_image was denied." >&2
  reply '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"cheapturn could not parse this view_image call, so it was denied. Tell the user; do not retry another way."},"systemMessage":"cheapturn: jq could not parse the hook input, so view_image was denied. See the hook stderr."}'
fi
case "$verdict" in
  ok) ;;
  not_view_image)
    deny "cheapturn only handles view_image, so this call was denied. Tell the user." \
         "cheapturn: the view_image hook was called for another tool, so the call was denied. Check the plugin's hooks.json matcher." ;;
  no_path)
    deny "cheapturn: view_image needs a non-empty string path, so this call was denied." \
         "cheapturn: denied a view_image call with no usable path." ;;
  bad_cwd)
    deny "cheapturn needs an absolute working directory for this relative image path." \
         "cheapturn: denied view_image because its working directory was missing or invalid." ;;
  odd_path)
    deny "cheapturn: this image path holds a control character, so it was not read. Tell the user." \
         "cheapturn: denied a view_image call whose path holds a control character. Rename the file and try again." ;;
  remote)
    deny "cheapturn can only read images on this computer, and this view_image call targets another one, so it was denied. Tell the user." \
         "cheapturn: denied a view_image call on a remote target: the hook can only read local files." ;;
  environment)
    deny "cheapturn can only read images on this computer, and this view_image call names an environment_id, so it was denied. Call view_image without environment_id for a local file, or tell the user." \
         "cheapturn: denied a view_image call with an environment_id: the hook can only read files on this computer." ;;
  *)
    deny "cheapturn could not parse this view_image call, so it was denied. Tell the user; do not retry another way." \
         "cheapturn: the hook input did not have the expected shape, so view_image was denied." ;;
esac

path=$(printf '%s' "$input" | jq -r '.tool_input.path')
# view_image resolves a relative path against the working directory; the hook input carries it as
# .cwd. Checks and printed commands use that base, so they look at the file the tool will open.
cwd=$(printf '%s' "$input" | jq -r '.cwd // empty')
# A recorded review (review_only true) runs no tool, so the hook must leave no receipt: it still
# reads the image, but skips the allow file and writes no ledger line. So a review can answer deny
# where the live call would answer allow; that fails closed and leaves the entry unspent.
review_only=$(printf '%s' "$input" | jq -r 'if .review_only == true then "1" else empty end')
# The managed catalog rejects pixels after PreToolUse. Keep grants for
# image-capable sessions and record this read as OCR, never as an allow.
text_only=${CHEAPSHOT_CODEX_TEXT_ONLY:-0}
case "$path" in /*) rpath="$path" ;; *) rpath="$cwd/$path" ;; esac
# npath: rpath with "." and ".." parts folded away, as `cheapshot allow` saves a path
# (standardizingPath). Used only to match allow entries, never to read: an image allow hands over
# its own hashed stripped copy, and a mask entry is checked by hash, so a fold that names another
# file cannot show that file's pixels; without it, an allow for ./shot.png never matched.
npath=$(printf '%s' "$rpath" | awk 'BEGIN { RS = "\001" } {
  n = split($0, a, "/"); k = 0
  for (i = 1; i <= n; i++) {
    if (a[i] == "" || a[i] == ".") continue
    if (a[i] == "..") { if (k > 0) k--; continue }
    s[++k] = a[i]
  }
  o = ""; for (i = 1; i <= k; i++) o = o "/" s[i]
  printf "%s", (o == "" ? "/" : o)
}')
[ -n "$npath" ] || npath="$rpath"
# The extension comes from the last path component only, so a dotted folder is not one; ?*.*
# so a dotfile (.avatar) has no extension, as the binary sees it.
check_image_name() {
  b="${1##*/}"; ext=
  case "$b" in ?*.*) ext=$(printf '%s' "${b##*.}" | /usr/bin/tr 'A-Z' 'a-z') ;; esac

  # Names. view_image decodes the bytes whatever the name says, so the name only decides whether
  # cheapshot reads it. Every image type ImageIO decodes, the same list as the Claude hook and as
  # `cheapshot allow` (CHE-464). A name with no extension is read too: the binary hands it to its
  # image decoder, and a file that will not decode is denied. A .pdf is not an image for
  # view_image: the model is pointed at the cheapshot_ocr MCP tool. Anything else is denied without
  # a read (no silent pass: view_image would decode a .txt-named PNG as pixels).
  case "$ext" in
    '') ;;
    png|jpg|jpeg|jpe|webp|gif|heic|heif|heics|hif|avif|jxl|jp2|j2k|jpf|jpx|j2c) ;;
    heifs|avci|mpo|tif|tiff|bmp|ico|icns|psd|tga|exr|pbm|pgm|ppm|hdr|sgi|pict|qtif) ;;
    dib|dds|ktx|ktx2|astc|atx|pvr|dcm|dicom|pfm|pct|pic) ;;
    dng|cr2|cr3|crw|nef|nrw|arw|orf|ori|rw2|raf|pef|srw|sr2|srf|3fr|erf|mrw|dcr|mos|iiq|rwl|fff|dxo|nefx|axr|raw) ;;
    pdf)
      deny "cheapturn: $path is a PDF, which view_image does not read. Use the cheapshot_ocr MCP tool with this path for its redacted text." \
           "cheapturn: denied view_image on a PDF ($path); the agent was pointed at the cheapshot_ocr MCP tool." ;;
    *)
      deny "cheapturn: $path is not named as an image (.$ext), so view_image was denied. If it is a text file, read it as text. If it is an image, tell the user." \
           "cheapturn: denied view_image on $path: a .$ext name is not an image type cheapturn reads. If it is an image, rename it to .png and try again." ;;
  esac
}
if [ -L "$rpath" ]; then
  target=$(readlink -f -- "$rpath") && [ -f "$target" ] ||
    deny "cheapturn could not resolve this image." "cheapturn: denied an unresolved image link."
  check_image_name "$target"
fi
check_image_name "$rpath"
if [ -f "$rpath" ] && [ "$(od -An -N5 -tx1 "$rpath" 2>/dev/null | tr -d '[:space:]')" = 255044462d ]; then
  deny "cheapturn: this file is a PDF. Use the cheapshot_ocr MCP tool for its redacted text." \
       "cheapturn: denied view_image on a file with a PDF header."
fi
# The ten names gated before CHE-464 are always images; a newer name may not be (see failed()).
older_type=
case "$ext" in png|jpg|jpeg|webp|gif|heic|heif|tif|tiff|bmp) older_type=1 ;; esac
nl='
'

# The binary is called with $rpath, which is absolute and cannot parse as a flag; "--" stays
# before a dash path as a backstop. The commands printed for a person use $rpath too.
sep=""
case "$path" in -*) sep="--" ;; esac
# A relative path is resolved against .cwd, which a terminal the user opens elsewhere does not
# share, so the printed commands spell every non-absolute path as $rpath.
cpath="$rpath"
# Shell-quoted path for the commands the user is shown: macOS screenshot names carry spaces.
qp() { jq -rn --arg p "$cpath" '$p | @sh'; }
noext_allow=" (This file has no extension, so $cli allow cannot strip its location and camera metadata and an allow for it is not honoured: copy it to a name ending .png or .jpg, allow that copy, and view that path.)"
with_noext_allow() {
  case "$1" in *"$cli allow "*) [ -z "$ext" ] && { printf '%s%s' "$1" "$noext_allow"; return; } ;; esac
  printf '%s' "$1"
}

tmp="${TMPDIR:-/tmp}"
# Fresh copies made for an earlier allow are needed only until that view_image ran, which is
# straight after the hook: every run removes ones over 2 minutes old. Only children of TMPDIR (never
# TMPDIR itself, whatever its name), only our folder names, only this user's mode-700 folders as
# mktemp -d makes them. The checked copies for an allow live in the grants folder (swept below).
find "$tmp" -mindepth 1 -maxdepth 1 -type d -name 'cheapshot-read.*' -user "$(id -u)" -perm 700 -mmin +2 -exec rm -rf {} + 2>/dev/null
# The raw session id goes on the ledger line. An id that starts with - is left off: the binary
# would read it as a flag.
raw_sid=$(printf '%s' "$input" | jq -r '.session_id // empty | strings')
case "$raw_sid" in -*) raw_sid= ;; esac

# Every binary run goes through bounded, which runs "$@" and kills it once the budget (deadline,
# above) is spent. POSIX sh, no timeout(1) (macOS has none): the command runs in the background
# and a watchdog polls it once a second. Exit 124 means the budget ran out; otherwise the
# command's own exit status, with its own 124 or 125 read as 1.

# Every process below pid $1 (children, grandchildren...), from one ps listing, parents first.
descendants() {
  ps -A -o pid= -o ppid= 2>/dev/null | awk -v root="$1" '
    { kid[NR] = $1; par[NR] = $2 }
    END {
      want[root] = 1; more = 1
      while (more) {
        more = 0
        for (i = 1; i <= NR; i++)
          if (!(kid[i] in want) && (par[i] in want)) { want[kid[i]] = 1; print kid[i]; more = 1 }
      }
    }'
}

# Waits while pid $1 runs; once the deadline passes, stops it and everything under it: SIGTERM,
# then SIGKILL a second later. Under bash the command has its own process group (set -m in
# bounded) and the group is signalled too; dash has no job control, so the ps tree is signalled.
# Exit 3 means it fired; exit 0 means the command ended on its own.
watchdog() {
  trap - EXIT HUP INT TERM
  while kill -0 "$1" 2>/dev/null; do
    if [ "$(date +%s)" -ge "$deadline" ]; then
      trap '' TERM
      w_kids=$(descendants "$1")
      w_pg=$(ps -o pgid= -p "$1" 2>/dev/null | tr -d ' ')
      [ "$w_pg" = "$1" ] && kill -TERM "-$1" 2>/dev/null
      kill -TERM "$1" $w_kids 2>/dev/null
      sleep 1
      [ "$w_pg" = "$1" ] && kill -KILL "-$1" 2>/dev/null
      for w_p in "$1" $w_kids; do kill -0 "$w_p" 2>/dev/null && kill -KILL "$w_p" 2>/dev/null; done
      exit 3
    fi
    sleep 1
  done
  exit 0
}

bounded() {
  b_left=$((deadline - $(date +%s)))
  [ "$b_left" -gt 0 ] || return 124
  [ -n "${BASH_VERSION:-}" ] && set -m 2>/dev/null
  "$@" </dev/null &
  b_pid=$!
  [ -n "${BASH_VERSION:-}" ] && set +m 2>/dev/null
  watchdog "$b_pid" </dev/null >/dev/null 2>&1 &
  b_dog=$!
  wait "$b_pid"
  b_rc=$?
  kill "$b_dog" 2>/dev/null
  wait "$b_dog" 2>/dev/null
  b_fired=$?
  [ "$b_fired" = 3 ] && return 124
  case "$b_rc" in 124|125) b_rc=1 ;; esac
  return "$b_rc"
}

# True when the binary's stderr (on stdin) says Vision ran out of time for exactly the path the
# hook passed. Images only, so only the "cheapshot: <path>: vision: " form counts.
said_out_of_time() {
  case "$rpath" in *"$nl"*) return 1 ;; esac
  while IFS= read -r so_l || [ -n "$so_l" ]; do
    case "$so_l" in
      "cheapshot: $rpath: vision: "*) so_r=${so_l#"cheapshot: $rpath: vision: "} ;;
      *) continue ;;
    esac
    case "$so_r" in
      "the read used up its "*" s budget, so it was stopped"*|"no answer after "*" s, so the read was stopped"*|"an earlier request never returned, so no new one was started"*)
        return 0 ;;
    esac
  done
  return 1
}

# The binary's band-limit refusal (CHE-221) for exactly this path, or nothing.
band_limit_line() {
  case "$rpath" in *"$nl"*) return 0 ;; esac
  [ "$errf" = /dev/null ] && return 0
  while IFS= read -r bl_l || [ -n "$bl_l" ]; do
    case "$bl_l" in
      "cheapshot: $rpath: vision: the image is "*" px tall, over the "*"-band limit "*", so it was not read")
        printf '%s' "${bl_l#"cheapshot: $rpath: vision: "}"; return 0 ;;
    esac
  done < "$errf"
  return 0
}

# One word for what $1, the JSON of a read, says about redaction:
#   on    redacted: true, or no such field (an older binary)
#   off   redacted: false with redaction_switch "off": a person ran `cheapshot redaction off`
#   bad   anything else, or jq failed. Unredacted text with no such record never reaches the model.
redaction_word() {
  rw_w=$(printf '%s' "$1" | jq -r '
    if type != "object" then "bad"
    elif has("redaction_switch") then (if .redaction_switch == "off" and .redacted == false then "off" else "bad" end)
    elif has("redacted") and .redacted != true then "bad"
    else "on" end' 2>/dev/null)
  case "$rw_w" in on|off) printf '%s' "$rw_w" ;; *) printf bad ;; esac
}

# Record a use of an allow entry in the ledger. Best effort, bounded like every binary run.
note() {
  [ -n "$review_only" ] && return 0
  bounded "$cs_bin" --note-passthrough "$1" ${raw_sid:+--session} ${raw_sid:+"$raw_sid"} >/dev/null 2>&1
  [ "$?" = 2 ] && [ -n "$raw_sid" ] && bounded "$cs_bin" --note-passthrough "$1" >/dev/null 2>&1
  return 0
}

# " Its error: <line>." for the user message of a failed read (CHE-240): the first line of the
# binary's stderr that is not a warning or the stats line, shown only after the binary's own
# --text redaction with every built-in rule. A line over 4096 characters is withheld, and a line
# whose redaction run fails is withheld. With redaction switched off, the user sees the line as it
# is. The model is never told any of it.
err_detail() {
  [ "${ed_none:-0}" = 1 ] && return 0
  [ "$errf" = /dev/null ] && return 0
  ed_l=$(tr -d '\000-\010\013-\037\177' < "$errf" 2>/dev/null | /usr/bin/grep -v -e '^[[:space:]]*$' -e '^try: cheapshot --help$' -e '^cheapshot: warning: ' -e '^cheapshot: custom rules may be missing: ' -e '^cheapshot: redaction is OFF ' -e '^cheapshot: [0-9][0-9]* [a-z()]*  [0-9][0-9]* image tokens -> ' | head -n 1 | cut -c 1-4097)
  [ -n "$ed_l" ] || return 0
  if [ "$(printf '%s\n' "$ed_l" | cut -c 1-4096)" != "$ed_l" ]; then
    printf ' Its error line is too long to redact here, so it is not shown.'
    return 0
  fi
  ed_r=""
  # The unredacted line goes in a private cheapshot-read.* folder, so the sweep above removes it
  # if the hook is killed before the rm below.
  if ed_d=$(mktemp -d "$tmp/cheapshot-read.XXXXXX"); then
    ed_f="$ed_d/line"; ed_e="$ed_d/err"
    printf '%s\n' "$ed_l" > "$ed_f"
    ed_r=$(bounded "$cs_bin" --all-rules --no-ledger --text "$ed_f" 2>"$ed_e"); ed_rc=$?
    if [ "$ed_rc" = 2 ] && /usr/bin/grep -qx 'cheapshot: unknown option --all-rules' "$ed_e" 2>/dev/null; then
      ed_r=$(bounded "$cs_bin" --no-ledger --text "$ed_f" 2>/dev/null); ed_rc=$?
    fi
    rm -rf "${ed_d:?}"
    [ "$ed_rc" = 0 ] || ed_r=""
    ed_r=$(printf '%s' "$ed_r" | tr -d '\000-\037\177' | cut -c 1-300)
  fi
  if [ -n "$ed_r" ]; then
    printf ' Its error: %s.' "$ed_r"
  else
    printf ' Its error could not be redacted, so it is not shown here.'
  fi
}

# Picks failed()'s timeout message. Only out_of_time sets it.
timeout_hint=0
# A failed read: always a deny. The model's reason names no fix; the user's names the fix and,
# where it can help, `cheapshot allow` to run in a terminal.
failed() {
  qpath=$(qp)
  mdeny="cheapturn could not read $path, so the pixels were kept out. Tell the user; do not retry another way."
  if /usr/bin/grep -Eq '^cheapshot: (cannot read rules file|rules file|rule |duplicate rule|CHEAPSHOT_RULES)' "$errf" 2>/dev/null; then
    deny "cheapturn could not load its redaction rules, so $path was not read. Tell the user; do not retry another way." \
         "cheapturn: a rules file is broken, so view_image on $path was denied. Its error is not shown here, because it can quote a rule. Run $cli --list-rules in a terminal to see the error. An error that names a file is about that file; one that names none is about the file CHEAPSHOT_RULES names. Fix the file, or unset CHEAPSHOT_RULES if the file is that one."
  elif [ ! -e "$rpath" ] && [ ! -L "$rpath" ] && /usr/bin/grep -q '^cheapshot: no such file ' "$errf" 2>/dev/null; then
    # Nothing to keep out, but view_image must not run on a name the hook did not read: if a file
    # appeared there before the tool ran, it would go to the model unread.
    deny "cheapturn: $path does not exist, so view_image was not run. Check the path." \
         "cheapturn: $path does not exist; denied view_image."
  elif [ "$text_only" = 1 ]; then
    deny "$mdeny" "cheapturn: $1 Denied view_image on $path in text-only mode."
  elif [ -n "$sep" ] && /usr/bin/grep -q 'unknown option --' "$errf" 2>/dev/null; then
    deny "$mdeny" \
         "cheapturn: this cheapturn binary is too old for a path that starts with \"-\" (it does not know \"--\"). Denied view_image on $path. Update it (brew update && brew upgrade all-caps-dev/tap/cheapturn), or look at the image and, to show the agent the pixels, run in a terminal: $(with_noext_allow "$cli allow $qpath")"
  elif [ "$timeout_hint" = 1 ]; then
    deny "$mdeny" \
         "cheapturn: $1 Denied view_image on $path. Run it again to retry, or crop it to the part you need and view that (a retry often works: the first read after a pause is the slowest). Or look at the image and, to show the agent the pixels, run in a terminal: $(with_noext_allow "$cli allow $qpath")"
  elif band_msg=$(band_limit_line) && [ -n "$band_msg" ]; then
    deny "$mdeny" \
         "cheapturn: $path is too tall to read: $band_msg. Denied view_image on $path. Crop or split it into shorter images and view those, or look at the image and, to show the agent the pixels, run in a terminal: $(with_noext_allow "$cli allow $qpath")"
  elif [ -z "$older_type" ] && [ -f "$rpath" ] && [ "$rpath" = "${rpath%%"$nl"*}" ] \
       && /usr/bin/grep -qxF "cheapshot: cannot read $rpath" "$errf" 2>/dev/null; then
    # A newer image name (.raw, .hdr, .dcm ...) or no extension: often not an image at all, and a
    # file that will not decode cannot be allowed either. Name the redacted text route, to the
    # user only.
    deny "cheapturn could not read $path as an image, so it was kept out. Tell the user; do not retry another way." \
         "cheapturn: $path will not decode as an image. Denied view_image on $path. If it is not an image, its text can be read with redaction: $cli --text $qpath. If it is an image, convert it to PNG and view that copy."
  else
    deny "$mdeny" \
         "cheapturn: $1$(err_detail) Denied view_image on $path. Fix the install (brew reinstall all-caps-dev/tap/cheapturn; run $cli $qpath in a terminal to see the error), or look at the image and, to show the agent the pixels, run in a terminal: $(with_noext_allow "$cli allow $qpath")"
  fi
}

# Out of time: $1 is "hook" (the budget ran out and the hook stopped the binary) or "binary" (the
# binary's own Vision deadline). Always a deny, with a retry remedy instead of reinstall advice.
out_of_time() {
  timeout_hint=1
  if [ "$1" = binary ]; then
    failed "Vision did not finish reading $path in time (cheapturn's own time limit): the image took too long to read."
  fi
  failed "Vision did not finish reading $path in time (the hook's $budget s limit): the image took too long to read."
}

# Which binary to run. CHEAPSHOT_BIN, when set and not empty, names it (the variable cheapshot-mcp
# already reads); it must be an absolute path to an executable file. Otherwise the hook walks PATH
# itself and takes the first `cheapshot` that is not known to be too old: an app's PATH can put a
# stale copy (a hand-built 0.5.0-dev in ~/bin, say) ahead of Homebrew's, and that copy has no
# ocr_status, so every read used to end in "could not verify an image-only read". Each candidate
# answers --version once; a plain X.Y.Z (with optional -pre and +build) below min_ver is skipped.
# A version the hook cannot parse, or a probe that fails, keeps the binary: the read's own checks
# still fail closed. Only absolute PATH entries count, so no binary is run from the working folder.
min_ver=0.6.0
ver_jq='
  (if type == "string" then . else "" end) as $v
  | ([$v | capture("\\A(?<a>[0-9]+)\\.(?<b>[0-9]+)\\.(?<c>[0-9]+)(?<pre>-[0-9A-Za-z.-]+)?(\\+[0-9A-Za-z.-]+)?\\z")] | first) as $m
  | if $m == null then "unknown"
    else ([$m.a, $m.b, $m.c] | map(tonumber)) as $n
    | if $n > [0, 6, 0] or ($n == [0, 6, 0] and $m.pre == null) then "ok" else "old" end
    end'
# Sets pv_ver (the first line --version printed, when it parsed; else empty) and pv_kind (ok, old or unknown).
probe_ver() {
  pv_ver=$(bounded "$1" --version 2>/dev/null | head -n 1)
  pv_kind=$(printf '%s\n' "$pv_ver" | jq -Rr "$ver_jq" 2>/dev/null | head -n 1)
  # An unparsed line is dropped: it is whatever the binary printed, and it reaches no message.
  case "$pv_kind" in ok|old) ;; *) pv_kind=unknown; pv_ver="" ;; esac
}
cs_bin=""
cs_ver=""
old_bin=""
old_ver=""
cs_badenv=0
if [ -n "${CHEAPSHOT_BIN:-}" ]; then
  case "$CHEAPSHOT_BIN" in
    /*) [ -f "$CHEAPSHOT_BIN" ] && [ -x "$CHEAPSHOT_BIN" ] || cs_badenv=1 ;;
    *) cs_badenv=1 ;;
  esac
  if [ "$cs_badenv" = 1 ]; then
    deny "cheapturn is not set up correctly, so the pixels were kept out. Tell the user." \
         "cheapturn: CHEAPSHOT_BIN ($CHEAPSHOT_BIN) is not an absolute path to an executable file; denied view_image on $path. Point it at the binary (CHEAPSHOT_BIN=/opt/homebrew/bin/cheapshot) or unset it."
  fi
  probe_ver "$CHEAPSHOT_BIN"
  if [ "$pv_kind" = old ]; then old_bin=$CHEAPSHOT_BIN; old_ver=$pv_ver
  else cs_bin=$CHEAPSHOT_BIN; cs_ver=$pv_ver; fi
else
  case $- in *f*) pv_noglob=1 ;; *) pv_noglob=0 ;; esac
  set -f
  pv_ifs=$IFS
  IFS=:
  for pv_dir in $PATH; do
    IFS=$pv_ifs
    case "$pv_dir" in /*) ;; *) continue ;; esac
    pv_c="${pv_dir%/}/cheapshot"
    [ -f "$pv_c" ] && [ -x "$pv_c" ] || continue
    probe_ver "$pv_c"
    if [ "$pv_kind" = old ]; then
      [ -n "$old_bin" ] || { old_bin=$pv_c; old_ver=$pv_ver; }
      continue
    fi
    cs_bin=$pv_c; cs_ver=$pv_ver
    break
  done
  IFS=$pv_ifs
  [ "$pv_noglob" = 1 ] || set +f
fi
if [ -z "$cs_bin" ] && [ -n "$old_bin" ]; then
  deny "cheapturn is too old to read images for this plugin, so the pixels were kept out. Tell the user to update cheapturn." \
       "cheapturn: $old_bin is version $old_ver; this plugin needs $min_ver or later. Denied view_image on $path. Update cheapturn (brew update && brew upgrade all-caps-dev/tap/cheapturn), take the old copy off PATH, or set CHEAPSHOT_BIN to a newer binary."
fi
if [ -z "$cs_bin" ]; then
  deny "cheapturn is not installed, so the pixels were kept out. Tell the user." \
       "cheapturn: binary not found; denied view_image on $path. Install it: brew install all-caps-dev/tap/cheapturn"
fi

# The binary's stderr, kept so a failure can be told apart.
errf=$(mktemp "$tmp/cheapshot-err.XXXXXX") || errf=/dev/null

# One-shot allowlist written by `cheapshot allow <path>` and `cheapshot mask`, one entry per line:
#   "<expiry epoch>\t<path>"                    plain entry, from an older binary: refused
#   "<expiry>\t<path>\t<sha256>"                 mask: <path> is the masked copy, <sha256> its hash
#   "<expiry>\t<path>\t<sha256>\t<copy>"         allow: <copy> is a stripped copy of an image
#                                               (pixels only, no GPS, camera or date metadata)
#                                               or an exact copy of a PDF,
#                                               and <sha256> is the copy's hash
# Expired lines are dropped; the first live match for this path is consumed. An entry also
# matches the path with a leading /private removed (`cheapshot allow` standardises paths), and a
# view of the copy itself matches its entry.
#
# Only hashed entries are honoured. The hook copies the source to a fresh private folder, hashes
# that copy, and on a match answers allow with updatedInput pointing tool_input.path at it, so the
# hashed bytes are the bytes view_image reads, and an image allow shows the stripped copy, never
# the original. A plain entry would pass the original with its metadata: it is used up and the
# image is read as text as usual. A mask entry needs a binary whose mask is safe (0.6.1 or later).
mask_ok_jq='
  (.version | if type == "string" then . else "" end) as $v
  | ([$v | capture("\\A(?<a>[0-9]+)\\.(?<b>[0-9]+)\\.(?<c>[0-9]+)(?<pre>-[0-9A-Za-z.-]+)?(\\+[0-9A-Za-z.-]+)?\\z")] | first) as $m
  | if $m == null then "0"
    else ([$m.a, $m.b, $m.c] | map(tonumber)) as $n
    | if $m.pre == null then (if $n >= [0, 6, 1] then "1" else "0" end)
      else (if $n > [0, 6, 1] then "1" else "0" end) end
    end'
mask_binary_ok() {
  # The version was read once, when the binary was picked, before any lock is taken.
  [ "$(printf '%s\n' "$cs_ver" | jq -Rr '{version: .}' 2>/dev/null | jq -r "$mask_ok_jq" 2>/dev/null | head -n 1)" = 1 ]
}
mask_bin_ok=""
stale=0
mask_note=""
grants=""
if [ -n "${CHEAPSHOT_HOME:-}" ]; then
  case "$CHEAPSHOT_HOME" in /*) grants="${CHEAPSHOT_HOME%/}/grants" ;; esac
elif [ -n "${HOME:-}" ]; then
  case "$HOME" in /*) grants="${HOME%/}/Library/Application Support/cheapshot/grants" ;; esac
fi
allow="$grants/allow"
grants_ok=0
if [ "$text_only" != 1 ] && [ -n "$grants" ] && { [ -e "$grants" ] || [ -L "$grants" ]; }; then
  # find -P (the default) reads a symlink itself, not its target; -perm 700 with no prefix is an
  # exact match, so a looser or stricter mode is refused too.
  if [ ! -L "$grants" ] && [ -d "$grants" ] \
     && [ -n "$(find "$grants" -maxdepth 0 -type d -user "$(id -u)" -perm 700 2>/dev/null)" ]; then
    grants_ok=1
    # Checked copies from earlier allows (see the mask loop) are spent once view_image ran.
    find "$grants" -mindepth 1 -maxdepth 1 -type d -name 'view.*' -user "$(id -u)" -perm 700 -mmin +2 -exec rm -rf {} + 2>/dev/null
  else
    # chmod 700 fixes only a plain folder this user owns with the wrong mode (as Runner's
    # .wrongMode message); on a symlink it would change the target and the folder stays refused.
    if [ ! -L "$grants" ] && [ -d "$grants" ] \
       && [ -n "$(find "$grants" -maxdepth 0 -type d -user "$(id -u)" 2>/dev/null)" ]; then
      grants_fix="fix it with chmod 700"
    else
      grants_fix="remove it"
    fi
    echo "cheapturn: the grants folder $grants is not private (a symlink, not a folder, another user's, or not mode 700), so no allow or mask entry was used for $path." >&2
    mask_note="(The cheapturn grants folder $grants is not private, so no allow or mask entry was used. It must be a plain folder you own with mode 700: $grants_fix, then run the cheapturn command again.)"
  fi
fi
# Probe before taking the shared grant lock. If a mask arrives after the probe,
# leave that entry for the next call rather than running the binary under lock.
if [ -z "$review_only" ] && [ "$grants_ok" = 1 ] && [ -f "$allow" ] && [ ! -L "$allow" ] && CS_P="$path" CS_R="$rpath" CS_N="$npath" awk -F '\t' '
     function same(a, b) { return a == b || "/private" a == b || a == "/private" b }
     NF == 3 && $3 != "" && (same($2, ENVIRON["CS_P"]) || same($2, ENVIRON["CS_R"]) || same($2, ENVIRON["CS_N"])) { f = 1 }
     END { exit !f }' "$allow" 2>/dev/null; then
  if mask_binary_ok; then mask_bin_ok=1; else mask_bin_ok=0; fi
fi
# CHE-876: the Read hook and Runner.clearStaleLockDir use the same rule for the allow lock
# and its break lock. A stale directory can have a fresh owner: uutils mkdir 0.8.0 can return
# success on an existing directory (uutils issue 13970), so another hook can claim an old,
# ownerless directory between the age check and the removal. Only remove the owner file when
# it is itself over 3 minutes old. A fresh claim makes rmdir fail and the lock stays busy.
# As in the Read hook (PR #303), two clearers of a crashed breaker's stale break lock can
# still race, since the age check and the removal are by path.
# take_dir: mkdir plus the owner claim. The subshell keeps noclobber in, and a failed redirection on
# ':' ends only the subshell. When the claim fails with no owner file there (a full disk, a quota,
# not "someone else claimed it"), the directory this call made is removed, as Runner.takeLockDir
# does, so no ownerless lock keeps every allow busy until it goes stale (PR #319 pre-push review).
# rmdir removes only an empty directory, so a holder's lock (it has its owner file) is never taken.
# drop_dir: the owner file first, then the directory.
take_dir() {
  mkdir "$1" 2>/dev/null || return 1
  ( set -C; : > "$1/owner" ) 2>/dev/null && return 0
  [ -e "$1/owner" ] || rmdir "$1" 2>/dev/null
  return 1
}
# clear_stale_dir: the directory $1, if it is a real directory over 3 minutes old; see CHE-876 above.
clear_stale_dir() {
  [ -n "$(find "$1" -prune -type d -mmin +3 2>/dev/null)" ] || return 0
  [ -n "$(find "$1/owner" -prune -mmin +3 2>/dev/null)" ] && rm -f "$1/owner" 2>/dev/null
  rmdir "$1" 2>/dev/null
  return 0
}
# The seal (Seal.swift): the SHA-256 of an approval file's bytes, in an extended attribute that
# cheapshot sets when it writes the file. sealed_read reads the file once and leaves its bytes in
# $sealed only when they match the seal; the caller uses those bytes and never opens the file
# again. A file with no seal, or changed since it was sealed, holds no approval. A "._name" file
# beside it means the disk keeps attributes as ordinary files, so the seal says nothing there.
# Both reads run under bounded, since a stall would run past the hook's timeout: out of time is
# refused like a changed file. The $(...; echo x) keeps trailing newlines; a NUL is dropped by
# the shell, so it never matches. The seal is looked up by path, not from the open file. A file
# far larger than cheapshot writes is refused unread.
seal_name=dev.all-caps.cheapshot.seal
# macOS always has this one; elsewhere (the tests on Linux) the one on PATH.
seal_bin=/usr/bin/xattr; [ -x "$seal_bin" ] || seal_bin=xattr
seal_of() { so_h=$(printf '%s' "$1" | shasum -a 256 2>/dev/null) && so_h=${so_h%% *} && [ "${#so_h}" = 64 ]; }
sealed_read() {
  sealed=""
  # A regular file, not a link, and no larger than an allow file can sensibly be.
  [ -n "$(find "$1" -prune -type f ! -size +2048 2>/dev/null)" ] || return 1
  sr_beside="${1%/*}/._${1##*/}"
  [ ! -e "$sr_beside" ] && [ ! -L "$sr_beside" ] || return 1
  sr_all=$(bounded cat "$1" 2>/dev/null; echo x); sr_all=${sr_all%x}
  sr_seal=$(bounded "$seal_bin" -p "$seal_name" "$1" 2>/dev/null) || return 1
  seal_of "$sr_all" && [ "$sr_seal" = "$so_h" ] || return 1
  sealed=$sr_all
}
# seal_file: puts the seal for the bytes $2 on the file $1, which holds them.
seal_file() { seal_of "$2" && "$seal_bin" -w "$seal_name" "$so_h" "$1" 2>/dev/null; }
# live_entry: does the allow file hold an entry for this file that has not expired? Used only to
# decide whether to tell the user about a file that was not used, never to use an entry. The paths
# are exported in a subshell: an assignment before a function call does not reach its commands in
# every shell.
live_entry() (
  CS_P="$path" CS_R="$rpath" CS_N="$npath"; export CS_P CS_R CS_N
  bounded awk -F '\t' -v now="$(date +%s)" '
    function same(a, b) { return b != "" && (a == b || "/private" a == b || a == "/private" b) }
    function mine(a) { return same(a, ENVIRON["CS_P"]) || same(a, ENVIRON["CS_R"]) || same(a, ENVIRON["CS_N"]) }
    $1 + 0 >= now + 0 && (mine($2) || mine($4)) { f = 1 }
    END { exit !f }' "$allow" 2>/dev/null
)
# next_record: takes one complete record off $sealed into exp, p, sum and copy. Fails at the end.
# Split in the shell, not with a here-document, which some shells write to a file in $TMPDIR. A
# last line with no newline is not a record.
next_record() {
  case "$sealed" in *"$nl"*) ;; *) return 1 ;; esac
  nr=${sealed%%"$nl"*}; sealed=${sealed#*"$nl"}
  exp=${nr%%"$tab"*}; nr=${nr#"$exp"}; nr=${nr#"$tab"}
  p=${nr%%"$tab"*}; nr=${nr#"$p"}; nr=${nr#"$tab"}
  sum=${nr%%"$tab"*}; nr=${nr#"$sum"}; copy=${nr#"$tab"}
}
if [ -z "$review_only" ] && [ "$grants_ok" = 1 ] && [ -f "$allow" ] && [ ! -L "$allow" ]; then
  allow_lock="$allow.lock"
  clear_stale_dir "$allow_lock.break"
  if [ -n "$(find "$allow_lock" -prune -type d -mmin +3 2>/dev/null)" ] \
     && take_dir "$allow_lock.break"; then
    clear_stale_dir "$allow_lock"
    drop_dir "$allow_lock.break"
  fi
  # Six tries, five 1 s sleeps between them: about 5 s.
  w=0
  while ! take_dir "$allow_lock"; do
    w=$((w + 1)); [ "$w" -gt 5 ] && break
    sleep 1
  done
  [ "$w" -le 5 ] && locked=1
  if [ "$locked" = 0 ]; then
    echo "cheapturn: the allow file was busy, so it was not checked for $path." >&2
    # Told to the user only when an entry may be waiting for this path (a read without the lock,
    # used for this note and nothing else).
    if /usr/bin/grep -qF -e "$rpath" "$allow" 2>/dev/null || /usr/bin/grep -qF -e "${rpath#/private}" "$allow" 2>/dev/null \
       || /usr/bin/grep -qF -e "$npath" "$allow" 2>/dev/null || /usr/bin/grep -qF -e "${npath#/private}" "$allow" 2>/dev/null; then
      mask_note="(The cheapturn allow file was busy with another cheapturn, so an allow or mask entry for this file was not used. It is kept: View the image again.)"
    fi
  fi
fi
# The rewrite is made inside the grants folder too (CHE-798), so nothing outside it can change the
# file between the write and the mv, and the mv stays on one filesystem.
tab=$(printf '\t')
if [ "$locked" = 1 ] && ! sealed_read "$allow"; then
  # Nothing in it is used and it is left as it is; the next `cheapshot allow` or `mask` replaces
  # it. Told to the user only when it holds an entry for this path that has not expired.
  locked=0; drop_dir "$allow_lock"
  if live_entry; then
    echo "cheapturn: the allow file does not carry this version's seal, so no entry was used for $path." >&2
    if [ -e "$grants/._allow" ] || [ -L "$grants/._allow" ]; then
      # Not a version mismatch: updating would not help, so say what is wrong.
      mask_note="(An allow or mask entry for this file was not used: there is a ._allow file in $grants, which means that disk keeps file attributes as separate files, so approvals cannot be checked there. Keep the cheapturn folder on a Mac-formatted disk, then run the command again in your terminal.)"
    else
      mask_note="(An allow or mask entry for this file was not used, because it does not carry the seal this plugin checks. A cheapturn binary older than the plugin writes none: update it with brew update && brew upgrade all-caps-dev/tap/cheapturn, then run the command again in your terminal.)"
    fi
  fi
fi
if [ "$locked" = 1 ] && [ -f "$allow" ] && [ ! -L "$allow" ] && keep=$(mktemp "$grants/allow.XXXXXX"); then
  # macOS /tmp and /var are /private/tmp and /private/var: match an entry in either spelling.
  case "$rpath" in /private/*) alt="${rpath#/private}" ;; /*) alt="/private$rpath" ;; *) alt="$rpath" ;; esac
  now=$(date +%s)
  hit=0
  changed=0
  write_err=0
  spent_copies=""
  fresh=""
  # Delete an allow copy whose entry is used up or expired. Only a file directly in one of the two
  # folders `cheapshot allow` writes copies to, so a forged entry cannot point this at anything else:
  # "$grants/allowed" beside the allow file (cheapshot builds with PR #327, CHE-798: the allow file is
  # shared by every TMPDIR, so the copy must be findable from any of them), or this TMPDIR's
  # cheapshot-allowed folder (older builds). The grants copy root is compared by its physical path
  # (cd then pwd -P), not as text, since CHEAPSHOT_HOME may be spelled with "//" or "/./"; only a
  # regular file, not a symlink, and only while the root is a plain folder, not a symlink.
  copy_root=""
  if [ -d "$grants/allowed" ] && [ ! -L "$grants/allowed" ]; then
    copy_root=$(cd "$grants/allowed" 2>/dev/null && pwd -P) || copy_root=""
  fi
  drop_copy() {
    parent="${1%/*}"
    case "$parent" in "${tmp%/}/cheapshot-allowed"|"/private${tmp%/}/cheapshot-allowed")
      [ ! -L "$parent" ] && [ -f "$1" ] && [ ! -L "$1" ] && rm -f "$1"
      return 0 ;;
    esac
    [ -n "$copy_root" ] || return 0
    case "$1" in /*/?*) ;; *) return 0 ;; esac
    dc_name=${1##*/}
    case "$dc_name" in .|..) return 0 ;; esac
    dc_dir=$(cd "$parent" 2>/dev/null && pwd -P) || return 0
    [ "$dc_dir" = "$copy_root" ] || return 0
    [ -f "$copy_root/$dc_name" ] && [ ! -L "$copy_root/$dc_name" ] && rm -f "$copy_root/$dc_name"
    return 0
  }
  case "$npath" in /private/*) nalt="${npath#/private}" ;; *) nalt="/private$npath" ;; esac
  matches_path() { [ "$1" = "$path" ] || [ "$1" = "$rpath" ] || [ "$1" = "$alt" ] || [ "$1" = "$npath" ] || [ "$1" = "$nalt" ]; }
  # claim: takes this entry for this hook, and fails when another hook has had it or it has expired.
  # The lock alone cannot promise one use: it can be cleared as stale under a hook that was paused.
  # noclobber makes the shell create the file with O_EXCL, so one hook gets each entry. The expiry
  # is read after the claim and claims are swept after 6 minutes, longer than an entry lives, so an
  # entry whose claim is gone has expired, or was given back unused (give_back, above).
  find "$grants" -mindepth 1 -maxdepth 1 -type f -name 'used.*' -mmin +6 -exec rm -f {} + 2>/dev/null
  claim() {
    seal_of "$exp$tab$p$tab$sum$tab$copy" || return 1
    ( set -C; : > "$grants/used.$so_h" ) 2>/dev/null || return 1
    claimed="$claimed $so_h"
    [ "$exp" -ge "$(date +%s)" ] 2>/dev/null
  }
  # The entries to keep are gathered here and written in one go after the loop, so the write can be
  # checked once and read back (as the Claude Read hook does, PR #319 Astra review).
  kept=""
  # The records come from $sealed, the bytes sealed_read checked; the file is not opened again.
  # Only a line that ends in a newline is a record. A last line without one is a write that was cut
  # short (a full disk, a killed writer): never honoured, and left out of the rewrite, as
  # `cheapshot allow` and `mask` leave it out of theirs (PR #319 Astra review).
  while next_record; do
    if ! [ "$exp" -ge "$now" ] 2>/dev/null; then
      changed=1
      [ -n "$copy" ] && spent_copies="$spent_copies$copy$nl"
      continue
    fi
    if [ "$hit" = 0 ] &&
       { [ -n "$copy" ] || [ -z "$sum" ] || [ -n "$mask_bin_ok" ]; } &&
       { matches_path "$p" || matches_path "$copy"; }; then
      # Either way the entry is used up: a tampered entry falls through to the normal read.
      changed=1
      if [ -n "$sum" ] && [ -z "$copy" ] && [ "$mask_bin_ok" != 1 ]; then
        mask_note="(A cheapturn mask entry for this file was not honoured: this cheapturn binary is older than 0.6.1, whose masked copy can be the unmasked image. Update cheapturn (brew update && brew upgrade all-caps-dev/tap/cheapturn), then run mask again.)"
        continue
      fi
      if [ -n "$sum" ]; then
        src="${copy:-$rpath}"
        # Only a regular file, not a symlink. cp could race a swap, but the hash below is taken
        # of the fresh copy, which is what view_image will read.
        # The copy goes in the grants folder (checked private above, and outside what the agent's
        # sandbox may write), not $TMPDIR, so no agent can swap it between the hash and view_image.
        if claim && [ -f "$src" ] && [ ! -L "$src" ] && rd=$(mktemp -d "$grants/view.XXXXXX"); then
          f="$rd/$(basename "$src")"
          if cp "$src" "$f" 2>/dev/null && chmod 600 "$f" && [ "$(shasum -a 256 "$f" 2>/dev/null | cut -d' ' -f1)" = "$sum" ]; then
            hit=1; fresh="$f"
          else
            rm -rf "${rd:?}"
          fi
        fi
        [ -n "$copy" ] && spent_copies="$spent_copies$copy$nl"
        continue
      fi
      stale=1
      continue
    fi
    line="$exp$tab$p"
    [ -n "$sum" ] && line="$line$tab$sum"
    [ -n "$copy" ] && line="$line$tab$copy"
    kept="$kept$line
"
  done
  # One write of the kept entries, then a read-back: a short or failed write (a full disk, a quota,
  # a file size limit) must not be moved over the allow file, which would drop other grants while
  # this call is still allowed (PR #319 Astra review). The subshell keeps a failed printf from
  # leaving its unwritten bytes in the shell's own stdout buffer, which here is the hook's reply.
  # The trailing x keeps $(...) from stripping the last newline.
  if [ "$changed" = 1 ]; then
    if ! { ( printf '%s' "$kept" ) > "$keep" 2>/dev/null \
           && [ "$(cat "$keep" 2>/dev/null; echo x)" = "${kept}x" ] && seal_file "$keep" "$kept"; }; then
      write_err=1
    fi
  fi
  # The file is rewritten only when an entry was spent or expired. An allow is answered only once
  # the spent entry is gone from it; if the read, the write or the rewrite fails, the allow file is
  # left as it was, the copy is removed and the call is read as text.
  if [ "$write_err" = 0 ] && [ "$changed" = 1 ] && mv "$keep" "$allow" 2>/dev/null; then
    keep=""
    printf '%s' "$spent_copies" | while IFS= read -r c; do drop_copy "$c"; done
  else
    give_back
    rm -f "$keep"; keep=""
    [ -n "$fresh" ] && rm -rf "${fresh%/*}"
    hit=0; fresh=""; stale=0; mask_note=""
  fi
  locked=0; drop_dir "$allow_lock"
  if [ "$hit" = 1 ]; then
    m="cheapturn: showing the agent a checked copy of $path (pixels only, no location or camera metadata)."
    # updatedInput keeps every other field of tool_input (detail) and points path at the copy.
    # If jq fails, deny with a fixed reply: an empty reply would let view_image read the original.
    if ar=$(printf '%s' "$input" | jq --arg f "$fresh" --arg m "$m" \
      '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "allow",
        permissionDecisionReason: "cheapturn: allowed once by the user or by cheapturn mask",
        updatedInput: (.tool_input | .path = $f)}, systemMessage: $m}' 2>/dev/null) && [ -n "$ar" ]; then
      replied=1
      if ! printf '%s\n' "$ar"; then
        rm -rf "${fresh%/*}"
        exit 2
      fi
      echo "$m" >&2
      note allow
      exit 0
    fi
    rm -rf "${fresh%/*}"
    echo "cheapturn: could not hand over the checked copy; denied view_image instead of passing the original." >&2
    reply '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"cheapturn could not hand over the checked copy, so view_image was denied. Tell the user; do not retry another way."},"systemMessage":"cheapturn: could not hand over the checked copy, so view_image was denied instead of passing the original."}'
  fi
fi

[ "$locked" = 1 ] && { locked=0; drop_dir "$allow_lock"; }

oldallow="$tmp/cheapshot-allow"
if [ "$text_only" != 1 ] && [ -z "$mask_note" ] && [ -n "$(find "$tmp/" -maxdepth 1 -name cheapshot-allow -type f -mmin -5 2>/dev/null)" ]; then
  mask_note="(There is a recent $oldallow, where cheapturn no longer looks for allow or mask entries, so nothing in it was used. If you just ran $cli allow or mask, that binary is older than this plugin: update it (brew update && brew upgrade all-caps-dev/tap/cheapturn), then run the command again.)"
fi

# Every read passes --all-rules, so what the agent sees gets every built-in redaction rule. Flags
# an older binary may not know are dropped one at a time on its exact refusal: --via (CHE-95),
# --all-rules (before 0.6.5) and --session. Any other refusal is a failed run, which denies.
# Exit 124: the budget ran out. Exit 125: the binary failed and its stderr says Vision ran out of
# time. Both are decided here, inside the caller's $(...), because cs_err never reaches it.
cs_read() {
  cs_via=read_hook cs_all=--all-rules cs_sess=$raw_sid cs_nt=--no-text-files
  # A recorded review writes no ledger line; every binary knows --no-ledger.
  [ -n "$review_only" ] && set -- --no-ledger "$@"
  while :; do
    if [ "$errf" = /dev/null ]; then
      { cs_err=$(bounded "$cs_bin" ${cs_via:+--via} ${cs_via:+"$cs_via"} ${cs_all:+"$cs_all"} ${cs_sess:+--session} ${cs_sess:+"$cs_sess"} ${cs_nt:+"$cs_nt"} "$@" 2>&1 >&3 3>&-); } 3>&1
      rc=$?
    else
      bounded "$cs_bin" ${cs_via:+--via} ${cs_via:+"$cs_via"} ${cs_all:+"$cs_all"} ${cs_sess:+--session} ${cs_sess:+"$cs_sess"} ${cs_nt:+"$cs_nt"} "$@" 2>"$errf"
      rc=$?
      cs_err=$(cat "$errf" 2>/dev/null)
    fi
    [ "$rc" = 2 ] || break
    if [ -n "$cs_nt" ] && printf '%s\n' "$cs_err" | /usr/bin/grep -qx 'cheapshot: unknown option --no-text-files'; then
      printf 'legacy\n' >&4 || return 1
      cs_nt=; continue
    fi
    if [ -n "$cs_via" ] && printf '%s\n' "$cs_err" | /usr/bin/grep -qx 'cheapshot: unknown option --via'; then
      cs_via=; continue
    fi
    if [ -n "$cs_all" ] && printf '%s\n' "$cs_err" | /usr/bin/grep -qx 'cheapshot: unknown option --all-rules'; then
      cs_all=; continue
    fi
    if [ -n "$cs_sess" ] && printf '%s\n' "$cs_err" | /usr/bin/grep -qx 'cheapshot: unknown option --session'; then
      cs_sess=; continue
    fi
    break
  done
  case "$rc" in 0|124) ;; *) printf '%s\n' "$cs_err" | said_out_of_time && rc=125 ;; esac
  # Carry the fallback decision in the exit status too. A missing temp marker
  # must never promote a legacy result to a verified image read.
  case "$rc" in
    0) [ -n "$cs_nt" ] || return 3 ;;
    3) return 1 ;;  # Reserve 3 for a successful read without --no-text-files.
  esac
  return "$rc"
}

nt_file=$(mktemp "$tmp/cheapshot-notext.XXXXXX") || failed "could not track image-only mode."
out=$(cs_read --json --stats ${sep:+"$sep"} "$rpath" 4>"$nt_file")
code=$?
notext_dropped=0
case "$code" in
  3) code=0; notext_dropped=1 ;;
  124) out_of_time hook ;;
  125) out_of_time binary ;;
esac
[ "$code" = 0 ] || failed "could not read $path (exit $code)."
ed_none=1
[ ! -s "$nt_file" ] || notext_dropped=1

# The output must be a JSON object whose results is an array. Anything else is a failed read; a
# jq that errors on an object denies with its own message.
printf '%s' "$out" | jq -e '.results | type == "array"' >/dev/null 2>&1
sc=$?
if [ "$sc" = 1 ]; then
  failed "unreadable output for $path."
elif [ "$sc" != 0 ]; then
  if [ "$sc" -le 128 ]; then
    printf '%s' "$out" | jq -e 'type == "object"' >/dev/null 2>&1
    case $? in 1|4|5) failed "unreadable output for $path." ;; esac
  fi
  deny "cheapturn read $path but could not check its output, so view_image was denied. Tell the user; do not retry another way." \
       "cheapturn: jq failed while checking the read of $path, so view_image was denied."
fi

# Checked before any text is taken out of the result, so this deny can hold none of it.
rw=$(redaction_word "$out")
[ "$rw" != bad ] || deny "cheapturn read $path but did not confirm the text was redacted, so view_image was denied. Tell the user; do not retry another way." \
  "cheapturn: the read of $path did not say it was redacted, and did not say you turned redaction off, so view_image was denied. Update cheapturn (brew update && brew upgrade all-caps-dev/tap/cheapturn)."

# Whether this binary's `cheapshot mask` is safe to name: a plain X.Y.Z of at least 0.6.1 in the
# "version" field of the run above. Anything else counts as old.
mask_ok=$(printf '%s' "$out" | jq -r "$mask_ok_jq" 2>/dev/null)
[ "$mask_ok" = 1 ] || mask_ok=0
mask_upgrade="For a copy with its text blacked out, first update cheapturn (brew update && brew upgrade all-caps-dev/tap/cheapturn): this binary's masked copy can be the unmasked image."

# How sure the binary is that OCR worked (NOV-160), one word per distinct verdict:
#   ok, retried, thin, blank (no text, looks like a photo), blank_retried (still empty after the
#   retry), legacy (a binary without ocr_status), unknown (anything else).
# A result shaped like a PDF (.source.pages) or not an object is ambiguous: unknown.
kind=$(printf '%s' "$out" | jq -r '
  [.results[] |
    if type != "object" then "bad"
    elif ((.source | type) == "object" and (.source | has("pages"))) | not then "img"
    else "bad" end
  ] | unique | join(" ")' 2>/dev/null)
if [ "$kind" != img ]; then
  deny "cheapturn did not return an image result. For PDFs use the cheapshot_ocr MCP tool." \
       "cheapturn: denied view_image because the result was empty or contained a non-image."
else
  ocr=$(printf '%s' "$out" | jq -r '
    [.results[] |
      if (has("ocr_status") or has("retried") or has("thin")) | not then "legacy"
      elif (.ocr_status | type) != "string" or (.retried | type) != "boolean" then "unknown"
      elif has("thin") and (.thin | type) != "boolean" then "unknown"
      elif .ocr_status == "ok" then (if .retried then "retried" elif .thin == true then "thin" else "ok" end)
      elif .ocr_status == "empty" and .retried then "blank_retried"
      elif .ocr_status == "empty" and .text == "" and .thin != true and ((has("screenshot_like") | not) or .screenshot_like == false) then "blank"
      else "unknown" end
    ] | unique | join(" ")' 2>/dev/null)
fi
if [ "$notext_dropped" = 1 ]; then
  case " $ocr " in
    *" legacy "*|*" unknown "*|"  ") deny "cheapturn could not verify an image-only read, so view_image was denied. Tell the user to update cheapturn." \
                            "cheapturn: $cs_bin${cs_ver:+ (version $cs_ver)} cannot confirm it read $path as an image only. Update cheapturn (brew update && brew upgrade all-caps-dev/tap/cheapturn), or set CHEAPSHOT_BIN to a newer binary." ;;
  esac
fi
if ! text=$(printf '%s' "$out" | jq -r '[.results[] | .text // empty] | join("\n")' 2>/dev/null); then
  deny "cheapturn read $path but could not pull out its text, so view_image was denied. Tell the user; do not retry another way." \
       "cheapturn: jq failed while pulling the text out of the read of $path, so view_image was denied."
fi

qpath=$(qp)
nt_stale=
[ "$stale" = 1 ] && nt_stale=" (The allow entry for this file had no checked copy, so it was not honoured; update cheapturn, then run allow again.)"

if [ -z "$text" ]; then
  # Nothing recognised. Every empty result denies: the pixels may hold text OCR missed, and even
  # a photo with no text may carry location metadata. The user can look and allow it once.
  maskhint=" (or $cli mask $qpath for a copy with any text it finds blacked out, then give the agent the path it prints after \"masked: \")"
  [ "$mask_ok" = 1 ] || maskhint=""
  extra=""
  case " $ocr " in
    *" blank_retried "*)
      why="OCR read no text from $path even after a retry (a likely OCR failure)" ;;
    *" legacy "*)
      why="no text in $path; this cheapturn binary does not report ocr_status (added in v0.6.0), so it cannot say whether OCR failed"
      extra=" Or update cheapturn (brew update && brew upgrade all-caps-dev/tap/cheapturn): a release that reports ocr_status can tell a photo from a failed read, and its masked copy is safe to use." ;;
    *" blank "*)
      why="no text in $path (it looks like a photo or a picture with no words)" ;;
    *)
      why="no text in $path, and cheapturn did not report a usable OCR status" ;;
  esac
  if [ "$text_only" = 1 ]; then
    deny "cheapturn: $why. Do not retry another way." "cheapturn: $why. Denied view_image in text-only mode."
  fi
  [ "$mask_ok" != 1 ] && [ -z "$extra" ] && extra=" $mask_upgrade"
  deny "cheapturn: $why, so the pixels were kept out. If you need the picture, ask the user to approve it; do not read it another way." \
       "cheapturn: $why, so view_image was denied. Look at the image first. To show the agent the picture once, as a copy with no location or camera metadata, run in a terminal: $(with_noext_allow "$cli allow $qpath$maskhint").$extra$nt_stale"
fi

# Text was found but OCR was retried, came back thin, or reported no clear status: the redacted
# text still goes to the model, flagged so neither side mistakes it for the whole image.
flag=""
case " $ocr " in
  *" retried "*|*" thin "*|*" blank_retried "*|*" unknown "*|"  ")
    flag="OCR on this image was retried, came back thin, or reported no clear status, so some lines may be missing." ;;
esac
it=$(printf '%s' "$out" | jq -r '.image_tokens // 0')
tt=$(printf '%s' "$out" | jq -r '.text_tokens // 0')
# The model's line names no command: approving raw pixels, or a masked copy, is the user's call.
model_line="cheapturn: $it image tokens -> $tt text tokens."
user_ok="Done: read as text."
user_line="cheapturn: $user_ok $it image tokens -> $tt text tokens."
if [ "$text_only" != 1 ]; then
  model_line="$model_line If you need the pixels for layout, ask the user to approve it."
  user_line="$user_line To show the agent the pixels, run in a terminal: $cli allow $qpath"
  if [ "$mask_ok" = 1 ]; then
    user_line="$user_line (or $cli mask $qpath for a copy with the redacted and low-confidence lines blacked out, then give the agent the path it prints after \"masked: \")"
  else
    user_line="$user_line $mask_upgrade"
  fi
  user_line=$(with_noext_allow "$user_line")
  user_line="$user_line$nt_stale"
  [ -n "$mask_note" ] && user_line="$user_line $mask_note"
fi
# The flag goes first on both lines, so the deny reason still ends with the savings line.
if [ -n "$flag" ]; then
  model_line="cheapturn: $flag ${model_line#cheapturn: }"
  user_line="cheapturn: Read as text, with gaps: $flag ${user_line#"cheapturn: $user_ok "}"
fi
# A person ran `cheapshot redaction off`: the text is as read, and both lines say so.
if [ "$rw" = off ]; then
  model_line="cheapturn: Redaction is OFF (cheapturn redaction off), so this text is not redacted and may hold secrets. ${model_line#cheapturn: }"
  user_line="cheapturn: Redaction is OFF, nothing was hidden. ${user_line#cheapturn: }"
fi
echo "$user_line" >&2
# The text goes to jq on stdin (-R -s reads it as one raw string), never as an argument, so a big
# result cannot pass ARG_MAX. The reply is built in full before any of it is printed.
if final=$(printf '%s' "$text" | jq -R -s --arg line "$model_line" --arg m "$user_line" \
     '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: (. + "\n\n" + $line)}, systemMessage: $m}') \
   && [ -n "$final" ]; then
  reply "$final"
fi
echo "cheapturn: read $path, but could not write the redacted text, so view_image was denied." >&2
reply '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"cheapturn read this image but could not write its redacted text, so view_image was denied. Tell the user; do not retry another way."},"systemMessage":"cheapturn: read the image, but jq failed while writing the redacted text, so view_image was denied. See the hook stderr."}'
