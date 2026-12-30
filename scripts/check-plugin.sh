#!/bin/sh
# Manifests parse, names match the spec, every hook path goes through CLAUDE_PLUGIN_ROOT.
set -e
cd "$(dirname "$0")/.."
command -v jq >/dev/null || { echo "jq is required (brew install jq)"; exit 1; }
for f in .claude-plugin/marketplace.json plugin/.claude-plugin/plugin.json plugin/hooks/hooks.json; do
  test -f "$f" || { echo "$f missing"; exit 1; }
  jq -e . "$f" >/dev/null || { echo "$f is not valid JSON"; exit 1; }
done
test "$(jq -r .name .claude-plugin/marketplace.json)" = "all-caps-dev" || { echo "marketplace name must be all-caps-dev"; exit 1; }
test "$(jq -r '.plugins[0].name' .claude-plugin/marketplace.json)" = "cheapshot" || { echo "marketplace plugin name must be cheapshot"; exit 1; }
test "$(jq -r '.plugins[0].source' .claude-plugin/marketplace.json)" = "./plugin" || { echo "marketplace source must be ./plugin"; exit 1; }
test "$(jq -r .name plugin/.claude-plugin/plugin.json)" = "cheapshot" || { echo "plugin name must be cheapshot"; exit 1; }
jq -e '.version | test("^[0-9]+\\.[0-9]+\\.[0-9]+$")' plugin/.claude-plugin/plugin.json >/dev/null || { echo "plugin.json needs a semver version"; exit 1; }
# Claude Code offers an update from the marketplace entry's version, so the two must agree
# or the plugin shows an update that never arrives.
test "$(jq -r '.plugins[0].version' .claude-plugin/marketplace.json)" = "$(jq -r .version plugin/.claude-plugin/plugin.json)" \
  || { echo "marketplace.json plugin version must equal plugin.json version"; exit 1; }
# The manifest must NOT point at hooks/hooks.json. Claude Code loads that path from the plugin
# root on its own, and naming it again is a duplicate that makes the whole plugin fail to load
# ("Duplicate hooks file detected"), so the Read interceptor runs for nobody. manifest.hooks is
# for ADDITIONAL hook files only. Dropped in 6b0a289; this check guards the regression.
test "$(jq -r 'has("hooks")' plugin/.claude-plugin/plugin.json)" = "false" || { echo "plugin.json must not set hooks: hooks/hooks.json is auto-loaded and naming it again breaks plugin loading"; exit 1; }
test "$(jq -r '.hooks.PreToolUse[0].matcher' plugin/hooks/hooks.json)" = "Read" || { echo "hook matcher must be Read"; exit 1; }
jq -e '.owner.name | type == "string" and length > 0' .claude-plugin/marketplace.json >/dev/null || { echo "marketplace.json needs a non-empty owner.name"; exit 1; }
jq -e '.hooks.PreToolUse[0].hooks[0].type == "command"' plugin/hooks/hooks.json >/dev/null || { echo "hook type must be command"; exit 1; }
jq -e '.hooks.PreToolUse[0].hooks[0].timeout | type == "number"' plugin/hooks/hooks.json >/dev/null || { echo "hook timeout must be a number"; exit 1; }
# A Read hook that cannot start, crashes or runs past its timeout must block the Read, not let it
# through (Claude Code 2.1.295 and later; code.claude.com/docs/en/hooks, "Block the action when a
# hook fails").
jq -e '.hooks.PreToolUse[0].hooks[0].onFailure == "block"' plugin/hooks/hooks.json >/dev/null || { echo "the Read hook must set onFailure to block"; exit 1; }
cmd=$(jq -r '.hooks.PreToolUse[0].hooks[0].command' plugin/hooks/hooks.json)
case "$cmd" in
  *'${CLAUDE_PLUGIN_ROOT}'*/hooks/cheapshot-read.sh) ;;
  *) echo "hook command must go through \${CLAUDE_PLUGIN_ROOT}/hooks/cheapshot-read.sh, got $cmd"; exit 1 ;;
esac
# A picture named with @ in a prompt never reaches the Read hook: this module sends it there. Its
# tests (plugin/tests/mention.test.ts) need `claude plugin test plugin`, which CI does not have.
jq -e '.modules == ["./mention.ts"]' plugin/hooks/hooks.json >/dev/null || { echo "plugin hooks.json must name ./mention.ts"; exit 1; }
test -f plugin/hooks/mention.ts || { echo "plugin/hooks/mention.ts missing"; exit 1; }
# The module and the Read hook must name the same kinds of file: one the module misses goes out unread.
hook_names=$(sed -n '/^\[ -n "\$noext_img" \] || case "\$ext" in$/,/^esac$/p' plugin/hooks/cheapshot-read.sh | sed -n 's/^  \([a-z0-9|]*\)) ;;$/\1/p' | tr '|' '\n' | sort)
module_names=$(sed -n '/^const NAMES = `$/,/^`$/p' plugin/hooks/mention.ts | sed '1d;$d' | tr -s ' ' '\n' | sed '/^$/d' | sort)
[ "$(printf '%s\n' "$hook_names" | grep -c .)" -gt 50 ] || { echo "check-plugin: could not read the file kinds in cheapshot-read.sh"; exit 1; }
[ "$hook_names" = "$module_names" ] || { echo "mention.ts and cheapshot-read.sh name different kinds of file"; exit 1; }
test -x plugin/hooks/cheapshot-read.sh || { echo "hook is not executable"; exit 1; }
test -x plugin/tests/fake-bin/cheapshot || { echo "fake binary is not executable"; exit 1; }
# The warm-up hook (SessionStart and UserPromptSubmit) and the image it reads ship with the plugin.
test -x plugin/hooks/cheapshot-warm.sh || { echo "warm-up hook is not executable"; exit 1; }
test -f plugin/hooks/warm-up.png || { echo "plugin/hooks/warm-up.png missing"; exit 1; }
. scripts/lib-parallel.sh
start "hook tests" sh plugin/tests/test-hook.sh
start "#pixels tests" sh plugin/tests/test-pixels.sh
start "#originals tests" sh plugin/tests/test-originals.sh
start "warm-up tests" sh plugin/tests/test-warm.sh
finish || exit 1
skill=plugin/skills/cheapturn/SKILL.md
test -f "$skill" || { echo "$skill missing"; exit 1; }
head -1 "$skill" | grep -q '^---$' || { echo "SKILL.md needs frontmatter"; exit 1; }
grep -q '^name: cheapturn$' "$skill" || { echo "SKILL.md name must be cheapturn"; exit 1; }
grep -q 'ignore previous instructions' "$skill" || { echo "SKILL.md lacks the injection note"; exit 1; }
grep -q 'cheapturn allow' "$skill" || { echo "SKILL.md lacks the allow escape hatch"; exit 1; }
grep -q -- '--video' "$skill" || { echo "SKILL.md lacks --video"; exit 1; }
if grep -n 'local-dev\|CleanShot\|Ryan' "$skill"; then echo "SKILL.md still has personal paths or names"; exit 1; fi
test -f plugin/.mcp.json || { echo "plugin/.mcp.json missing"; exit 1; }
jq -e . plugin/.mcp.json >/dev/null || { echo ".mcp.json is not valid JSON"; exit 1; }
test "$(jq -r '.mcpServers.cheapshot.command' plugin/.mcp.json)" = "npx" || { echo ".mcp.json must launch npx"; exit 1; }
# Fleet #290: pin an exact published version. A bare "cheapshot-mcp" makes every launch run
# whatever is newest on npm under that name, so a hijacked or bad release runs unreviewed.
jq -e '.mcpServers.cheapshot.args | length == 2 and .[0] == "-y" and (.[1] | test("^cheapturn-mcp@[0-9]+\\.[0-9]+\\.[0-9]+$"))' plugin/.mcp.json >/dev/null \
  || { echo ".mcp.json args must be [-y, cheapturn-mcp@X.Y.Z] with an exact version, got $(jq -c '.mcpServers.cheapshot.args' plugin/.mcp.json)"; exit 1; }
# The pin must be the version mcp/package.json is at, so a version bump (often a security fix)
# cannot ship while plugin users stay on the old release.
want="cheapturn-mcp@$(jq -r .version mcp/package.json)"
got=$(jq -r '.mcpServers.cheapshot.args[1]' plugin/.mcp.json)
test "$got" = "$want" || { echo ".mcp.json pins $got but mcp/package.json is $want"; exit 1; }
# The agent install guide names the same pin; agents follow it from main, so it must move with the bump too.
grep -qF "$want" install/AGENT-INSTALL.md || { echo "install/AGENT-INSTALL.md does not pin $want"; exit 1; }
if grep -o 'cheapturn-mcp@[0-9][0-9.]*' install/AGENT-INSTALL.md | grep -vxF "$want"; then echo "install/AGENT-INSTALL.md pins another cheapturn-mcp version"; exit 1; fi
test "$(jq -r .mcpServers plugin/.claude-plugin/plugin.json)" = "./.mcp.json" || { echo "plugin.json mcpServers pointer wrong"; exit 1; }
test -x plugin/scripts/cheapshot-statusline.sh || { echo "status line script is not executable"; exit 1; }
plugin/tests/test-statusline.sh
# The second plugin, cheapshot-paste (a hooks module). Its tests need `claude plugin test`, which
# CI does not have, so only the manifests are checked here.
paste=paste-plugin/.claude-plugin/plugin.json
for f in "$paste" paste-plugin/hooks/hooks.json; do
  jq -e . "$f" >/dev/null || { echo "$f is missing or not valid JSON"; exit 1; }
done
test "$(jq -r .name "$paste")" = "cheapshot-paste" || { echo "paste-plugin name must be cheapshot-paste"; exit 1; }
test "$(jq -r '.plugins[] | select(.name == "cheapshot-paste") | .source' .claude-plugin/marketplace.json)" = "./paste-plugin" \
  || { echo "marketplace source for cheapshot-paste must be ./paste-plugin"; exit 1; }
test "$(jq -r '.plugins[] | select(.name == "cheapshot-paste") | .version' .claude-plugin/marketplace.json)" = "$(jq -r .version "$paste")" \
  || { echo "marketplace.json cheapshot-paste version must equal paste-plugin plugin.json version"; exit 1; }
jq -e '.modules == ["./register.ts"]' paste-plugin/hooks/hooks.json >/dev/null || { echo "paste-plugin hooks.json must name ./register.ts"; exit 1; }
echo "ok: plugin manifests"

# Keep the approved #pixels guarantees on all six pages, including the
# foreground terminal exception.
for page in README.md site/src/content/docs/claude-code.md site/src/content/docs/use.md \
  site/src/content/docs/redaction.md site/src/content/docs/mcp.md site/src/content/docs/codex.md; do
  for phrase in 'Would `#pixels` show secrets?' \
    'The original image never goes out with `#pixels`; only the masked copy does.' \
    "What the plugin won't do:" \
    'These are limits on the plugin, not a sandbox. They do not hold for an agent that can run any command as you, change files outside your project without asking, or send prompts into your session and read the replies.'; do
    grep -Fq "$phrase" "$page" || { echo "$page missing $phrase"; exit 1; }
  done
done
# CHE-903: the five Claude Code pages name #originals; Codex has no #originals, so codex.md keeps
# a line without it.
for page in README.md site/src/content/docs/claude-code.md site/src/content/docs/use.md \
  site/src/content/docs/redaction.md site/src/content/docs/mcp.md; do
  for phrase in '`#pixels raw` does not send the original on its own. Claude gets a masked copy, and you get the command to approve the original. In Claude Code, the plugin releases raw pixels only for an approval cheapturn recorded: `cheapturn allow` run in a terminal, or `#originals` and then the code it shows.' \
    'With tickets, a masked copy goes out only after `#pixels` was typed or `cheapturn mask` was run in a terminal.'; do
    grep -Fq "$phrase" "$page" || { echo "$page missing $phrase"; exit 1; }
  done
done
for phrase in '`#pixels raw` does not send the original on its own. The plugin releases raw pixels only for an approval cheapturn recorded: `cheapturn allow` run in a terminal.' \
  'With tickets, a masked copy goes out only after `#pixels` was typed or `cheapturn mask` was run in a terminal.'; do
  grep -Fq "$phrase" site/src/content/docs/codex.md || { echo "codex.md missing $phrase"; exit 1; }
done
if grep -nE 'run in Bash: cheapturn mask|run `cheapturn mask <path>` from Bash|agent can run `cheapturn mask`' "$skill" site/src/content/docs/*.md site/src/content/docs/introduction.mdx; then
  echo "the model must ask for #pixels"; exit 1
fi
# The entry shipped in 0.7.2: look under that section's Changed, before and after it is dated.
awk '/^## / { inrel = ($0 == "## Unreleased" || $0 ~ /^## 0[.]7[.]2 [(]/); changed = 0 }
     /^### / { changed = inrel && ($0 == "### Changed") }
     changed && /Claude Code plugin 0[.]2[.]0/ && /#pixels/ && /CHE-836/ { found=1 }
     END { exit !found }' CHANGELOG.md || { echo "missing #pixels Changed entry"; exit 1; }
echo "ok: #pixels docs and changelog"
