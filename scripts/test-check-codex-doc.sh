#!/bin/sh
# Tests for scripts/check-codex-doc.sh (CHE-888): every arm of the Codex/MCP toml gate, each in a
# throwaway tree holding a copy of the gate, a fixture mcp/package.json and two fixture site pages.
# The gate cds to the parent of its own directory, so each case runs the copy by absolute path.
# See scripts/check-codex-doc.sh for the gate itself.
set -e
# CDPATH could make `cd` print a path or land in another tree; clear it before the first cd.
unset CDPATH
root=$(cd "$(dirname "$0")/.." && pwd)
target="$root/scripts/check-codex-doc.sh"
[ -f "$target" ] || { echo "FAIL: $target missing"; exit 1; }

work=$(mktemp -d)
# Remove the temp trees on every exit; the guard stops an empty $work from reaching rm.
trap 'rm -rf "${work:?}"' EXIT
# dash (/bin/sh on Ubuntu) skips the EXIT trap when a signal kills it; turn signals into an exit.
trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM
fail=0

# The fixture version; the fixture pages pin cheapshot-mcp at it and package.json carries it.
pkgver=9.9.9

# page_good <file>: a site page with one good toml block, the setup the gate accepts.
page_good() {
  cat > "$1" <<EOF
# Page

Prose about the setup.

\`\`\`toml
[features]
view_image = false

[mcp_servers.cheapshot]
command = "npx"
startup_timeout_sec = 30
tool_timeout_sec = 60
args = ["-y", "cheapshot-mcp@$pkgver"]
\`\`\`
EOF
}

# mk_tree <name>: a throwaway tree with the gate copy, a fixture package.json and two good pages.
mk_tree() {
  t="$work/$1"
  mkdir -p "$t/scripts" "$t/mcp" "$t/site/src/content/docs"
  cp "$target" "$t/scripts/check-codex-doc.sh"
  printf '{\n  "name": "cheapshot-mcp",\n  "version": "%s"\n}\n' "$pkgver" > "$t/mcp/package.json"
  page_good "$t/site/src/content/docs/codex.md"
  page_good "$t/site/src/content/docs/mcp.md"
  echo "$t"
}

# rewrite <file> <sed expression>: one in-place substitution without GNU-only sed -i.
rewrite() {
  sed "$2" "$1" > "$1.new"
  mv "$1.new" "$1"
}

# expect <want exit> <label> <tree> <fragment of the printed error>
# Runs the gate copy in the tree, checks the exit status and the printed line.
expect() {
  want=$1; label=$2; tree=$3; needle=$4
  got=0
  out=$(sh "$tree/scripts/check-codex-doc.sh" 2>&1) || got=$?
  bad=
  [ "$got" -eq "$want" ] || bad="exit $got, want $want"
  case $out in
    *"$needle"*) ;;
    *) bad="${bad:+$bad; }no '$needle' in output" ;;
  esac
  if [ -z "$bad" ]; then
    echo "ok: $label"
  else
    echo "FAIL: $label: $bad: $out"
    fail=1
  fi
}

# Acceptance 1: the good tree passes and names the pin.
t=$(mk_tree good)
expect 0 "good tree passes" "$t" "ok: Codex config blocks in codex.md and mcp.md, cheapshot-mcp pin $pkgver"

# Acceptance 2: view_image = true under [features] fails.
t=$(mk_tree view-true)
rewrite "$t/site/src/content/docs/codex.md" 's/^view_image = false$/view_image = true/'
expect 1 "view_image = true fails" "$t" "want one view_image = false under [features]"

# Acceptance 3: a pin that differs from mcp/package.json fails and names both versions.
t=$(mk_tree pin-old)
rewrite "$t/site/src/content/docs/codex.md" "s/cheapshot-mcp@$pkgver/cheapshot-mcp@9.9.8/"
expect 1 "pin differs from package.json fails" "$t" "cheapshot-mcp@9.9.8 is not cheapshot-mcp@$pkgver"

# Acceptance 4: an @latest pin fails, since the pin must be exact.
t=$(mk_tree pin-latest)
rewrite "$t/site/src/content/docs/codex.md" "s/cheapshot-mcp@$pkgver/cheapshot-mcp@latest/"
expect 1 "@latest pin fails" "$t" "cheapshot-mcp@latest is not cheapshot-mcp@$pkgver"

# Acceptance 5: a page with no [features] table fails.
t=$(mk_tree no-features)
rewrite "$t/site/src/content/docs/codex.md" '/^\[features\]$/d'
rewrite "$t/site/src/content/docs/codex.md" '/^view_image = false$/d'
expect 1 "missing [features] table fails" "$t" "want one [features] table, found 0"

# Acceptance 6: a missing numeric timeout fails; both timeouts are checked.
t=$(mk_tree no-tool-timeout)
rewrite "$t/site/src/content/docs/codex.md" '/^tool_timeout_sec = /d'
expect 1 "missing tool_timeout_sec fails" "$t" "no numeric tool_timeout_sec under [mcp_servers.cheapshot]"

t=$(mk_tree no-startup-timeout)
rewrite "$t/site/src/content/docs/codex.md" '/^startup_timeout_sec = /d'
expect 1 "missing startup_timeout_sec fails" "$t" "no numeric startup_timeout_sec under [mcp_servers.cheapshot]"

# Acceptance 7: a page with no toml block fails, and a shell fence does not count as toml.
t=$(mk_tree no-toml)
cat > "$t/site/src/content/docs/codex.md" <<'EOF'
# Codex

Prose only, and a shell example.

```sh
echo hello
```
EOF
expect 1 "page with no toml block fails" "$t" "site/src/content/docs/codex.md: no toml block"

# Acceptance 8: an unclosed toml fence fails.
t=$(mk_tree unclosed)
cat > "$t/site/src/content/docs/codex.md" <<EOF
# Codex

\`\`\`toml
[features]
view_image = false

[mcp_servers.cheapshot]
command = "npx"
startup_timeout_sec = 30
tool_timeout_sec = 60
args = ["-y", "cheapshot-mcp@$pkgver"]
EOF
expect 1 "unclosed toml fence fails" "$t" "site/src/content/docs/codex.md: toml block 1: no closing fence"

# The second page is walked too: a bad pin in mcp.md fails under that file name.
t=$(mk_tree mcp-pin)
rewrite "$t/site/src/content/docs/mcp.md" "s/cheapshot-mcp@$pkgver/cheapshot-mcp@latest/"
expect 1 "bad pin in mcp.md fails" "$t" "site/src/content/docs/mcp.md: toml block 1: cheapshot-mcp@latest is not cheapshot-mcp@$pkgver"

[ "$fail" -eq 0 ] || exit 1
echo "test-check-codex-doc.sh: ok"
