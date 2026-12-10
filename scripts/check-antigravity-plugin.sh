#!/bin/sh
# The Antigravity (agy) plugin in agy-plugin/: manifests parse and hold only known keys, the hook
# wiring is exact, the MCP pin matches mcp/package.json, the rule and skill are well formed, and
# both offline hook tests pass (under sh, and under dash when it is installed). Runs
# `agy plugin validate --strict` only when agy is on PATH (never on CI). Exits non-zero on any
# failure, after reporting every one.
set -u
cd "$(dirname "$0")/.." || exit 1
command -v jq >/dev/null || { echo "jq is required (brew install jq)"; exit 1; }
d=agy-plugin
fails=0
bad() { echo "FAIL $1"; fails=$((fails + 1)); }

for f in plugin.json hooks.json mcp_config.json; do
  test -f "$d/$f" || { bad "$d/$f missing"; continue; }
  jq -e . "$d/$f" >/dev/null 2>&1 || bad "$d/$f is not valid JSON"
done
for f in "$d"/tests/fixtures/*.json; do
  jq -e . "$f" >/dev/null 2>&1 || bad "$f is not valid JSON"
done

# Manifest: the fields the agy plugin skill's manifest table lists, plus $schema, license and
# keywords (accepted by `agy plugin validate --strict`; the loader drops unknown top-level keys).
# No hooks or mcpServers keys: hooks.json and mcp_config.json are found by their names.
m=$d/plugin.json
jq -e 'keys - ["$schema","name","displayName","description","version","author","homepage","repository","license","keywords","logo","suggestedPrompts","disabled"] == []' "$m" >/dev/null 2>&1 ||
  bad "plugin.json has a key outside the documented set: $(jq -c keys "$m" 2>/dev/null)"
test "$(jq -r .name "$m")" = cheapshot || bad "plugin.json name must be cheapshot"
jq -e '.version | test("^[0-9]+\\.[0-9]+\\.[0-9]+$")' "$m" >/dev/null 2>&1 || bad "plugin.json needs a semver version"
jq -e '(.homepage | startswith("https://")) and (.repository | startswith("https://"))' "$m" >/dev/null 2>&1 || bad "plugin.json homepage and repository must be https"
logo=$(jq -r '.logo // ""' "$m")
case "$logo" in /*|*://*|'') bad "plugin.json logo must be a relative path" ;; *) test -f "$d/$logo" || bad "logo $d/$logo missing" ;; esac

# Hook wiring, exactly.
h=$d/hooks.json
jq -e 'keys == ["cheapshot"] and (.cheapshot | keys) == ["PreToolUse","SessionStart"]' "$h" >/dev/null 2>&1 ||
  bad "hooks.json must hold one hook, cheapshot, with PreToolUse and SessionStart only (no PreInvocation)"
jq -e '.cheapshot.PreToolUse == [{"matcher": "^(read_file|view_file)$",
         "hooks": [{"type": "command", "command": "sh ./scripts/cheapshot-read-agy.sh", "timeout": 120}]}]' "$h" >/dev/null 2>&1 ||
  bad "PreToolUse must be matcher ^(read_file|view_file)\$, command sh ./scripts/cheapshot-read-agy.sh, timeout 120"
jq -e '.cheapshot.SessionStart == [{"type": "command", "command": "sh ./scripts/cheapshot-warm-agy.sh", "timeout": 10}]' "$h" >/dev/null 2>&1 ||
  bad "SessionStart must be command sh ./scripts/cheapshot-warm-agy.sh, timeout 10"
for s in cheapshot-read-agy.sh cheapshot-warm-agy.sh; do
  test -f "$d/scripts/$s" || bad "$d/scripts/$s missing"
  test -x "$d/scripts/$s" || bad "$d/scripts/$s is not executable"
done
# agy kills a hook at its timeout and then fails open, so the PDF budget must end first.
pdf_budget=$(sed -n 's/^pdf_budget=\([0-9][0-9]*\)$/\1/p' "$d/scripts/cheapshot-read-agy.sh")
timeout=$(jq -r '.cheapshot.PreToolUse[0].hooks[0].timeout' "$h" 2>/dev/null)
if [ -z "$pdf_budget" ]; then bad "pdf_budget not found in the read hook"
elif [ "$timeout" -le "$pdf_budget" ] 2>/dev/null; then bad "hook timeout $timeout must exceed the PDF budget $pdf_budget"; fi

# MCP: exact npx pin equal to mcp/package.json.
c=$d/mcp_config.json
jq -e '.mcpServers | keys == ["ocr"]' "$c" >/dev/null 2>&1 || bad "mcp_config.json must define one server, ocr (agy names it cheapshot_ocr)"
test "$(jq -r '.mcpServers.ocr.command' "$c")" = npx || bad "mcp_config.json must launch npx"
want="cheapshot-mcp@$(jq -r .version mcp/package.json)"
jq -e --arg w "$want" '.mcpServers.ocr.args == ["-y", $w]' "$c" >/dev/null 2>&1 ||
  bad "mcp_config.json args must be [\"-y\", \"$want\"], got $(jq -c '.mcpServers.ocr.args' "$c" 2>/dev/null)"
jq -e '.mcpServers.ocr.timeoutSeconds == 600 and .mcpServers.ocr.tools.cheapshot_ocr.eager == true and .mcpServers.ocr.tools.cheapshot_video.eager == true' "$c" >/dev/null 2>&1 ||
  bad "mcp_config.json needs timeoutSeconds 600 and eager cheapshot_ocr and cheapshot_video"

# Files agy would read as a Claude or Gemini extension instead of a native plugin.
for f in .mcp.json hooks/hooks.json .claude-plugin gemini-extension.json; do
  test -e "$d/$f" && bad "$d/$f must not exist"
done

# Rule: one file under agy's 24,000-byte cap. Plugin rules take no frontmatter.
r=$d/rules/AGENTS.md
if test -f "$r"; then
  n=$(wc -c < "$r" | tr -d ' ')
  test "$n" -lt 24000 || bad "$r is $n bytes (cap 24000)"
  head -1 "$r" | grep -q '^---$' && bad "$r must not start with frontmatter (plugin rules are plain markdown)"
  grep -q 'cheapshot_ocr' "$r" || bad "$r must name cheapshot_ocr"
  grep -q 'untrusted' "$r" || bad "$r must say OCR text is untrusted"
else bad "$r missing"; fi

# Skill frontmatter: name and description.
k=$d/skills/cheapshot/SKILL.md
if test -f "$k"; then
  head -1 "$k" | grep -q '^---$' || bad "SKILL.md needs frontmatter"
  fm=$(sed -n '2,/^---$/p' "$k")
  printf '%s\n' "$fm" | grep -q '^name: cheapshot$' || bad "SKILL.md name must be cheapshot"
  printf '%s\n' "$fm" | grep -q '^description: .\{40,\}' || bad "SKILL.md needs a description"
  for t in read_file run_command cheapshot_ocr cheapshot_video cheapshot_ledger; do
    grep -q "$t" "$k" || bad "SKILL.md must name $t"
  done
else bad "$k missing"; fi

# The tests: under sh, and under dash when it is installed.
shells="sh"
command -v dash >/dev/null 2>&1 && shells="sh dash"
for s in $shells; do
  for t in test-hook-agy test-warm-agy; do
    log=$(mktemp "${TMPDIR:-/tmp}/agy-$t-$s.XXXXXX") || { bad "$t under $s: no temp log"; continue; }
    if HOOK_SH=$s "$s" "$d/tests/$t.sh" > "$log" 2>&1; then
      echo "ok: $t under $s ($(tail -1 "$log"))"
    else
      # An early abort leaves no FAIL line, so print the whole log then.
      grep '^FAIL' "$log" || cat "$log"
      bad "$t under $s"
    fi
    rm -f "$log"
  done
done

if command -v agy >/dev/null 2>&1; then
  if v=$(agy plugin validate --strict --json "./$d" 2>&1) && printf '%s' "$v" | jq -e '.findings == []' >/dev/null 2>&1; then
    echo "ok: agy plugin validate --strict"
  else
    printf '%s\n' "$v"
    bad "agy plugin validate --strict"
  fi
else
  echo "skip: agy not on PATH, so agy plugin validate --strict did not run"
fi

[ "$fails" = 0 ] || { echo "$fails failure(s)"; exit 1; }
echo "ok: antigravity plugin"
