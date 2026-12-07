# Docs check: plugin manifest, .mcp.json and hooks.json against the plugin skill

Date: 2026-12-06. Tree: built on `origin/main` `6f0ac742`; reviewed against the current tree origin/main `e5a2ec19` (the five files read are unchanged between the two, so every line number holds). Read-only: no plugin file was changed.

Files read in full: `plugin/.claude-plugin/plugin.json`, `plugin/.mcp.json`, `plugin/hooks/hooks.json`, `plugin/skills/cheapshot/SKILL.md`, `.claude-plugin/marketplace.json`.

## Summary

The SKILL.md's claims about the plugin's hooks and MCP server are backed by the manifest and `hooks.json`. Three hooks are declared (`PreToolUse` on `Read`, `SessionStart`, `UserPromptSubmit`), one MCP server is declared through `plugin.json`'s `mcpServers` pointer and `.mcp.json`, and the skill is present at `plugin/skills/cheapshot/SKILL.md`.

No mismatch breaks a claim in the SKILL.md. The advisory gaps are: no manifest field declares the minimum cheapshot binary version the skill depends on; the marketplace description names only one of the three hooks; and the "No network" line does not cover the `npx` bootstrap of the MCP server.

TLDR: the manifest matches the skill's three hooks and its MCP server; the main gap is that no manifest field pins the cheapshot binary version the skill needs.

## Claims checked

One row per hook, server, skill and command the SKILL.md names, with the manifest or `hooks.json` line that defines it. The binary subcommands in the SKILL.md "Commands" block are listed separately because the manifest does not define them; they belong to the installed binary.

| Claim in SKILL.md | SKILL.md line | Manifest or hooks.json definition | Result |
|---|---|---|---|
| Read hook: `PreToolUse` on `Read`, image and PDF interception, `CHEAPSHOT_PASSTHROUGH`, `CHEAPSHOT_STRICT` | 20-24, 57-58 | `plugin/hooks/hooks.json:3` (`PreToolUse`), `:5` (`matcher: Read`), `:9` (`hooks/cheapshot-read.sh`), `:10` (`timeout: 120`) | Match. The 120 s timeout is above the skill's 30 s image and 100 s PDF budgets. The extension filter and the reply shape are in `hooks/cheapshot-read.sh`, not the manifest. |
| SessionStart warm-up hook, `CHEAPSHOT_NO_WARM` | 59 | `plugin/hooks/hooks.json:15` (`SessionStart`), `:20` (`cheapshot-warm.sh session`), `:21` (`timeout: 10`) | Match. |
| UserPromptSubmit warm-up hook, `CHEAPSHOT_NO_WARM` | 59 | `plugin/hooks/hooks.json:26` (`UserPromptSubmit`), `:31` (`cheapshot-warm.sh prompt`), `:32` (`timeout: 10`) | Match. |
| MCP server `cheapshot`, MCP tools, `raw` flag, `CHEAPSHOT_ALLOW_RAW` | 48, 60, 84-85 | `plugin/.claude-plugin/plugin.json:10` (`mcpServers: ./.mcp.json`), `plugin/.mcp.json:2-5` (server `cheapshot`, `npx -y cheapshot-mcp@0.1.4`) | Match. The 0.1.4 pin meets the skill's 0.1.3 minimum at line 60. See the version skew in Mismatches. |
| Skill `cheapshot` | 1-4 | `.claude-plugin/marketplace.json:9-11` (plugin `cheapshot`, source `./plugin`, description names a skill); file `plugin/skills/cheapshot/SKILL.md` | Match. The manifest does not list skills explicitly; Claude Code discovers `skills/<name>/SKILL.md`. |
| Setup command `brew install all-caps-dev/tap/cheapshot` | 16-18 | `plugin/.claude-plugin/plugin.json:3` (description repeats the same command) | Match. |

### Binary subcommands named in SKILL.md

The manifest, `.mcp.json` and `hooks.json` do not define these. Each is a command of the installed cheapshot binary, named in the skill for the agent to run.

| Command | SKILL.md line | Defined by |
|---|---|---|
| `cheapshot --all-rules shot.png` | 29 | installed binary; no manifest entry |
| `cheapshot --all-rules --json --stats shot.png` | 30 | installed binary; no manifest entry |
| `cheapshot --all-rules --newest ~/Desktop 2` | 31 | installed binary; no manifest entry |
| `cheapshot --all-rules --pages 3-5 report.pdf` | 32 | installed binary; no manifest entry |
| `cheapshot --all-rules --video screen.mp4` | 33 | installed binary; no manifest entry |
| `cheapshot --all-rules --text notes.txt` | 34 | installed binary; no manifest entry |
| `cheapshot --raw shot.png` | 35 | installed binary; no manifest entry |
| `cheapshot --ledger` | 36 | installed binary; no manifest entry |
| `cheapshot --ledger --by-mode` | 37 | installed binary; no manifest entry |
| `cheapshot --ledger --by-session` | 38 | installed binary; no manifest entry |
| `cheapshot mask shot.png` | 39 | installed binary; no manifest entry |
| `cheapshot allow /abs/path/shot.png` | 40 | installed binary; no manifest entry |
| `cheapshot --version` | 71 | installed binary; no manifest entry |
| `brew upgrade all-caps-dev/tap/cheapshot` | 72 | Homebrew; no manifest entry |
| `sh plugin/tests/test-hook.sh` | 167 | repo test script; no manifest entry |

## Mismatches

1. **Version numbers differ, by design (not a defect).** `plugin/.claude-plugin/plugin.json:4` and `.claude-plugin/marketplace.json:12` say `0.1.5`; `plugin/.mcp.json:5` pins `cheapshot-mcp@0.1.4`. The MCP package is versioned on its own: `mcp/package.json:3` is `0.1.4`, so the pin is the current MCP release, and it meets the skill's 0.1.3 minimum (line 60). The SKILL.md does not claim the two numbers match. Noted only so a reader does not mistake it for drift.
2. **No minimum binary version.** The SKILL.md depends on cheapshot 0.6.5 or later for `mask` (lines 39, 69-71) and `--all-rules` (lines 48-50) (there is no 0.6.1 release, `CHANGELOG.md:183`; main builds since #31 report 0.6.1), and 0.6.0 or later for `CHEAPSHOT_RULES` (line 61). `plugin/.claude-plugin/plugin.json:3` names the brew formula but no version. The skill documents the fallbacks for an older binary, so an old install degrades safely, but no manifest field tells a user the minimum.
3. **Marketplace description under-names the hooks.** `.claude-plugin/marketplace.json:11` says "PreToolUse hook on Read, a skill, and the cheapshot MCP server." `plugin/hooks/hooks.json` also declares `SessionStart` (`:15`) and `UserPromptSubmit` (`:26`). `plugin/.claude-plugin/plugin.json:3` says "Intercepts Read on images and PDFs" and omits both warm-up hooks. The SKILL.md's `CHEAPSHOT_NO_WARM` row (line 59) depends on them. Advisory, but the descriptions under-describe the plugin.
4. **"No network" does not cover the MCP bootstrap.** `plugin/skills/cheapshot/SKILL.md:10` says "No network, no API cost." The binary and the Read hook are local, but `plugin/.mcp.json:5` launches the MCP server with `npx -y cheapshot-mcp@0.1.4`, which can contact the npm registry on a cold cache. The claim holds for OCR, not for the MCP server's first fetch.

## Follow-ups

1. None for the version numbers: `plugin/.mcp.json:5` already pins the current MCP release (`mcp/package.json:3`, 0.1.4). When cheapshot-mcp releases, bump the pin with it.
2. Add the minimum cheapshot binary version to `plugin/.claude-plugin/plugin.json:3` or a README, for example "cheapshot 0.6.5 or later" (`--all-rules` first shipped in 0.6.5, `CHANGELOG.md:202`), and say which features need it.
3. Update `.claude-plugin/marketplace.json:11` and `plugin/.claude-plugin/plugin.json:3` to name all three hooks, or say "hooks" generically.
4. Reword `plugin/skills/cheapshot/SKILL.md:10` to scope "No network" to OCR, or pin or cache the MCP package so the claim holds on first run.
5. `plugin/scripts/cheapshot-statusline.sh` is undeclared on purpose: it is an opt-in status line the user copies and wires into their own `settings.json`, documented at `site/src/content/docs/claude-code.md:265-277` and tested by `plugin/tests/test-statusline.sh`. Optional: one line in the SKILL.md pointing at it.
6. If `plugin/hooks/hooks.json` is meant to be the single source of truth for intercepted file types, add a note that the `Read` matcher is broad and the extension list lives in `plugin/hooks/cheapshot-read.sh`. A reader of `hooks.json:5` alone would expect every `Read` to be intercepted.
7. Keep the binary subcommand list in `plugin/skills/cheapshot/SKILL.md:28-41` aligned with `cheapshot --help`; the manifest cannot check it.
