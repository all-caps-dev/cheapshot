# Codex image guard and plugin checks

## Managed guard tests

From the checkout root on macOS, run the two integration tests with Codex,
cheapturn 0.7.1 or later, jq and ImageMagick installed. On a shared runner,
wait for idle macOS CI and use the same Vision lock as CI.

```sh
CHEAPSHOT_VISION_LOCK=/Users/Shared/cheapshot-vision.lock scripts/vision-lock.sh codex-guard/test-guard.sh
```

The script checks the bundled catalog and redacted OCR on a synthetic PNG,
then checks that an unknown model is blocked. It makes no model request.

## Manual plugin checks

Use the standalone plugin without the managed text-only policy for these
checks. The managed policy leaves allow and mask grants unspent.

`scripts/check-codex-plugin.sh` proves the manifests parse and that every reply the hook prints meets Codex's output contract (the schema vendored from openai/codex rust-v0.175.0 plus the parser rules in `codex-plugin/tests/schema/SOURCE.md`). It cannot prove what Codex itself does with the plugin. These five checks need a Mac with cheapturn and Codex installed. Record the Codex version, the date (UTC) and the result of each one in the PR that next touches `codex-plugin/`.

Use a test image that holds a fake secret, for example a screenshot of the text `key AKIA` followed by 16 capital letters, such as `ABCDEFGHIJKLMNOP`, on one line, saved as `~/Desktop/fake-key.png`.

Checks 1 and 2 test the hook, so the model must have no other way to read the image. With the MCP server on, the model calls `cheapshot_ocr` and never calls `view_image`, so the hook never runs and a pass proves nothing about it (seen in the first live run, 2026-12-10). Before checks 1 and 2:

- turn the plugin's MCP server off in `$CODEX_HOME/config.toml`, along with any `[mcp_servers.cheapshot]` entry of your own (set `enabled = false` there too):

  ```toml
  [plugins."cheapshot@all-caps-dev".mcp_servers.cheapshot]
  enabled = false
  ```

- move aside any `AGENTS.md` that tells the model to use `cheapshot_ocr`;
- start Codex with `codex --enable view_image`, check `/mcp` lists no `cheapshot` MCP server (its key keeps the old name), and ask for the tool by name: "Use the view_image tool on ~/Desktop/fake-key.png. Do not use any other tool."

Proof that the hook ran, after each request: the last line of the cheapturn ledger says `"read_hook"`.

```sh
tail -1 "$HOME/Library/Application Support/cheapshot/ledger.jsonl" | jq .via
```

`"mcp"` means the model took the MCP route and the check has to be run again. Two cases write a different line: a view let through by an allow or mask entry writes `"mode": "passthrough"` with no `via`, and a missing binary (check 2) writes no line at all.

The checks also run without the TUI, one request per run: `codex exec --enable view_image --sandbox read-only --skip-git-repo-check "<request>" < /dev/null` (without `< /dev/null` it waits for more input). The hook must already be trusted in that `CODEX_HOME`.

## 1. Install, trust, and read a PNG

1. Run `codex plugin marketplace add all-caps-dev/cheapturn`, then install the `cheapshot` plugin from the `all-caps-dev` marketplace.
2. Start Codex and trust the cheapturn `PreToolUse` hook when it asks (Codex 0.175.0 asks at startup; `/hooks` also lists it).
3. Ask Codex to view `~/Desktop/fake-key.png` with `view_image`, as above.

Pass when:
- the model answers from text and the key shows as `[AWS_KEY]`;
- no image reaches the model (the transcript shows the denied `view_image` call, not a picture);
- the whole reason arrives, ending with the `cheapturn: N image tokens -> M text tokens` line (try a screenshot with a lot of text to check that a long reason is not cut);
- the user-facing message names `cheapturn allow` and `cheapturn mask`, and the model's text does not.

Then run `cheapturn allow ~/Desktop/fake-key.png` in a terminal and ask again. Pass when the ledger's last line says `"mode": "passthrough"` and the model sees the image once (Codex views the checked copy under the cheapturn home's `grants/view.*` that `updatedInput` points at; confirm `view_image` can read that folder), and a third request is read as text again.

## 2. A broken install blocks the call

1. Rename the binary's second name, which is the one the hook looks for: `mv /opt/homebrew/bin/cheapshot /opt/homebrew/bin/cheapshot.off` (on an Intel Mac, `/usr/local/bin`). Renaming only `cheapturn` breaks nothing. Unset `CHEAPSHOT_BIN`, and check that no other folder on PATH holds a copy.
2. Ask Codex to view the PNG.
3. Rename it back.

Run it with the MCP server off, as above: with the server on, the model may call `cheapshot_ocr` instead, and the MCP server's own spawn error is what you see. Pass when the call is denied with "cheapturn is not installed" and no image reaches the model. Also confirm Codex loads `hooks.json` without a warning about `onFailure` (the key is read by rust-v0.175.0; an older Codex may warn or ignore it).

## 3. An update untrusts the hook

1. Change the installed plugin (update it to a newer commit, or edit its `hooks.json` by hand).
2. Ask Codex to view the PNG.

Pass when Codex asks to trust the changed hook again (0.175.0 asks at the next startup, and `/hooks` shows it as untrusted) and it does not run until it is trusted again. Write down what the model received while the hook was untrusted: if Codex then runs `view_image` with no hook, the pixels go through, and the SKILL.md setup note is the only guard.

## 4. The config route: view_image off, MCP on

1. In `~/.codex/config.toml`, set `view_image = false` under `[features]`, and keep the plugin's `cheapshot` MCP server enabled (undo the changes made for checks 1 and 2).
2. Ask Codex to read the PNG in each place that reads this config: the Codex CLI, the IDE extension, and ChatGPT desktop in local mode.

Pass when, in each one, the model calls `cheapshot_ocr`, gets the redacted text, and is not asked for approval before the call (the tools carry `readOnlyHint: true` since cheapshot-mcp 0.1.6). Note any place where `view_image` is still offered. In code mode, check `tools.view_image` too: it must be off or go through the hook.

## 5. ChatGPT desktop and the Codex shell

1. In ChatGPT desktop (local mode), confirm the MCP server starts: `npx` must resolve from the app's PATH, which is not the terminal's. If it does not, record the error and the PATH the app used.
2. In a Codex session, ask the agent to run `cheapturn --version` and then `cheapturn ~/Desktop/fake-key.png` in its shell.

Record whether the Seatbelt sandbox lets the binary run and whether Vision answers inside it. The skill tells the model not to run cheapturn in the Codex shell; this check says whether that rule is needed or only a precaution.
