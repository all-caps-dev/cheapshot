# Codex plugin: checks only a person can run

`scripts/check-codex-plugin.sh` proves the manifests parse and that every reply the hook prints meets Codex's output contract (the schema vendored from openai/codex rust-v0.175.0 plus the parser rules in `codex-plugin/tests/schema/SOURCE.md`). It cannot prove what Codex itself does with the plugin. These five checks need a Mac with cheapshot and Codex installed. Record the Codex version, the date (UTC) and the result of each one in the PR that next touches `codex-plugin/`.

Use a test image that holds a fake secret, for example a screenshot of the text `key AKIAABCDEFGHIJKLMNOP` saved as `~/Desktop/fake-key.png`.

## 1. Install, trust, and read a PNG

1. Run `codex plugin marketplace add all-caps-dev/cheapshot`, then install the `cheapshot` plugin from the `all-caps-dev` marketplace.
2. In Codex, open `/hooks` and trust the cheapshot `PreToolUse` hook.
3. Ask Codex to view `~/Desktop/fake-key.png`.

Pass when:
- the model answers from text and the key shows as `[AWS_KEY]`;
- no image reaches the model (the transcript shows the denied `view_image` call, not a picture);
- the whole reason arrives, ending with the `cheapshot: N image tokens -> M text tokens` line (try a screenshot with a lot of text to check that a long reason is not cut);
- the user-facing message names `cheapshot allow` and `cheapshot mask`, and the model's text does not.

Then run `cheapshot allow ~/Desktop/fake-key.png` in a terminal and ask again. Pass when the model sees the image once (Codex views the checked copy under `$TMPDIR/cheapshot-read.*` that `updatedInput` points at; confirm the sandboxed `view_image` can read that folder), and a third request is read as text again.

## 2. A broken install blocks the call

1. Rename the binary: `mv "$(command -v cheapshot)" "$(command -v cheapshot).off"`.
2. Ask Codex to view the PNG.
3. Rename it back.

Pass when the call is denied with "cheapshot is not installed" and no image reaches the model. Also confirm Codex loads `hooks.json` without a warning about `onFailure` (the key is read by rust-v0.175.0; an older Codex may warn or ignore it).

## 3. An update untrusts the hook

1. Change the installed plugin (update it to a newer commit, or edit its `hooks.json` by hand).
2. Ask Codex to view the PNG.

Pass when `/hooks` shows the cheapshot hook as untrusted again and it does not run until it is trusted again. Write down what the model received while the hook was untrusted: if Codex then runs `view_image` with no hook, the pixels go through, and the SKILL.md setup note is the only guard.

## 4. The config route: view_image off, MCP on

1. In `~/.codex/config.toml`, set `view_image = false` under `[features]`, and keep the plugin's `cheapshot` MCP server enabled.
2. Ask Codex to read the PNG in each place that reads this config: the Codex CLI, the IDE extension, and ChatGPT desktop in local mode.

Pass when, in each one, the model calls `cheapshot_ocr`, gets the redacted text, and is not asked for approval before the call (the tools carry `readOnlyHint: true` since cheapshot-mcp 0.1.6). Note any place where `view_image` is still offered. In code mode, check `tools.view_image` too: it must be off or go through the hook.

## 5. ChatGPT desktop and the Codex shell

1. In ChatGPT desktop (local mode), confirm the MCP server starts: `npx` must resolve from the app's PATH, which is not the terminal's. If it does not, record the error and the PATH the app used.
2. In a Codex session, ask the agent to run `cheapshot --version` and then `cheapshot ~/Desktop/fake-key.png` in its shell.

Record whether the Seatbelt sandbox lets the binary run and whether Vision answers inside it. The skill tells the model not to run cheapshot in the Codex shell; this check says whether that rule is needed or only a precaution.
