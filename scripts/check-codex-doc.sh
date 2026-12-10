#!/bin/sh
# The Codex page carries the setup that keeps pixels out. Each ```toml block on the page must
# hold, inside its own tables (not just somewhere in the prose): view_image = false under
# [features], both timeouts and one exactly pinned cheapshot-mcp under [mcp_servers.cheapshot].
# The pin is bumped in the mcp release PR, so this check fails on purpose until
# mcp/package.json reaches that version.
set -e
cd "$(dirname "$0")/.."
f=site/src/content/docs/codex.md
test -f "$f" || { echo "$f missing"; exit 1; }
pkg=$(sed -n 's/^ *"version": *"\([^"]*\)".*/\1/p' mcp/package.json | head -1)
test -n "$pkg" || { echo "mcp/package.json has no version"; exit 1; }
# awk walks each toml fence, tracks the current [table], and prints one error line per problem.
# A pin is whatever follows cheapshot-mcp@ up to the closing quote, so @latest, a missing pin or
# a prerelease is compared whole against mcp/package.json.
errs=$(awk -v pkg="$pkg" '
  function done_block() {
    if (!inb) return
    if (!vi) print "toml block " n ": no view_image = false under [features]"
    if (!st) print "toml block " n ": no startup_timeout_sec under [mcp_servers.cheapshot]"
    if (!tt) print "toml block " n ": no tool_timeout_sec under [mcp_servers.cheapshot]"
    if (pins != 1) print "toml block " n ": want one cheapshot-mcp pin in args, found " pins
  }
  /^```toml[ \t]*$/ { n++; inb = 1; tbl = ""; vi = st = tt = pins = 0; next }
  /^```/ && inb { done_block(); inb = 0; next }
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
      if (m != "cheapshot-mcp@" pkg) print "toml block " n ": " m " is not cheapshot-mcp@" pkg
    }
  }
  END { if (inb) print "toml block " n ": no closing fence"; if (!n) print "no toml block" }
' "$f")
test -z "$errs" || { echo "codex.md: $errs"; exit 1; }
echo "ok: codex page config and cheapshot-mcp pin $pkg"
