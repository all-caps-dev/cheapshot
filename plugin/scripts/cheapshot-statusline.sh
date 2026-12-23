#!/bin/sh
# Claude Code status line segment. Reads the status JSON on stdin (unused), prints one line:
#   cheapshot: 41.2k saved
# from `cheapshot --ledger --json --days 7`. The number is `saved_real` (CHE-271): pixels really kept
# from the model, leaving out text a prompt hook added beside a pasted image (`--via prompt_hook`).
# It is used only when `percent_real` is there too, the same pair rule `cheapshot_ledger` uses, so
# the two surfaces agree; otherwise (an older binary, including a CHE-94 one with `saved_real` but no
# `percent_real`) the number is `saved`. Prints nothing when the binary is missing, fails or takes
# over 5 s, so the status line never shows an error or freezes. `--format N` prints the short form of N and exits, for tests.
set -u

short() {
  n=$1
  if [ "$n" -ge 1000000 ]; then
    awk -v n="$n" 'BEGIN { printf "%.1fM", n / 1000000 }'
  elif [ "$n" -ge 1000 ]; then
    awk -v n="$n" 'BEGIN { printf "%.1fk", n / 1000 }'
  else
    printf '%s' "$n"
  fi
}

if [ "${1:-}" = "--format" ]; then
  short "${2:-0}"; echo
  exit 0
fi

cat >/dev/null
command -v cheapshot >/dev/null 2>&1 || exit 0
command -v jq >/dev/null 2>&1 || exit 0
# macOS has no timeout(1). As in hooks/cheapshot-pixels.sh, perl sets the alarm and becomes the
# binary, so the alarm ends the binary itself, even when this script was already stopped. The outer
# redirect drops the shell's own "Alarm clock" notice. 5 s, not less: --ledger reads the whole ledger,
# about 0.5 s for 9,000 lines and 5 s for 90,000 on an M-series Mac.
{ out=$(perl -e 'alarm 5; exec @ARGV' cheapshot --ledger --json --days 7 2>/dev/null </dev/null) || exit 0; } 2>/dev/null
saved=$(printf '%s' "$out" | jq -r 'if .percent_real != null then (.saved_real // .saved // 0) else (.saved // 0) end')
case "$saved" in ''|*[!0-9]*) exit 0 ;; esac
echo "cheapshot: $(short "$saved") saved"
exit 0
