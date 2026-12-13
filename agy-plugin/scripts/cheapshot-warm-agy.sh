#!/bin/sh
# cheapshot warm-up hook for Google Antigravity (agy): SessionStart. POSIX sh.
#
# Starts `cheapshot warm` in the background (every stream on /dev/null, so this returns at once)
# so macOS Vision has its models loaded before the first image read, then prints one JSON object:
#   - {} when the binary and jq are there: nothing is injected, the user and the model see nothing.
#   - When the binary or jq is missing (so reads will be blocked), one systemMessage step in the
#     exact shape of the hooks.md:303-312 example (agy 1.5.30), so the agent can tell the user
#     what to install.
# No metadata.user_markdown: the 2026-12-10 live test on agy 1.5.28 showed that shape
# (systemMessage "" plus metadata) panic in the hook caller ("type mismatch: cannot convert
# string to message"), so the metadata was dropped. Both replies here ran live on agy 1.5.30
# with no error (2026-12-13 retest, tests/SOURCE.md). Always exit 0 with valid JSON: the reply
# strings are fixed, so jq is not needed.
#
# Throttle, as in the Claude Code plugin's warm-up hook: at most one warm-up every 90 s per user,
# shared through "$TMPDIR/cheapshot-<uid>/warm.stamp" (the same stamp and warm.pid, so the two
# plugins do not double up). The folder is made 0700; a folder that is a link or not ours skips the warm-up.
# On a fast exit 3 (a cold Vision start that failed once) the run waits 2 s and tries once more.
# CHEAPSHOT_NO_WARM=1 skips the warm-up but still replies. stdin (the SessionStart input) is not
# needed and not read.

# A problem the agent should pass on: $1 must hold no double quote or backslash (callers pass
# literals).
problem() {
  printf '{"injectSteps":[{"systemMessage":{"systemMessage":"%s"}}]}\n' "$1"
  exit 0
}

# The binary, found the way the read hook finds it.
bin=
# A relative CHEAPSHOT_BIN is ignored: the warm-up runs it from the stamp folder.
case "${CHEAPSHOT_BIN:-}" in /*) ;; *) CHEAPSHOT_BIN= ;; esac
if [ -n "${CHEAPSHOT_BIN:-}" ] && [ -f "$CHEAPSHOT_BIN" ] && [ -x "$CHEAPSHOT_BIN" ]; then
  bin=$CHEAPSHOT_BIN
else
  b=$(command -v cheapshot 2>/dev/null)
  case "$b" in /*) [ -x "$b" ] && bin=$b ;; esac
  if [ -z "$bin" ] && [ "${CHEAPSHOT_TEST_NO_BREW:-0}" != 1 ]; then
    for b in /opt/homebrew/bin/cheapshot /usr/local/bin/cheapshot; do
      [ -x "$b" ] && { bin=$b; break; }
    done
  fi
fi

[ -n "$bin" ] || problem "cheapshot plugin: the cheapshot binary was not found, so image and PDF reads are blocked, not read. Tell the user to install it: brew install all-caps-dev/tap/cheapshot"
command -v jq >/dev/null 2>&1 || problem "cheapshot plugin: jq was not found, so every read_file is blocked while this plugin is on. Tell the user to install it: brew install jq"

warm() {
  [ "${CHEAPSHOT_NO_WARM:-0}" = 1 ] && return 0
  unset CHEAPSHOT_READ_BUDGET
  base=${TMPDIR:-/tmp}
  dir="${base%/}/cheapshot-$(id -u)"
  mkdir -m 700 "$dir" 2>/dev/null
  # shellcheck disable=SC3067  # test -O: owned by us (bash and dash both have it)
  { [ -d "$dir" ] && [ ! -L "$dir" ] && [ -O "$dir" ]; } || return 0
  stamp="$dir/warm.stamp"
  every=90
  now=$(date +%s)
  last=$(cat "$stamp" 2>/dev/null)
  case "$last" in
    ''|0*|*[!0-9]*) ;;
    *) [ "$last" -le "$now" ] && [ $((now - last)) -lt "$every" ] && return 0 ;;
  esac
  { printf '%s\n' "$now" > "$stamp"; } 2>/dev/null || return 0
  # The subshell's job is reparented when the subshell exits, and every stream is /dev/null, so
  # agy is never held open by it. A failed warm-up removes the stamp (only while it is still this
  # run's), so the next session tries again. While it runs, warm.pid beside the stamp holds
  # "<pid> <stamp epoch>", written by the background sh itself, exactly as the Claude Code
  # plugin's warm-up hook writes it, so that plugin's Read hook waits for an agy-started warm-up
  # instead of running a second cold read. The run removes it at the end, only if it still holds
  # this run's line.
  ( sh -c '
      cd "$1" || exit 0
      { printf "%s %s\n" "$$" "$3" > "$1/warm.pid"; } 2>/dev/null
      t0=$(date +%s)
      "$2" warm; rc=$?
      if [ "$rc" = 3 ]; then
        d=$(( $(date +%s) - t0 ))
        if [ "$d" -ge 0 ] && [ "$d" -lt 20 ]; then sleep 2; "$2" warm; rc=$?; fi
      fi
      [ "$rc" = 0 ] || { [ "$(cat "$1/warm.stamp" 2>/dev/null)" = "$3" ] && rm -f "$1/warm.stamp"; }
      [ "$(cat "$1/warm.pid" 2>/dev/null)" = "$$ $3" ] && rm -f "$1/warm.pid"
    ' sh "$dir" "$bin" "$now" </dev/null >/dev/null 2>&1 & ) </dev/null >/dev/null 2>&1
  return 0
}
warm

printf '{}\n'
