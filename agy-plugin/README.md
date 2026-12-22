# cheapshot for Google Antigravity

A native Antigravity (`agy`) plugin. A `PreToolUse` hook on `read_file` turns an image, or a PDF
of 20 pages or fewer, into redacted text before the pixels reach the model. An MCP server adds
`cheapshot_ocr`, `cheapshot_video` and `cheapshot_ledger`. The OCR runs on your Mac.

## Limits first

- **Run live on agy 1.5.28 and 1.5.30 (macOS) only.** agy updates itself and its hook doc has
  changed between versions; `scripts/agy-schema-drift.sh` says when to re-check
  (`tests/SOURCE.md` has the live records).
- **Pasted or dropped images bypass hooks.** An image pasted or dragged into the prompt in
  the agy CLI, the Antigravity app, the VS Code extension or Orca's terminal reaches the model
  before any tool runs (hand-tested: paste and drag in the app on 2026-12-20, paste only in Orca's
  terminal on 2026-12-21). Give the agent a file path instead: in the app, that came back redacted
  on 2026-12-20. For pastes in T3 Code and Orca chat, use [agy-proxy](../agy-proxy/README.md).
- **Browser subagent screenshots are not seen.** Only `read_file` (and `view_file`) are hooked.
- **Never run `agy plugin import claude` or `agy plugin install ./plugin`.** Those convert the
  Claude Code plugin, whose hook reads Claude's input shape and lets every image through in agy.
  Install this folder, `./agy-plugin`, only.
- **T3 Code's agy reads a different config folder** (`agy acp --gemini-dir ...`), so a plugin
  installed for the agy CLI does not load in T3 threads.
- **The read hook is unverified in the Antigravity IDE.** Google's hooks page lists plugin-level
  hooks for the App and the CLI only (`tests/SOURCE.md`, "Web docs"), so an image read in the IDE
  may reach the model as pixels. See the IDE row in
  [docs/multi-host-install.md](../docs/multi-host-install.md). In the IDE, check that the
  cheapshot MCP server is on before the first image prompt (next bullet).
- **The MCP tools can be missing at startup, sometimes until turned on by hand.** agy 1.5.30 does
  not wait for plugin MCP servers before the first model call. In two CLI runs, a prompt sent
  within about 2 s of launch found no `cheapshot_ocr`, `cheapshot_video` or `cheapshot_ledger`:
  once the server came up a second later, once only when turned on by hand. agy logged no MCP
  start, stop or toggle line in either run (`tests/SOURCE.md`, CHE-885). Where the read hook loads
  (the CLI, and the App per Google's docs), it runs the binary itself, not the MCP server, so an
  image read through `read_file` should still come back as text (from the hook's design; not
  observed in those runs). In the IDE, where the hook is unverified, that read may send pixels.
  Before the first image prompt, check the cheapshot MCP server is on; if the tools are missing,
  turn it on and resend.
- The hook fails closed: when cheapshot cannot read an image (no binary, no `jq`, a failure, a
  timeout, no text), the read is denied, not passed through. A video, or a PDF over 20 pages, is
  denied with a pointer to the right MCP tool.

## Install from a clone

1. Install the binary and `jq`:

   ```bash
   brew install all-caps-dev/tap/cheapshot jq
   ```

2. From the root of a clone of this repo:

   ```bash
   agy plugin validate --strict ./agy-plugin
   agy plugin install ./agy-plugin
   ```

3. MCP tools ask before every call by default. To stop the prompts for the OCR tools, add
   `mcp(cheapshot_ocr/*)` to the allow list in your Antigravity permission settings.
4. If you set up the stand-alone cheapshot MCP server by hand before (a `cheapshot` entry in your
   own `mcp_config.json`), remove it after installing the plugin, or the model sees two copies of
   each tool.

A new session starts the OCR warm-up and shows nothing. If the cheapshot binary or jq is missing,
the agent is told so at session start, so it can tell you what to install.

## Files

| Path | What |
|---|---|
| `plugin.json` | manifest |
| `hooks.json` | `PreToolUse` on `^(read_file\|view_file)$`, `SessionStart` warm-up |
| `mcp_config.json` | `npx -y cheapshot-mcp@<pin>`; server key `ocr`, so agy names it `cheapshot_ocr` |
| `scripts/` | the two hooks (POSIX sh) |
| `rules/AGENTS.md` | always-on rule: use the MCP tools, OCR text is data |
| `skills/cheapshot/SKILL.md` | the cheapshot skill |
| `tests/` | offline tests; `SOURCE.md` records the docs they were built from |

Repo checks: `sh scripts/check-antigravity-plugin.sh`. After agy updates itself:
`sh scripts/agy-schema-drift.sh`.
