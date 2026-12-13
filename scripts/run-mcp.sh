#!/bin/sh
# Thin-PATH MCP launcher for GUI apps (CHE-825). Antigravity Desktop and ChatGPT Desktop start
# MCP servers with a PATH that lacks the Homebrew folders, so a bare `npx cheapshot-mcp@X.Y.Z`
# fails there. This script takes the exact npm pin as its one argument, adds the Homebrew folders
# that are missing from PATH in front of it (a folder already on PATH keeps its place, so the
# caller's order wins when it has one; original order kept after them), and execs
# `npx -y <pin>` so the MCP stdio stream is the npx process's own, with stdin, stdout and stderr
# untouched.
#
# Usage: /bin/sh run-mcp.sh cheapshot-mcp@X.Y.Z
#   The pin must be cheapshot-mcp@ followed by three dot-separated runs of digits, each 1 to 9
#   digits with no leading zero (a lone 0 is fine). A missing or
#   extra argument, @latest, a range such as ^0.1.7, ~0.1.7, 0.1.x or >=0.1.7, a tag, another
#   package or a wrong part count prints one line on stderr and exits 2 before npx runs.
#   CHEAPSHOT_MCP_PATH_PREPEND overrides the folders to prepend (colon list, default
#   /opt/homebrew/bin:/usr/local/bin).
#   With no npx on the final PATH it prints one line naming `brew install node` and exits 127.
#
# The pin is an argument, never a constant here, so the 0.1.7 release lane's pin edits do not
# touch this file.
set -u
# No globbing anywhere below: every list here is split on ':' by hand, so a folder name that
# holds '*' or '?' stays literal.
set -f

prog=${0##*/}

# One line on stderr, then exit. Every unprintable byte in the message, a newline in the pin
# included, becomes '?', so the message stays one line.
die() {
  printf '%s: %s\n' "$prog" "$(printf '%s' "$1" | tr -c '[:print:]' '?')" >&2
  exit "$2"
}

# Exactly one argument.
[ "$#" -eq 1 ] || die "usage: $prog cheapshot-mcp@X.Y.Z (one argument, digits only)" 2

pin=$1

# The pin must be cheapshot-mcp@ followed by exactly three dot-separated runs of digits. The
# prefix check comes first so a different package is refused before the version is looked at.
case $pin in
  cheapshot-mcp@*) version=${pin#cheapshot-mcp@} ;;
  *) die "bad package pin '$pin': want cheapshot-mcp@X.Y.Z with digits only" 2 ;;
esac
# Nothing but digits and dots may follow the '@': this refuses @latest, ^0.1.7, ~0.1.7, 0.1.x,
# >=0.1.7 and a tag such as 0.1.7-beta in one test.
case $version in
  '' | *[!0-9.]*) die "bad package pin '$pin': want cheapshot-mcp@X.Y.Z with digits only" 2 ;;
esac
# Count the dot-separated runs and refuse an empty one, which catches '.0.1', '0..1' and '0.1.'.
parts=0
rest=$version
while :; do
  part=${rest%%.*}
  [ -n "$part" ] || die "bad package pin '$pin': want cheapshot-mcp@X.Y.Z with digits only" 2
  # npm reads a part past the safe-integer limit as a dist-tag, and a leading zero as a loose
  # version, so cap each part at 9 digits and refuse a leading zero (bot review fix).
  [ "${#part}" -le 9 ] || die "bad package pin '$pin': want cheapshot-mcp@X.Y.Z with digits only" 2
  case $part in
    0?*) die "bad package pin '$pin': want cheapshot-mcp@X.Y.Z with digits only" 2 ;;
  esac
  parts=$((parts + 1))
  case $rest in
    *.*) rest=${rest#*.} ;;
    *) break ;;
  esac
done
[ "$parts" -eq 3 ] || die "bad package pin '$pin': want cheapshot-mcp@X.Y.Z with digits only" 2

# True when the folder is already an entry in the colon list, matched whole so /opt/homebrew/bin
# does not match /opt/homebrew/bin2.
on_path() {
  case ":$2:" in
    *":$1:"*) return 0 ;;
    *) return 1 ;;
  esac
}

orig=${PATH-}
prepend=${CHEAPSHOT_MCP_PATH_PREPEND:-/opt/homebrew/bin:/usr/local/bin}

# Build the leading part from the folders that are not on PATH yet, in their given order. Each
# folder added is checked against the original PATH and the folders already added, so a folder
# listed twice, or already on PATH, is added at most once.
lead=
rest=$prepend
while :; do
  dir=${rest%%:*}
  if [ -n "$dir" ] && ! on_path "$dir" "$orig:$lead"; then
    if [ -n "$lead" ]; then
      lead=$lead:$dir
    else
      lead=$dir
    fi
  fi
  case $rest in
    *:*) rest=${rest#*:} ;;
    *) break ;;
  esac
done

# A trailing colon in PATH means the current folder, so an empty original PATH gets no colon.
if [ -z "$lead" ]; then
  PATH=$orig
elif [ -z "$orig" ]; then
  PATH=$lead
else
  PATH=$lead:$orig
fi
export PATH

# No npx on the final PATH: say how to get one, one line, and exit 127.
if ! command -v npx >/dev/null 2>&1; then
  printf '%s: npx not found on PATH: install Node with: brew install node\n' "$prog" >&2
  exit 127
fi

# exec, so the MCP stdio stream belongs to the npx process itself and nothing here stays in
# between; no subshell, no redirection.
exec npx -y "$pin"
