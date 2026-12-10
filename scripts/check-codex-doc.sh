#!/bin/sh
# The Codex page, and the Codex snippet on the MCP page, carry the setup that keeps pixels out.
# Each toml block in those two files must hold, inside its own tables (not just somewhere in the
# prose): one [features] table with view_image = false, and one [mcp_servers.cheapshot] table
# with a command, numeric startup and tool timeouts and one exactly pinned cheapshot-mcp. The pin
# is bumped in the mcp release PR, so this check fails on purpose until mcp/package.json reaches
# that version.
set -e
cd "$(dirname "$0")/.."
files="site/src/content/docs/codex.md site/src/content/docs/mcp.md"
for f in $files; do test -f "$f" || { echo "$f missing"; exit 1; }; done
pkg=$(sed -n 's/^ *"version": *"\([^"]*\)".*/\1/p' mcp/package.json | head -1)
test -n "$pkg" || { echo "mcp/package.json has no version"; exit 1; }
# awk (POSIX, so mawk in CI and BWK awk on macOS agree) walks every fenced block. A fence opens
# with three or more backticks or tildes, may be indented (inside a list item), and counts as
# toml when its info string starts with toml in any case, whatever follows (title="..."). It
# closes on a run of the same character at least as long. Inside a toml block it tracks the
# current [table] and prints one error line per problem, prefixed with the file name. A pin is
# whatever follows cheapshot-mcp@ up to the closing quote, so @latest, a missing pin or a
# prerelease is compared whole against mcp/package.json.
# shellcheck disable=SC2086 # $files is a fixed list of paths without spaces
errs=$(awk -v pkg="$pkg" '
  function err(msg) { print FILENAME ": toml block " n ": " msg }
  function done_block() {
    if (nf != 1) err("want one [features] table, found " nf)
    if (ns != 1) err("want one [mcp_servers.cheapshot] table, found " ns)
    if (vi != 1 || vbad) err("want one view_image = false under [features]")
    if (!cmd) err("no command under [mcp_servers.cheapshot]")
    if (!st) err("no numeric startup_timeout_sec under [mcp_servers.cheapshot]")
    if (!tt) err("no numeric tool_timeout_sec under [mcp_servers.cheapshot]")
    if (pins != 1) err("want one cheapshot-mcp pin in args, found " pins)
  }
  function done_file() {
    if (inf && toml) print prev ": toml block " n ": no closing fence"
    if (prev != "" && !n) print prev ": no toml block"
  }
  # A run of fence characters only, nothing else on the line: the closing fence.
  function closes(line,   t, u) {
    t = line; gsub(/^[ \t]+/, "", t); gsub(/[ \t]+$/, "", t)
    u = t; gsub(fch, "", u)
    return u == "" && length(t) >= flen
  }
  FNR == 1 { done_file(); prev = FILENAME; n = 0; inf = 0; toml = 0 }
  inf && closes($0) { if (toml) done_block(); inf = 0; toml = 0; next }
  !inf && match($0, /^[ \t]*(```+|~~~+)/) {
    f = substr($0, RSTART, RLENGTH); info = tolower(substr($0, RSTART + RLENGTH))
    gsub(/[ \t]/, "", f); gsub(/^[ \t]+/, "", info)
    fch = substr(f, 1, 1); flen = length(f); inf = 1
    toml = (info ~ /^toml([ \t].*)?$/)
    if (toml) { n++; tbl = ""; nf = ns = vi = vbad = cmd = st = tt = pins = 0 }
    next
  }
  !toml { next }
  /^[ \t]*\[/ {
    t = $0; gsub(/[ \t]/, "", t); gsub(/\[/, "", t); gsub(/\]/, "", t); tbl = t
    if (tbl == "features") nf++
    if (tbl == "mcp_servers.cheapshot") ns++
    next
  }
  tbl == "features" && /^[ \t]*view_image[ \t]*=/ {
    vi++
    if ($0 !~ /^[ \t]*view_image[ \t]*=[ \t]*false[ \t]*$/) vbad = 1
  }
  tbl == "mcp_servers.cheapshot" && /^[ \t]*command[ \t]*=[ \t]*"[^"]+"[ \t]*$/ { cmd = 1 }
  tbl == "mcp_servers.cheapshot" && /^[ \t]*startup_timeout_sec[ \t]*=[ \t]*[0-9]+(\.[0-9]+)?[ \t]*$/ { st = 1 }
  tbl == "mcp_servers.cheapshot" && /^[ \t]*tool_timeout_sec[ \t]*=[ \t]*[0-9]+(\.[0-9]+)?[ \t]*$/ { tt = 1 }
  tbl == "mcp_servers.cheapshot" && /cheapshot-mcp/ {
    s = $0
    while (match(s, /cheapshot-mcp[^"]*"/)) {
      m = substr(s, RSTART, RLENGTH - 1); s = substr(s, RSTART + RLENGTH)
      pins++
      if (m != "cheapshot-mcp@" pkg) err(m " is not cheapshot-mcp@" pkg)
    }
  }
  END { done_file() }
' $files)
test -z "$errs" || { echo "$errs"; exit 1; }
echo "ok: Codex config blocks in codex.md and mcp.md, cheapshot-mcp pin $pkg"
