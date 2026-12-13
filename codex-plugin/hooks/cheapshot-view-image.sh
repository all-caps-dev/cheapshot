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
fixed_deny='{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"cheapshot stopped before it could read this image, so view_image was denied. Tell the user."},"systemMessage":"cheapshot: the hook stopped early, so view_image was denied. See the hook stderr."}'
on_exit() {
  [ "$errf" = /dev/null ] || rm -f "$errf"
  [ "$locked" = 1 ] && rmdir "$allow_lock" 2>/dev/null
  if [ "$replied" != 1 ]; then
    replied=1
    if ! printf '%s\n' "$fixed_deny"; then
      echo "cheapshot: the hook stopped early and could not write its reply, so view_image was blocked." >&2
      exit 2
    fi
    exit 0
  fi
}
trap on_exit EXIT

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
    echo "cheapshot: could not write the reply, so view_image was blocked." >&2
    exit 2
  fi
  exit 0
}

if ! command -v jq >/dev/null 2>&1; then
  # No jq means no JSON parsing. The matcher already limits this hook to view_image, so every
  # call is denied with a fixed reply. The model's reason names no fix; the user's does.
  echo "cheapshot: jq is missing, so view_image was denied. Install it: brew install jq" >&2
  reply '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"cheapshot: jq is missing, so this image was not read. Tell the user."},"systemMessage":"cheapshot: jq is missing, so view_image was denied. Install it: brew install jq"}'
fi

# A deny: $1 is what the model sees, $2 what the user sees (systemMessage and stderr). Built in a
# buffer, so a jq that fails part way prints nothing of it, and a fixed deny goes out instead.
deny() {
  dm=$2
  [ -n "${mask_note:-}" ] && dm="$dm $mask_note"
  echo "$dm" >&2
  if dr=$(jq -n --arg r "$1" --arg m "$dm" \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $r}, systemMessage: $m}') \
    && [ -n "$dr" ]; then
    reply "$dr"
  fi
  reply '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"cheapshot denied this image, but its reason could not be written. Tell the user."},"systemMessage":"cheapshot: denied view_image; jq failed while writing the reason, so see the hook stderr for it."}'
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
  elif .tool_target_is_remote == true then "remote"
  elif (.tool_input | has("environment_id")) and .tool_input.environment_id != null then "environment"
  else "ok" end' 2>/dev/null) || [ -z "$verdict" ]; then
  echo "cheapshot: jq could not parse the hook input, so view_image was denied." >&2
  reply '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"cheapshot could not parse this view_image call, so it was denied. Tell the user; do not retry another way."},"systemMessage":"cheapshot: jq could not parse the hook input, so view_image was denied. See the hook stderr."}'
fi
case "$verdict" in
  ok) ;;
  not_view_image)
    deny "cheapshot only handles view_image, so this call was denied. Tell the user." \
         "cheapshot: the view_image hook was called for another tool, so the call was denied. Check the plugin's hooks.json matcher." ;;
  no_path)
    deny "cheapshot: view_image needs a non-empty string path, so this call was denied." \
         "cheapshot: denied a view_image call with no usable path." ;;
  odd_path)
    deny "cheapshot: this image path holds a control character, so it was not read. Tell the user." \
         "cheapshot: denied a view_image call whose path holds a control character. Rename the file and try again." ;;
  remote)
    deny "cheapshot can only read images on this computer, and this view_image call targets another one, so it was denied. Tell the user." \
         "cheapshot: denied a view_image call on a remote target: the hook can only read local files." ;;
  environment)
    deny "cheapshot can only read images on this computer, and this view_image call names an environment_id, so it was denied. Call view_image without environment_id for a local file, or tell the user." \
         "cheapshot: denied a view_image call with an environment_id: the hook can only read files on this computer." ;;
  *)
    deny "cheapshot could not parse this view_image call, so it was denied. Tell the user; do not retry another way." \
         "cheapshot: the hook input did not have the expected shape, so view_image was denied." ;;
esac

path=$(printf '%s' "$input" | jq -r '.tool_input.path')
# view_image resolves a relative path against the working directory; the hook input carries it as
# .cwd. Checks and printed commands use that base, so they look at the file the tool will open.
cwd=$(printf '%s' "$input" | jq -r '.cwd // empty')
# A recorded review (review_only true) runs no tool, so the hook must leave no receipt: it still
# reads the image, but skips the allow file and writes no ledger line. So a review can answer deny
# where the live call would answer allow; that fails closed and leaves the entry unspent.
review_only=$(printf '%s' "$input" | jq -r 'if .review_only == true then "1" else empty end')
case "$path" in /*) rpath="$path" ;; *) rpath="${cwd:-$PWD}/$path" ;; esac
# The extension comes from the last path component only, so a dotted folder is not one; ?*.*
# so a dotfile (.avatar) has no extension, as the binary sees it.
b="${path##*/}"; ext=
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
    deny "cheapshot: $path is a PDF, which view_image does not read. Use the cheapshot_ocr MCP tool with this path for its redacted text." \
         "cheapshot: denied view_image on a PDF ($path); the agent was pointed at the cheapshot_ocr MCP tool." ;;
  *)
    deny "cheapshot: $path is not named as an image (.$ext), so view_image was denied. If it is a text file, read it as text. If it is an image, tell the user." \
         "cheapshot: denied view_image on $path: a .$ext name is not an image type cheapshot reads. If it is an image, rename it to .png and try again." ;;
esac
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
noext_allow=" (This file has no extension, so cheapshot allow cannot strip its location and camera metadata and an allow for it is not honoured: copy it to a name ending .png or .jpg, allow that copy, and view that path.)"
with_noext_allow() {
  case "$1" in *"cheapshot allow "*) [ -z "$ext" ] && { printf '%s%s' "$1" "$noext_allow"; return; } ;; esac
  printf '%s' "$1"
}

tmp="${TMPDIR:-/tmp}"
# Fresh copies made for an earlier allow are needed only until that view_image ran, which is
# straight after the hook: every run removes ones over 2 minutes old. Only our own folder names.
find "$tmp" -maxdepth 1 -type d -name 'cheapshot-read.*' -mmin +2 -exec rm -rf {} + 2>/dev/null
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
  trap - EXIT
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

# Record a use of an allow entry in the ledger. Best effort, bounded like every binary run.
note() {
  [ -n "$review_only" ] && return 0
  bounded cheapshot --note-passthrough "$1" >/dev/null 2>&1
  return 0
}

# " Its error: <line>." for the user message of a failed read (CHE-240): the first line of the
# binary's stderr that is not a warning or the stats line, shown only after the binary's own
# --text redaction with every built-in rule. A line over 4096 characters is withheld, and a line
# whose redaction run fails is withheld: an unredacted line is never shown. The model is never
# told any of it.
err_detail() {
  [ "$errf" = /dev/null ] && return 0
  ed_l=$(tr -d '\000-\010\013-\037\177' < "$errf" 2>/dev/null | /usr/bin/grep -v -e '^[[:space:]]*$' -e '^try: cheapshot --help$' -e '^cheapshot: warning: ' -e '^cheapshot: [0-9][0-9]* [a-z()]*  [0-9][0-9]* image tokens -> ' | head -n 1 | cut -c 1-4097)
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
    ed_r=$(bounded cheapshot --all-rules --no-ledger --text "$ed_f" 2>"$ed_e"); ed_rc=$?
    if [ "$ed_rc" = 2 ] && /usr/bin/grep -qx 'cheapshot: unknown option --all-rules' "$ed_e" 2>/dev/null; then
      ed_r=$(bounded cheapshot --no-ledger --text "$ed_f" 2>/dev/null); ed_rc=$?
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
  mdeny="cheapshot could not read $path, so the pixels were kept out. Tell the user; do not retry another way."
  if /usr/bin/grep -Eq '^cheapshot: (cannot read rules file|rules file|rule |duplicate rule|CHEAPSHOT_RULES)' "$errf" 2>/dev/null; then
    deny "cheapshot could not load its redaction rules, so $path was not read. Tell the user; do not retry another way." \
         "cheapshot: the rules file named by CHEAPSHOT_RULES is broken ($(/usr/bin/grep -m1 '^cheapshot: ' "$errf" | cut -c12-200)). Denied view_image on $path; fix the file or unset CHEAPSHOT_RULES."
  elif [ ! -e "$rpath" ] && [ ! -L "$rpath" ] && /usr/bin/grep -q '^cheapshot: no such file ' "$errf" 2>/dev/null; then
    # Nothing to keep out, but view_image must not run on a name the hook did not read: if a file
    # appeared there before the tool ran, it would go to the model unread.
    deny "cheapshot: $path does not exist, so view_image was not run. Check the path." \
         "cheapshot: $path does not exist; denied view_image."
  elif [ -n "$sep" ] && /usr/bin/grep -q 'unknown option --' "$errf" 2>/dev/null; then
    deny "$mdeny" \
         "cheapshot: this cheapshot binary is too old for a path that starts with \"-\" (it does not know \"--\"). Denied view_image on $path. Update it (brew upgrade all-caps-dev/tap/cheapshot), or look at the image and, to show the agent the pixels, run in a terminal: $(with_noext_allow "cheapshot allow $qpath")"
  elif [ "$timeout_hint" = 1 ]; then
    deny "$mdeny" \
         "cheapshot: $1 Denied view_image on $path. Run it again to retry, or crop it to the part you need and view that (a retry often works: the first read after a pause is the slowest). Or look at the image and, to show the agent the pixels, run in a terminal: $(with_noext_allow "cheapshot allow $qpath")"
  elif band_msg=$(band_limit_line) && [ -n "$band_msg" ]; then
    deny "$mdeny" \
         "cheapshot: $path is too tall to read: $band_msg. Denied view_image on $path. Crop or split it into shorter images and view those, or look at the image and, to show the agent the pixels, run in a terminal: $(with_noext_allow "cheapshot allow $qpath")"
  elif [ -z "$older_type" ] && [ -f "$rpath" ] && [ "$rpath" = "${rpath%%"$nl"*}" ] \
       && /usr/bin/grep -qxF "cheapshot: cannot read $rpath" "$errf" 2>/dev/null; then
    # A newer image name (.raw, .hdr, .dcm ...) or no extension: often not an image at all, and a
    # file that will not decode cannot be allowed either. Name the redacted text route, to the
    # user only.
    deny "cheapshot could not read $path as an image, so it was kept out. Tell the user; do not retry another way." \
         "cheapshot: $path will not decode as an image. Denied view_image on $path. If it is not an image, its text can be read with redaction: cheapshot --text $qpath. If it is an image, convert it to PNG and view that copy."
  else
    deny "$mdeny" \
         "cheapshot: $1$(err_detail) Denied view_image on $path. Fix the install (brew reinstall all-caps-dev/tap/cheapshot; run cheapshot $qpath in a terminal to see the error), or look at the image and, to show the agent the pixels, run in a terminal: $(with_noext_allow "cheapshot allow $qpath")"
  fi
}

# Out of time: $1 is "hook" (the budget ran out and the hook stopped the binary) or "binary" (the
# binary's own Vision deadline). Always a deny, with a retry remedy instead of reinstall advice.
out_of_time() {
  timeout_hint=1
  if [ "$1" = binary ]; then
    failed "Vision did not finish reading $path in time (cheapshot's own time limit): the image took too long to read."
  fi
  failed "Vision did not finish reading $path in time (the hook's $budget s limit): the image took too long to read."
}

if ! command -v cheapshot >/dev/null 2>&1; then
  deny "cheapshot is not installed, so the pixels were kept out. Tell the user." \
       "cheapshot: binary not found; denied view_image on $path. Install it: brew install all-caps-dev/tap/cheapshot"
fi

# The binary's stderr, kept so a failure can be told apart.
errf=$(mktemp "$tmp/cheapshot-err.XXXXXX") || errf=/dev/null

# One-shot allowlist written by `cheapshot allow <path>` and `cheapshot mask`, one entry per line:
#   "<expiry epoch>\t<path>"                    plain entry (a PDF, or an older binary)
#   "<expiry>\t<path>\t<sha256>"                 mask: <path> is the masked copy, <sha256> its hash
#   "<expiry>\t<path>\t<sha256>\t<copy>"         allow of an image: <copy> is a stripped copy
#                                               (pixels only, no GPS, camera or date metadata)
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
  [ "$(bounded cheapshot --version 2>/dev/null | head -n 1 | jq -Rr '{version: .}' 2>/dev/null | jq -r "$mask_ok_jq" 2>/dev/null)" = 1 ]
}
mask_note=""
stale=0
allow="$tmp/cheapshot-allow"
# One Codex hook at a time reads and rewrites the allow file: two parallel view_image calls must not
# both spend one entry, or put back an entry the other just spent. The lock is a directory (mkdir is
# atomic). Only this hook takes it: `cheapshot allow` and `cheapshot mask` append without it, and the
# Claude Code Read hook rewrites the file without it, so the one-shot promise holds between Codex
# hooks only. One left by a hook that was killed is cleared after 3 minutes, longer than the 90 s
# version check a holder may run. A hook that cannot take the lock in 5 s skips the allow file, so
# the image is read as text: busy fails closed.
if [ -f "$allow" ] && [ -z "$review_only" ]; then
  allow_lock="$allow.lock"
  find "$tmp" -maxdepth 1 -type d -name 'cheapshot-allow.lock' -mmin +3 -exec rmdir {} + 2>/dev/null
  w=0
  while ! mkdir "$allow_lock" 2>/dev/null; do
    w=$((w + 1)); [ "$w" -ge 5 ] && break
    sleep 1
  done
  [ "$w" -lt 5 ] && locked=1
fi
if [ "$locked" = 1 ] && keep=$(mktemp "$tmp/cheapshot-allow.XXXXXX"); then
  # macOS /tmp and /var are /private/tmp and /private/var: match an entry in either spelling.
  case "$rpath" in /private/*) alt="${rpath#/private}" ;; /*) alt="/private$rpath" ;; *) alt="$rpath" ;; esac
  now=$(date +%s)
  hit=0
  changed=0
  fresh=""
  tab=$(printf '\t')
  # Delete an allow copy whose entry is used up or expired. Only a file inside our own
  # cheapshot-allowed folder, so a forged entry cannot point this at anything else.
  drop_copy() {
    case "$1" in "${tmp%/}"/cheapshot-allowed/*|/private"${tmp%/}"/cheapshot-allowed/*)
      case "$1" in */../*) ;; *) [ -f "$1" ] && [ ! -L "$1" ] && rm -f "$1" ;; esac ;;
    esac
  }
  while IFS="$tab" read -r exp p sum copy || [ -n "$exp" ]; do
    if ! [ "$exp" -ge "$now" ] 2>/dev/null; then
      changed=1
      [ -n "$copy" ] && drop_copy "$copy"
      continue
    fi
    if [ "$hit" = 0 ] && { [ "$p" = "$path" ] || [ "$p" = "$rpath" ] || [ "$p" = "$alt" ] || { [ -n "$copy" ] && { [ "$copy" = "$path" ] || [ "$copy" = "$rpath" ] || [ "$copy" = "$alt" ]; }; }; }; then
      # Either way the entry is used up: a tampered entry falls through to the normal read.
      changed=1
      if [ -n "$sum" ] && [ -z "$copy" ] && ! mask_binary_ok; then
        mask_note="(A cheapshot mask entry for this file was not honoured: this cheapshot binary is older than 0.6.1, whose masked copy can be the unmasked image. Update cheapshot (brew upgrade all-caps-dev/tap/cheapshot), then run mask again.)"
        continue
      fi
      if [ -n "$sum" ]; then
        src="${copy:-$rpath}"
        # Only a regular file, not a symlink. cp could race a swap, but the hash below is taken
        # of the fresh copy, which is what view_image will read.
        if [ -f "$src" ] && [ ! -L "$src" ] && rd=$(mktemp -d "$tmp/cheapshot-read.XXXXXX"); then
          f="$rd/$(basename "$src")"
          if cp "$src" "$f" 2>/dev/null && chmod 600 "$f" && [ "$(shasum -a 256 "$f" 2>/dev/null | cut -d' ' -f1)" = "$sum" ]; then
            hit=1; fresh="$f"
          else
            rm -rf "${rd:?}"
          fi
        fi
        [ -n "$copy" ] && drop_copy "$copy"
        continue
      fi
      stale=1
      continue
    fi
    line="$exp$tab$p"
    [ -n "$sum" ] && line="$line$tab$sum"
    [ -n "$copy" ] && line="$line$tab$copy"
    printf '%s\n' "$line" >> "$keep"
  done < "$allow"
  # The file is rewritten only when an entry was spent or expired. An allow is answered only once
  # the spent entry is gone from it; if the rewrite fails, the copy is removed and the call is read
  # as text.
  if [ "$changed" = 1 ]; then
    if ! mv "$keep" "$allow" 2>/dev/null; then
      rm -f "$keep"
      [ -n "$fresh" ] && rm -rf "${fresh%/*}"
      hit=0
    fi
  else
    rm -f "$keep"
  fi
  rmdir "$allow_lock" 2>/dev/null; locked=0
  if [ "$hit" = 1 ]; then
    m="cheapshot: showing the agent a checked copy of $path (pixels only, no location or camera metadata)."
    # updatedInput keeps every other field of tool_input (detail) and points path at the copy.
    # If jq fails, deny with a fixed reply: an empty reply would let view_image read the original.
    if ar=$(printf '%s' "$input" | jq --arg f "$fresh" --arg m "$m" \
      '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "allow",
        permissionDecisionReason: "cheapshot: allowed once by the user or by cheapshot mask",
        updatedInput: (.tool_input | .path = $f)}, systemMessage: $m}' 2>/dev/null) && [ -n "$ar" ]; then
      echo "$m" >&2
      note allow
      reply "$ar"
    fi
    echo "cheapshot: could not hand over the checked copy; denied view_image instead of passing the original." >&2
    reply '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"cheapshot could not hand over the checked copy, so view_image was denied. Tell the user; do not retry another way."},"systemMessage":"cheapshot: could not hand over the checked copy, so view_image was denied instead of passing the original."}'
  fi
fi

# Every read passes --all-rules, so what the agent sees gets every built-in redaction rule. Flags
# an older binary may not know are dropped one at a time on its exact refusal: --via (CHE-95),
# --all-rules (before 0.6.5) and --session. Any other refusal is a failed run, which denies.
# Exit 124: the budget ran out. Exit 125: the binary failed and its stderr says Vision ran out of
# time. Both are decided here, inside the caller's $(...), because cs_err never reaches it.
cs_read() {
  cs_via=read_hook cs_all=--all-rules cs_sess=$raw_sid
  # A recorded review writes no ledger line; every binary knows --no-ledger.
  [ -n "$review_only" ] && set -- --no-ledger "$@"
  while :; do
    if [ "$errf" = /dev/null ]; then
      { cs_err=$(bounded cheapshot ${cs_via:+--via} ${cs_via:+"$cs_via"} ${cs_all:+"$cs_all"} ${cs_sess:+--session} ${cs_sess:+"$cs_sess"} "$@" 2>&1 >&3 3>&-); } 3>&1
      rc=$?
    else
      bounded cheapshot ${cs_via:+--via} ${cs_via:+"$cs_via"} ${cs_all:+"$cs_all"} ${cs_sess:+--session} ${cs_sess:+"$cs_sess"} "$@" 2>"$errf"
      rc=$?
      cs_err=$(cat "$errf" 2>/dev/null)
    fi
    [ "$rc" = 2 ] || break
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
  return "$rc"
}

out=$(cs_read --json --stats ${sep:+"$sep"} "$rpath")
code=$?
case "$code" in 124) out_of_time hook ;; 125) out_of_time binary ;; esac
[ "$code" = 0 ] || failed "could not read $path (exit $code)."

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
  deny "cheapshot read $path but could not check its output, so view_image was denied. Tell the user; do not retry another way." \
       "cheapshot: jq failed while checking the read of $path, so view_image was denied."
fi
if ! text=$(printf '%s' "$out" | jq -r '[.results[] | .text // empty] | join("\n")' 2>/dev/null); then
  deny "cheapshot read $path but could not pull out its text, so view_image was denied. Tell the user; do not retry another way." \
       "cheapshot: jq failed while pulling the text out of the read of $path, so view_image was denied."
fi

# Whether this binary's `cheapshot mask` is safe to name: a plain X.Y.Z of at least 0.6.1 in the
# "version" field of the run above. Anything else counts as old.
mask_ok=$(printf '%s' "$out" | jq -r "$mask_ok_jq" 2>/dev/null)
[ "$mask_ok" = 1 ] || mask_ok=0
mask_upgrade="For a copy with its text blacked out, first update cheapshot (brew upgrade all-caps-dev/tap/cheapshot): this binary's masked copy can be the unmasked image."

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
  ocr="unknown"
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
qpath=$(qp)
nt_stale=
[ "$stale" = 1 ] && nt_stale=" (The allow entry for this file had no checked copy, so it was not honoured; update cheapshot, then run allow again.)"

if [ -z "$text" ]; then
  # Nothing recognised. Every empty result denies: the pixels may hold text OCR missed, and even
  # a photo with no text may carry location metadata. The user can look and allow it once.
  maskhint=" (or cheapshot mask $qpath for a copy with any text it finds blacked out, then give the agent the path it prints after \"masked: \")"
  [ "$mask_ok" = 1 ] || maskhint=""
  extra=""
  case " $ocr " in
    *" blank_retried "*)
      why="OCR read no text from $path even after a retry (a likely OCR failure)" ;;
    *" legacy "*)
      why="no text in $path; this cheapshot binary does not report ocr_status (added in v0.6.0), so it cannot say whether OCR failed"
      extra=" Or update cheapshot (brew upgrade all-caps-dev/tap/cheapshot): a release that reports ocr_status can tell a photo from a failed read, and its masked copy is safe to use." ;;
    *" blank "*)
      why="no text in $path (it looks like a photo or a picture with no words)" ;;
    *)
      why="no text in $path, and cheapshot did not report a usable OCR status" ;;
  esac
  [ "$mask_ok" != 1 ] && [ -z "$extra" ] && extra=" $mask_upgrade"
  deny "cheapshot: $why, so the pixels were kept out. If you need the picture, ask the user to approve it; do not read it another way." \
       "cheapshot: $why, so view_image was denied. Look at the image first. To show the agent the picture once, as a copy with no location or camera metadata, run in a terminal: $(with_noext_allow "cheapshot allow $qpath$maskhint").$extra$nt_stale"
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
model_line="cheapshot: $it image tokens -> $tt text tokens. If you need the pixels for layout, ask the user to approve it."
user_ok="Done: read as text."
user_line="cheapshot: $user_ok $it image tokens -> $tt text tokens. To show the agent the pixels, run in a terminal: cheapshot allow $qpath"
if [ "$mask_ok" = 1 ]; then
  user_line="$user_line (or cheapshot mask $qpath for a copy with the redacted and low-confidence lines blacked out, then give the agent the path it prints after \"masked: \")"
else
  user_line="$user_line $mask_upgrade"
fi
user_line=$(with_noext_allow "$user_line")
user_line="$user_line$nt_stale"
[ -n "$mask_note" ] && user_line="$user_line $mask_note"
# The flag goes first on both lines, so the deny reason still ends with the savings line.
if [ -n "$flag" ]; then
  model_line="cheapshot: $flag ${model_line#cheapshot: }"
  user_line="cheapshot: Read as text, with gaps: $flag ${user_line#"cheapshot: $user_ok "}"
fi
echo "$user_line" >&2
# The text goes to jq on stdin (-R -s reads it as one raw string), never as an argument, so a big
# result cannot pass ARG_MAX. The reply is built in full before any of it is printed.
if final=$(printf '%s' "$text" | jq -R -s --arg line "$model_line" --arg m "$user_line" \
     '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: (. + "\n\n" + $line)}, systemMessage: $m}') \
   && [ -n "$final" ]; then
  reply "$final"
fi
echo "cheapshot: read $path, but could not write the redacted text, so view_image was denied." >&2
reply '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"cheapshot read this image but could not write its redacted text, so view_image was denied. Tell the user; do not retry another way."},"systemMessage":"cheapshot: read the image, but jq failed while writing the redacted text, so view_image was denied. See the hook stderr."}'
