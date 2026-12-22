#!/bin/sh
# POSIX sh. The Codex plugin: manifests parse and say what Codex reads, the view_image hook is
# wired the way Ryan picked (matcher ^view_image$, 120 s, onFailure block), the MCP pin moves
# with mcp/package.json, and the hook tests pass under sh (and dash when it is installed).
set -e
cd "$(dirname "$0")/.."
command -v jq >/dev/null || { echo "jq is required (brew install jq)"; exit 1; }
m=.agents/plugins/marketplace.json
p=codex-plugin/plugin.json
h=codex-plugin/hooks/hooks.json
c=codex-plugin/mcp.json
s=codex-plugin/skills/cheapshot/SKILL.md
hook=codex-plugin/hooks/cheapshot-view-image.sh
for f in "$m" "$p" "$h" "$c"; do
  test -f "$f" || { echo "$f missing"; exit 1; }
  jq -e 'type == "object"' "$f" >/dev/null || { echo "$f is not a JSON object"; exit 1; }
done

# Marketplace: Codex reads .agents/plugins/marketplace.json first; source is a ./ path.
test "$(jq -r .name "$m")" = "all-caps-dev" || { echo "$m name must be all-caps-dev"; exit 1; }
test "$(jq -r '.plugins | length' "$m")" = 1 || { echo "$m must list exactly one plugin"; exit 1; }
test "$(jq -r '.plugins[0].name' "$m")" = "cheapshot" || { echo "$m plugin name must be cheapshot"; exit 1; }
test "$(jq -r '.plugins[0].source' "$m")" = "./codex-plugin" || { echo "$m source must be ./codex-plugin"; exit 1; }

# Plugin manifest: hooks are reached only through extensions."com.openai".hooks.
test "$(jq -r '."$schema"' "$p")" = "https://agent-plugins.org/schemas/1.0.0/plugin.schema.json" || { echo "$p \$schema changed"; exit 1; }
test "$(jq -r .name "$p")" = "cheapshot" || { echo "$p name must be cheapshot"; exit 1; }
jq -e '.version | test("^[0-9]+\\.[0-9]+\\.[0-9]+$")' "$p" >/dev/null || { echo "$p needs a semver version"; exit 1; }
test "$(jq -r '.extensions."com.openai".hooks' "$p")" = "./hooks/hooks.json" || { echo "$p must point extensions.\"com.openai\".hooks at ./hooks/hooks.json"; exit 1; }
if jq -e 'has("hooks")' "$p" >/dev/null; then echo "$p: a top-level hooks key is not read by Codex; use extensions.\"com.openai\".hooks"; exit 1; fi

# Hooks file: Codex rejects unknown top-level keys, and the hooks file must be a regular file.
test -f "$h" && test ! -L "$h" || { echo "$h must be a regular file, not a symlink"; exit 1; }
jq -e 'keys - ["description", "hooks"] == []' "$h" >/dev/null || { echo "$h top-level keys must be description and hooks only"; exit 1; }
jq -e '.hooks | keys == ["PreToolUse"]' "$h" >/dev/null || { echo "$h must register PreToolUse only"; exit 1; }
jq -e '.hooks.PreToolUse | length == 1 and .[0].matcher == "^view_image$" and (.[0].hooks | length == 1)' "$h" >/dev/null \
  || { echo "$h needs one PreToolUse group with matcher ^view_image$ and one handler"; exit 1; }
jq -e '.hooks.PreToolUse[0].hooks[0] | .type == "command" and .timeout == 120 and .onFailure == "block"' "$h" >/dev/null \
  || { echo "$h handler must be type command, timeout 120, onFailure block"; exit 1; }
test "$(jq -r '.hooks.PreToolUse[0].hooks[0].command' "$h")" = '"${PLUGIN_ROOT}"/hooks/cheapshot-view-image.sh' \
  || { echo "$h command must be \"\${PLUGIN_ROOT}\"/hooks/cheapshot-view-image.sh"; exit 1; }
test -x "$hook" || { echo "$hook is not executable"; exit 1; }
test -x codex-plugin/tests/test-hook.sh || { echo "codex-plugin/tests/test-hook.sh is not executable"; exit 1; }
head -n 2 "$hook" | grep -q '^# POSIX sh\.' || { echo "$hook must say # POSIX sh. on line 2"; exit 1; }
sh -n "$hook" || { echo "$hook does not parse under sh"; exit 1; }
# Codex rejects an ask decision outright; the hook must never be able to send one.
if grep -n '"ask"' "$hook"; then echo "$hook must not contain \"ask\""; exit 1; fi

# MCP server: an exact published version, the one mcp/package.json is at (as plugin/.mcp.json).
test "$(jq -r '.mcpServers.cheapshot.command' "$c")" = "npx" || { echo "$c must launch npx"; exit 1; }
want="cheapshot-mcp@$(jq -r .version mcp/package.json)"
jq -e --arg w "$want" '.mcpServers.cheapshot.args == ["-y", $w]' "$c" >/dev/null \
  || { echo "$c args must be [-y, $want], got $(jq -c '.mcpServers.cheapshot.args' "$c")"; exit 1; }
test "$(jq -r '.mcpServers.cheapshot.args[1]' "$c")" = "$(jq -r '.mcpServers.cheapshot.args[1]' plugin/.mcp.json)" \
  || { echo "$c and plugin/.mcp.json must pin the same cheapshot-mcp"; exit 1; }

# Skill: named cheapshot, tells the user to trust the hook in /hooks, and never tells the model
# to run cheapshot allow or mask itself.
test -f "$s" || { echo "$s missing"; exit 1; }
sed -n 2p "$s" | grep -qx 'name: cheapshot' || { echo "$s frontmatter must start with name: cheapshot"; exit 1; }
grep -q '/hooks' "$s" || { echo "$s must tell the user to trust the hook in /hooks"; exit 1; }
grep -q 'cheapshot_ocr' "$s" || { echo "$s must name the cheapshot_ocr MCP tool"; exit 1; }

# Vendored Codex schemas: present and parse (scripts/codex-schema-drift.sh compares them).
for f in codex-plugin/tests/schema/pre-tool-use.command.input.schema.json codex-plugin/tests/schema/pre-tool-use.command.output.schema.json; do
  jq -e . "$f" >/dev/null || { echo "$f missing or not JSON"; exit 1; }
done

# No em dashes in the Codex plugin's prose.
if grep -rn "$(printf '\342\200\224')" codex-plugin .agents; then echo "em dash in codex-plugin/ or .agents/"; exit 1; fi

. scripts/lib-parallel.sh
start "hook tests, sh" env HOOK_SH=sh sh codex-plugin/tests/test-hook.sh
if command -v dash >/dev/null 2>&1; then
  start "hook tests, dash" env HOOK_SH=dash sh codex-plugin/tests/test-hook.sh
else
  echo "dash not installed: hook tests ran under sh only"
fi
# macOS /bin/sh is bash; on Linux CI sh is dash, so run bash too for the bash-only code (set -m).
if command -v bash >/dev/null 2>&1; then
  start "hook tests, bash" env HOOK_SH=bash sh codex-plugin/tests/test-hook.sh
fi
finish || exit 1
echo "ok: codex plugin"
