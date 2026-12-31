---
title: Codex image guard
description: Block image attachments and read local image paths as text. Install, test, update or remove the guard for everyone on a Mac.
---

**This experimental guard applies to everyone on the Mac.** It tells local
Codex to block image attachments. Type an image path and cheapturn adds
the image's text to your prompt. Codex still sees the path.

| In local Codex | With the guard |
| --- | --- |
| Paste in Codex CLI | Blocked. |
| Drag from Finder into the CLI | If you see a path, cheapturn reads the file on your Mac and adds redacted text by default. |
| Paste in the ChatGPT desktop app | Blocked on normal launch. For pastes and drops as text, [launch and verify codex-proxy](https://github.com/all-caps-dev/cheapturn/blob/main/codex-proxy/desktop.md). |

Cloud tasks, regular ChatGPT chats, remote hosts, other clients and
independent uploads are outside this policy. See [results by app](/install/#codex-and-chatgpt).

For an image on the clipboard, run this in Terminal.

```sh
cheapturn --clipboard
```

**Copy the printed lines before pasting.** The original is still on the
clipboard. Adding `--clipboard-out` replaces the clipboard with a masked PNG
instead. Redaction can miss secrets. Check before sharing.

## Before installing

**Review pasted prompts before sending.** A path in copied text can
trigger a read of any matching image your account can access, even
outside the project. Treat the resulting text as untrusted data.
To approve each read yourself, use [MCP with prompts](/codex/#approval)
without the guard.

You need an administrator, a trusted [cheapturn checkout](https://github.com/all-caps-dev/cheapturn),
cheapturn 0.7.1 or later, jq and Python 3 at `/usr/bin/python3` (Apple
Command Line Tools). Hooks run as the person using Codex. Everyone on
the Mac must trust the programs and their folders.

The guard targets Codex CLI 0.178.0 and 0.179.0 on macOS. Its background
service (the `codex app-server` daemon) updates separately and may
have a different version.

Disable the standalone cheapturn plugin first. The guard already includes
its `view_image` hook. Two copies can read twice and compete for one-use
approvals. Unrelated hooks can stay.

## Install

Quit local Codex sessions and the desktop app. The daemon keeps running.
Use one Terminal window at the checkout root. **Stop on any error.**
Review the source before granting administrator access.

### 1. Prepare the files without administrator access

Create a temporary folder.

```sh
stage=$(mktemp -d)
```

Generate a fresh model list (the catalog). The script reads
`codex debug models --bundled`, sets each model's `input_modalities` to
`["text"]` and keeps all other metadata. It ignores previous overrides.

```sh
/usr/bin/python3 -I codex-guard/guard.py catalog > "${stage:?}/models.json"
```

Copy the example policy for review.

```sh
cp codex-guard/requirements.toml "${stage:?}/requirements.toml"
```

### 2. Review the policy

Check the paths in the temporary `requirements.toml`. On Intel, replace
every Apple silicon path `/opt/homebrew/bin` with `/usr/local/bin`.

**Never overwrite an existing `/etc/codex/requirements.toml` with the
example.** Back it up and merge with your administrator.

1. Keep `model_catalog_json` at the top level.
2. Add `hooks = true` to the existing `[features]` table.
3. Append both hook groups under `[hooks]`. Preserve the managed directory
   and unrelated settings. Resolve conflicts first. Your organization's
   policy may take priority.

### 3. Install the files and policy

Create the administrator-owned folder. If it exists, inspect it before
updating anything.

```sh
sudo install -d -o root -g wheel -m 755 /etc/codex/cheapshot
```

Install the two hooks and the catalog.

```sh
sudo install -o root -g wheel -m 644 codex-guard/guard.py codex-plugin/hooks/cheapshot-view-image.sh "${stage:?}/models.json" /etc/codex/cheapshot/
```

Install the policy last. Apply your reviewed merge if a policy exists.
Run this command **only for a new policy**.

```sh
test ! -e /etc/codex/requirements.toml && test ! -L /etc/codex/requirements.toml && sudo install -o root -g wheel -m 644 "${stage:?}/requirements.toml" /etc/codex/requirements.toml
```

### 4. Restart the daemon for each account

**The daemon keeps the old catalog and may still allow image paste.**
Each Codex user must run this in their account before reopening either client.

```sh
codex app-server daemon restart
```

Reopen both clients and [check the setup](#check-the-setup).

### Updates and removal

- **CLI update.** Generate a new catalog with the updated CLI and
  reinstall `models.json`. Quit both clients. Each person must restart
  their daemon again.
- **Daemon update only.** Keep the catalog. The daemon reads it at startup.
- **Remove the guard.** Quit both clients. Restore the old policy or
  remove the requirements file if you created it solely for the guard.
  Remove only the three files you installed in `/etc/codex/cheapshot`.
  Each person restarts their daemon, then both clients.

## Check the setup

Make a test PNG containing `key`, a space, then `AKIA` immediately
followed by `ABCDEFGHIJKLMNOP`. Record the CLI and app versions.
For the daemon, record `appServerVersion` from this JSON output.

```sh
codex app-server daemon version
```

Check when each account's daemon started.

```sh
ps -axo user,pid,lstart,command | grep '[a]pp-server .*--listen'
```

Have each user restart any daemon older than the last change under `/etc/codex`.

1. Start a fresh local CLI session with a listed model. Copy the PNG
   and press **Ctrl+V**. Expect an unsupported-image warning and no attachment.
2. Drag the PNG from Finder into the CLI. Check that the path appears
   as text. Ask for the redacted label. Expect `[AWS_KEY]`.
3. Start a session with the command below. Send a short text prompt.
   Expect a block saying the model is absent from the text-only catalog.

   ```sh
   codex -m not-a-real-model
   ```

4. Open ChatGPT normally. In a local Codex thread, paste the PNG, then
   try a drop. Expect "This model does not support image inputs" for both.
   Check **Settings → Hooks** for both managed hooks.

**If any check fails, keep sensitive images out of the client.** Repeat
after updates. The model's answer alone cannot tell you what the app uploaded.

## What the hooks cover

`UserPromptSubmit` blocks unlisted model names before reading. Names
must match exactly. Use a local filename, an absolute path,
a path relative to the session folder or one starting with `~/`. Quote
paths with spaces or put a backslash before each space.

- The hook recognizes image extensions including PNG, JPEG, HEIC and WebP.
  It skips missing files, URLs, PDFs, text files, symbolic links, files
  over 64 MiB and files that fail the image type check.
- With a matching file, `#pixels` as a whole word in any case blocks
  submission before the read (0.7.3, unlike 0.7.2). Remove it to send
  text. Without a matching file it's ordinary text.
- The hook requires a result marked redacted. If you ran
  [`cheapturn redaction off`](/redaction/#turn-redaction-off), Codex gets
  unredacted text and a warning instead.
- An empty first pass without a retry adds "no text found". A failed read
  or blank result after a retry blocks the whole prompt.

`PreToolUse` checks `view_image` if enabled. It denies the call and
returns text when available. Only the [standalone plugin](/codex/#masked-images)
uses `allow` and `mask` approvals. The guard leaves them unused.

Codex waits for each hook and blocks failures (`onFailure = "block"`).
The prompt hook sees only text and cannot rewrite attachments.

**If an app passes an image to Codex, the original stays in its local
session file**, even if the model never sees it. Clipboard files can keep
images too. Codex may save long hook output. Sending feedback with logs
can upload session files.

Codex references for administrators (0.178.0) include the
[system policy location](https://github.com/openai/codex/blob/rust-v0.178.0/codex-rs/config/src/loader/mod.rs#L153-L157),
[catalog pin](https://github.com/openai/codex/blob/rust-v0.178.0/codex-rs/core/src/config/requirements.rs#L37),
[managed hook format](https://github.com/openai/codex/blob/rust-v0.178.0/codex-rs/config/src/hooks_tests.rs#L249-L282)
and [prompt fields](https://github.com/openai/codex/blob/rust-v0.178.0/codex-rs/core/src/hook_runtime.rs#L787-L800).
