# cheapshot for Google Antigravity

A native Antigravity (`agy`) plugin. A `PreToolUse` hook on `read_file` turns an image, or a PDF
of 20 pages or fewer, into redacted text before the pixels reach the model. An MCP server adds
`cheapshot_ocr`, `cheapshot_video` and `cheapshot_ledger`. The OCR runs on your Mac.

## Limits first

- **Run live on agy 1.5.28 and 1.5.30 (macOS) only.** agy updates itself and its hook doc has
  changed between versions; `scripts/agy-schema-drift.sh` says when to re-check
  (`tests/SOURCE.md` has the live records).
- **Dragged or pasted images skip cheapshot.** An image you drag or paste into the chat (the agy
  terminal, the Antigravity app or a T3 Code Antigravity thread) goes to the model as-is, before
  any tool runs. Calling `cheapshot_ocr` on the uploaded copy afterwards does not take the pixels
  back out. For a sensitive image, give the agent the file path instead (CHE-878).
- **The app's browser helper can send page pixels.** The Antigravity app's browser subagent
  takes its own screenshots of a page, and no hook sees them. Only `read_file` (and `view_file`)
  are hooked, so keep it off pages that show secrets.
- **Never run `agy plugin import claude` or `agy plugin install ./plugin`.** Those convert the
  Claude Code plugin, whose hook reads Claude's input shape and lets every image through in agy.
  Install this folder, `./agy-plugin`, only.
- **T3 Code's agy reads a different config folder** (`agy acp --gemini-dir ...`), so a plugin
  installed for the agy CLI does not load in T3 threads.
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
