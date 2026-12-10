# Where the agy shapes come from

The fixtures in `fixtures/` are our own JSON, written to the shapes the agy docs describe. No
Google doc text is copied into this repo. Checked on 2026-12-10 against:

- agy version: 1.5.27 (`agy --version`)
- docs folder: `~/.gemini/antigravity-cli/builtin/skills/agy-customizations/docs/`
- plugin skill: `~/.gemini/antigravity-cli/builtin/skills/plugin/SKILL.md`
- sha256 of `hooks.md`: `4f1570f37b3dd0ce3058ac0bf66ed3f32d247be174be489fe99d0fa639086ad8`

`scripts/agy-schema-drift.sh` compares that sha256 with the installed copy. When it differs,
re-read the lines below and update this file, the fixtures and the hooks.

## Lines used

| Doc line | Used for |
|---|---|
| `hooks.md:15-16`, `:58-59` | `hooks.json` is keyed by hook name; named hooks merge per event |
| `hooks.md:85-106`, `:108-119` | `PreToolUse` is grouped with a regex `matcher`; `SessionStart` is flat; tool names come from step types (`view_file` is the doc's example) |
| `hooks.md:123-133` | `command` runs via `sh -c` in the folder holding `hooks.json`; `timeout` in seconds, default 30 |
| `hooks.md:135-140` | `PLUGIN_ROOT` is set but not substituted, so commands use relative paths |
| `hooks.md:149-158` | output is strict protojson; plugin `PreToolUse` hooks fail open but honour an explicit valid `decision` |
| `hooks.md:160-179` | common input fields: `conversationId`, `cwd` (the agent's, not the hook's), others |
| `hooks.md:189-226` | `PreToolUse` input `toolCall.{id,name,args}`, `stepIdx`; decisions `allow`, `deny`, `ask`, `force_ask` |
| `hooks.md:290-314` | `SessionStart` output `injectSteps` |
| `hooks.md:374-380` | `systemMessage.metadata.user_markdown` shows the user a line; empty `systemMessage` sends the model nothing |
| `hooks.md:471-479` | failures fail open; block with exit 0 and `{"decision":"deny"}` |
| `plugins.md:15-25` | plugin layout: `plugin.json`, `mcp_config.json`, `hooks.json`, `rules/AGENTS.md`, `skills/<name>/SKILL.md` |
| `plugins.md:54-57` | everything is ingested automatically; plugin tools may be namespaced |
| `plugins.md:61-70` | a native plugin must put `hooks.json` at its root |
| `mcp_servers.md:31-57` | `mcpServers` with `command` and `args` |
| `mcp_servers.md:88-91` | plugin MCP tools are prefixed or namespaced when needed |
| `rules.md:19-22`, `:33-35` | rule frontmatter optional; 24,000-byte cap per rule file |
| `skills.md:23-24`, `:49-54` | `SKILL.md` frontmatter needs `name` and `description` |
| plugin `SKILL.md:210-211` | plugin `rules/AGENTS.md` is plain markdown with no frontmatter, always on |
| plugin `SKILL.md:228-266` | manifest fields; unknown top-level fields are silently discarded |
| plugin `SKILL.md:304-306` | MCP server names are global |

## Not in the shipped docs

These come from the agy 1.5.27 binary's strings, `agy plugin validate --strict` (which accepted
them without a warning) or a reading of the public web docs. A live test on a Mac
has still to confirm them.

- The read tool's argument names `Path` and `AbsolutePath` (binary strings, web docs).
- Whether 1.5.27 calls the tool `read_file` or `view_file`; the matcher takes both.
- The MCP fields `timeoutSeconds` and `tools.<name>.eager`.
- The runtime server name `cheapshot_ocr` for server key `ocr` (plugin name + `_` + key).
- `$schema`, `license` and `keywords` in `plugin.json`: accepted by the validator, not listed in
  the manifest table, so possibly discarded by the loader.
- Whether a `PreToolUse` reply of `{}` (no `decision`) is accepted as "no opinion".
