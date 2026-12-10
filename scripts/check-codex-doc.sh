#!/bin/sh
# The Codex page, and the Codex snippet on the MCP page, carry the setup that keeps pixels out.
# Each ```toml block in those two files must hold, inside its own tables (not just somewhere in
# the prose): view_image = false under [features], both timeouts and one exactly pinned
# cheapshot-mcp under [mcp_servers.cheapshot]. The pin is bumped in the mcp release PR, so this
# check fails on purpose until mcp/package.json reaches that version.
set -e
cd "$(dirname "$0")/.."
files="site/src/content/docs/codex.md site/src/content/docs/mcp.md"
for f in $files; do test -f "$f" || { echo "$f missing"; exit 1; }; done
pkg=$(sed -n 's/^ *"version": *"\([^"]*\)".*/\1/p' mcp/package.json | head -1)
test -n "$pkg" || { echo "mcp/package.json has no version"; exit 1; }
# awk walks each toml fence, tracks the current [table], and prints one error line per problem,
# prefixed with the file name. A fence may be indented (inside a list item) and may carry
# Expressive Code meta after the language (title="..."), so both still count as toml blocks.
# A pin is whatever follows cheapshot-mcp@ up to the closing quote, so @latest, a missing pin or
# a prerelease is compared whole against mcp/package.json.
# shellcheck disable=SC2086 # $files is a fixed list of paths without spaces
errs=$(awk -v pkg="$pkg" '
  function done_block() {
    if (!inb) return
    if (!vi) print FILENAME ": toml block " n ": no view_image = false under [features]"
    if (!st) print FILENAME ": toml block " n ": no startup_timeout_sec under [mcp_servers.cheapshot]"
    if (!tt) print FILENAME ": toml block " n ": no tool_timeout_sec under [mcp_servers.cheapshot]"
    if (pins != 1) print FILENAME ": toml block " n ": want one cheapshot-mcp pin in args, found " pins
  }
  function done_file() {
    if (inb) print prev ": toml block " n ": no closing fence"
    if (prev != "" && !n) print prev ": no toml block"
  }
  FNR == 1 { done_file(); prev = FILENAME; n = 0; inb = 0 }
  /^[ \t]*```toml([ \t].*)?$/ { n++; inb = 1; tbl = ""; vi = st = tt = pins = 0; next }
  /^[ \t]*```/ && inb { done_block(); inb = 0; next }
  !inb { next }
  /^[ \t]*\[/ { t = $0; gsub(/[ \t]/, "", t); gsub(/\[/, "", t); gsub(/\]/, "", t); tbl = t; next }
  tbl == "features" && /^[ \t]*view_image[ \t]*=[ \t]*false[ \t]*$/ { vi = 1 }
  tbl == "mcp_servers.cheapshot" && /^[ \t]*startup_timeout_sec[ \t]*=/ { st = 1 }
  tbl == "mcp_servers.cheapshot" && /^[ \t]*tool_timeout_sec[ \t]*=/ { tt = 1 }
  tbl == "mcp_servers.cheapshot" && /cheapshot-mcp/ {
    s = $0
    while (match(s, /cheapshot-mcp[^"]*"/)) {
      m = substr(s, RSTART, RLENGTH - 1); s = substr(s, RSTART + RLENGTH)
      pins++
      if (m != "cheapshot-mcp@" pkg) print FILENAME ": toml block " n ": " m " is not cheapshot-mcp@" pkg
    }
  }
  END { done_file() }
' $files)
test -z "$errs" || { echo "$errs"; exit 1; }
echo "ok: Codex config blocks in codex.md and mcp.md, cheapshot-mcp pin $pkg"
