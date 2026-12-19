# Where the agy shapes come from

The fixtures in `fixtures/` are our own JSON, written to the shapes the agy docs describe. No
Google doc text is copied into this repo. First written on 2026-12-10 against agy 1.5.27; line
numbers re-read on 2026-12-13 against:

- agy version: 1.5.30 (`agy --version`)
- docs folder: `~/.gemini/antigravity-cli/builtin/skills/agy-customizations/docs/`
- plugin skill: `~/.gemini/antigravity-cli/builtin/skills/plugin/SKILL.md`
- sha256 of `hooks.md`: `e68155616f4a6dd70ff4195a59689dcca9e7dc0daf26638c66cc4c7e3ea46e94`

`scripts/agy-schema-drift.sh` compares that sha256 with the installed copy. When it differs,
re-read the lines below and update this file, the fixtures and the hooks.

## Lines used

| Doc line | Used for |
|---|---|
| `hooks.md:15-16`, `:58-59` | `hooks.json` is keyed by hook name; named hooks merge per event |
| `hooks.md:85-106`, `:108-119` | `PreToolUse` is grouped with a regex `matcher`; `SessionStart` is flat; tool names come from step types (`view_file` is the doc's example) |
| `hooks.md:123-133` | `command` runs via `sh -c` in the folder holding `hooks.json`; `timeout` in seconds, default 30 |
| `hooks.md:135-140` | `PLUGIN_ROOT` is set but not substituted, so commands use relative paths |
| `hooks.md:149-158` | output is strict protojson; user and workspace `PreToolUse` hooks fail open on malformed output but honour an explicit valid `decision` (plugin hooks are not named) |
| `hooks.md:160-179` | common input fields: `conversationId`, `cwd` (the agent's, not the hook's), others |
| `hooks.md:191-251` | `PreToolUse` input `toolCall.{id,name,args}`, `stepIdx`; this doc lists 4 decisions, `allow`, `deny`, `ask`, `force_ask` (the web doc lists 6, see "Web docs" below); since 1.5.30 `decision` is optional and defaults to `allow` (`:221-224`), and `allow` means "automatically allow" (`:225`); the hook still never replies `{}` (1.5.28 denied on it, live test below) and never uses `overwrite` (`:233-251`) |
| `hooks.md:293-317` | `SessionStart` output `injectSteps`, optional, so `{}` injects nothing; the warm-up's problem message uses the `:303-312` example shape exactly |
| `hooks.md:474-482` | failures (including invalid JSON) fail open, so a pass prints nothing; block with exit 0 and `{"decision":"deny"}` |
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

## Web docs (CHE-878)

Google's web pages differ from the doc bundled with agy 1.5.30, in both directions: the web page
marks `decision` Required where 1.5.30 made it optional, and carries 6 decisions, a tool list and
`rootConversationId` that the bundled doc lacks. Read on 2026-12-16 from a local
mirror taken on 2026-12-13 of https://antigravity.google/docs/hooks/ and
https://antigravity.google/docs/plugins/ (line numbers are the mirror's, so they move when the
page does). The bundled `hooks.md` sha256 above was unchanged on 2026-12-16.

| Web doc line | What it says | What the plugin does |
|---|---|---|
| hooks `:412` | `decision` is **Required**, with 6 values: `allow` (delegates to the next hook or the default policy), `auto_approve`, `deny`, `ask`, `force_ask`, `deny_unless_prior_grant` | Prints a plain `deny` or nothing. Not `allow`: the bundled doc (`hooks.md:225`) reads `allow` as "automatically allow", and an allow on that reading could skip a prompt. Empty output fails open per the 1.5.30 doc (`hooks.md:474-482`, user and workspace hooks) and did so live for this plugin hook on 1.5.30 on 2026-12-13 (below); the web page documents no failure behaviour. Moving to `allow` waits on a live run showing what an explicit `allow` from this hook does to a read that would otherwise prompt. `test-hook-agy.sh` bans the other five decisions in the hook's code. |
| hooks `:199-293` | The tool list names `read_file` (args `Path`, optional `StartLine`, `EndLine`, `ByteOffset`, `:207-209`) and no `view_file` | The matcher keeps `view_file`: the bundled doc's matcher example names it (`hooks.md:115`), and a name agy never sends costs nothing. Dropping it waits on a live check that no agy version sends it. `test-hook-agy.sh` checks the matcher fires on `read_file` and on none of the other listed tools, and that a ranged read of an image is still read whole and denied. |
| hooks `:319-333` | Common fields add `rootConversationId` (App 2.38.0+, CLI 1.5.22+) | Not read; the ranged fixture carries it. |
| hooks `:39`, `:61`, `:80-84` | Plugin-level hooks are listed for the App and the CLI; the IDE tab lists only workspace and global `hooks.json` | Unverified in the Antigravity IDE until a live run shows the hook fires there (`docs/multi-host-install.md`). |
| plugins `:126-127` | Bundled `PreToolUse` and `SessionStart` hooks run while the plugin is enabled | Matches the wiring in `hooks.json`. |

## Not in the shipped docs

These come from the agy 1.5.27 binary's strings, `agy plugin validate --strict` (which accepted
them without a warning) or a reading of the public web docs. The live tests below settled most of
them; these are still open:

- The argument name `AbsolutePath` (binary strings; the 2026-12-13 web mirror lists only `Path`,
  hooks `:209`). Every live read so far sent `Path`.
- Whether agy ever calls the read tool `view_file`; every live read so far was `read_file`, and
  the web doc's tool list has no `view_file` (see "Web docs"). The matcher takes both.
- The MCP fields `timeoutSeconds` and `tools.<name>.eager`.
- `$schema`, `license` and `keywords` in `plugin.json`: accepted by the validator, not listed in
  the manifest table, so possibly discarded by the loader.

## Live test, 2026-12-10 (agy 1.5.28, macOS)

The maintainer ran the plugin as installed from this branch at `20f4cde`. What it settled:

- A `PreToolUse` reply of `{}` is not "no opinion": agy read it as an empty decision and denied
  every text read with an empty reason ("tool call denied by pre-tool hook: "). The pass-through
  now prints nothing.
- The `SessionStart` reply `{"injectSteps":[{"systemMessage":{"systemMessage":"","metadata":
  {"user_markdown":"..."}}}]}` (the `hooks.md:377-383` shape in 1.5.30) panicked in agy's hook caller:
  "type mismatch: cannot convert string to message". The warm-up now replies `{}`, and on a
  missing binary or jq the `:303-312` example shape (1.5.30 numbering) with no `metadata`.
- Image reads through `read_file` were intercepted and read as text; the MCP tools ran as
  `cheapshot_ocr/cheapshot_ocr` and `cheapshot_ocr/cheapshot_ledger`; a pasted image reached the
  model as pixels (a documented limit).
- The approval prompt on each text file came from another `PreToolUse` hook in that agy setup
  that replies `ask` to every call, not from this plugin, which never replies `ask`.

## Live retest, 2026-12-13 (agy 1.5.30, macOS)

An agent ran the plugin installed from this branch (main merged in) into a throwaway config
folder: `HOME=<scratch>/home agy plugin install ./agy-plugin`, then `agy acp --gemini-dir
<scratch>/home/.gemini` driven by a small ACP client, one session per read. The real `~/.gemini`
was not written to (sha256 of its `config/hooks.json`, `config/config.json` and the installed
plugin listing were the same before and after). What it settled:

- The read tool is `read_file` and its argument is `Path` (absolute).
- A synthetic image holding a fake `ghp_` token: denied, and the reason carried
  `GITHUB_TOKEN=[GITHUB_PAT]`. The raw token appeared in no message agy sent to the client.
- A clean image: denied with its full text as the reason, nothing redacted.
- A text file: the hook printed nothing and agy read the file normally, so a plugin `PreToolUse`
  hook that prints nothing fails open, as the doc says for user and workspace hooks.
- `SessionStart` replying `{}`: no error in the ACP log, and the warm-up stamp was written when the
  first session opened.
- No cheapshot binary (`PATH=/usr/bin:/bin:/usr/sbin:/sbin`, `CHEAPSHOT_TEST_NO_BREW=1`, jq from
  `/usr/bin`): the image read was denied with "the cheapshot binary was not found", and the
  warm-up's problem reply (the `:303-312` shape) caused no panic.
- With the house `PreToolUse` guard copied into the same throwaway config, both hooks ran: the
  image still came back as text, and the guard still denied the path it is written to deny.

## Separate CLI check (CHE-885), 2026-12-13 (agy 1.5.30, macOS)

The plugin stayed enabled in agy's config (`"enabled": true`) throughout. Prompts sent 1.4 s
and 2 s after launch found no MCP tools:

- In the first run the MCP server process started 1 s after the prompt, and a retry passed.
- In the second the server process did not start on its own; it started only when the cheapshot
  MCP server was switched on by hand in agy (which control was used was not recorded).
- agy logged no MCP start, stop or toggle line in either run.
- No `read_file` on an image was sent during the window, so the README's "still comes back as
  text" rests on the hook's design (`scripts/cheapshot-read-agy.sh` finds and runs the binary
  itself and never calls the MCP server), not on these runs.
