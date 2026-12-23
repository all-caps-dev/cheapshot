#!/bin/sh
# cheapshot warm-up hook (POSIX sh), for SessionStart and UserPromptSubmit. Argument: the event,
# "session" or "prompt". Input: the hook JSON on stdin. Output: none, ever, and exit 0.
#
# Why: macOS Vision goes cold after a few idle minutes, and a cold read takes 25 to 41 s, more
# than the Read hook's 25 s read budget (OCR.readBudget, CHE-201), so the first image read after
# a pause can be refused as "took too long". A warm read takes 0.2 to 0.6 s. This hook reads one
# small bundled image (warm-up.png, about 1.5 KB, one line of text) in the background, so Vision
# has its models loaded before the agent reads a real image. The cold refusal in the Read hook
# stays as the backstop.
#
# Ported from the cheapshot-paste mod (its warmUp and warmIfStale, 2026-11-22): at most one
# warm-up every 90 s (measured there: warm after 30, 60 and 120 s idle, cold at 240 s), session
# start and prompts share the throttle, and a prompt with an image skips it. Differences: the
# throttle is one stamp file per user, not a per-session clock, so it holds across sessions; and
# there is no lockf. Instead, while the run is going, warm.pid beside the stamp holds
# "<pid> <start epoch>" (the epoch is the stamp's), and the Read hook waits up to 20 s for that
# pid before its own read, so two cold runs do not take turns compiling (cheapshot-read.sh,
# `warm_wait`). The run removes the file when it ends, only if it still holds its own line; the
# Read hook ignores a file over 90 s old (`warm_stale`, equal to `every` here) or a dead pid.
#
# - The stamp is "$TMPDIR/cheapshot-<uid>/warm.stamp" (/tmp when TMPDIR is unset): epoch seconds
#   of the last warm-up start. The folder is made 0700; a folder that is a symlink or not ours
#   turns the warm-up off rather than writing through it.
# - The run is `cheapshot warm`, started in the background with every stream redirected, so this
#   hook returns at once (Claude Code waits on a hook's open stdout, hooks.md). It reads only the
#   binary's built-in copy of warm-up.png, under its own 60 s budget (OCR.warmBudget: a cold start
#   can finish, where the 25 s read budget would stop it half way), prints nothing and writes no
#   ledger line. Exit 3 means it failed (CHE-364: a cold Vision start sometimes fails straight
#   away with "TextRecognition.CRImageReaderError error 1", and the next try passes). So on exit 3
#   the run sleeps `retry_pause` (2 s) and tries `cheapshot warm` once more, but only when the
#   first try took under `retry_under` (20 s). `date +%s` counts whole seconds, so a retried first
#   try can take up to 21 s, and each try can run its 60 s warmBudget plus the 2 s cancel grace:
#   21 + 2 + 62 = 85 s stays under the 90 s warm_stale the Read hook waits on, so a try that exits
#   3 after 20 s or more is not retried. WarmUpTests pins that sum against warm_stale.
#   warm.pid stays through the pause and the retry, so a Read in that window waits for it (up to
#   `warm_wait`, 20 s) as it does behind any slow cold warm-up; before CHE-364 a fast exit 3
#   removed warm.pid at once and the Read ran its own cold read on its full budget instead.
#   A second exit 3 removes the stamp (only while it still holds this run's epoch, so a later
#   run's stamp is never dropped); a pass keeps it. No fallback read follows an exit 3. Any
#   other failure means a binary older than `warm` ("no such file warm", exit 1, decided by exit
#   status, not by its text), and the run falls back to `cheapshot --json --no-ledger <png>` under
#   that binary's 25 s budget. It runs from inside the 0700 folder, so an older binary's "warm"
#   can never be a user's file of that name.
# - A prompt counts as having an image when its text holds "[Image #" (a pasted image's
#   placeholder) or "[Attached image" (T3 Code's attachment line), or when it names an image or
#   PDF file by extension (png, jpg, jpeg, heic, heif, gif, tif, tiff, webp, bmp, pdf, any case),
#   such as "read ~/Desktop/shot.png": that Read would start at once, and a warm-up racing it
#   would slow it (PR #109 review). Matched on the raw JSON, so jq is not needed.
# - A warm-up that ends well leaves an empty file "ready.<inode>-<size>-<macOS build>" beside the
#   stamp (`ready_name`). macOS compiles Vision's models once per code signature and again after a
#   macOS update, about 25 to 32 s, longer than a read gets. Without that file the Read hook runs this
#   script itself (argument "first") and waits for it, so the first image after an install or
#   a macOS update gets read. An upgrade changes the name too; its warm-up is short when macOS has
#   kept the models. "first" shares the throttle and both switches. A "first" that fails leaves
#   "tried.<same name>", so later Reads do not wait for it again; the next good warm-up removes it.
# - CHEAPSHOT_NO_WARM=1 turns the warm-up off, and so does CHEAPSHOT_PASSTHROUGH=1 (the Read hook
#   steps aside then, so nothing would use a warm Vision). No cheapshot on PATH also means no
#   warm-up. On a prompt either switch makes the hook do nothing at all.
# - SessionStart also writes the #pixels marker "pixels.<session_id>" in the same folder, and it
#   does so under both switches and under CHEAPSHOT_NO_PIXELS=1, on purpose. The marker says
#   which handler owns #pixels prompts and grants no access: a separate auto-OCR prompt hook that
#   steps aside for it (the dotfiles guard, D1) leaves #pixels images to cheapshot even when
#   cheapshot is switched off, so an older handler never masks or OCRs them behind the user's
#   back. With a switch on, cheapshot-pixels.sh then does nothing for those images either: the
#   person reads the original for redacted text, or turns the switch off.
set -u
# The binary's opt-in longer read budget (CHEAPSHOT_READ_BUDGET, OCR.userReadBudget) is for CLI
# use only. The older-binary fallback below is a plain read, so without this it would inherit a
# raised budget and could run past `warm_stale` in the Read hook. test-warm.sh pins this.
unset CHEAPSHOT_READ_BUDGET
input=$(cat)
if [ "${1:-}" != session ]; then
  [ "${CHEAPSHOT_NO_WARM:-0}" = "1" ] && exit 0
  [ "${CHEAPSHOT_PASSTHROUGH:-0}" = "1" ] && exit 0
fi
if [ "${1:-}" = prompt ]; then
  case "$input" in *'[Image #'*|*'[Attached image'*) exit 0 ;; esac
  # *.[tT][iI][fF]* covers .tiff too.
  case "$input" in
    *.[pP][nN][gG]*|*.[jJ][pP][gG]*|*.[jJ][pP][eE][gG]*|*.[hH][eE][iI][cCfF]*|*.[gG][iI][fF]*|\
    *.[tT][iI][fF]*|*.[wW][eE][bB][pP]*|*.[bB][mM][pP]*|*.[pP][dD][fF]*) exit 0 ;;
  esac
fi
command -v cheapshot >/dev/null 2>&1 || exit 0
png="$(cd "$(dirname "$0")" && pwd)/warm-up.png"
[ -f "$png" ] || exit 0

every=90
# CHE-364 retry: on a fast exit 3 (under retry_under seconds), pause retry_pause seconds and try
# once more. WarmUpTests reads both names.
retry_under=20
retry_pause=2
base=${TMPDIR:-/tmp}
dir="${base%/}/cheapshot-$(id -u)"
mkdir -m 700 "$dir" 2>/dev/null
# Only a real folder owned by this user: never write the stamp through a link someone planted.
{ [ -d "$dir" ] && [ ! -L "$dir" ] && [ -O "$dir" ]; } || exit 0
# Announce the prompt handler before the warm throttle, even with pixels
# switched off. The marker selects a handler and grants no access.
# `cheapshot --help` tells a binary with prompt-pixels from an older one. A cold first launch
# (after an upgrade, a Gatekeeper scan) can take seconds, and SessionStart's timeout is 10 s
# (hooks.json): past it Claude Code kills the hook, so no marker and no warm-up. The probe gets
# `help_wait` tenths of a second, then is killed and counts as an older binary (no marker), and
# the warm-up below still starts.
help_wait=40
probe_help() {
  hf=$(mktemp "$dir/help.XXXXXX") || return 1
  cheapshot --help >"$hf" 2>&1 </dev/null &
  hp=$!
  i=0
  while kill -0 "$hp" 2>/dev/null; do
    if [ "$i" -ge "$help_wait" ]; then
      kill -9 "$hp" 2>/dev/null; wait "$hp" 2>/dev/null; rm -f "$hf"; return 1
    fi
    # `sleep 0.1` is not POSIX; a sleep that refuses it sleeps 1 s and counts as ten tenths.
    if sleep 0.1 2>/dev/null; then i=$((i + 1)); else sleep 1; i=$((i + 10)); fi
  done
  wait "$hp" || { rm -f "$hf"; return 1; }
  # CHE-916: the Read hook redeems with --sha256 and --sealed, which an older binary refuses, so
  # with one every #pixels view would be denied after the mask ran and the queued page was spent.
  # Mark #pixels only when --help shows prompt-pixels and both redeem flags.
  grep -qF 'cheapshot prompt-pixels ' "$hf" && grep -qF '[--sha256]' "$hf" && grep -qF '[--sealed]' "$hf"; hr=$?
  rm -f "$hf"
  return "$hr"
}
if [ "${1:-}" = session ] && command -v jq >/dev/null 2>&1; then
  pixel_sid=$(printf '%s' "$input" | jq -er '.session_id | strings | select(test("^[A-Za-z0-9._][A-Za-z0-9._-]*\\z"))' 2>/dev/null) || pixel_sid=""
  if [ -n "$pixel_sid" ] && [ -n "$(find "$dir" -maxdepth 0 -type d -perm 700 2>/dev/null)" ] &&
     probe_help; then
    (umask 077; set -C; : > "$dir/pixels.$pixel_sid") 2>/dev/null
  fi
fi
[ "${CHEAPSHOT_PASSTHROUGH:-0}" = "1" ] && exit 0
[ "${CHEAPSHOT_NO_WARM:-0}" = "1" ] && exit 0
# The ready file's name for this binary and this macOS. cheapshot-read.sh has the same function.
ready_name() {
  set -- $(ls -Lldin -- "$(command -v cheapshot)" 2>/dev/null)
  [ "$#" -ge 6 ] && printf 'ready.%s-%s-%s' "$1" "$6" "$(sw_vers -buildVersion 2>/dev/null)"
}
stamp="$dir/warm.stamp"
now=$(date +%s)
last=$(cat "$stamp" 2>/dev/null)
case "$last" in
  # 0* too: a stamp such as 08 would be read as bad octal by $(( )) and print an error.
  ''|0*|*[!0-9]*) ;;
  # A stamp from the future (the clock went back) counts as stale.
  *) [ "$last" -le "$now" ] && [ $((now - last)) -lt "$every" ] && exit 0 ;;
esac
# Braces, so a stamp that cannot be opened (a folder, a full disk) is silenced too: the shell
# reports a failed redirection before a trailing 2>/dev/null would take effect.
{ printf '%s\n' "$now" > "$stamp"; } 2>/dev/null || exit 0

# The subshell's background job is reparented when the subshell exits, so nothing here waits on
# it; with stdin, stdout and stderr all on /dev/null, Claude Code is not held open by it either.
# A warm-up that fails (exit 3 on both tries, or an older binary's fallback read failing) removes
# the stamp, so the next prompt tries again instead of waiting out the 90 s. The background sh
# writes warm.pid itself, first thing (its own $$ and the stamp's epoch), so a run that ends at
# once cannot race the write and leave a file behind, and it removes the file at the end only if
# it still holds its own line, never a later run's. A Read that starts in the few milliseconds
# before the write simply does not wait.
( sh -c '
    cd "$1" || exit 0
    { printf "%s %s\n" "$$" "$3" > "$1/warm.pid"; } 2>/dev/null
    t0=$(date +%s)
    ready=0
    cheapshot warm; rc=$?
    case $rc in
      0) ready=1 ;;
      3)
        # CHE-364: a cold start often fails once then passes, so retry once after $5 s
        # (retry_pause), but only when the first try took under $4 s (retry_under); see the header.
        # A negative time (the clock stepped back) is not retried either.
        d=$(( $(date +%s) - t0 ))
        if [ "$d" -ge 0 ] && [ "$d" -lt "$4" ]; then
          sleep "$5"
          cheapshot warm; rc=$?
        fi
        # Remove the stamp only while it still holds the epoch this run wrote: a run that went long
        # may see a later prompt start its own warm-up and rewrite it, and that one is not ours.
        [ "$rc" = 0 ] && ready=1 || { [ "$(cat "$1/warm.stamp" 2>/dev/null)" = "$3" ] && rm -f "$1/warm.stamp"; } ;;
      *) cheapshot --json --no-ledger "$2" && ready=1 || rm -f "$1/warm.stamp" ;;
    esac
    # Before warm.pid goes, so a Read waiting on that pid finds the ready file.
    if [ -n "$6" ]; then
      if [ "$ready" = 1 ]; then rm -f "$1"/ready.* "$1"/tried.*; : > "$1/$6"
      elif [ "$7" = first ]; then : > "$1/tried.${6#ready.}"; fi
    fi
    [ "$(cat "$1/warm.pid" 2>/dev/null)" = "$$ $3" ] && rm -f "$1/warm.pid"
  ' sh "$dir" "$png" "$now" "$retry_under" "$retry_pause" "$(ready_name)" "${1:-}" </dev/null >/dev/null 2>&1 & ) </dev/null >/dev/null 2>&1
exit 0
