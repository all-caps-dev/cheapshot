#!/bin/sh
# cheapshot PreToolUse hook for Read (POSIX sh). Input: the hook JSON on stdin. Output: nothing
# (let the Read proceed), a {"systemMessage": ...} hint with no decision (still proceeds), an
# ask decision before sending an unredacted PDF, a deny with redacted text and a savings line,
# or a one-shot allow with a hash and `updatedInput` pointing the Read at a checked copy.
# The savings line also goes out as a top-level systemMessage, since stderr on exit 0 is not
# shown to the user.
#
# Every exit is 0. A broken install or a failed OCR run on an image (missing jq, missing binary,
# non-zero exit, empty, truncated or non-JSON output, results that are not an array) denies the
# Read in every mode (NOV-160; Ryan, 2026-11-25: "Block in default too"). The user message says
# how to fix it, or names `cheapshot allow` or CHEAPSHOT_PASSTHROUGH=1; the model's reason names
# none of them. A path starting with "-" is read like any other, after "--". By default the hook
# asks before sending a PDF if the binary fails, times out or reports over 20 pages with no
# range (CHE-895). A missing binary denies a PDF too, in every mode: there is no one to ask in a
# headless run, and a new install can have the plugin before the program. With CHEAPSHOT_STRICT=1 every failure denies (fail closed), so pixels never
# reach the model unless a person chose that (CHEAPSHOT_PASSTHROUGH=1 for the session, or
# `cheapshot allow <path>` from a terminal) or the image has no text to redact (Fleet #290 item
# 4). "No text" passes only when the binary says so for a photo (ocr_status
# "empty", retried false, text "", screenshot_like false or absent) or for a PDF result (a
# whole-number .source.pages of 1 or more and no OCR status fields, on a .pdf name: both the
# result shape and the file name must agree; an ambiguous result is denied like an unknown
# status; CS-03). An image
# still blank after the cold-start retry, an unknown or malformed status, and any empty image
# from a binary that does not report ocr_status (added in v0.6.0; it cannot tell a photo from a
# failed read) are denied in every mode (NOV-160). Known limit: the binary retries an image
# that does not look like a screenshot only when its empty first pass took 3 s or more (CHE-34)
# or the fast probe found text the pass missed (a thin read), so a photo or JPEG scan whose text
# Vision drops on a faster pass that the probe misses too reads as "empty", retried false,
# screenshot_like false, and passes as pixels in every mode. A broken rules file, the one
# $CHEAPSHOT_RULES names or the default rules.json, denies in both modes: passing the pixels
# would skip the built-in redaction as well as the custom rules. cs_read sees the binary's error
# itself (exit 123), so this holds with no temp file too. With no temp file and CHEAPSHOT_RULES
# set, any failed read is denied as well (CHE-134). (An older binary only warns about a broken
# default rules.json and keeps its built-in rules, so its read does not fail.)
#
# A read that does not finish in time (CHE-144) is never passed through: Claude Code kills a hook
# at the 120 s timeout in hooks.json and, before 2.1.295 (which honours hooks.json's
# "onFailure": "block"), then runs the Read raw, so the hook gives all its binary
# runs together a 30 s budget (CHE-201; it was 100 s) and stops the binary (and its children)
# when that is spent. Then,
# for an image or a PDF, and when the binary itself says Vision ran out of time on a PDF (its own
# deadline or budget, PR #58), the hook answers "ask": Claude Code asks the user "cheapshot can't
# read this PDF in time. Send it anyway?" (the real format name), and a system message says why
# and how to run cheapshot directly. The binary's own timeout on an image keeps the image deny
# above, but with a timeout remedy rather than the reinstall advice: the image took too long to
# read, so retry or crop it (CHE-201), or look at the image and run `cheapshot allow <path>` in a
# terminal (CHE-147). With CHEAPSHOT_STRICT=1 every timeout
# is a plain deny with that hint. None is recorded as a pass-through.
#
# Every pass-through of an image or PDF is recorded in the ledger as a zero-token line with a
# reason and no path (`cheapshot --note-passthrough <reason>`). Needs jq.
set -u
# CHE-144: Claude Code kills a hook that passes its 120 s timeout (hooks.json). From 2.1.295 it
# then blocks the Read, since hooks.json sets "onFailure": "block"; an older one runs the Read as
# if the hook had said nothing, so the file goes to the model raw. The hook therefore keeps
# its own budget for every binary run together (probe, read, old-binary retry), counted from here.
# CHE-201: 30 s, down from 100 s. It sits above the binary's own read budget plus its cancel grace
# (25 + 2 s, OCR.readBudget), so a slow image read ends with the binary's own "took too long"
# message, and far enough below the 120 s timeout for the poll, the kill and the answer.
# VisionGateTests reads this line and pins both. CHEAPSHOT_TEST_HOOK_BUDGET is for the tests and
# can only shrink it (a whole number from 1 to 29; anything else is ignored).
budget=30
# The binary's opt-in longer read budget (CHEAPSHOT_READ_BUDGET, OCR.userReadBudget) is for CLI
# use only: a read longer than this watchdog would fail open, so the hook never passes it on.
# ReadBudgetEnvironmentTests pins this line.
unset CHEAPSHOT_READ_BUDGET
# A PDF keeps the old 100 s (CHE-201 review): its probe and read OCR every page, each page with its
# own 25 s read budget, so a 20-page scan at 1.5 s a page already passes 30 s. Each page now also
# runs a fast probe, and a blank scanned page gets a second pass, so the real per-page cost is
# higher than 1.5 s. A read that runs out of budget fails closed (ask, or deny in strict mode).
# Set once the file type is known, below; the same test override shrinks it (1 to 99).
pdf_budget=100
case "${CHEAPSHOT_TEST_HOOK_BUDGET:-}" in
  ''|0*|*[!0-9]*) ;;
  *) [ "$CHEAPSHOT_TEST_HOOK_BUDGET" -lt "$budget" ] 2>/dev/null && budget=$CHEAPSHOT_TEST_HOOK_BUDGET
     [ "$CHEAPSHOT_TEST_HOOK_BUDGET" -lt "$pdf_budget" ] 2>/dev/null && pdf_budget=$CHEAPSHOT_TEST_HOOK_BUDGET ;;
esac
start=$(date +%s)
deadline=$((start + budget))
# A warm-up still loading Vision when an image or PDF Read arrives (#109 follow-up): the warm-up
# hook keeps "<pid> <start epoch>" in warm.pid beside its stamp while `cheapshot warm` runs, and
# this hook waits for that run to end before its own read, in quarter-second sleeps, so two cold
# runs do not take turns compiling Vision's models. The wait comes out of the budget above and
# never moves `deadline`: it is capped at two thirds of the image budget (20 s), leaving 10 s for
# the read itself, which a warm Vision does in 0.2 to 0.6 s. If the warm-up is still going at
# 20 s, Vision is cold anyway: the read then runs, and a slow one ends in the usual "took too
# long" deny or ask, never a pass-through. PDFs wait the same 20 s (out of their 100 s), so a
# scanned PDF does not hit "Send it anyway?" because of a warm-up. Fixed here, before the PDF
# budget is chosen; the test override shrinks it with the budget (6 gives 4).
warm_wait=$((budget * 2 / 3))
warm_until=$((start + warm_wait))
# The first read after an install or a macOS update: macOS compiles Vision's models once per code
# signature, about 25 to 32 s (measured 2026-12-23, M4 Pro), so a read, which stops at 25 s, is
# refused every time. When the warm-up hook's ready file is missing, this hook starts
# the warm-up itself (its own 60 s budget, built-in image only) and waits for it up to 65 s from
# the start; the read then gets its usual 30 s. 65 + 30 = 95 s stays under the 120 s timeout in
# hooks.json. Images only. The binary's 25 s read limit does not change.
first_wait=$((budget * 2 + 5))
first_read=0
# A pid file older than this is stale, whatever pid it names (a crashed run, or the pid reused
# by another process): the throttle in cheapshot-warm.sh (`every`), which a warm-up ends inside:
# one try is its 60 s budget plus 2 s grace (OCR.warmBudget), and with the CHE-364 retry a run
# is at most retry_under + 1 + retry_pause + 62 = 85 s. WarmUpTests pins these numbers.
warm_stale=90
input=$(cat)
strict=0
[ "${CHEAPSHOT_STRICT:-0}" = "1" ] && strict=1

# CHE-399: true when regular file $1 starts with an image's magic bytes. Claude Code's Read sniffs
# a name with no extension and sends image bytes as pixels (measured 2026-12-04: an extensionless
# PNG, JPEG or GIF, link or not, came back as an image; a PDF came back as text, and so did a .txt
# name over image bytes). Only image magic counts, so a Makefile or README still passes; head
# follows a link, so an extensionless link is typed by its target's bytes. An unreadable or
# missing path reads as nothing: Read reports it. BMP's two-byte "BM" is left out, since plain
# text can start with it. Only a regular file is sniffed ([ -f ] follows links): opening a FIFO
# would block the hook, or eat a writer's first bytes.
# CHE-915: a FIFO swapped in between the [ -f ] and the open would still block head, and the hook
# with it, until Claude Code's 120 s timeout runs the Read raw. So head is stopped after 2 s
# (SIGKILL: a process blocked in open() takes no other way out). Only head holds the pipe to od,
# and the timer's sleep has no stream of ours, so the sniff ends when head does. One trailing
# byte after head's output says how it ended (K killed, D done); a cut sniff counts as an image,
# so the Read is gated and fails closed rather than passing as "not an image" (review). The group's
# stderr goes to /dev/null: bash (macOS sh) prints a "Killed" job notice there when head is killed.
sniff_img() {
  [ -f "$1" ] || return 1
  # Absolute tools, as for grep and tr elsewhere, so a thin PATH cannot blank the sniff; if one
  # is missing, a regular file cannot be typed and counts as an image (fail closed, Neon review).
  [ -x /usr/bin/head ] && [ -x /usr/bin/od ] && [ -x /usr/bin/tr ] || return 0
  si_sl=/bin/sleep; [ -x "$si_sl" ] || si_sl=/usr/bin/sleep; [ -x "$si_sl" ] || return 0
  si_mg=$( { /usr/bin/head -c 12 "$1" </dev/null 2>/dev/null & si_h=$!
             { "$si_sl" 2; kill -KILL "$si_h"; } </dev/null >/dev/null 2>&1 & si_k=$!
             wait "$si_h"; si_rc=$?; kill "$si_k" 2>/dev/null
             if [ "$si_rc" -gt 128 ]; then printf K; else printf D; fi; } 2>/dev/null | /usr/bin/od -An -tx1 | /usr/bin/tr -d ' \n')
  case "$si_mg" in *4b) return 0 ;; esac
  si_mg=${si_mg%44}
  case "$si_mg" in
    89504e470d0a1a0a*|ffd8ff*|474946383761*|474946383961*|52494646????????57454250|49492a00*|4d4d002a*) return 0 ;;
    # HEIC/HEIF: an ftyp box whose major brand is heic, heix, heim, heis, hevc, hevx, hevm, hevs,
    # mif1 or msf1.
    ????????6674797068656963*|????????6674797068656978*|????????667479706865696d*|????????6674797068656973*) return 0 ;;
    ????????6674797068657663*|????????6674797068657678*|????????667479706865766d*|????????6674797068657673*) return 0 ;;
    ????????667479706d696631*|????????667479706d736631*) return 0 ;;
  esac
  return 1
}

# CHE-400: the two broken-install branches below (jq missing, or jq failing on the path parse)
# cannot parse the hook JSON, so a match on an image or .pdf extension in the raw text alone let an
# extensionless image, and a .pdf-named link to an image, pass as pixels. raw_kind types the Read
# without jq, as the parsed path is typed further down, and prints "img" (the image rules: deny in
# every mode), "pdf" (a .pdf name whose link target is also .pdf-named) or nothing (not ours).
# Every "file_path" string in the raw JSON is checked, and the strictest answer wins, so a second
# file_path key elsewhere in the JSON cannot hide the real one. A string is decoded for \" \\ and
# \/ only; any other escape (\u, \n...) leaves a name the hook cannot open or type, so it is "img". A relative path is resolved against every "cwd" string, and against $PWD
# when there is none, the way Read resolves it against .cwd. Static JSON keys only; no jq.
raw_strings() {
  # $1 the key. One raw (still escaped) string value per line, without its quotes. Shell only past
  # the grep, so a broken install's thin PATH (no sed or awk) still types the Read.
  # Byte-wise (LC_ALL=C: a non-UTF-8 name still matches), any JSON whitespace around the colon,
  # line breaks flattened first. A grep error (exit 2 or more) prints \u, an escape raw_decode
  # refuses, so the caller types the Read as an image and fails closed (Neon review). So does a tr
  # error, which would otherwise hand grep empty input and a clean no-match (PR #172 bot review).
  rs_fl=$(printf '%s' "$input" | LC_ALL=C /usr/bin/tr '\r\n\t' '   ') || { printf '%s\n' '\u'; return; }
  rs_all=$(printf '%s' "$rs_fl" | LC_ALL=C /usr/bin/grep -Eo '"'"$1"'"[[:space:]]*:[[:space:]]*"([^"\\]|\\.)*"')
  [ $? -gt 1 ] && { printf '%s\n' '\u'; return; }
  printf '%s\n' "$rs_all" | while IFS= read -r rs_l; do
    [ -n "$rs_l" ] || continue
    rs_l=${rs_l#\""$1"\"}; rs_l=${rs_l#*\"}; printf '%s\n' "${rs_l%\"}"
  done
}
raw_decode() {
  # Prints "+<decoded>" for a string holding only \" \\ \/ escapes, or "-" for any other.
  rd_s=$1 rd_o=
  while :; do
    rd_pre=${rd_s%%\\*}
    [ "$rd_pre" = "$rd_s" ] && { printf '+%s\n' "$rd_o$rd_s"; return; }
    rd_o=$rd_o$rd_pre rd_s=${rd_s#"$rd_pre"\\}
    case "$rd_s" in
      \"*) rd_o=$rd_o\" ;;
      \\*) rd_o=$rd_o\\ ;;
      /*) rd_o=$rd_o/ ;;
      *) echo -; return ;;
    esac
    rd_s=${rd_s#?}
  done
}
raw_kind() {
  # Both callers run this in $(...), so set -f stays in the subshell: the loops below split on
  # newlines only, and a name holding * ? or [...] must not glob to a look-alike file beside it
  # (pre-push review).
  set -f
  rk_out=
  rk_bases=$(raw_strings cwd)
  rk_nl='
'
  rk_old_ifs=$IFS
  IFS=$rk_nl
  for rk_raw in $(raw_strings file_path); do
    IFS=$rk_old_ifs
    rk_d=$(raw_decode "$rk_raw")
    # A name with any other escape (\u, \n...) cannot be opened or trusted by its raw extension
    # (shot.p\u006eg is shot.png to Read), so it is typed as an image (pre-push review).
    [ "$rk_d" = - ] && { echo img; return; }
    rk_p=${rk_d#?}
    rk_b="${rk_p##*/}" rk_e=
    case "$rk_b" in ?*.*) rk_e=$(printf '%s' "${rk_b##*.}" | /usr/bin/tr 'A-Z' 'a-z') ;; esac
    case "$rk_e" in
      png|jpg|jpeg|jpe|webp|gif|heic|heif|heics|hif|avif|jxl|jp2|j2k|jpf|jpx|j2c) echo img; return ;;
      heifs|avci|mpo|tif|tiff|bmp|ico|icns|psd|tga|exr|pbm|pgm|ppm|hdr|sgi|pict|qtif) echo img; return ;;
      dib|dds|ktx|ktx2|astc|atx|pvr|dcm|dicom|pfm|pct|pic) echo img; return ;;
      dng|cr2|cr3|crw|nef|nrw|arw|orf|ori|rw2|raf|pef|srw|sr2|srf|3fr|erf|mrw|dcr|mos|iiq|rwl|fff|dxo|nefx|axr|raw) echo img; return ;;
      # A notebook's image outputs are found by parsing it (the notebook check below), which
      # needs jq: on these branches it cannot be checked, so it fails closed like an image.
      ipynb) echo img; return ;;
      ''|pdf) ;;
      *) IFS=$rk_nl; continue ;;
    esac
    # Every base this path may be read against.
    case "$rk_p" in
      /*) rk_list=$rk_p ;;
      *) rk_list=
         IFS=$rk_nl
         for rk_c in ${rk_bases:-}; do
           IFS=$rk_old_ifs
           rk_cd=$(raw_decode "$rk_c")
           [ "$rk_cd" = - ] && { echo img; return; }
           rk_list="$rk_list${rk_list:+$rk_nl}${rk_cd#?}/$rk_p"
           IFS=$rk_nl
         done
         IFS=$rk_old_ifs
         [ -n "$rk_bases" ] || rk_list="$PWD/$rk_p" ;;
    esac
    IFS=$rk_nl
    for rk_r in $rk_list; do
      IFS=$rk_old_ifs
      if [ -z "$rk_e" ]; then
        # sniff_img counts a regular file it cannot sniff (no head, od or tr) as an image.
        sniff_img "$rk_r" && { echo img; return; }
      else
        # A .pdf name: a link whose target is not .pdf-named is read as an image (CHE-356).
        if [ -L "$rk_r" ]; then
          # No readlink: the target cannot be typed, so the link is treated as an image.
          command -v readlink >/dev/null 2>&1 || { echo img; return; }
          rk_t=$(readlink -f -- "$rk_r" 2>/dev/null) || rk_t=
          rk_tb="${rk_t##*/}" rk_te=
          case "$rk_tb" in ?*.*) rk_te=$(printf '%s' "${rk_tb##*.}" | /usr/bin/tr 'A-Z' 'a-z') ;; esac
          # A live link whose target readlink could not give (no -f, an error) is an image too;
          # only a dangling link falls through (Neon review).
          [ -z "$rk_t" ] && [ -e "$rk_r" ] && { echo img; return; }
          [ -n "$rk_t" ] && [ "$rk_te" != pdf ] && { echo img; return; }
        fi
        rk_out=pdf
      fi
      IFS=$rk_nl
    done
  done
  IFS=$rk_old_ifs
  [ -n "$rk_out" ] && echo "$rk_out"
  return 0
}

# The name to print in commands for a person. A program older than 0.8.0 has only the name
# cheapshot, which is also the one this hook runs.
cli=cheapshot
command -v cheapturn >/dev/null 2>&1 && cli=cheapturn

# The binary is not on PATH: never installed, or away for a moment while Homebrew upgrades it. The
# model's reason names no fix; the user's message ends with $gone_fix. Neither holds a character
# JSON would need escaped, since the jq-missing branch prints them in static JSON.
gone_reason="the cheapturn program was not found, so this file was not read. Tell the user; do not retry another way."
gone_fix="Install it: brew install all-caps-dev/tap/cheapturn (if Homebrew is upgrading it now, ask again in a minute). To turn this plugin off: claude plugin disable cheapturn@all-caps-dev, then start a new session. To send images and PDFs as they are, set CHEAPSHOT_PASSTHROUGH=1 for the session."

if ! command -v jq >/dev/null 2>&1; then
  # No jq means no JSON parsing, and is a broken install. An image Read is denied in every mode
  # (NOV-160); a PDF Read only in strict mode or when the binary is missing too (older macOS
  # ships no jq, so there a new install has neither until Homebrew brings both). Without jq the
  # file type comes from a plain pattern match on the file_path extension in the raw hook JSON, not
  # from the parsed path: this is the one place the hook decides image versus PDF that way. Static
  # JSON only.
  # CHEAPSHOT_PASSTHROUGH=1 is still honoured; a `cheapshot allow` entry is not, since matching
  # it needs the parsed path (the deny message says to install jq).
  [ "${CHEAPSHOT_PASSTHROUGH:-0}" = "1" ] && exit 0
  # The path pattern allows JSON escapes (\" and friends), so a quote in a file name cannot
  # end the match early and slip past the deny. The model's reason names neither the fix nor
  # the bypass; the user's systemMessage (and stderr) carries both.
  rk=$(raw_kind)
  if [ -n "$rk" ] && ! command -v cheapshot >/dev/null 2>&1; then
    echo "cheapturn: the cheapturn program was not found, so the file was NOT sent. $gone_fix" >&2
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"},"systemMessage":"cheapturn: the cheapturn program was not found, so the file was NOT sent. %s"}\n' "$gone_reason" "$gone_fix"
  elif [ "$rk" = img ]; then
    echo "cheapturn: jq is missing, so the image Read was denied. Install it: brew install jq (or set CHEAPSHOT_PASSTHROUGH=1 for the session to read images as pixels)." >&2
    printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"cheapturn: jq is missing, so this image was not read. Tell the user."},"systemMessage":"cheapturn: jq is missing, so the image Read was denied. Install it: brew install jq (or set CHEAPSHOT_PASSTHROUGH=1 for the session to read images as pixels)."}'
  elif [ "$strict" = 1 ] && [ "$rk" = pdf ]; then
    printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"cheapturn: jq is missing, so this PDF was not read (CHEAPSHOT_STRICT=1). Tell the user."},"systemMessage":"cheapturn: jq is missing; strict mode denied a PDF Read. Install it: brew install jq"}'
  fi
  exit 0
fi

# The raw id goes on the ledger line so a later tool can resolve the run to the conversation it
# came from, so it is never sanitised: it has to match a transcript name.
# No session_id means no --session flag at all, rather than an empty value. An id that starts
# with - is left off too: the binary reads -h or --version anywhere before -- as a request for
# help or the version, and a --flag value as a missing one, so such an id could fail the read.
raw_sid=$(printf '%s' "$input" | jq -r '.session_id // empty')
case "$raw_sid" in -*) raw_sid= ;; esac

tmp="${TMPDIR:-/tmp}"
# Ledger ids are opaque. For pixels require the exact session id accepted
# by SessionStart, before command substitution could trim a trailing newline.
# Swift deliberately lets a caller with no session match any ticket (MCP).
pixel_session() {
  [ -n "$raw_sid" ] && printf '%s' "$input" | jq -e --arg sid "$raw_sid" '
    .session_id == $sid and ($sid | test("^[A-Za-z0-9._][A-Za-z0-9._-]*\\z"))' >/dev/null 2>&1
}
pixels_available() {
  [ "${CHEAPSHOT_NO_PIXELS:-0}" != 1 ] || return 1
  pixel_dir="${tmp%/}/cheapshot-$(id -u)"
  [ -d "$pixel_dir" ] && [ ! -L "$pixel_dir" ] && [ -O "$pixel_dir" ] &&
    pixel_session && [ -f "$pixel_dir/pixels.$raw_sid" ] && [ ! -L "$pixel_dir/pixels.$raw_sid" ] &&
    [ -n "$(find "$pixel_dir" -maxdepth 0 -type d -perm 700 2>/dev/null)" ]
}

grants=""
if [ -n "${CHEAPSHOT_HOME:-}" ]; then
  case "$CHEAPSHOT_HOME" in /*) grants="${CHEAPSHOT_HOME%/}/grants" ;; esac
elif [ -n "${HOME:-}" ]; then
  case "$HOME" in /*) grants="${HOME%/}/Library/Application Support/cheapshot/grants" ;; esac
fi

# Capture the prompt generation before OCR. Only a successful hinted Read
# can add an image, and a later prompt invalidates unfinished Reads.
generation=""
batch_helper="${0%/*}/pixels-batch.pl"
begin_image() {
  [ -n "$grants" ] && pixels_available || return 1
  recent="${grants%/grants}/recent"
  [ -d "$recent" ] || (umask 077; mkdir -p "$recent") || return 1
  generation=$(perl "$batch_helper" begin "$recent" "$raw_sid") || generation=""
}
# CHE-396: a failing jq here must not read as "no file_path" (exit 0, Read runs raw). jq's own
# status decides; only a good parse with no file_path passes. On a failure the hook does what the
# jq-missing branch above does: CHEAPSHOT_PASSTHROUGH=1 still passes, other names (which the hook
# never reads) pass, and an image or PDF name, found by the same raw-input match, gets a fixed
# deny. A PDF is denied in every mode here, not only strict: jq works, so it would have been read.
if ! path=$(printf '%s' "$input" | jq -r '.tool_input.file_path // empty'); then
  [ "${CHEAPSHOT_PASSTHROUGH:-0}" = "1" ] && exit 0
  if [ -n "$(raw_kind)" ]; then
    echo "cheapturn: jq failed while reading the hook input, so the Read was denied." >&2
    printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"cheapturn could not parse this Read, so it was denied. Tell the user; do not retry another way."},"systemMessage":"cheapturn: jq failed while reading the hook input, so the Read was denied. See the hook'"'"'s stderr."}'
  fi
  exit 0
fi
[ -n "$path" ] || exit 0
# CHE-725 (Astra review of PR #333): $(...) strips trailing newlines, and the shell drops a NUL, so
# a file_path or .cwd holding one names a different file here than the one Read opens: .cwd
# "/x/ex\n" with file_path "report.pdf" became /x/ex/report.pdf, matched that file's allow entry,
# and Read then opened /x/ex\n/report.pdf raw, strict mode included. So the strings are checked in
# jq before the shell sees them: a control character (U+0000 to U+001F, U+007F) in file_path, or
# in .cwd when file_path is relative, makes the Read ambiguous, and a failing jq counts as one too.
# An ambiguous image or PDF Read is denied in every mode and never matched against an allow entry.
# It is typed by raw_kind, from the escaped JSON (any \n or \u escape there types as an image), as
# in the jq-failure branch above, which this follows: CHEAPSHOT_PASSTHROUGH=1 still passes, and so
# do other names, which the hook never reads.
ctl_jq='def ctl: type == "string" and (explode | any(. < 32 or . == 127));
  .tool_input.file_path as $p
  | if ($p | ctl) or (($p | type) == "string" and ($p | startswith("/") | not) and (.cwd | ctl))
    then "1" else "0" end'
amb=$(printf '%s' "$input" | jq -r "$ctl_jq" 2>/dev/null) || amb=1
if [ "$amb" != 0 ]; then
  [ "${CHEAPSHOT_PASSTHROUGH:-0}" = "1" ] && exit 0
  if [ -n "$(raw_kind)" ]; then
    echo "cheapturn: the Read's path or working directory holds a control character (such as a newline), so the hook cannot tell which file it names; denied the Read. Rename the file or folder, or set CHEAPSHOT_PASSTHROUGH=1 for the session to read it as pixels." >&2
    printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"cheapturn could not tell which file this Read names (its path holds a control character), so it was denied. Tell the user; do not retry another way."},"systemMessage":"cheapturn: the Read'"'"'s path or working directory holds a control character (such as a newline), so the hook cannot tell which file it names; denied the Read. Rename the file or folder, or set CHEAPSHOT_PASSTHROUGH=1 for the session to read it as pixels."}'
  fi
  exit 0
fi
# Read resolves a relative file_path against the session's working directory, which the hook
# input carries as .cwd. Checks and printed commands use that base (the hook's own $PWD only when
# .cwd is absent), so they look at the file the Read will open (PR #21 review).
cwd=$(printf '%s' "$input" | jq -r '.cwd // empty')
case "$path" in /*) rpath="$path" ;; *) rpath="${cwd:-$PWD}/$path" ;; esac
# A screenshot's name on macOS has a narrow no-break space (U+202F) before AM or PM, and a name
# typed by hand or by a model usually has a plain space there. When the name as given is not on
# disk and that one other spelling is, the hook takes that file as the one asked for: it is read
# and redacted like any image, and an allow entry is matched by its real name. Any other image
# name that is not there is denied in failed(). The Read itself still holds the name as given, so
# $nf_swapped marks the case for the one image reply that passes with no decision (no text, below).
nnbsp=$(printf '\342\200\257')
nf_swapped=
if [ ! -e "$rpath" ] && [ ! -L "$rpath" ]; then
  nf_stem=${path%??????}
  nf_tail=${path#"$nf_stem"}
  nf_alt=
  case "$nf_tail" in
    [AaPp][Mm].[Pp][Nn][Gg])
      case "$nf_stem" in
        *"$nnbsp") nf_alt="${nf_stem%"$nnbsp"} $nf_tail" ;;
        *" ") nf_alt="${nf_stem% }$nnbsp$nf_tail" ;;
      esac ;;
  esac
  if [ -n "$nf_alt" ]; then
    case "$nf_alt" in /*) nf_r="$nf_alt" ;; *) nf_r="${cwd:-$PWD}/$nf_alt" ;; esac
    if [ -e "$nf_r" ] || [ -L "$nf_r" ]; then path="$nf_alt"; rpath="$nf_r"; nf_swapped=1; fi
  fi
fi
# CHE-903: cheapshot's per-session state (the #pixels queue and the #originals offer) is never
# handed to the model. The folder is
# compared by name and, when it exists, by its physical path. This deny is a second layer: a batch
# file is used only with its seal, and the code's check value is not in the file (pixels-batch.pl).
# Sandboxed Bash needs the folder in sandbox.filesystem.denyRead too (docs).
if [ -n "$grants" ]; then
  o_state="${grants%/grants}/recent"
  o_dir="${rpath%/*}"
  o_phys=$(cd "$o_dir" 2>/dev/null && pwd -P) || o_phys=""
  o_state_phys=$(cd "$o_state" 2>/dev/null && pwd -P) || o_state_phys=""
  case "$rpath/" in "$o_state"/*) o_deny=1 ;; *) o_deny=0 ;; esac
  if [ -n "$o_state_phys" ] && [ -n "$o_phys" ]; then
    case "$o_phys/" in "$o_state_phys"/*) o_deny=1 ;; esac
  fi
  if [ "$o_deny" = 1 ]; then
    printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"cheapturn: this is cheapturn'"'"'s private state, which is never shown to the agent."}}'
    exit 0
  fi
fi
# The Read goes by the name it was given, so the name decides whether the hook runs and which
# policy applies: $ext is always the name's type. The extension is taken from the last path
# component only, so a dotted folder (my.project/blob) is not mistaken for one.
b="${path##*/}"; ext=
# ?*.*, not *.*: a dotfile (.avatar) has no extension, as Read and the binary see it (Neon review).
case "$b" in ?*.*) ext=$(printf '%s' "${b##*.}" | /usr/bin/tr 'A-Z' 'a-z') ;; esac
# CHE-399: Read sniffs a name with no extension and sends image bytes as pixels (measured
# 2026-12-04: an extensionless PNG, JPEG or GIF, link or not, came back as an image; a PDF came back
# as text, and so did a .txt name over image bytes). The binary hands such a name to its image
# decoder too (Pipeline.read), so $noext_img sends it down the image path: fail closed, no PDF
# leniency. The sniff and its limits are sniff_img's, shared with the jq fallbacks (CHE-400).
noext_img=
[ -z "$ext" ] && sniff_img "$rpath" && noext_img=1
# The same image types `cheapshot allow` strips (NOV-117), so an allowed HEIC is rewritten too.
# CHE-464: every image type ImageIO decodes (so cheapshot can read and strip it), not only the
# first ten. Names the binary types as images but cannot decode (.xbm, .ai, .qoi ...) still pass
# through, as before. Parity with ImageIO's readable types and with allow's list is tested in
# StripMetadataTests. Claude Code's Read shows a .jxl, .jp2, .heics or camera raw as raw bytes,
# EXIF strings included, so each is read here first. SVG is left out on purpose: Read shows it as
# XML text, its own source, which OCR of a render would only replace with less.
# A notebook is not an image, but Read shows the image outputs saved in one as pixels. $nb sends it
# to the notebook check below, and to nothing else: it is never handed to the binary.
nb=
[ "$ext" = ipynb ] && nb=1
[ -n "$noext_img" ] || case "$ext" in
  ipynb) ;;
  png|jpg|jpeg|jpe|webp|gif|heic|heif|heics|hif|avif|jxl|jp2|j2k|jpf|jpx|j2c) ;;
  heifs|avci|mpo|tif|tiff|bmp|ico|icns|psd|tga|exr|pbm|pgm|ppm|hdr|sgi|pict|qtif) ;;
  dib|dds|ktx|ktx2|astc|atx|pvr|dcm|dicom|pfm|pct|pic) ;;
  dng|cr2|cr3|crw|nef|nrw|arw|orf|ori|rw2|raf|pef|srw|sr2|srf|3fr|erf|mrw|dcr|mos|iiq|rwl|fff|dxo|nefx|axr|raw) ;;
  pdf) ;;
  *) exit 0 ;;
esac
# The ten names gated before CHE-464 are always images; a newer name may not be (see failed()).
older_type=
case "$ext" in png|jpg|jpeg|webp|gif|heic|heif|tif|tiff|bmp) older_type=1 ;; esac
nl='
'
# CHE-253: the binary types a link by its target, so an image-named link to a .pdf-named file
# (x.png -> big.pdf) is read as a PDF. $tgt_pdf gives it the page probe and the PDF budget, and
# nothing else: the target's name says nothing sure about its bytes (a.pdf can hold a PNG), so
# every failure, a missing binary and a spent budget keep the image's fail-closed deny, and it
# never gets the PDF leniency. A dangling link, or a readlink without
# -f, keeps the name.
# CHE-356: the other way round, a .pdf-named link to an image-named file (doc.pdf -> shot.png) is
# read by the binary as an image, so $tgt_img takes away everything a .pdf name gets: the ask on
# a failure or a spent budget, the page probe and the PDF budget. $pdf_name is the
# one test for that leniency: a .pdf name whose target is not image-named. What only a .pdf name
# decides (mask refuses one, Runner.swift) still reads $ext.
# Every target not named .pdf counts (review): the binary types by UTType, so scan.jp2, pic.avif
# or an extensionless file are read as images too, and a text target loses nothing by failing
# closed. A readlink that prints nothing keeps the name.
# $tgt_txt: a link to a file named as neither an image nor a PDF (shot.png -> empty.txt, or
# doc.pdf -> empty.txt), which the binary reads as text. Other image names the binary decodes by
# UTType (jp2, avif, psd and the rest of the second list) are not text (review). Used only to word the deny when that
# text is empty: the result then has no ocr_status, which is not an old binary.
# qp: the path every `cheapshot allow` hint names. For $tgt_img that is the image itself, since an
# allow made through the .pdf name is refused below; deny(), ask() and the savings line then add
# $img_allow, which says to Read that path.
tgt_pdf= tgt_img= tgt_txt= te=
if [ -L "$rpath" ]; then
  t=$(readlink -f -- "$rpath" 2>/dev/null) || t=
  tb="${t##*/}"; te=
  case "$tb" in ?*.*) te=$(printf '%s' "${tb##*.}" | /usr/bin/tr 'A-Z' 'a-z') ;; esac
  # A live .pdf-named link whose target readlink could not give keeps the image rules (Neon review).
  [ -z "$t" ] && [ "$ext" = pdf ] && [ -e "$rpath" ] && tgt_img=1
  [ -n "$t" ] && case "$ext:$te" in
    pdf:pdf) ;;
    pdf:png|pdf:jpg|pdf:jpeg|pdf:jpe|pdf:webp|pdf:gif|pdf:heic|pdf:heif|pdf:heics|pdf:hif|pdf:) tgt_img=1 ;;
    pdf:avif|pdf:jxl|pdf:jp2|pdf:j2k|pdf:jpf|pdf:jpx|pdf:j2c|pdf:heifs|pdf:avci|pdf:mpo) tgt_img=1 ;;
    pdf:tif|pdf:tiff|pdf:bmp|pdf:ico|pdf:icns|pdf:psd|pdf:tga|pdf:exr|pdf:pbm|pdf:pgm|pdf:ppm|pdf:hdr) tgt_img=1 ;;
    pdf:sgi|pdf:pict|pdf:qtif|pdf:dib|pdf:dds|pdf:ktx|pdf:ktx2|pdf:astc|pdf:atx|pdf:pvr|pdf:dcm|pdf:dicom) tgt_img=1 ;;
    pdf:pfm|pdf:pct|pdf:pic|pdf:dng|pdf:cr2|pdf:cr3|pdf:crw|pdf:nef|pdf:nrw|pdf:arw|pdf:orf|pdf:ori|pdf:rw2|pdf:raf) tgt_img=1 ;;
    pdf:pef|pdf:srw|pdf:sr2|pdf:srf|pdf:3fr|pdf:erf|pdf:mrw|pdf:dcr|pdf:mos|pdf:iiq|pdf:rwl|pdf:fff) tgt_img=1 ;;
    pdf:dxo|pdf:nefx|pdf:axr|pdf:raw) tgt_img=1 ;;
    pdf:*) tgt_img=1 tgt_txt=1 ;;
    *:pdf) tgt_pdf=1 ;;
    *:png|*:jpg|*:jpeg|*:jpe|*:webp|*:gif|*:heic|*:heif|*:heics|*:hif|*:) ;;
    *:avif|*:jxl|*:jp2|*:j2k|*:jpf|*:jpx|*:j2c|*:heifs|*:avci|*:mpo) ;;
    *:tif|*:tiff|*:bmp|*:ico|*:icns|*:psd|*:tga|*:exr|*:pbm|*:pgm|*:ppm|*:hdr) ;;
    *:sgi|*:pict|*:qtif|*:dib|*:dds|*:ktx|*:ktx2|*:astc|*:atx|*:pvr|*:dcm|*:dicom) ;;
    *:pfm|*:pct|*:pic|*:dng|*:cr2|*:cr3|*:crw|*:nef|*:nrw|*:arw|*:orf|*:ori|*:rw2|*:raf) ;;
    *:pef|*:srw|*:sr2|*:srf|*:3fr|*:erf|*:mrw|*:dcr|*:mos|*:iiq|*:rwl|*:fff) ;;
    *:dxo|*:nefx|*:axr|*:raw) ;;
    *) tgt_txt=1 ;;
  esac
fi
# CHE-464 (Neon, third round): the binary types a link by its target, so an older name keeps its
# older behaviour only when the target is an older name too (photo.png -> photo.dng is a raw).
# An unresolvable link loses it, which only makes the hook stricter.
# A target with no extension keeps the name's type (the binary has no other name to go by).
# $type_ext is the type the deny text names: the target's for such a link, else the name's.
type_ext=$ext
if [ -n "$older_type" ] && [ -L "$rpath" ]; then
  t=$(readlink -f -- "$rpath" 2>/dev/null) || t=
  te=; case "${t##*/}" in *.*) te=$(printf '%s' "${t##*.}" | tr 'A-Z' 'a-z') ;; esac
  if [ -z "$t" ]; then older_type=
  elif [ -n "$te" ]; then
    case "$te" in png|jpg|jpeg|webp|gif|heic|heif|tif|tiff|bmp) ;; *) older_type=; type_ext=$te ;; esac
  fi
fi
pdf_name=
[ "$ext" = pdf ] && [ -z "$tgt_img" ] && pdf_name=1
[ -n "$pdf_name" ] || [ -n "$nb" ] || begin_image 2>/dev/null
qp() { if [ -n "$tgt_img" ]; then jq -rn --arg p "$t" '$p | @sh'; else jq -rn --arg p "$cpath" '$p | @sh'; fi; }
img_allow=" (This .pdf name links to an image, so the allow command above names the image itself: run it, then Read that path. An allow made through the .pdf name is not honoured.)"
txt_allow=" (This .pdf name links to a file that is neither an image nor a PDF: Read the target by its own name instead; the allow command above is not needed.)"
noext_allow=" (This file has no extension, so $cli allow cannot strip its location and camera metadata and an allow for it is not honoured: copy it to a name ending .png or .jpg, allow that copy, and Read it.)"
with_img_allow() {
  case "$1" in *"$cli allow "*)
    # An extensionless image target (doc.pdf -> blob) cannot be allowed by name either (review).
    [ -n "$tgt_txt" ] && [ -n "$tgt_img" ] && { printf '%s%s' "$1" "$txt_allow"; return; }
    [ -n "$tgt_img" ] && [ -z "$te" ] && { printf '%s%s' "$1" "$noext_allow"; return; }
    [ -n "$tgt_img" ] && { printf '%s%s' "$1" "$img_allow"; return; }
    [ -n "$noext_img" ] && { printf '%s%s' "$1" "$noext_allow"; return; } ;;
  esac
  printf '%s' "$1"
}
if [ -n "$pdf_name" ] || [ -n "$tgt_pdf" ]; then budget=$pdf_budget; deadline=$((start + budget)); fi

# Fresh copies made for an earlier Read (below) are needed only until that Read ran, which is
# straight after the hook: every run removes ones over 2 minutes old. Only our own folder names.
# CHE-855: the sweep runs detached, in a subshell of its own with every stream on /dev/null, so
# the hook neither waits for it nor holds Claude Code's pipes open for it. An agent with $TMPDIR
# write can plant an old-dated cheapshot-read.* tree (or fill $TMPDIR) that takes minutes to
# list or delete; run in line, that held the Read past the 120 s hook timeout, which sends the
# file raw. Only cleanup waits now: a copy left behind is removed by a later run.
# CHE-920: one sweep per folder at a time. Each image Read used to start a detached walker, so a
# planted tree that takes minutes to walk piled up one walker per Read. A sweep runs only while it
# holds "cheapshot-sweep.<uid>" in that folder, a directory made with mkdir, as take_dir's lock
# is: mkdir is atomic and fails on any name already there without opening it, so a FIFO, file or
# folder planted at that name cannot block the hook (noclobber would open a FIFO that is already
# there, and ln -s succeeds into a planted folder). The walker removes it with rmdir when done.
# One over 5 minutes old is a crashed or killed sweep's and is cleared (rm -f, else rmdir), so it
# cannot stop sweeps for good; a planted folder that holds files cannot be cleared and stops sweeps
# of that folder, which only costs cleanup. Two hooks clearing the same stale one at once can start
# two walkers, still a bounded few. Known limit: a walker that runs past 5 minutes removes the lock
# a later sweep took after clearing its own, so a second walker can start then; still bounded.
sweep() {
  sw_m="${1%/}/cheapshot-sweep.$(id -u)"
  [ -n "$(find "$sw_m" -prune -mmin +5 2>/dev/null)" ] && { rm -f "$sw_m" 2>/dev/null || rmdir "$sw_m" 2>/dev/null; }
  mkdir "$sw_m" 2>/dev/null || return 0
  ( { find "$1" -maxdepth 1 -type d -name 'cheapshot-read.*' -mmin +2 -exec rm -rf {} +; rmdir "$sw_m"; } & ) </dev/null >/dev/null 2>&1
}
# Since CHE-915 the hook makes no cheapshot-read.* folder in $TMPDIR (it still writes the sweep
# lock here), so this sweep only clears folders an older hook left there.
sweep "$tmp"
# CHE-847: the copies a Read is pointed at now live in "<home>/read-copies" (read_copies, below),
# swept the same way, and only while that folder passes the same private-folder checks. Since
# CHE-915 the hook's own run folder (errf, the CHE-331 error line) is made there too.
if [ -n "$grants" ]; then
  rc_sweep="${grants%/grants}/read-copies"
  if [ ! -L "$rc_sweep" ] && [ -n "$(find "$rc_sweep" -maxdepth 0 -type d -user "$(id -u)" -perm 700 2>/dev/null)" ]; then
    sweep "$rc_sweep"
  fi
fi

# A deny: $1 is what the model sees, $2 what the user sees.
# If jq fails, a fixed deny goes out instead, as in ask() (CHE-331): an empty reply would let the
# Read through. The user's full message is still on stderr.
# What the finished read said about redaction (redaction_word, below); empty until then, so a value
# left in the environment counts for nothing.
rw=
deny() {
  # A refused old mask entry (set in the allowlist loop) is explained on every deny path.
  dm=$(with_img_allow "$2"); [ -n "${mask_note:-}" ] && dm="$dm $mask_note"
  [ "$rw" = off ] && dm="$dm Redaction is OFF."
  echo "$dm" >&2
  # Buffered, so a jq that fails part-way prints none of its output before the fixed deny, and an
  # empty reply never stands in for one (Neon review).
  if dr=$(jq -n --arg r "$1" --arg m "$dm" \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $r}, systemMessage: $m}') \
    && [ -n "$dr" ]; then printf '%s\n' "$dr"
  else printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"cheapturn denied this Read, but its reason could not be written. Tell the user."},"systemMessage":"cheapturn: denied the Read; jq failed while writing the reason, so see the hook'"'"'s stderr for it."}'
  fi
}

# An ask (CHE-144): Claude Code shows the user $1 as a yes/no question; $2 is the user's message.
# If jq fails, a fixed ask goes out instead: an empty reply would let the Read through unasked.
ask() {
  am=$(with_img_allow "$2"); [ -n "${mask_note:-}" ] && am="$am $mask_note"
  echo "$am" >&2
  if ar=$(jq -n --arg r "$1" --arg m "$am" \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "ask", permissionDecisionReason: $r}, systemMessage: $m}') \
    && [ -n "$ar" ]; then printf '%s\n' "$ar"
  else printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"Send this file to the model unredacted?"},"systemMessage":"cheapturn: If you allow this Read, the model will receive the file as-is without redaction."}'
  fi
}

# CHE-144: every binary run goes through bounded, which runs "$@" and kills it once the hook's
# budget (deadline, above) is spent. POSIX sh, no timeout(1) (macOS has none): the command runs in
# the background and a watchdog polls it once a second. Exit 124 means the budget ran out, before
# the start or during the run (the watchdog fired); otherwise the command's own exit status, with
# its own 123, 124 or 125 read as 1. stdout and stderr are the command's, so a caller's capture
# ($(...), 2>file, or the fd 3 swap with no temp file) is
# unchanged; the watchdog has its streams on /dev/null so it never holds a capture open.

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
# then SIGKILL a second later for whatever is left. Under bash (macOS sh) the command has its own
# process group (set -m in bounded), and the whole group is signalled too, so a child that was
# already reparented is caught. dash gives a script no job control, so there the tree from ps is
# what is signalled. The tree is listed before the first signal, while the parent links still hold.
# Exit 3 means it fired, so bounded knows the run was stopped whatever the command's own exit
# status was (a binary may exit 0 on SIGTERM); exit 0 means the command ended on its own.
watchdog() {
  trap - EXIT
  while kill -0 "$1" 2>/dev/null; do
    if [ "$(date +%s)" -ge "$deadline" ]; then
      # Once killing starts, finish it: the caller's kill on this watchdog must not cut it short.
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
  # Only bash gets job control here: dash run by hand in a terminal would take the terminal.
  [ -n "${BASH_VERSION:-}" ] && set -m 2>/dev/null
  "$@" </dev/null &
  b_pid=$!
  [ -n "${BASH_VERSION:-}" ] && set +m 2>/dev/null
  watchdog "$b_pid" </dev/null >/dev/null 2>&1 &
  b_dog=$!
  wait "$b_pid"
  b_rc=$?
  # A watchdog that has not fired dies here; one that fired ignores this and is waited for until
  # it has sent its SIGKILL. Waiting also keeps bash from printing a "Terminated" job notice.
  kill "$b_dog" 2>/dev/null
  wait "$b_dog" 2>/dev/null
  b_fired=$?
  [ "$b_fired" = 3 ] && return 124
  # The command's own 123, 124 or 125 is a plain failure: only the watchdog (124) and a matched
  # timeout line (125, in cs_read) mean "out of time", and only a matched rules line (123, in
  # cs_read) means "could not load its rules".
  case "$b_rc" in 123|124|125) b_rc=1 ;; esac
  return "$b_rc"
}

# CHE-855: true when $1 is a regular file (not a link) of at most $2 512-byte blocks. find looks
# only at that one path's metadata (-prune: never into a folder, and it lists no folder), so a
# FIFO, a device or a huge sparse file an agent put there is refused without being opened. -size
# counts the file's length, not the blocks it holds on disk, so a sparse file counts in full. A
# file can still be swapped or grow after this check, so every read that follows also runs under
# bounded: this check keeps the common case fast, bounded keeps the worst case inside the budget.
small_file() {
  case "$1" in /*) sf_p=$1 ;; *) sf_p=./$1 ;; esac
  [ -n "$(find "$sf_p" -prune -type f -size -"$(($2 + 1))" 2>/dev/null)" ]
}
# The largest copy the hook will copy and hash for an allow or a masked view: 512 MiB, in 512-byte
# blocks. The binary reads at most 256 MiB or 120 megapixels (Redact.maxInputBytes, maxPixels) and
# writes the copy as a PNG, which for a noisy 120 MP image can pass 256 MiB, so the cap leaves room.
# Copying and hashing 512 MiB takes about 2 s at the 0.5 GiB/s measured for CHE-855. A bigger
# copy is refused, which fails closed: the entry is used up and the Read gets the normal handling.
copy_cap=1048576

# True when the binary's stderr (on stdin) says Vision ran out of time: its own per-request
# deadline or its per-read budget (PR #58, CHE-135), or an earlier request that never returned.
# The binary prints "cheapshot: <path>: vision: ..." for an image and "cheapshot: vision: ..." for
# a PDF page; the path-free form counts only for a .pdf name or an image-named link to a .pdf
# (tgt_pdf), which the binary reads as a PDF. The path must be exactly the one the hook passed, and
# the rest must start with one of the known messages, so a file name that carries those words cannot turn another error (a
# reinstall deny) into a timeout. A path holding a newline is never read as a timeout: the binary
# prints the raw path, so the name could start a line of its own that looks like the PDF form
# (pre-push review). A binary without #58 never prints these, so this is inert there.
said_out_of_time() {
  case "$rpath" in *"
"*) return 1 ;; esac
  while IFS= read -r so_l || [ -n "$so_l" ]; do
    case "$so_l" in
      "cheapshot: $rpath: vision: "*) so_r=${so_l#"cheapshot: $rpath: vision: "} ;;
      "cheapshot: vision: "*)
        # The path-free form is a PDF page's; an image's line always carries its path.
        { [ -n "$pdf_name" ] || [ -n "$tgt_pdf" ]; } || continue
        so_r=${so_l#"cheapshot: vision: "} ;;
      *) continue ;;
    esac
    case "$so_r" in
      "the read used up its "*" s budget, so it was stopped"*|"no answer after "*" s, so the read was stopped"*|"an earlier request never returned, so no new one was started"*)
        return 0 ;;
    esac
  done
  return 1
}

# CHE-221: prints the binary's band-limit refusal ("the image is N px tall, over the 40-band limit
# (12992 px), so it was not read") when its stderr (the temp file) carries one for exactly the path
# the hook passed, and prints nothing otherwise. Same path rule as said_out_of_time, so a file name
# cannot steer the message; a path holding a newline never matches. Images only: PDFs are not banded.
band_limit_line() {
  case "$rpath" in *"
"*) return 0 ;; esac
  # No stderr file (no private run folder, CHE-915): fall back to the generic advice on purpose.
  # cs_err is set inside the $(cs_read ...) subshell, so failed() cannot read it; do not "fix"
  # this with it.
  [ "$errf" = /dev/null ] && return 0
  while IFS= read -r bl_l || [ -n "$bl_l" ]; do
    case "$bl_l" in
      "cheapshot: $rpath: vision: the image is "*" px tall, over the "*"-band limit "*", so it was not read")
        printf '%s' "${bl_l#"cheapshot: $rpath: vision: "}"; return 0 ;;
    esac
  done < "$errf"
  return 0
}

# The format named in the timeout question. A run that timed out returns no result, so there is
# no result shape to read (CS-03): the name comes from the extension, else "file".
format_name() {
  case "$ext" in
    pdf) echo PDF ;; png) echo PNG ;; jpg|jpeg) echo JPEG ;; heic) echo HEIC ;; heif) echo HEIF ;;
    gif) echo GIF ;; tif|tiff) echo TIFF ;; webp) echo WebP ;; bmp) echo BMP ;; *) echo file ;;
  esac
}

# CHE-144 (Ryan: "C. Fail closed only"): cheapshot could not finish in time. $1 is "hook" (the
# hook's budget ran out and it stopped the binary) or "binary" (the binary's own Vision deadline
# or budget). Outside strict mode the user is asked, yes/no, whether to send the file raw, for the
# two cases that used to pass silently: the hook's budget (Claude Code passed the file when it
# killed the hook) and a PDF's own timeout (a failed PDF passed as pixels). An image's timeout,
# its own or the hook's, keeps the image deny in failed(): it never passed, and its pixels still
# need a terminal `cheapshot allow` (#68 review, the lead's option A). Since CHE-201 (PR #109
# review) the hook's case is included: with a 30 s watchdog only 3 s past the binary's 27 s, the
# watchdog can fire first on a cold start or on an older binary (100 s budget), and an image must
# fail closed then too. Only a PDF still gets the ask. Strict mode denies every case. Never a
# silent pass, and not recorded as a pass-through (like a deny).
# timeout_hint picks failed()'s timeout message (CHE-147). Only out_of_time sets it; a value left
# in the environment must not change which message a non-timeout failure gets.
timeout_hint=0
deny_setting_up() {
  deny "cheapturn is still getting ready on this Mac, so $path was not read yet. Tell the user to ask again in a minute; do not retry another way." \
       "cheapturn: still getting ready on this Mac. macOS loads its text reader once after an install or a macOS update, usually in about 30 seconds. $path was NOT sent. Ask again in a minute."
  exit 0
}
out_of_time() {
  if [ -z "$pdf_name" ] && [ "$strict" != 1 ]; then
    # CHE-147: a Vision timeout is not a broken install, so failed() gives it a timeout remedy
    # (retry, or `cheapshot allow`) instead of the reinstall advice. The rules-file check in
    # failed() still comes first.
    timeout_hint=1
    # CHE-400 (#141 review): an image-named link to a PDF is read as a PDF, so the remedy is a page
    # range, not a crop. It stays a deny: Read would send the link's target as an image.
    [ -n "$tgt_pdf" ] && timeout_hint=2
    if [ -n "$tgt_pdf" ]; then
      failed "Vision did not finish reading $path in time: it links to a PDF, and the PDF took too long to read."
    fi
    if [ "$1" = binary ]; then
      failed "Vision did not finish reading $path in time (cheapturn's own time limit): the image took too long to read."
    fi
    failed "Vision did not finish reading $path in time (the hook's $budget s limit): the image took too long to read."
  fi
  fmt=$(format_name)
  qpath=$(qp)
  if [ "$1" = binary ]; then
    why="cheapturn: could not read $path in time: Vision did not finish before cheapturn's own time limit."
  else
    why="cheapturn: could not read $path in time: the read passed the hook's $budget s budget, so the hook stopped it before Claude Code's 120 s hook timeout (which would send the file unredacted)."
  fi
  run="$cli $qpath"
  { [ "$ext" = pdf ] || [ -n "$tgt_pdf" ]; } && run="$run (for a big PDF, a page range at a time: $cli --pages 1-5 $qpath)"
  if [ "$strict" = 1 ]; then
    setting_up && deny_setting_up
    deny "cheapturn could not read $path in time, and strict mode keeps the pixels out. Tell the user; do not retry another way." \
         "$why Strict mode denied the Read. For the redacted text, run $cli directly in a terminal: $run"
  else
    ask "cheapturn can't read this $fmt in time. Send it anyway?" \
        "$why Yes sends the $fmt to the agent as it is, with no redaction; no keeps it out. For the redacted text, run $cli directly in a terminal: $run"
  fi
  exit 0
}

# Record a pass-through in the ledger. Best effort: an older binary rejects the flag (exit 2),
# and a missing binary cannot record anything. Bounded like every binary run (CHE-144).
# CHE-436: the line carries the session id ($raw_sid, the same verbatim id and the same rules as
# the read's --session in cs_read), so a pass-through can be tied to its conversation. A binary
# from before `--note-passthrough ... --session` (#283) refuses the extra pair with exit 2 ("takes
# one of: ..." on the oldest, "unknown option --session" on any without the tag); a usage error
# writes nothing, so the note is sent once more with the reason alone. --via is left off: a
# pass-through line is kept out of every savings figure, so a via tag would change nothing.
note() {
  command -v cheapshot >/dev/null 2>&1 || return 0
  bounded cheapshot --note-passthrough "$1" ${raw_sid:+--session} ${raw_sid:+"$raw_sid"} >/dev/null 2>&1
  [ "$?" = 2 ] && [ -n "$raw_sid" ] && bounded cheapshot --note-passthrough "$1" >/dev/null 2>&1
  return 0
}

# CHE-915: "<home>/read-copies" (read_copies, below) is also where the hook makes its own run
# folder. priv_dir sets $readdir and is true when that folder is private: a plain folder (not a
# link) this user owns with mode exactly 700, made with mkdir -m 700 under umask 077 when it is
# missing (never -p: the home is made once, before errf, below), never repaired. Quiet: read_copies says why
# when it is refused. CHE-920: a $readdir inside $TMPDIR is refused too, since anything there is
# only as private as $TMPDIR, which a same-uid agent can write.
readdir=""
# CHE-920 (PR review): in_tmp is true when $readdir is inside $TMPDIR or /tmp. The name is compared
# as written first, then resolved: macOS /var and /tmp are links into /private, and a home can be
# reached through any linked folder. real_dir resolves $1's nearest existing folder with cd -P and
# pwd -P and puts the missing rest back; a temp folder that cannot be resolved is skipped, so a
# failed resolve falls back to the name check alone, which already refused a match.
real_dir() {
  rd_p=$1 rd_t=""
  while [ -n "$rd_p" ] && [ ! -d "$rd_p" ]; do rd_t="/${rd_p##*/}$rd_t"; rd_p=${rd_p%/*}; done
  rd_r=$(cd -P -- "${rd_p:-/}" 2>/dev/null && pwd -P) || return 1
  printf '%s%s' "${rd_r%/}" "$rd_t"
}
in_tmp() {
  [ -n "${tmp%/}" ] && case "$readdir" in "${tmp%/}"/*) return 0 ;; esac
  it_h=$(real_dir "$readdir") || return 1
  for it_d in "$tmp" /tmp /private/tmp; do
    it_r=$(cd -P -- "$it_d" 2>/dev/null && pwd -P) || continue
    [ -n "${it_r%/}" ] || continue
    case "$it_h" in "${it_r%/}"/*) return 0 ;; esac
  done
  return 1
}
priv_dir() {
  [ -n "$grants" ] || return 1
  readdir="${grants%/grants}/read-copies"
  in_tmp && return 1
  [ -e "$readdir" ] || [ -L "$readdir" ] || (umask 077; mkdir "$readdir") 2>/dev/null
  [ ! -L "$readdir" ] && [ -d "$readdir" ] \
    && [ -n "$(find "$readdir" -maxdepth 0 -type d -user "$(id -u)" -perm 700 2>/dev/null)" ]
}

# The binary's stderr, kept so a failure can be told apart: a broken rules file must never fail open.
# CHE-915: it was a mktemp file in $TMPDIR, which the hook shell opens itself (2>"$errf", cat, tr,
# grep, the read loops) outside bounded: a same-uid agent that swapped it for a FIFO blocked the
# hook until Claude Code's 120 s timeout, which runs the Read raw. It now lives in a fresh run
# folder in the private read-copies folder, named like a copy folder so the sweep above removes one
# a killed hook left. When that folder cannot be used, there is no file: errf is /dev/null and
# stderr is caught without one (cs_read), the same fail-closed path as a failed mktemp.
# The home itself is made when missing (under umask 077, as begin_image makes "recent"), so a
# first Read on a new install still catches the binary's error; read-copies keeps its own mkdir
# without -p. The redirection runs in a subshell: a failed one on the special builtin ':' would
# make dash exit before the fallback.
run_d=""
errf=/dev/null
[ -n "$grants" ] && [ ! -e "${grants%/grants}" ] && (umask 077; mkdir -p "${grants%/grants}") 2>/dev/null
if priv_dir && run_d=$(mktemp -d "$readdir/cheapshot-read.XXXXXX"); then
  errf="$run_d/err"
  ( : > "$errf" ) 2>/dev/null || errf=/dev/null
fi
# Where the no-file messages in failed() say the temp file could not be made.
errf_where="${readdir:-the cheapturn folder} (a plain folder you own with mode 700, outside \$TMPDIR and /tmp)"
# The allow-file lock (CHE-799, below) is released on every exit too, but only by the hook that
# took it: locked flips to 1 once the mkdir and the owner claim both succeed, and back to 0 on the
# normal release.
# keep is the hook's rewrite of the allow file (CHE-798, below), removed on every exit too; once the
# mv has put it in place it is cleared, so the trap never removes the live allow file.
locked=0
allow_lock=/dev/null
keep=""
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
trap '[ -n "$run_d" ] && rm -rf "${run_d:?}"; [ -n "$keep" ] && { give_back; rm -f "$keep"; }; [ "$locked" = 1 ] && { rm -f "$allow_lock/owner"; rmdir "$allow_lock"; } 2>/dev/null; :' EXIT
# dash runs no EXIT trap when a signal kills it, so a cancelled Read would leave the lock for 3
# minutes (PR #303 review): a signal exits through the EXIT trap instead, with the usual 128+n.
trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM
# Set to 1 only after a run that exited 0 (below). Reset here so a value left in the environment
# cannot turn a failed read with pages and no temp file into a pass (CHE-822).
ed_none=0

# CHE-240: " Its error: <line>." for the user message of a failed image read, so a fast failure (an
# exit 1 in 0.3 s) is not silent through the hook: the binary's stderr was caught in $errf but never
# quoted. The line is the first non-blank one that is not a `cheapshot: warning:` line (a broken
# rules file warns before the read's own error), the ignored-key notice that follows such a warning
# (`cheapshot: custom rules may be missing: `, CHE-486) or the --stats line, with control characters
# dropped, and it is shown only after the binary's own --text redaction (every built-in rule, no
# ledger line; only a binary that says exactly "unknown option --all-rules", one older than 0.6.5,
# runs it again without the flag, as cs_read does). The whole line goes to the redaction run and the
# 300-character cap comes after it, so a secret that crosses the cap is still matched whole. A line
# longer than 4096 characters is withheld with a fixed note and never redacted in part: a cut there
# can split a key, and when redaction shrinks what comes before it (a long blob becomes one
# placeholder) the cut piece would land inside the 300 shown. When the redaction run fails, the line
# is withheld and a fixed note says so. With redaction switched off, the user sees the line as it is.
# Prints nothing with no stderr file or no line, or when the binary exited 0 (ed_none=1: its stderr
# holds no error then). The model is never told any of it.
err_detail() {
  [ "$errf" = /dev/null ] && return 0
  [ "${ed_none:-0}" = 1 ] && return 0
  ed_l=$(tr -d '\000-\010\013-\037\177' < "$errf" 2>/dev/null | /usr/bin/grep -v -e '^[[:space:]]*$' -e '^try: cheapshot --help$' -e '^cheapshot: warning: ' -e '^cheapshot: custom rules may be missing: ' -e '^cheapshot: redaction is OFF ' -e '^cheapshot: [0-9][0-9]* [a-z()]*  [0-9][0-9]* image tokens -> ' | head -n 1 | cut -c 1-4097)
  [ -n "$ed_l" ] || return 0
  # Over 4096 characters: cut's own count, so the test means the same thing in every locale.
  if [ "$(printf '%s\n' "$ed_l" | cut -c 1-4096)" != "$ed_l" ]; then
    printf ' Its error line is too long to redact here, so it is not shown.'
    return 0
  fi
  ed_r=""
  # CHE-331: the unredacted line and the run's stderr go in a private cheapshot-read.* folder, so
  # the sweep of old folders above removes them if the hook is killed before the rm below.
  # CHE-915: inside the run folder in read-copies, not $TMPDIR, where the hook shell's own opens of
  # the line and the error file (> and 2>) could be made to block on a swapped-in FIFO. errf is a
  # file here, so run_d is set.
  if ed_d=$(mktemp -d "$run_d/line.XXXXXX"); then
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

# A failure: deny for an image in every mode (NOV-160), and in strict mode for a PDF too;
# otherwise ask before sending the PDF. A rules file error denies in every mode,
# since the pixels would also skip the built-in redaction: failed() finds it in the temp file, and
# cs_read's exit 123 (rules_seen) says so when there is none. With no temp file the rest of the
# binary's stderr is unseen, so a failed PDF read with CHEAPSHOT_RULES set is denied too (CHE-134). A pages range
# past the PDF's end is denied in every mode, and so is any failed read with pages when its error
# is unseen (CHE-822). The range line's form is pinned by
# Tests/CheapshotCLITests/PagesPastEndStderrTests.swift: change the sed below and that test together.
# A pages read whose error is PDFSource's "<path> has no pages" is denied in every mode too
# (CHE-835). It is a guard only: current macOS refuses a zero-page PDF at open ("cannot open PDF",
# Tests/CheapshotCoreTests/PDFPageRangeEdgeTests.swift), which prompts in default mode.
# The lines the binary prints when it cannot load its rules, from the file CHEAPSHOT_RULES names
# or the default rules.json next to the ledger. The same pattern as the `if` in failed(), which
# Tests/CheapshotPortableTests/RuleFileErrorTextTests.swift pins: change all three together.
rules_re='^cheapshot: (cannot read rules file|rules file|rule |duplicate rule|CHEAPSHOT_RULES)'
rules_seen=0
failed() {
  if /usr/bin/grep -Eq '^cheapshot: (cannot read rules file|rules file|rule |duplicate rule|CHEAPSHOT_RULES)' "$errf" 2>/dev/null || [ "$rules_seen" = 1 ]; then
    # The line that says why, never a warning printed before it. With no temp file there is none.
    f_rl=$(/usr/bin/grep -E -m1 "$rules_re" "$errf" 2>/dev/null | cut -c12-200)
    deny "cheapturn could not load its redaction rules, so $path was not read. Tell the user; do not retry another way." \
         "cheapturn: a rules file is broken${f_rl:+ ($f_rl)}. Denied the Read of $path. Run $cli --list-rules in a terminal to see the error. An error that names a file is about that file; one that names none is about the file CHEAPSHOT_RULES names. Fix the file, or unset CHEAPSHOT_RULES if the file is that one."
  elif [ -n "$pdf_name" ] && [ -n "${pages:-}" ] \
       && /usr/bin/grep -q '^cheapshot: .* has no pages$' "$errf" 2>/dev/null; then
    # CHE-835: PDFSource.openChecked checks the page count before the range, so a platform
    # that opens a zero-page PDF gives this line, not the range one below.
    # The message is written at Sources/CheapshotCore/PDF/PDFSource.swift ("has no pages").
    deny "$path has no pages. There is no page range to read." \
         "cheapturn: denied a Read of $path with pages $pages because the PDF has no pages."
  elif [ -n "$pdf_name" ] && [ -n "${pages:-}" ] \
       && pg_n=$(sed -n 's/^cheapshot: --pages [0-9]*-[0-9]* is outside 1-\([0-9][0-9]*\).*/\1/p' "$errf" 2>/dev/null | head -n 1) \
       && [ -n "$pg_n" ]; then
    # CHE-822: the range is past the PDF's end (PDFSource.openChecked). Passing the Read here
    # would hand the model raw pages for asking past the end, so it is denied in every mode. The
    # model gets the page count (digits only, from the binary's own check) to ask again; pages
    # was checked to be N or N-M above, so it is digits and one dash.
    # Only the prefix up to the count is matched, so a change to the message's tail (" for <name>")
    # cannot quietly turn this back into a fail-open.
    deny "pages $pages is past the end of $path, which has $pg_n page(s): 1-$pg_n. Read it again with a page range inside 1-$pg_n." \
         "cheapturn: denied a Read of $path with pages $pages: the PDF has $pg_n page(s)."
  elif [ -z "$pdf_name" ] && [ ! -e "$rpath" ] && [ ! -L "$rpath" ] \
       && /usr/bin/grep -q '^cheapshot: no such file ' "$errf" 2>/dev/null; then
    # The binary said there is no such file, and there is none where the binary and the Read
    # look ($rpath: the name against .cwd). That is not a broken install, so the deny says what is
    # wrong and names no reinstall. It is a deny in every mode, not a pass: the hook lets a Read
    # go ahead only for a file it has looked at, and there is none here.
    deny "$path does not exist, so there is nothing to read. Check the name." \
         "cheapturn: $path does not exist; denied the Read."
  elif [ -z "$pdf_name" ] && [ -n "${sep:-}" ] && /usr/bin/grep -q 'unknown option --' "$errf" 2>/dev/null; then
    # A dash path on a binary older than 0.6.0, which does not know "--": a reinstall of the
    # same version will not help, an update will (PR #21 review).
    qpath=$(qp)
    deny "cheapturn could not read $path, so the pixels were kept out. Tell the user; do not retry another way." \
         "cheapturn: this cheapturn binary is too old for a path that starts with \"-\" (it does not know \"--\"). Denied the Read of $path. Update it (brew update && brew upgrade all-caps-dev/tap/cheapturn), or look at the image and, to show the agent the pixels, run in a terminal: $cli allow $qpath"
  elif [ -z "$pdf_name" ] && [ "${timeout_hint:-0}" = 2 ]; then
    # CHE-400: the tgt_pdf timeout (set in out_of_time). The binary reads the target as a PDF, so a
    # page range is what reads faster; there is no image to crop. The model is told neither.
    qpath=$(qp)
    deny "cheapturn could not read $path, so the pixels were kept out. Tell the user; do not retry another way." \
         "cheapturn: $1 Denied the Read of $path. For the redacted text, run $cli directly in a terminal, a page range at a time: $cli --all-rules --pages 1-5 $qpath"
  elif [ -z "$pdf_name" ] && [ "${timeout_hint:-0}" = 1 ]; then
    # CHE-147: the binary's own Vision timeout on an image (set in out_of_time). Nothing about
    # the install is broken: a retry may work, and the pixels still need a person's
    # `cheapshot allow`. So no reinstall advice here. The model is told neither.
    # CHE-201: the read budget is 25 s, so a cold Vision start can run out of it; a retry then
    # finds Vision warm, and a smaller crop reads faster.
    qpath=$(qp)
    setting_up && deny_setting_up
    deny "cheapturn could not read $path, so the pixels were kept out. Tell the user; do not retry another way." \
         "cheapturn: $1 Denied the Read of $path. Run it again to retry, or crop it to the part you need and read that (a retry often works: the first read after a pause is the slowest). Or look at the image and, to show the agent the pixels, run in a terminal: $cli allow $qpath"
  elif [ -z "$pdf_name" ] && band_msg=$(band_limit_line) && [ -n "$band_msg" ]; then
    # CHE-221: the image is taller than the bands cover (OCR.swift, Bands.maxBands). Nothing about
    # the install is broken and a retry or reinstall reads it no better, so name the size limit:
    # crop or split it, or allow it once. The model is told neither.
    qpath=$(qp)
    deny "cheapturn could not read $path, so the pixels were kept out. Tell the user; do not retry another way." \
         "cheapturn: $path is too tall to read: $band_msg. Denied the Read of $path. Crop or split it into shorter images and read those, or look at the image and, to show the agent the pixels, run in a terminal: $cli allow $qpath"
  elif [ -z "$pdf_name" ] && [ -z "$older_type" ] && [ -z "${tgt_pdf:-}" ] \
       && [ -f "$rpath" ] && [ "$rpath" = "${rpath%%"$nl"*}" ] \
       && /usr/bin/grep -qxF "cheapshot: cannot read $rpath" "$errf" 2>/dev/null; then
    # CHE-464: a name gated since CHE-464 (.raw, .hdr, .pic, .dcm ...) is often not an image at
    # all, and a file under it that will not decode cannot be allowed either (`cheapshot allow`
    # needs a decodable image). A reinstall does not help, so name the redacted text route,
    # which reads it with the rules applied. Still a deny: the pixels, if any, stay out. The route
    # goes to the user only (Neon, third round): a Bash run would sidestep a Read deny rule.
    qpath=$(jq -rn --arg p "$cpath" '$p | @sh')
    deny "cheapturn could not read $path as an image, so it was kept out. Tell the user; do not retry another way." \
         "cheapturn: $path will not decode as an image. Denied the Read of $path. If it is not an image, its text can be read with redaction: $cli --text $qpath. If it is an image, convert it to PNG and read that copy."
  elif [ -z "$pdf_name" ]; then
    # The user can fix the install, or look at the image and allow it once. `cheapshot allow`
    # needs the binary to start, which a crash during OCR does not rule out.
    qpath=$(qp)
    deny "cheapturn could not read $path, so the pixels were kept out. Tell the user; do not retry another way." \
         "cheapturn: $1$(err_detail) Denied the Read of $path. Fix the install (brew reinstall all-caps-dev/tap/cheapturn; run $cli $qpath in a terminal to see the error), or look at the image and, to show the agent the pixels, run in a terminal: $cli allow $qpath"
  elif [ "$strict" = 1 ]; then
    deny "cheapturn could not read $path, and strict mode keeps the pixels out. Tell the user; do not retry another way." \
         "cheapturn: $1 Strict mode denied the Read of $path."
  elif [ "$errf" = /dev/null ] && [ -n "${CHEAPSHOT_RULES:-}" ]; then
    # CHE-134: no temp file, so none of the checks above saw the binary's stderr. cs_read saw
    # it and reports a rules line it knows (exit 123, denied above). This is the backstop for
    # a rules error it does not know, from the file CHEAPSHOT_RULES names: it cannot be ruled
    # out here, so this must not fail open: the pixels would skip the built-in redaction too.
    qpath=$(qp)
    deny "cheapturn could not check its redaction rules, so $path was not read. Tell the user; do not retry another way." \
         "cheapturn: $1 The hook could not make a temp file in $errf_where to catch the binary's error, and CHEAPSHOT_RULES is set, so a broken rules file cannot be ruled out. Denied the Read of $path. Fix that folder, or fix the rules file or unset CHEAPSHOT_RULES; run $cli $qpath in a terminal to see the error."
  elif [ "$errf" = /dev/null ] && [ -n "${pages:-}" ] && [ "${ed_none:-0}" != 1 ]; then
    # CHE-822: no temp file, so the out-of-range check above could not see the binary's error. A
    # failed run with pages may be a range past the PDF's end, so it must not fail open either. Not
    # for unreadable output from a run that exited 0 (ed_none): a range past the end never gets one.
    deny "cheapturn could not read pages $pages of $path. Tell the user; do not retry another way." \
         "cheapturn: $1 The hook could not make a temp file in $errf_where to catch the binary's error, so a pages range past the end of the PDF cannot be ruled out. Denied the Read of $path. Fix that folder, or run $cli --pages $pages $(qp) in a terminal to see the error."
  else
    range_hint=
    [ -n "$pages" ] || range_hint=' For redacted text instead, answer no and ask the agent to Read a page range (for example pages: "1-5").'
    ask "cheapturn could not read this PDF.$range_hint Send it to the model as-is with embedded images unredacted?" \
        "cheapturn: $1 If you allow this Read, the model will receive $path as-is with embedded images unredacted."
  fi
  exit 0
}

if [ "${CHEAPSHOT_PASSTHROUGH:-0}" = "1" ]; then
  # The ledger records a pass-through of an image or a PDF. A notebook is neither, and most hold
  # no image at all, so its Read is not a ledger line.
  [ -n "$nb" ] || note passthrough_env
  exit 0
fi

# A notebook (.ipynb). Read shows an image output saved in a notebook as pixels, which no OCR has
# read, so the notebook is parsed here first. Every object key that starts with "image/" counts,
# wherever it sits (a cell output's data, a markdown cell's attachment), whatever its case, and
# so does a "png" or "jpeg" key (an image output in the older nbformat 3): more than Read shows,
# never less. None: the Read goes ahead with no decision from the hook, as
# before, so Claude Code's own permission rules run on the path as given. Any: the Read is
# denied, and the user is told how to let the agent read the notebook (clear its outputs and
# take out pasted images; the count is of image entries of any kind, so the message says so). The
# Read is never pointed at a copy: an "allow" for a rewritten path would make the permission
# rules check the copy and not the notebook (the CHE-464 decision for photos, below). A notebook
# that is not there, is not a regular file (or whose path is not absolute, so it could be taken
# for an option), holds a NUL byte (jq 1.7 stops reading at one), is
# not one JSON document to jq, or takes longer than the budget is denied too: nothing unchecked
# is opened. The binary is not used, so this works without it, in every mode.
# Known limit: the notebook is checked and then read in place, so one rewritten between the check
# and the Read (an editor's autosave, say) is not checked again.
if [ -n "$nb" ]; then
  nb_q=$(jq -rn --arg p "$rpath" '$p | @sh' 2>/dev/null) || nb_q=
  [ -n "$nb_q" ] || nb_q="<the notebook>"
  nb_fix="To let the agent read it, clear its saved outputs and take out any image pasted into a markdown cell, or set CHEAPSHOT_PASSTHROUGH=1 for the session to send images and notebooks as they are. In a terminal, jupyter nbconvert --clear-output --inplace $nb_q clears the outputs: it deletes them from the file, so work on a copy to keep them."
  if [ ! -f "$rpath" ] || [ "${rpath#/}" = "$rpath" ]; then
    if [ ! -e "$rpath" ] && [ ! -L "$rpath" ]; then
      deny "$path does not exist, so there is nothing to read. Check the name." \
           "cheapturn: $path does not exist; denied the Read."
    else
      deny "$path is not a regular file, so cheapturn could not check it for image outputs and it was not read. Tell the user." \
           "cheapturn: $path is not a regular file, so it could not be checked for image outputs; denied the Read."
    fi
    exit 0
  fi
  bounded /bin/sh -c 'LC_ALL=C /usr/bin/tr -d "\000" < "$1" | /usr/bin/cmp -s - "$1"' sh "$rpath" 2>/dev/null; nb_rc=$?
  nb_n=
  if [ "$nb_rc" = 0 ]; then
    nb_count='[.. | objects | keys_unsorted[] | ascii_downcase | select(startswith("image/") or . == "png" or . == "jpeg")] | length'
    nb_n=$(bounded jq -r "$nb_count" "$rpath" 2>/dev/null); nb_rc=$?
    [ "$nb_rc" = 0 ] || nb_n=
  fi
  case "$nb_n" in
    0) exit 0 ;;
    ''|*[!0-9]*)
      if [ "$nb_rc" = 124 ]; then
        deny "cheapturn could not check $path for image outputs in time, so it was not read. Tell the user." \
             "cheapturn: checking the notebook $path for image outputs took too long; denied the Read. Run it again to retry. $nb_fix"
      else
        deny "cheapturn could not check $path for image outputs (it could not be read as one JSON document), so it was not read. Tell the user." \
             "cheapturn: the notebook $path could not be read as one JSON document, so it could not be checked for image outputs; denied the Read. Check that the file can be read, or open it in a notebook editor and save it again, or set CHEAPSHOT_PASSTHROUGH=1 for the session to send images and notebooks as they are."
      fi
      exit 0 ;;
  esac
  deny "$path holds images (saved outputs, or images pasted into cells), which cheapturn keeps out, so it was not read. Tell the user." \
       "cheapturn: the notebook $path holds $nb_n image(s), in saved outputs or pasted into cells, which Read can show as pixels; denied the Read. $nb_fix"
  exit 0
fi

# The binary is called with $rpath, the path Read will open (resolved against .cwd), so OCR reads
# the same file the Read does (PR #21 second review). $rpath is absolute and cannot parse as a
# flag; "--" stays before a dash path as a backstop, which ends option parsing (cheapshot 0.6.0,
# #290), so it is read and redacted like any other (NOV-160: it used to pass as pixels). Only a
# dash path gets "--": an older binary rejects "--" as an unknown option, which is a failed run
# (denied for an image), while every normal path keeps working on older binaries.
sep=""
case "$path" in -*) sep="--" ;; esac
# The commands printed for a person (allow, mask, a plain run) take no "--" form for allow, so a
# dash path (always relative) is spelled absolute there, from the session's working directory
# (.cwd), which Read resolves it against. `cheapshot allow` stores that same absolute path, and
# the allowlist below matches a relative path by it too.
cpath="$path"
case "$path" in -*) cpath="$rpath" ;; esac

if ! command -v cheapshot >/dev/null 2>&1; then
  # An image and a PDF are denied in every mode. `cheapshot allow` cannot help here (it needs the
  # binary, and the allowlist is only read once the binary is found), so $gone_fix offers the
  # install, the plugin's off switch and the session-wide CHEAPSHOT_PASSTHROUGH=1 instead.
  deny "$gone_reason" "cheapturn: the cheapturn program was not found, so $path was NOT sent. $gone_fix"
  exit 0
fi

# One-shot allowlist written by `cheapshot allow <path>` and `cheapshot mask`, one entry per line:
#   "<expiry epoch>\t<path>"                    allow from an older binary: never honoured
#   "<expiry>\t<path>\t<sha256>"                 mask: <path> is the masked copy, <sha256> its hash
#   "<expiry>\t<path>\t<sha256>\t<copy>"         allow: <copy> is a stripped copy of an image (NOV-117:
#                                               pixels only, no GPS, camera or date metadata) or an
#                                               exact copy of a PDF, and <sha256> is the copy's hash
# Expired lines are dropped; the first live match for this path is consumed. `cheapshot allow`
# standardises paths, which strips a leading /private, while Read may pass /private/tmp/...,
# so an entry also matches the path with that prefix removed. An entry also matches the resolved
# path ($rpath, the relative path joined to .cwd) as is (CHE-725): a relative Read whose base starts
# with /private (a /private path `allow` keeps, or an entry written by hand) matched only that path
# with /private removed, so its entry never matched and the Read was denied. A Read of the copy
# itself matches its entry too (a HEIC the hook does not intercept: the person can hand the agent
# the copy path).
#
# An allowed file is never read in place. The hook copies the source to a
# fresh private folder (in "<home>/read-copies" since CHE-847, read_copies below), hashes that copy, and on a match rewrites the Read to it with
# `updatedInput` (Claude Code PreToolUse: it replaces the whole tool_input, so every other field
# is kept). The hashed bytes are then the bytes read, which closes the gap between check and Read
# that NOV-95's Known limits named, and an allow shows the copy made when the user approved it, never what is at the path now.
# jq filter for the person-facing terminal hint (CHANGELOG 0.6.1 Security): reads
# {"version": ...} and prints 1 when it is a plain X.Y.Z of at least 0.6.1, else 0. The rules
# are explained where mask_ok is set, below.
mask_ok_jq='
  (.version | if type == "string" then . else "" end) as $v
  | ([$v | capture("\\A(?<a>[0-9]+)\\.(?<b>[0-9]+)\\.(?<c>[0-9]+)(?<pre>-[0-9A-Za-z.-]+)?(\\+[0-9A-Za-z.-]+)?\\z")] | first) as $m
  | if $m == null then "0"
    else ([$m.a, $m.b, $m.c] | map(tonumber)) as $n
    | if $m.pre == null then (if $n >= [0, 6, 1] then "1" else "0" end)
      else (if $n > [0, 6, 1] then "1" else "0" end) end
    end'
# Lexically standardize $rpath identically to Swift PixelsPaths.standardize: split on /,
# drop empty and ".", pop on "..", prepend "/".
std_rpath=$(jq -rn --arg p "$rpath" '
  $p | split("/") | reduce .[] as $s ([];
    if $s == "" or $s == "." then .
    elif $s == ".." then (if length > 0 then .[:-1] else . end)
    else . + [$s] end
  ) | "/" + join("/")' 2>/dev/null) || std_rpath=""
# Only default masked copies and terminal --out copies are redemption
# candidates. Redeeming an original would spend the copy's ticket too.
# The match is on any cheapshot-masked folder, not only the default one (<home>/cheapshot-masked
# since CHE-916, $TMPDIR/cheapshot-masked before): older copies and a terminal's own folder
# differ from it, so a narrower test would let a refused real copy take the
# blank-photo pass-through. The cost, kept on purpose: a text-free image the user keeps in a
# folder named cheapshot-masked is denied, not passed as pixels (test-hook.sh pins both).
masked_path=0
# Set once the locked pass below has read the whole allow file (whether or not its rewrite then
# succeeded), so the strictness-only scan after it knows the file was already checked.
allow_read=0
case "$std_rpath" in */cheapshot-masked/*) masked_path=1 ;; esac
mask_note=""
# CHE-847: the fresh copy a Read is pointed at (an allow's stripped copy, a #pixels masked copy) is
# made in "<home>/read-copies", not $TMPDIR. A same-uid agent can write $TMPDIR, so a copy there
# could be swapped after the hook hashed it and before Claude Code's Read opened it; a sandboxed
# agent cannot write the cheapshot home (the CHE-798 premise). The hook makes the folder itself,
# with mkdir -m 700 (never -p: since CHE-915 the hook makes the home itself before errf, else it
# exists once the binary has written a grant or a ticket; made under umask 077, so a second hook
# never sees it before its mode is set), and then trusts it only as a plain folder (not a link) it owns with mode exactly 700, the
# grants folder's checks; it never repairs one. If the folder fails, nothing is
# copied: the allow entry is kept for a later Read, no ticket is redeemed, and the Read gets the
# normal redacted handling, with a note for the user. Checked once per run, and only when a copy
# is about to be made. read_copies sets $readdir (through priv_dir, above, which holds the checks).
# The note is kept in rc_note too, so a later failed rewrite (which clears mask_note) keeps it.
readdir_ok=""
rc_note=""
read_copies() {
  [ -n "$readdir_ok" ] && { [ "$readdir_ok" = 1 ]; return; }
  readdir_ok=0
  if [ -z "$grants" ]; then
    echo "cheapturn: no cheapturn folder (HOME and CHEAPSHOT_HOME are unset or not absolute paths), so no allow entry or masked copy was used for $path." >&2
    rc_note="(cheapturn has no cheapturn folder to make the copy a Read is shown in: HOME and CHEAPSHOT_HOME are unset or not absolute paths. Set CHEAPSHOT_HOME to an absolute path, then try again.)"
    mask_note=$rc_note; return 1
  fi
  priv_dir && { readdir_ok=1; return 0; }
  # The fix depends on what is there, as for the grants folder (grants_fix).
  if in_tmp; then
    # CHE-920: priv_dir refuses a read-copies inside $TMPDIR or /tmp before it looks at what is there.
    rc_fix="it is inside \$TMPDIR ($tmp) or /tmp, which other programs you run can write: set CHEAPSHOT_HOME to a folder outside them"
  elif [ ! -e "$readdir" ] && [ ! -L "$readdir" ]; then
    rc_fix="it could not be made: the cheapturn folder ${grants%/grants} must exist and be yours to write (running $cli allow or mask once in a terminal makes it)"
  elif [ -L "$readdir" ] || [ ! -d "$readdir" ] || [ ! -O "$readdir" ]; then
    rc_fix="it is a symlink, not a folder, or another user's: remove it"
  else
    rc_fix="its mode is not 700: run chmod 700 on it"
  fi
  echo "cheapturn: $readdir is not a private folder ($rc_fix), so no allow entry or masked copy was used for $path." >&2
  rc_note="(cheapturn makes the copy a Read is shown in $readdir, which must be a plain folder you own with mode 700, and $rc_fix; then try again. No allow entry or masked copy was used.)"
  mask_note=$rc_note
  return 1
}
# CHE-798: the allow file lives in the cheapshot home's grants folder, resolved by the binary's rule
# (Ledger.resolveURL, AllowGrants.defaultFolder): $CHEAPSHOT_HOME when set and not empty, else
# "$HOME/Library/Application Support/cheapshot". Not exactly as the binary resolves it: the binary
# takes the home folder from NSHomeDirectory(), which follows CFFIXED_USER_HOME and the passwd
# entry, not $HOME. When those differ the two look in different folders and the Read fails closed
# (no entry is found; the Read gets the normal redacted handling). A CHEAPSHOT_HOME that is not an
# absolute path means no grants at all: it would be resolved against this hook's working folder,
# and the binary refuses to write one. Never $TMPDIR, which a sandboxed agent shell can write: an
# entry in the old $TMPDIR/cheapshot-allow is never honoured, whether forged or written by a binary
# older than CHE-798, and that file is never opened. The folder is trusted only when it is a plain
# directory (not a symlink), owned by this user and mode exactly 700, the checks the binary makes
# before it writes (PrivateFolder.ensure). Anything else and no entry is read: the Read gets the
# normal redacted handling. The hook never creates or repairs the folder.
allow="$grants/allow"
grants_ok=0
if [ -n "$grants" ] && { [ -e "$grants" ] || [ -L "$grants" ]; }; then
  # find -P (the default) reads a symlink itself, not its target; -perm 700 with no prefix is an
  # exact match, so a looser or stricter mode is refused too.
  if [ ! -L "$grants" ] && [ -d "$grants" ] \
     && [ -n "$(find "$grants" -maxdepth 0 -type d -user "$(id -u)" -perm 700 2>/dev/null)" ]; then
    grants_ok=1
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
# CHE-799: every reader-rewriter and writer of the allow file takes one lock, the directory
# "$allow.lock" (mkdir is atomic): this hook, the Codex view_image hook (PR #278, not on main yet), and `cheapshot allow` and
# `cheapshot mask` (Runner.writeAllowEntry). Without it, an entry appended during a rewrite was lost,
# and a mask entry another hook had just spent came back when this hook's mv landed last (its copy
# is still on disk, so it passed the hash check twice). A lock left by a killed holder is cleared
# after 3 minutes, longer than any holder runs (a hook's whole budget is 30 s; Codex's version
# check is bounded at 90 s). Clearing one is itself guarded by "$allow.lock.break": only its holder
# removes a stale lock, after checking the age again, so two processes that both saw the same stale
# lock cannot remove each other's fresh one and both hold it (Runner.acquireAllowLock does the same).
# A break lock is held for one find; one left by a crash in that instant is cleared after 3 minutes.
# Known limit (PR #303 review): clearing a stale break lock is itself a find then rmdir, so two
# processes that both find one can both take it. That needs a crash inside that instant first, then
# two clearers at once; renaming it away first would not help, as a rename is also by path.
# A hook that cannot take the lock in 5 s skips the allow file, so the Read gets the normal redacted
# handling: busy fails closed, and the entry stays for a retry.
# A lock (and a break lock) is held only once its taker has also created "owner" inside it with
# noclobber, which the shell itself opens with O_EXCL (take_dir below). mkdir alone is not enough:
# uutils mkdir 0.8.0, the default on Ubuntu 26.04 LTS, can exit 0 when a racing process made the
# directory first (uutils issue 13970, fixed in 0.11.0), so two hooks could both think they held it
# (PR #319 CI). Only one taker can create the owner file. A holder removes it before its rmdir, and
# a stale lock is cleared with it. `cheapshot allow` and `mask` follow the same rule
# (Runner.takeLockDir), so a lock looks the same whoever holds it.
# CHE-876: a stale lock (or break lock) is cleared by clear_stale_dir, which removes the owner file
# only when that file is itself over 3 minutes old, then the directory with rmdir. The directory's
# age alone is not enough: a lock left without an owner file (a crash between the mkdir and the
# claim) can be claimed by a hook whose uutils mkdir says yes to the existing directory, between
# the age check and the removal, and an unconditional rm -f of the owner then deleted that live
# claim. Now a fresh owner file is left alone, and rmdir fails on a directory that holds one, so a
# claim made at any point before the rmdir survives; the lock then stays busy until its holder
# releases it. A stale owner file cannot be replaced while it exists (the claim is O_EXCL), and a
# claim made after this clearer removed it makes the rmdir fail. Runner.clearStaleLockDir does the
# same. The age check and the removal are still by path, so the PR #303 known limit above stands:
# two clearers that both take a stale break lock (one left by a breaker killed mid-break) can still
# interleave so that one removes an owner file the other has just made.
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
drop_dir() { rm -f "$1/owner"; rmdir "$1" 2>/dev/null; }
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
  small_file "$1" 2048 || return 1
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
  CS_P="$path" CS_R="$rpath"; export CS_P CS_R
  bounded awk -F '\t' -v now="$(date +%s)" '
    function same(a, b) { return b != "" && (a == b || "/private" a == b || a == "/private" b) }
    function mine(a) { return same(a, ENVIRON["CS_P"]) || same(a, ENVIRON["CS_R"]) }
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
if [ "$grants_ok" = 1 ] && [ -f "$allow" ] && [ ! -L "$allow" ]; then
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
    if /usr/bin/grep -qF -e "$rpath" "$allow" 2>/dev/null || /usr/bin/grep -qF -e "${rpath#/private}" "$allow" 2>/dev/null; then
      mask_note="(The cheapturn allow file was busy with another cheapturn, so an allow entry for this file was not used. It is kept: Read the file again. A masked copy is still checked against its #pixels ticket, and without a valid one it is denied.)"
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
      mask_note="(An allow entry for this file was not used: there is a ._allow file in $grants, which means that disk keeps file attributes as separate files, so approvals cannot be checked there. Keep the cheapturn folder on a Mac-formatted disk, then run the command again in your terminal.)"
    else
      mask_note="(An allow entry for this file was not used, because it does not carry the seal this plugin checks. A cheapturn binary older than the plugin writes none: update it with brew update && brew upgrade all-caps-dev/tap/cheapturn, then run the command again in your terminal.)"
    fi
  fi
fi
if [ "$locked" = 1 ] && keep=$(mktemp "$grants/allow.XXXXXX"); then
  # macOS /tmp and /var are /private/tmp and /private/var: match an entry in either spelling,
  # whichever one the entry or the Read used (CHE-799; the Codex hook matches the same way).
  case "$rpath" in /private/*) alt="${rpath#/private}" ;; /*) alt="/private$rpath" ;; *) alt="$rpath" ;; esac
  now=$(date +%s)
  hit=0
  fresh=""
  spent_copies=""
  stale=0
  # Delete an allow copy whose entry is used up or expired. `cheapshot allow` writes every copy to
  # one private root beside the allow file, "$grants/allowed" (Runner.allowedCopyFolder), not under
  # $TMPDIR: the allow file is shared by every TMPDIR (CHE-798), so a hook running with another
  # TMPDIR must still find and delete the copy (PR #327 Astra review). Only a regular file, not a
  # symlink, directly in that root, and only while the root is a plain folder, not a symlink: an
  # entry naming anything else (a nested file, a "..", a path in $TMPDIR) deletes nothing.
  # The folders are compared by their physical path (cd then pwd -P), not as text: CHEAPSHOT_HOME
  # may hold a "//" or "/./" that the binary and this hook spell differently, and a text match
  # would then miss a real copy and leave it on disk (pre-push review of the Astra fix).
  copy_root=""
  if [ -d "$grants/allowed" ] && [ ! -L "$grants/allowed" ]; then
    copy_root=$(cd "$grants/allowed" 2>/dev/null && pwd -P) || copy_root=""
  fi
  drop_copy() {
    [ -n "$copy_root" ] || return 0
    case "$1" in /*/?*) ;; *) return 0 ;; esac
    dc_name=${1##*/}
    case "$dc_name" in .|..) return 0 ;; esac
    # The entry's folder, resolved; it must be the copy root itself, not a folder under it.
    dc_dir=$(cd "${1%/*}" 2>/dev/null && pwd -P) || return 0
    [ "$dc_dir" = "$copy_root" ] || return 0
    [ -f "$copy_root/$dc_name" ] && [ ! -L "$copy_root/$dc_name" ] && rm -f "$copy_root/$dc_name"
    return 0
  }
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
  # The entries to keep are gathered here and written in one go after the loop, so the write can
  # be checked once and read back (PR #319 Astra review).
  kept=""
  # The records come from $sealed, the bytes sealed_read checked; the file is not opened again.
  # Only a line that ends in a newline is a record. A last line without one is a write that was
  # cut short (a full disk, a killed writer): never honoured, and left out of the rewrite, as
  # `cheapshot allow` and `mask` leave it out of theirs (PR #319 Astra review).
  while next_record; do
    if ! [ "$exp" -ge "$now" ] 2>/dev/null; then
      [ -n "$copy" ] && drop_copy "$copy"
      continue
    fi
    if [ -n "$sum" ] && [ -z "$copy" ] && { [ "$p" = "$path" ] || [ "$p" = "$rpath" ] || [ "$p" = "$alt" ]; }; then
      # A legacy three-field line never authorizes a Read. It identifies a terminal --out copy
      # outside the default folder for a ticket check, so it is kept, not used up, until it
      # expires: a first Read whose redemption fails (no or bad session, CHEAPSHOT_NO_PIXELS, a
      # timeout) and every retry, before or after the ticket is spent, still reach redemption
      # and the strict deny, never the blank-photo pass-through (review of f60411ff). It does
      # not count as a hit, so an allow entry for the same path further down still works.
      masked_path=1
    # CHE-847: a hashed entry is used only when its fresh copy can be made in the private folder;
    # otherwise it is kept as it is (the line below) for a Read once the folder is fixed.
    elif [ "$hit" = 0 ] && { [ "$p" = "$path" ] || [ "$p" = "$rpath" ] || [ "$p" = "$alt" ] || { [ -n "$copy" ] && { [ "$copy" = "$path" ] || [ "$copy" = "$rpath" ] || [ "$copy" = "$alt" ]; }; }; } \
         && { [ -z "$sum" ] || read_copies; }; then
      # Either way the entry is used up: a tampered entry falls through to normal handling.
      if [ -n "$sum" ]; then
        src="$copy"
        # Only a regular file, not a symlink (PR #18 review). cp could still race a swap, but
        # the hash below is taken of the fresh copy, which is what the Read will see.
        # CHE-855: and at most copy_cap, with the copy and the hash under bounded, so a huge or
        # growing file cannot hold the hook (and the grants lock) past its budget; a refused or
        # timed-out copy is used up like a changed one.
        if claim && [ -f "$src" ] && [ ! -L "$src" ] && small_file "$src" "$copy_cap" &&
           rd=$(mktemp -d "$readdir/cheapshot-read.XXXXXX"); then
          f="$rd/$(basename "$src")"
          if bounded cp "$src" "$f" 2>/dev/null && chmod 600 "$f" &&
             f_sum=$(bounded shasum -a 256 "$f" 2>/dev/null) && [ "${f_sum%% *}" = "$sum" ]; then
            hit=1; fresh="$f"
          else
            rm -rf "${rd:?}"
          fi
        fi
        # The allow copy has done its job (or was tampered with): the fresh copy is what is read.
        # Deleted once the rewrite has removed its entry, so a failed rewrite does not leave an
        # entry whose copy is gone (CHE-799 review). Every used-up copy is kept, one per line
        # (the binary refuses control characters in paths), so a tampered entry before the one
        # honoured does not leave its copy behind (CHE-799 re-land review).
        [ -n "$copy" ] && spent_copies="$spent_copies$copy
"
        continue
      fi
      # A plain (hashless) entry is never honoured. The current binary always writes a hashed one,
      # so this is from an older binary or hand-made, and says nothing about what the file holds
      # (PR #19 review). Used up; the Read falls through to the normal handling. A PDF's note goes
      # out with every reply, since a long PDF is answered before it is read.
      if [ -n "$pdf_name" ]; then
        mask_note="(The allow entry for this PDF came from an older cheapturn binary and was not honoured; update cheapturn, then run allow again.)"
      else stale=1; fi
      continue
    fi
    line="$exp$tab$p"
    [ -n "$sum" ] && line="$line$tab$sum"
    [ -n "$copy" ] && line="$line$tab$copy"
    kept="$kept$line
"
  done
  allow_read=1
  # One write of the kept entries, then a read-back: a short or failed write (a full disk, a quota,
  # a file size limit) must not be moved over the allow file, which would drop other grants while
  # this Read is still allowed (PR #319 Astra review). The subshell keeps a failed printf from
  # leaving its unwritten bytes in the shell's own stdout buffer (bash prints them on the next
  # flush, which here would be the hook's reply). The trailing x keeps $(...) from stripping the
  # last newline.
  write_ok=0
  if ( printf '%s' "$kept" ) > "$keep" 2>/dev/null \
     && [ "$(cat "$keep" 2>/dev/null; echo x)" = "${kept}x" ] && seal_file "$keep" "$kept"; then
    write_ok=1
  fi
  # An allow is answered only once the spent entry is gone from the file. If the read, the write or
  # the rewrite fails, the allow file is left as it was, the fresh copy is removed, and the Read
  # gets the normal redacted handling.
  if [ "$write_ok" = 1 ] && mv "$keep" "$allow" 2>/dev/null; then
    keep=""
    printf '%s' "$spent_copies" | while IFS= read -r c; do [ -n "$c" ] && drop_copy "$c"; done
  else
    give_back
    rm -f "$keep"; keep=""
    [ -n "$fresh" ] && rm -rf "${fresh%/*}"
    # Nothing was used up: the entries are still in the file, so no "not honoured" note either
    # (PR #319 review).
    hit=0; fresh=""; stale=0; mask_note=""
    # A read-copies problem is still news for the user (CHE-847 review).
    [ -n "$rc_note" ] && mask_note=$rc_note
  fi
  # The flag is cleared first: a signal between the two then leaves a lock that goes stale and fails
  # closed, never a second rmdir that could free a peer's fresh lock (PR #303 second review).
  locked=0; drop_dir "$allow_lock"
  if [ "$hit" = 1 ]; then
    case "$fresh" in
      *.pdf) m="cheapturn: showing the agent a checked copy of $path, the whole PDF as it was when you allowed it." ;;
      *) m="cheapturn: showing the agent a checked copy of $path (pixels only, no location or camera metadata)." ;;
    esac
    # If jq fails here, an empty reply would send the Read to the original, unstripped path.
    # Deny instead, with a reply built without jq (PR #19 review).
    if ! printf '%s' "$input" | jq --arg f "$fresh" --arg m "$m" \
      '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "allow",
        permissionDecisionReason: "cheapturn: allowed once by the user",
        updatedInput: (.tool_input | .file_path = $f)}, systemMessage: $m}'; then
      echo "cheapturn: could not hand over the checked copy; denied the Read instead of passing the original." >&2
      printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"cheapturn could not hand over the checked copy, so the Read was denied. Tell the user; do not retry another way."},"systemMessage":"cheapturn: could not hand over the checked copy, so the Read was denied instead of passing the original."}'
    else
      # Log and announce only once the allow reply was actually sent (PR #19 second review).
      echo "$m" >&2
      note allow
    fi
    exit 0
  fi
fi
# Locked but mktemp failed: the allow file was not read, and the lock is not kept through the OCR run.
[ "$locked" = 1 ] && { locked=0; drop_dir "$allow_lock"; }
# Strictness-only scan (review of 00ea966e). When the locked pass above did not read the allow file
# (it was busy, the rewrite temp file could not be made, or it could not be opened) and nothing
# else marked this path, a live legacy three-field line for it may still say this is a terminal
# `mask --out` copy outside any cheapshot-masked folder. Without this, a blank-OCR Read of such a
# copy during lock contention passed as a photo. The scan only sets masked_path, which sends the
# Read to ticket redemption and the strict deny: it grants nothing, uses nothing up and writes
# nothing. It reads the same trusted file under the same gates (a private grants folder, a regular
# file, not a link), never the old $TMPDIR file, without the lock (a writer swaps the file with an
# atomic rename, so the read sees a whole old or new file), and under the hook's budget. Matching
# is exact on path, rpath and the /private spelling; the paths go in through ENVIRON, not -v, so
# awk keeps their backslashes literal. A last line with no newline counts here too: it can only
# make the Read stricter. Any failure of the scan (no awk, a timeout, an unreadable file) leaves
# masked_path as it was: an unknown file is not redeemed, since redeeming an original would spend
# its copy's ticket. Known limit: an allow file this hook cannot read marks nothing.
if [ "$masked_path" = 0 ] && [ "$allow_read" = 0 ] && [ "$grants_ok" = 1 ] &&
   [ -f "$allow" ] && [ ! -L "$allow" ] && [ -r "$allow" ]; then
  case "$rpath" in /private/*) s_alt="${rpath#/private}" ;; /*) s_alt="/private$rpath" ;; *) s_alt="$rpath" ;; esac
  # Exported in a subshell: an assignment in front of a function call is not passed on to the
  # commands it runs in every shell.
  if ( CS_P="$path" CS_R="$rpath" CS_A="$s_alt" CS_NOW="$(date +%s)"
       export CS_P CS_R CS_A CS_NOW
       bounded awk -F '\t' '
       NF == 3 && $1 ~ /^[0-9]+$/ && ($1 + 0) >= (ENVIRON["CS_NOW"] + 0) && $3 != "" &&
       ($2 == ENVIRON["CS_P"] || $2 == ENVIRON["CS_R"] || $2 == ENVIRON["CS_A"]) { found = 1; exit }
       END { exit (found ? 0 : 1) }' "$allow" 2>/dev/null ); then
    masked_path=1
  fi
fi
# CHE-798: an entry in the old $TMPDIR/cheapshot-allow is never used, and that file is never opened:
# an agent can put anything there (a FIFO, a huge file), and reading it could stall the hook past
# Claude Code's 120 s timeout, which sends the file unredacted (CHE-798 review). Only its metadata
# is looked at: a regular file changed in the last 5 minutes, the allow window, may be a grant from
# a cheapshot binary older than this hook, so the user (never the model) is told where cheapshot
# looks now. It does not say the file holds an entry for this path: nothing in it is read.
oldallow="$tmp/cheapshot-allow"
# CHE-855 review: find looks at that one path (-prune), never lists $TMPDIR, which an agent can fill.
if [ -z "$mask_note" ] && [ -n "$(find "$tmp/cheapshot-allow" -prune -type f -mmin -5 2>/dev/null)" ]; then
  mask_note="(There is a recent $oldallow, where cheapturn no longer looks for allow or mask entries, so nothing in it was used. If you just ran $cli allow or mask, that binary is older than this plugin: update it (brew update && brew upgrade all-caps-dev/tap/cheapturn), then run the command again.)"
fi

# CHE-903 #originals: a person approved one unredacted view of this image with
# the code the prompt hook showed only to them. Spend that approval (one per
# image, this session, under 5 minutes) and point the Read at a fresh copy the
# binary made from bytes that still hash to what the person saw listed. Any
# failure spends the approval anyway and falls through to the normal text read.
if [ "$masked_path" = 0 ] && [ -z "$pdf_name" ] && [ "${CHEAPSHOT_STRICT:-0}" != 1 ] &&
   [ "${CHEAPSHOT_NO_ORIGINALS:-0}" != 1 ] && [ "${CHEAPSHOT_NO_PIXELS:-0}" != 1 ] &&
   [ -n "$grants" ] && pixel_session && o_batch="${grants%/grants}/recent/batch.$raw_sid" &&
   [ -f "$o_batch" ] && [ ! -L "$o_batch" ] && bounded grep -q '"grants"' "$o_batch" 2>/dev/null &&
   o_hash=$(perl "$batch_helper" redeem "${grants%/grants}/recent" "$raw_sid" "$rpath" 2>/dev/null) &&
   [ -n "$o_hash" ]; then
  if read_copies && rd=$(mktemp -d "$readdir/cheapshot-read.XXXXXX"); then
    if bounded cheapshot prompt-originals --copy "$rpath" --sha256 "$o_hash" --out "$rd/original.png" >/dev/null 2>&1 &&
       reply=$(printf '%s' "$input" | jq -ce --arg f "$rd/original.png" '
         {hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "allow",
           permissionDecisionReason: "cheapturn: one unredacted view the person approved with #originals",
           updatedInput: (.tool_input | .file_path = $f)},
          systemMessage: "cheapturn: showing one original, as approved with #originals."}' 2>/dev/null) && [ -n "$reply" ]; then
      printf '%s\n' "$reply"
      note originals
      exit 0
    fi
    rm -rf "${rd:?}"
  fi
  mask_note="(The approval for this image was not used: it changed or could not be copied. Type #originals again.)"
fi

# Redeem only the requested copy. The binary verifies both hashes and logs
# masked itself. A refused, disabled or spent copy must never take the
# ordinary blank-photo pass-through, even when OCR finds no readable text.
if [ "$masked_path" = 1 ] && [ -z "$pdf_name" ]; then
  strict=1
  rc=""
  # CHE-855: the masked copy may sit where an agent can write ($TMPDIR before CHE-916, or a
  # terminal's --out folder), so it is capped like an allow copy before it is copied or hashed
  # (both run under bounded).
  if [ "${CHEAPSHOT_NO_PIXELS:-0}" != 1 ] && pixel_session && [ -n "$std_rpath" ] &&
     [ -f "$rpath" ] && [ ! -L "$rpath" ] && small_file "$rpath" "$copy_cap" && read_copies &&
     rd=$(mktemp -d "$readdir/cheapshot-read.XXXXXX"); then
    # CHE-916: copy first into the private folder and hash that copy, then redeem with --sha256
    # and allow only when the copy's hash is the ticket's. The copy is the only read of the file
    # the Read sees, so bytes swapped in before or after the binary's own check (an A-B-A swap)
    # never pass: they are not what the ticket was written with. A failed copy spends no ticket.
    # --sealed asks for a binary that checks the ticket's seal (Seal.swift).
    # An older binary refuses either flag as an unknown option (exit 2) before it opens the ticket
    # store, so the ticket is kept and the Read is denied with an update note.
    f="$rd/masked.png"
    if bounded cp "$rpath" "$f" 2>/dev/null && chmod 600 "$f" &&
       got=$(bounded shasum -a 256 "$f" 2>/dev/null); then
      got=${got%% *}
      redeemed=$(bounded cheapshot mask --redeem "$rpath" --via read_hook --session "$raw_sid" --sha256 --sealed 2>"$rd/redeem.err")
      rc=$?
      # A copy made while redaction was switched off has nothing painted, and the binary says so.
      view=masked
      /usr/bin/grep -q '^cheapshot: mask --redeem: nothing is hidden ' "$rd/redeem.err" 2>/dev/null && view=unredacted
      rm -f "$rd/redeem.err"
      r_path=${redeemed%%"$nl"*}
      r_hash=${redeemed#*"$nl"}
      case "$r_hash" in *[!0-9a-f]*|'') r_hash="" ;; esac
      if [ "$rc" = 0 ] && [ "$r_path" = "$std_rpath" ] && [ "${#r_hash}" = 64 ] &&
         [ "$got" = "$r_hash" ] &&
         reply=$(printf '%s' "$input" | jq -ce --arg f "$f" --arg v "$view" '
           {hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "allow",
             permissionDecisionReason: "cheapturn: one \($v) view",
             updatedInput: (.tool_input | .file_path = $f)},
            systemMessage: ("cheapturn: showing one " + (if $v == "masked" then "masked copy." else "copy with nothing hidden (redaction is OFF)." end))}' 2>/dev/null) && [ -n "$reply" ]; then
        printf '%s\n' "$reply"
        exit 0
      fi
      if [ "$rc" = 0 ] && [ "$r_path" = "$std_rpath" ] && [ -n "$r_hash" ] && [ "$got" != "$r_hash" ]; then
        mask_note="(The masked copy changed after cheapturn made it, so it was not shown and its one view is used up. Type #pixels again for a new copy.)"
      fi
    fi
    rm -rf "${rd:?}"
    if [ "$rc" = 2 ]; then
      mask_note="(The binary rejected the redemption arguments, so no masked copy was shown and its ticket is kept. This plugin needs a cheapturn that checks the masked copy against its ticket: update with brew update && brew upgrade all-caps-dev/tap/cheapturn, then ask for #pixels again.)"
    fi
  fi
fi

# Every read the hook makes passes --all-rules (Ryan, Q5: "A. Agents get all rules"): what an
# agent sees always gets every built-in redaction rule, whatever presets or switches rules.json
# holds. Those switch rules off only for a person's own runs, `redact`, --clipboard and the apps.
# A binary older than 0.6.5 does not know the flag and exits 2 with exactly
# "cheapshot: unknown option --all-rules"; the read is then run once more without it. That is
# safe: an older binary cannot switch a built-in rule off at all (it reads only the array form,
# which adds rules, and skips a version 2 default file with a warning, keeping every built-in).
#
# With no temp file (no private run folder, CHE-915; errf is /dev/null), stderr is caught in a
# variable for the retry check instead, so an old binary still gets its retry and a PDF is not
# passed as pixels.
# fd 3 carries stdout past the inner capture to the caller's $(...).
#
# Every run is bounded by the hook's budget (CHE-144). Exit 124: the budget ran out and the hook
# stopped the binary. Exit 125: the binary failed and its stderr says Vision ran out of time
# (said_out_of_time). Exit 123: the binary failed and its stderr says it could not load its rules
# (rules_re). All are checked here, inside the caller's $(...), because the stderr in
# cs_err never reaches the caller, and with no temp file failed() cannot read it either.
cs_read() {
  # Flags an older binary may not know, dropped one at a time on its exact refusal: --via (before
  # the ledger via field, CHE-95), --all-rules (before 0.6.5) and --session (before the ledger
  # session tag). Dropping --via or --session only costs the ledger line a tag; a line with no via
  # counts as a real saving, which is what a Read hook line is (CHE-271). Any other refusal is a
  # failed run, and failed() keeps an image out.
  cs_via=read_hook cs_all=--all-rules cs_sess=$raw_sid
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
  case "$rc" in 0|124|125) ;; *) printf '%s\n' "$cs_err" | /usr/bin/grep -Eq "$rules_re" && rc=123 ;; esac
  return "$rc"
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

# The warm-up wait (set up at the top, by `warm_wait`). Only after the pass-through, allow and
# file-type exits, so a Read the hook does not OCR never waits. warm.pid counts only when the
# folder is a real folder we own (as the warm-up hook checks), the line is "<pid> <epoch>" in
# plain digits, the epoch is not in the future and is under `warm_stale` seconds old, and the
# pid is alive. A reused pid inside that window costs an unneeded wait, never a skipped
# redaction: the read after the wait is the same either way.
# CHE-855: the folder is in $TMPDIR, so an agent can put a FIFO or a huge file at warm.pid, and an
# unbounded cat of it held every image Read past the 120 s hook timeout, which sends the file raw.
# warm.pid is read only when it is a regular file of at most 512 bytes (small_file), and then
# under bounded with the deadline cut to the end of the wait, so one swapped in after the check
# costs at most the wait itself (plus the watchdog's poll and kill, about 2 s) and never touches
# the read's own deadline. The cut deadline lives only in the $(...) subshell.
warm_dir="${tmp%/}/cheapshot-$(id -u)"
warm_running() {
  { [ -d "$warm_dir" ] && [ ! -L "$warm_dir" ] && [ -O "$warm_dir" ]; } || return 1
  small_file "$warm_dir/warm.pid" 1 || return 1
  w_line=$(deadline=$warm_until; bounded head -c 64 "$warm_dir/warm.pid" 2>/dev/null) || return 1
  case "$w_line" in *' '*) ;; *) return 1 ;; esac
  w_pid=${w_line%% *} w_at=${w_line#* }
  # 0* too: $(( )) would read 08 as bad octal; a pid or epoch never starts with 0.
  case "$w_pid" in ''|0*|*[!0-9]*) return 1 ;; esac
  case "$w_at" in ''|0*|*[!0-9]*) return 1 ;; esac
  w_now=$(date +%s)
  { [ "$w_at" -le "$w_now" ] && [ $((w_now - w_at)) -lt "$warm_stale" ]; } 2>/dev/null || return 1
  kill -0 "$w_pid" 2>/dev/null
}
# The ready file's name for this binary and this macOS. cheapshot-warm.sh has the same function.
ready_name() {
  set -- $(ls -Lldin -- "$(command -v cheapshot)" 2>/dev/null)
  [ "$#" -ge 6 ] && printf 'ready.%s-%s-%s' "$1" "$6" "$(sw_vers -buildVersion 2>/dev/null)"
}
vision_ready() { [ -f "$warm_dir/$ready" ]; }
# True when a first read ran out of time because the one-time setup is still going. Not when that
# setup has failed (the "tried." file): asking again would not help, so the ordinary refusal applies.
setting_up() { [ "$first_read" = 1 ] && ! vision_ready && [ ! -f "$warm_dir/tried.${ready#ready.}" ]; }
# CHE-484: the model's pages value goes on the command line after --pages, and the binary reads
# -h, --help or --version anywhere before "--", so pages "-h" ran help: the hook saw non-JSON and
# failed() passed a PDF as pixels outside strict mode. pages must be N or N-M with N >= 1 and
# M >= N, as cheapshot-mcp's parsePages (mcp/src/args.ts) requires, or the Read is denied in every
# mode before any binary run or warm-up wait. Leading zeros are allowed there too ("07" is 7):
# test(1) reads them as decimal. A number too big for test(1) errors, and that denies as well.
# The shape is checked inside jq, on the raw value (Neon review): $(...) drops trailing newlines
# and the shell drops NUL bytes, so "1-5\n" or "\n" would be cleaned up before a shell check saw
# them, and `// empty` would read pages: false as no pages. Only null and "" mean no pages; a
# string or JSON number (pages: 4 is "4") of the right shape comes out as itself; anything else
# (false, an array, a stray newline) comes out as "!", which the shell check below denies.
pages=$(printf '%s' "$input" | jq -r '.tool_input.pages
  | if . == null or . == "" then ""
    elif (type == "string" or type == "number") and (tostring | test("\\A[0-9]+(-[0-9]+)?\\z")) then tostring
    else "!" end')
if [ -n "$pages" ]; then
  pg_lo=${pages%%-*} pg_hi=${pages#*-}
  pg_ok=0
  case "$pages" in
    *[!0-9-]*|-*|*-|*-*-*) ;;
    *) { [ "$pg_lo" -ge 1 ] && [ "$pg_hi" -ge "$pg_lo" ]; } 2>/dev/null && pg_ok=1 ;;
  esac
  if [ "$pg_ok" != 1 ]; then
    deny "pages must be N or N-M with N >= 1 and M >= N, got $(printf '%s' "$input" | jq -c '.tool_input.pages' 2>/dev/null). Read it again with a page range such as pages: \"1-5\"." \
         "cheapturn: denied a Read of $path whose pages value is not a page range (N or N-M)."
    exit 0
  fi
fi

# First read (`first_wait`, at the top): start the warm-up unless one is running, and wait for it.
# With no ready file name, with the warm-up switched off, or after a warm-up this hook started has
# failed once ("tried.", cheapshot-warm.sh), the read goes ahead as before. So does every PDF: the
# wait would come out of its 100 s, and a PDF that runs out of time asks to send the original.
ready=$(ready_name)
if [ -n "$ready" ] && [ "${CHEAPSHOT_NO_WARM:-0}" != 1 ] && [ -z "$pdf_name" ] && [ -z "$tgt_pdf" ] &&
   ! vision_ready && [ ! -f "$warm_dir/tried.${ready#ready.}" ]; then
  warm_until=$((start + first_wait))
  # The launcher only forks, so it gets 5 s. Unbounded, a FIFO put at warm.stamp would hold it past
  # the 120 s hook timeout, which sends the file raw. The cut deadline lives only in the subshell.
  warm_running || (deadline=$(($(date +%s) + 5)); bounded "$(dirname "$0")/cheapshot-warm.sh" first) >/dev/null 2>&1
  # The warm-up writes warm.pid a moment after it starts.
  i=0
  while [ "$i" -lt 4 ] && ! warm_running && ! vision_ready; do
    i=$((i + 1)); sleep 0.25 2>/dev/null || sleep 1
  done
  warm_running && first_read=1
fi
# `sleep 0.25` is not POSIX; a sleep that refuses it sleeps 1 s instead.
while [ "$(date +%s)" -lt "$warm_until" ] && warm_running; do
  sleep 0.25 2>/dev/null || sleep 1
done
# Only a first read moves the deadline.
[ "$first_read" = 1 ] && deadline=$(($(date +%s) + budget))

if { [ -n "$pdf_name" ] || [ -n "$tgt_pdf" ]; } && [ -z "$pages" ]; then
  # Cheap probe: one page, no ledger line, just to learn the page count.
  probe=$(cs_read --json --no-ledger --pages 1-1 ${sep:+"$sep"} "$rpath")
  pc=$?
  case "$pc" in
    0) ;;
    124) out_of_time hook ;;
    125) out_of_time binary ;;
    123) rules_seen=1; failed "could not load the redaction rules." ;;
    *) failed "could not probe the page count (exit $pc)." ;;
  esac
  count=$(printf '%s' "$probe" | jq -r '.results[0].source.pages // 0')
  # What a page range would give: not redacted text while the user has redaction switched off.
  rt="redacted text"
  [ "$(redaction_word "$probe")" = off ] && rt="text (redaction is OFF, so not redacted)"
  if [ "$count" -gt 20 ] 2>/dev/null; then
    if [ -n "$tgt_pdf" ]; then
      # The hook keeps an image-named link on the image rules, so it does not offer the .pdf
      # path's page-range ask here, and passing the Read would send the whole target unredacted
      # (#141 review: whether Read honours pages on an image name was never measured). So a long
      # PDF behind an image-named link is denied in every mode, with the terminal page range.
      deny "$path links to a PDF with $count pages. Tell the user; do not retry another way." \
           "cheapturn: $path links to a PDF with $count pages, too long to read as-is. For $rt of a range, run from Bash: $cli --all-rules --pages 1-5 $path"
    elif [ "$strict" = 1 ]; then
      deny "$path has $count pages. Read it again with pages (for example pages: \"1-5\") to get $rt of a range." \
           "cheapturn: $path has $count pages; strict mode asked the agent for a page range."
    else
      ask "This PDF has $count pages. For $rt instead, answer no and ask the agent to Read a page range (for example pages: \"1-5\"). Send it to the model as-is with embedded images unredacted?" \
          "cheapturn: $path has $count pages. If you allow this Read, the model will receive the PDF as-is with embedded images unredacted. For $rt, run $cli --all-rules --pages 1-5 $(qp) in a terminal (if it says \"unknown option --all-rules\", omit that flag)."
    fi
    exit 0
  fi
fi

if [ -n "$pages" ]; then
  out=$(cs_read --json --stats --pages "$pages" ${sep:+"$sep"} "$rpath")
else
  out=$(cs_read --json --stats ${sep:+"$sep"} "$rpath")
fi
code=$?
case "$code" in 124) out_of_time hook ;; 125) out_of_time binary ;; 123) rules_seen=1; failed "could not load the redaction rules." ;; esac
[ "$code" = 0 ] || failed "could not read $path (exit $code)."

ed_none=1   # exit 0: stderr holds no error for err_detail to quote
# A jq error must deny, not reach failed, which can ask about a PDF outside strict mode (PR
# #172 bot reviews). jq gives the same exit (5) for non-JSON input and for its own errors, and a
# jq that fails on every input was already denied at the path parse, so what reaches here is an
# error on this output: a kill (exit above 128, such as an OOM on a large result) denies; else a
# second look at the same output decides: only output that is not a JSON object (exit 1 for a
# non-object, 4 for empty, 5 for unparseable) counts as bad output and takes failed; an object
# whose shape check errored, or a second error, is jq failing and denies.
printf '%s' "$out" | jq -e '.results | type == "array"' >/dev/null 2>&1
sc=$?
if [ "$sc" = 1 ]; then
  failed "unreadable output for $path."
elif [ "$sc" != 0 ]; then
  if [ "$sc" -le 128 ]; then
    printf '%s' "$out" | jq -e 'type == "object"' >/dev/null 2>&1
    case $? in 1|4|5) failed "unreadable output for $path." ;; esac
  fi
  deny "cheapturn read $path but could not check its output, so the Read was denied. Tell the user; do not retry another way." \
       "cheapturn: jq failed while checking the read of $path, so the Read was denied."
  exit 0
fi

# Checked before any text is taken out of the result, so this deny can hold none of it.
rw=$(redaction_word "$out")
if [ "$rw" = bad ]; then
  deny "cheapturn read $path but did not confirm the text was redacted, so the Read was denied. Tell the user; do not retry another way." \
       "cheapturn: the read of $path did not say it was redacted, and did not say you turned redaction off, so the Read was denied. Update cheapturn (brew update && brew upgrade all-caps-dev/tap/cheapturn)."
  exit 0
fi

# CHE-396: empty text from a failing jq would pass a PDF or a blank-OCR image as pixels: deny.
if ! text=$(printf '%s' "$out" | jq -r '[.results[] | .text // empty] | join("\n")' 2>/dev/null); then
  deny "cheapturn read $path but could not pull out its text, so the Read was denied. Tell the user; do not retry another way." \
       "cheapturn: jq failed while pulling the text out of the read of $path, so the Read was denied."
  exit 0
fi

# Whether this binary's `cheapshot mask` is safe to name (CHANGELOG 0.6.1 Security, first bullet).
# A v0.6.0 mask runs its own OCR without the cold-start retry; when that reads blank it paints
# nothing, then copies the original unmasked image and allows it for Read. 0.6.1 (#29) refuses a
# blank screenshot instead. The version comes from the "version" field of the --json run above,
# so it is the same binary and costs no extra process. Fail closed: anything that is not a plain
# X.Y.Z of at least 0.6.1 counts as old, including a missing, non-string or unparseable field
# (\A and \z, not ^ and $: jq's $ also matches before a trailing newline).
# Build metadata ("0.6.1+157ccf4.20261029", a `make build` stamp) is ignored as semver says; a
# pre-release ("0.6.1-dev") sorts below its release, so it must be above 0.6.1 to count. Dev
# builds between #29 and the 0.6.1 bump call themselves 0.6.0 and are treated as old, which only
# costs them the hint.
mask_ok=$(printf '%s' "$out" | jq -r "$mask_ok_jq" 2>/dev/null)
[ "$mask_ok" = 1 ] || mask_ok=0
# What an old (or unknown) binary's user is told in place of the mask command. It names no mask
# command, so following the hint cannot reach the unsafe copy.
mask_upgrade="For a copy with its text blacked out, first update cheapturn (brew update && brew upgrade all-caps-dev/tap/cheapturn): this binary's masked copy can be the unmasked image."

# NOV-160: how sure the binary is that OCR worked, from `ocr_status` and `retried` on each image
# result (cheapshot 0.6.0 and later). One word per distinct verdict, space separated:
#   ok             text found on the first pass
#   retried        text found, but a second pass ran (empty or short cold start): lines may be missing
#   thin           text found, but the binary marked the result thin (CHE-227's field): some lines
#                  may be missing. Same warning as retried, from a different cause
#                  (a missing key is ok, as binaries before CHE-227 write none; a thin key that
#                  is not a boolean is unknown, like the other fields)
#   blank          empty with no retry, text exactly "", not thin, and screenshot_like false or
#                  absent (null is not absent: it denies; thin true means the fast probe saw
#                  text, so it is unknown and denies too):
#                  a photo or small image, the pixels are the content
#   blank_retried  an image that still read empty after the retry (a screenshot, or since CHE-34
#                  any image whose empty first pass was slow): a likely OCR failure
#   legacy         neither field present: a binary without them (any build before v0.6.0's
#                  cold-start retry, including dev builds that call themselves 0.6.0), which
#                  cannot tell a photo from a failure
#   unknown        a status this hook does not know, fields of the wrong type, only one of the two
#                  fields, or an "empty" result that does not look like a photo
# Empty output (non-object results, an empty array, a jq error) counts as unknown below.
# Whether this was a PDF needs both the result shape and the .pdf name (CS-03). One word per
# distinct result kind:
#   pdf   .source.pages is a whole number of 1 or more, and neither ocr_status nor retried is
#         there (the real binary writes exactly this for a PDF)
#   img   no .source.pages key at all
#   bad   anything else: a non-object result, .source.pages null, 0, negative, fractional or not
#         a number, or .source.pages next to ocr_status or retried
# Only "pdf" on every result, for a .pdf name, gets the PDF handling. "img" gets the NOV-160
# checks. A mix, any "bad", an empty array or a jq error is ambiguous: handled as an image whose
# OCR status is unknown, so an empty one is denied in every mode and one with text is flagged. A
# x.pdf holding an image result therefore gets the NOV-160 checks. A non-pdf name with a
# PDF-shaped result never gets the PDF leniency. The binary picks its PDF path by extension, of the
# link target for a symlink (CHE-253), so an image-named link to a .pdf (tgt_pdf) can return a
# PDF-shaped result: it stays ambiguous on purpose, since the target's bytes may be an image.
# Otherwise a real image result never has .source.pages, so that mismatch comes from an odd or
# wrapped binary, not an old one. Either way: ocr=unknown, denied when empty with the generic
# message (no upgrade advice), and flagged when it has text.
kind=$(printf '%s' "$out" | jq -r '
  [.results[] |
    if type != "object" then "bad"
    elif ((.source | type) == "object" and (.source | has("pages"))) | not then "img"
    elif (.source.pages | type) == "number" and .source.pages >= 1 and .source.pages == (.source.pages | floor)
         and ((has("ocr_status") or has("retried")) | not) then "pdf"
    else "bad" end
  ] | unique | join(" ")' 2>/dev/null)
is_pdf=img
[ "$kind" = pdf ] && [ -n "$pdf_name" ] && is_pdf=pdf
ocr=""
if { [ "$kind" != img ] && [ "$kind" != pdf ]; } || { [ "$kind" = pdf ] && [ "$is_pdf" = img ]; }; then
  # Ambiguous, malformed, or a PDF-shaped result on a non-pdf name: never the PDF leniency,
  # never the photo pass.
  ocr="unknown"
elif [ "$is_pdf" = img ]; then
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

if [ -z "$text" ]; then
  # Nothing recognised. For a PDF, or an image the binary says read empty without a retry (a
  # photo), there are no tokens to save and the pixels are the content: not a failure, so strict
  # mode lets it through too (documented), but it is still a pass-through and is recorded.
  if [ "$is_pdf" != pdf ] && [ "$ocr" = blank ] && [ -z "$older_type" ]; then
    # CHE-464 (Neon N1-1 on the second round): Read shows a newly gated type (.jxl, .jp2, .heics,
    # a camera raw, .dcm ...) as raw bytes, metadata and headers included, not as pixels, so a
    # no-text one is kept out instead of passed through. A deny keeps the permission rules on the
    # original path, unlike the dropped photo-copy redirect. The ten older names keep main's pass-through.
    # Not noted as a pass-through: nothing passed.
    qpath=$(jq -rn --arg p "$cpath" '$p | @sh')
    # A plain entry from an older binary was refused above (stale=1): say so, or the user runs the
    # same allow again and loops (PR #206 review).
    nt_stale=
    [ "${stale:-0}" = 1 ] && nt_stale=" The allow entry for this file came from an older cheapturn binary and was not honoured; update cheapturn, then run allow again."
    deny "cheapturn found no text in $path, and Read would show this file type as raw bytes with its metadata, so it was kept out. Tell the user; do not retry another way." \
         "cheapturn: no text in $path, and Claude Code's Read shows a .$type_ext file as raw bytes, metadata included, not as pixels. Denied the Read of $path. To show the agent the picture once, as a copy with no location, camera or date metadata, run in a terminal: $cli allow $qpath (if allow does not say it made a copy, update cheapturn first: brew update && brew upgrade all-caps-dev/tap/cheapturn).$nt_stale"
    exit 0
  fi
  if [ "$masked_path" = 1 ]; then
    deny "No usable ticket or text for this copy." "cheapturn: denied this masked copy. Ask the user before requesting another view."
    exit 0
  fi
  if [ "$is_pdf" = pdf ] || [ "$ocr" = blank ]; then
    # PR #407 review: this pass makes no decision, so the Read opens the name it was given. When
    # the hook took the file from the name's other spelling (the screenshot rename above), that is
    # not the name of the file it checked, and a file put under the given name in between would be
    # read unchecked. Every other reply for an image denies the Read or points it at a checked
    # file. This one is denied and names the file, so the next Read asks for it by its own name.
    if [ -n "$nf_swapped" ]; then
      deny "cheapturn found no text in $path, but this Read asked for it under another spelling of its name (a plain space or a narrow no-break space before AM or PM), so it was not passed on. Read it again with the name exactly as written here." \
           "cheapturn: no text in $path, but the Read asked for it under another spelling of its name (a plain space or a narrow no-break space before AM or PM). Passing it on would let the Read open the name as typed, not the file that was checked, so the Read was denied. The agent can ask again with the file's exact name."
      exit 0
    fi
    note no_text
    pt_off=
    [ "$rw" = off ] && pt_off=" Redaction is OFF."
    echo "cheapturn: no text in $path, reading it as pixels.$pt_off" >&2
    exit 0
  fi
  # Any other empty image result fails closed, in every mode: the pixels may hold a secret that
  # OCR missed, so they never reach the model unless a person looks first and allows them. The
  # model is not told about `cheapshot allow` or `cheapshot mask` (Fleet #290 item 3): mask runs
  # with no approval and, on an image it also reads as blank, would paint nothing.
  if [ -n "$tgt_txt" ] && [ "$ocr" = legacy ]; then
    # CHE-356: an image-named link to a text-named file (shot.png -> empty.txt). The binary types
    # a link by its target (CHE-253) and read it as text, and a text result has no ocr_status, so
    # this is not an old binary: no upgrade advice. Still denied: the bytes behind the link are
    # unknown. No allow or mask either: both go by the link's .png name and would try to decode
    # the text file as an image.
    deny "cheapturn: no text in $path, which links to a file cheapturn reads as text, so it was not read. Tell the user; do not read it another way." \
         "cheapturn: no text in $path: it links to a file named as neither an image nor a PDF, which cheapturn read as text and found empty, so the Read was denied. To see that file, Read it by its own name."
    exit 0
  fi
  qpath=$(qp)
  extra=""
  case " $ocr " in
    *" blank_retried "*)
      why="OCR read no text from $path even after a retry (a likely OCR failure)" ;;
    *" legacy "*)
      why="no text in $path; this cheapturn binary does not report ocr_status (added in v0.6.0), so it cannot say whether OCR failed"
      extra=" Or update to a cheapturn release that includes it (brew update && brew upgrade all-caps-dev/tap/cheapturn)." ;;
    *)
      why="no text in $path, and cheapturn did not report a usable OCR status" ;;
  esac
  # mask refuses PDFs (Runner.swift), so a .pdf name never gets the mask hint, whatever its result.
  # A link to a .pdf (tgt_pdf) gets none either: mask checks the link's own name, so it would try
  # to decode PDF bytes as an image.
  # Below 0.6.1, or on an unknown version, the user is told to update before masking, and the
  # mask command is not named (see mask_ok above).
  maskhint=" (or $cli mask $qpath for a copy with any text it finds blacked out)"
  [ "$mask_ok" = 1 ] || maskhint=""
  { [ "$ext" = pdf ] || [ -n "$tgt_pdf" ]; } && maskhint=""
  if [ "$mask_ok" != 1 ] && [ "$ext" != pdf ] && [ -z "$tgt_pdf" ]; then
    # The legacy line already says to update; one upgrade command is enough.
    case " $ocr " in
      *" legacy "*) extra=" Or update cheapturn (brew update && brew upgrade all-caps-dev/tap/cheapturn): a release that reports ocr_status can tell a photo from a failed read, and its masked copy is safe to use." ;;
      *) extra=" $mask_upgrade" ;;
    esac
  fi
  deny "cheapturn: $why, so the pixels were kept out. Tell the user; do not read it another way." \
       "cheapturn: $why, so the Read was denied. Look at the image first. To show the agent the pixels, run in a terminal: $cli allow $qpath$maskhint.$extra"
  exit 0
fi

# Text was found but OCR was retried, or its status is unclear: the redacted text still goes to
# the model as usual, flagged so neither side mistakes it for the whole image. A legacy binary
# with text is left exactly as before.
flag=""
if [ "$is_pdf" = img ]; then
  case " $ocr " in
    *" retried "*|*" thin "*|*" blank_retried "*|*" unknown "*|"  ")
      flag="OCR on this image was retried, came back thin, or reported no clear status, so some lines may be missing." ;;
  esac
fi
it=$(printf '%s' "$out" | jq -r '.image_tokens // 0')
tt=$(printf '%s' "$out" | jq -r '.text_tokens // 0')
# CHE-899. Store only a reference and its hash, never image bytes. CHE-903 keeps
# #originals approvals in the same per-session batch file, so any other prompt
# cancels them (pixels-batch.pl approve/redeem). Keep it
# outside the sandbox-writable temp folder.
# Keep explicit prompts within PixelsPrompt.kind and avoid a lexical ".."
# resolving across a symlink to a different file.
prompt_image_path() {
  case "$ext" in png|jpg|jpeg|webp|gif) ;; *) return 1 ;; esac
  case "$rpath" in *'/../'*|*'://'*) return 1 ;; esac
}
remember_image() {
  pixel_session && [ -n "$generation" ] && [ -f "$rpath" ] || return 1
  # Swift ends an attachment at the first ].
  case "$rpath" in *']'*) return 1 ;; esac
  digest=$(bounded shasum -a 256 "$rpath") || return 1
  perl "$batch_helper" save "$recent" "$raw_sid" "$generation" "$rpath" "${digest%% *}"
}

# Integer half-up rounding, including ties. Never round a partial saving to 100%.
savings() {
  jq -nr --arg i "$it" --arg t "$tt" '
    def commas: tostring | [while(length > 0; .[:-3]) | .[-3:]] | reverse | join(",");
    ($i|tonumber) as $img | ($t|tonumber) as $txt | ($img-$txt) as $v |
    (if $v <= 0 then "no saving" else
      (((200*$v+$img)/(2*$img))|floor) as $p |
      (if $p < 1 then "<1%" elif $p >= 100 and $v < $img then "99%" else "\($p)%" end) as $pct |
      ((($v+50)/100)|floor) as $k |
      (if $v >= 1000 then "\(($k/10)|floor).\($k%10)k" else ($v|tostring) end) as $n |
      "saved ~\($n) (\($pct))" end) + "  ~\($txt|commas) vs ~\($img|commas) tokens"'
}
qpath=$(qp)
say=""
user_ok="Done: read as text."
user_line="cheapturn: $user_ok $it image tokens -> $tt text tokens. To show the agent the pixels, run in a terminal: $cli allow $qpath"
# The result shape picks the checks above, but mask refuses any .pdf name (Runner.swift checks the
# path's own extension, with no link resolution), so a .pdf with an image-shaped or ambiguous
# result still gets the ask-the-user line. So does an image-named link to a .pdf: mask would pass
# its name check and then fail on the PDF bytes.
if [ "$is_pdf" = pdf ] || [ "$ext" = pdf ] || [ -n "$tgt_pdf" ] ||
   [ "$mask_ok" != 1 ] || ! pixels_available; then
  model_line="cheapturn: $it image tokens -> $tt text tokens. If you need the pixels for layout, ask the user to approve it."
elif [ "$masked_path" = 1 ]; then
  # A masked copy whose ticket is spent, expired or refused: #pixels on the copy would mask a
  # mask. The hook cannot know the original's path, so it names none (pre-push review).
  model_line="cheapturn: $it image tokens -> $tt text tokens. This is a masked copy with no view left. If you still need the layout, ask the user to type #pixels with the original image's path (or #pixels raw to request the original)."
elif ! prompt_image_path; then
  model_line="cheapturn: $it image tokens -> $tt text tokens. If you need the pixels for layout, ask the user to approve it."
elif selection=$(remember_image 2>/dev/null) && [ -n "$selection" ]; then
  model_line="cheapturn: $it image tokens -> $tt text tokens. If you need the layout, ask the user to type #pixels."
  if brief=$(savings 2>/dev/null) && [ -n "$brief" ]; then
    user_line="cheapturn: $brief. #pixels to show the agent $selection"
    # CHE-905: some hosts (the Claude Desktop Code tab) fold the hook's systemMessage into a
    # collapsed row, so the person never sees the savings. The model is asked (after the flag
    # block below) to put this line near the end of its reply, above any closing line the user's
    # own rules require (Ryan, 2026-12-15: "Savings line just above Next:"). Only this line is quoted: the stale-grant
    # tail below names `cheapshot allow`, which stays out of the model's copy (Fleet #290 item 3).
    # The copy says "the image", never the queue's file names: those stay with the person
    # (pixels-batch.pl), and a name is text an attacker can choose (PR #354 review).
    say="cheapturn: $brief. #pixels to show the agent the image"
  else
    user_line="cheapturn: Read as text. #pixels to show the agent $selection"
  fi
  if [ "${stale:-0}" = 1 ]; then
    user_line="$user_line. For the original, run in a terminal: $cli allow $qpath"
  fi
else
  model_line="cheapturn: $it image tokens -> $tt text tokens. If you need the layout, ask the user to type #pixels with $qpath (or #pixels raw to request the original)."
fi
[ "$mask_ok" != 1 ] && [ "$is_pdf" != pdf ] && [ "$ext" != pdf ] && [ -z "$tgt_pdf" ] && user_line="$user_line $mask_upgrade"
# A plain allow line for an image was refused above: it came from an older binary, so another
# `cheapshot allow` from that binary would loop. Say so (PR #19 second review).
if [ "${stale:-0}" = 1 ] && [ -n "$tgt_img" ]; then
  # CHE-356: `cheapshot allow` on a .pdf name that links to an image wrote a plain entry in 0.7.3 and
  # earlier, and is refused since, so updating would not help: point the user at the image itself.
  user_line="$user_line (The allow entry for this file was not honoured: an allow made through a .pdf name keeps the image's location and camera metadata.)"
elif [ "${stale:-0}" = 1 ] && [ -n "$noext_img" ]; then
  # CHE-399: the note itself comes from with_img_allow below.
  user_line="$user_line (The allow entry for this file was not honoured.)"
elif [ "${stale:-0}" = 1 ]; then
  user_line="$user_line (The allow entry for this file came from an older cheapturn binary and was not honoured; update cheapturn, then run allow again.)"
fi
user_line=$(with_img_allow "$user_line")
[ -n "$mask_note" ] && user_line="$user_line $mask_note"
# NOV-160: the flag goes first on both lines, so the deny reason still ends with the savings line.
if [ -n "$flag" ]; then
  model_line="cheapturn: $flag ${model_line#cheapturn: }"
  # A flagged read swaps "Done" for a milder word, so the gap warning is not read past as a
  # success (PR #179 review); the flag follows it.
  user_line=${user_line#"cheapturn: $user_ok "}
  user_line="cheapturn: Read as text, with gaps: $flag ${user_line#cheapturn: }"
  # A flagged read is quoted with its gap warning too, so a host that folds the systemMessage
  # never shows a partial read as a clean success (pre-push review).
  [ -n "$say" ] && say="cheapturn: Read as text, with gaps: $flag ${say#cheapturn: }"
fi
# Redaction switched off: the text is as read, and the model, the user and the quoted line all say so.
if [ "$rw" = off ]; then
  model_line="cheapturn: Redaction is OFF (cheapturn redaction off), so this text is not redacted and may hold secrets. ${model_line#cheapturn: }"
  user_line="cheapturn: Redaction is OFF, nothing was hidden. ${user_line#cheapturn: }"
  [ -n "$say" ] && say="cheapturn: Redaction is OFF, nothing was hidden. ${say#cheapturn: }"
fi
[ -n "$say" ] && model_line="$model_line Near the end of your reply to the user, above any closing line their own rules require, put this line, word for word: $say"
printf '%s\n' "$user_line" >&2
# CHE-394: this deny carries the redacted text, and it fails closed like deny() and ask(). The
# text goes to jq on stdin (-R -s reads it as one raw string), never as an argument: a big PDF's
# text passed as --arg could pass ARG_MAX (or Linux's 128 KB per-argument cap), jq would never
# start, and the hook would print nothing, which lets the Read through unredacted. The reply is
# built in full before any of it is printed, so a jq that fails part way prints nothing of it, and
# then a fixed deny with none of the text goes out instead. printf is a shell builtin, so a big
# reply hits no argument limit.
if reply=$(printf '%s' "$text" | jq -R -s --arg line "$model_line" --arg m "$user_line" \
     '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: (. + "\n\n" + $line)}, systemMessage: $m}') \
   && [ -n "$reply" ]; then
  printf '%s\n' "$reply"
else
  echo "cheapturn: read $path, but could not write the redacted text, so the Read was denied." >&2
  printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"cheapturn read this file but could not write its redacted text, so the Read was denied. Tell the user; do not retry another way."},"systemMessage":"cheapturn: read the file, but jq failed while writing the redacted text, so the Read was denied. See the hook'"'"'s stderr."}'
fi
exit 0
