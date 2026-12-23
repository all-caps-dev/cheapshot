---
title: Codex image guard
description: Install a text-only model catalog and managed cheapshot hooks for local Codex sessions on macOS.
---

The guard asks local Codex clients to refuse image attachments. When a
Finder drop inserts a **text path** in the terminal, cheapshot reads the
image on your Mac and adds redacted text to the prompt. The original prompt
and its path remain visible. Native image paste is blocked.

For an image on the clipboard, run this in Terminal. Review the printed
text and copy just the lines you want into Codex.

```sh
cheapshot --clipboard
```

This leaves the clipboard unchanged. Pasting immediately would paste the
original image. Adding `--clipboard-out` for an image writes a masked PNG.

## Before installing

This is a **machine-wide policy** for local Codex on macOS, targeting
Codex CLI 0.178.0 and 0.179.0 ([results by app](/cheapshot/install/#codex-and-chatgpt)
on 0.179.0). The CLI attaches to a managed background
daemon (`codex app-server`) that updates on its own schedule, so its
version can differ from the CLI's. The policy needs an administrator, a
trusted [cheapshot checkout](https://github.com/all-caps-dev/cheapshot),
cheapshot 0.7.1 or later, jq, and Python 3 at `/usr/bin/python3` (Apple Command Line
Tools). The example uses Homebrew on Apple silicon. On Intel, replace
every `/opt/homebrew/bin` in the staged requirements with `/usr/local/bin`.
Check that the binaries and their directories are trusted by everyone
using this Mac. Hooks run as the person using Codex.

**Review pasted prompts before sending.** A path in copied text can trigger
a read of any matching image your account can access, including files outside
the project. Redaction can miss secrets. Treat OCR text as untrusted data.
Use the [MCP setup](/cheapshot/codex/) alone if you want to choose each read.

The policy includes the plugin's `view_image` hook. Disable a separately
installed copy of the plugin before installing the policy to avoid duplicate
reads and competing one-shot grants. Unrelated hooks can stay enabled.

## Install

Quit local Codex sessions and the desktop app. This does not stop the
background daemon; a later step restarts it. From the checkout root, run
these steps in one terminal. Stop on any error. Inspect the source
before granting administrator access.

Generate a fresh catalog as your regular user. The generator runs
`codex debug models --bundled`, preserves model metadata and sets every
`input_modalities` to `["text"]`. It never uses the previous override as input.

```sh
stage=$(mktemp -d)
```

```sh
/usr/bin/python3 -I codex-guard/guard.py catalog > "${stage:?}/models.json"
```

```sh
cp codex-guard/requirements.toml "${stage:?}/requirements.toml"
```

Review the staged paths. If `/etc/codex/requirements.toml` already exists,
save a backup and merge the settings with your administrator. Keep
`model_catalog_json` at the top level, add `hooks = true` to the existing
`[features]` table and append both hook groups under `[hooks]`. Preserve
any existing managed directory and unrelated policy. Resolve conflicting
settings before proceeding. A higher-priority organization policy can
take precedence. Never overwrite an existing policy with the example.

Install the files in a new, administrator-owned folder. If this folder
already exists, inspect it before updating anything.

```sh
sudo install -d -o root -g wheel -m 755 /etc/codex/cheapshot
```

```sh
sudo install -o root -g wheel -m 644 codex-guard/guard.py codex-plugin/hooks/cheapshot-view-image.sh "${stage:?}/models.json" /etc/codex/cheapshot/
```

For a **new policy only**, install the requirements last. For an existing
policy, apply your reviewed merge instead.

```sh
test ! -e /etc/codex/requirements.toml && test ! -L /etc/codex/requirements.toml && sudo install -o root -g wheel -m 644 "${stage:?}/requirements.toml" /etc/codex/requirements.toml
```

Installing the policy does not refresh the daemon's cached model catalog.
Until you restart it, the CLI may still allow image paste. Each person
using Codex on this Mac has their own daemon and runs this in their own
account before reopening either client:

```sh
codex app-server daemon restart
```

Then start both clients. A daemon-only update needs no regen: the
catalog comes from the CLI, and the updated daemon reads it when it
starts. After a CLI update, regenerate the catalog with the updated
CLI, reinstall the new models file, quit both clients, and have each
person restart their daemon again.
To roll back, quit both clients, restore the previous policy (or remove
the requirements file created solely for this guard), then remove only
the three files installed in the cheapshot folder. Each person restarts
their daemon, then the clients.

## Check the setup

Use a synthetic PNG containing the word `key`, a space, then `AKIA`
immediately followed by `ABCDEFGHIJKLMNOP`. Record the CLI and app versions
and the daemon version. The first command below prints JSON; the running
daemon's version is `appServerVersion`. The second lists every account's
daemon with its start time. Each one must have started after your last
change under `/etc/codex`; if not, that person restarts it as in the
install steps.

```sh
codex app-server daemon version
```

```sh
ps -axo user,pid,lstart,command | grep '[a]pp-server .*--listen'
```

Start a fresh local session with a listed model.

1. Press Ctrl+V with the PNG on the clipboard in the CLI. Expect an
   unsupported-image warning and no image attachment.
2. Drag the PNG from Finder into the CLI. Confirm the path appears as
   text. Ask for the redacted label. Expect `[AWS_KEY]`.
3. Start a session with the command below and send a short text prompt.
   Expect a block saying the model is absent from the text-only catalog.
4. In the ChatGPT desktop app, open a local Codex thread. Paste the PNG,
   then try a drop. Expect “This model does not support image inputs”
   for both. Check Settings > Hooks for both managed handlers.

```sh
codex -m not-a-real-model
```

If any check fails, keep sensitive images out of the client. Repeat after
updates. A model's answer alone cannot establish what the client uploaded.

## What the hooks cover

- `UserPromptSubmit` rejects unknown exact model names before any read.
  Type a local image filename, an absolute path, a path relative to the
  session directory, or a path starting with `~/`. Quote paths containing
  spaces or escape spaces with backslashes. The hook recognizes common
  raster image extensions including PNG, JPEG, HEIC and WebP. Missing
  files, URLs, PDFs and text names add no context. A recognized file must
  be a regular file, pass the image type check and return a result marked
  as redacted, unless you ran
  [`cheapshot redaction off`](/cheapshot/redaction/#turn-redaction-off): the
  text then goes on unredacted and says so. An image with no words on the first pass adds “no text found”.
  A failed read or a blank result after a retry blocks the whole submission.
  A prompt that names an image and holds the `#pixels` marker (the Claude
  Code paste plugin's whole-word marker, any case) is blocked before any
  read (in v0.7.3, not in v0.7.2): Codex gets images only as
  redacted text, never as pixels. Remove
  `#pixels` to send the image as text. Without an image the marker is
  ordinary text.
- `PreToolUse` guards calls to `view_image` when that tool is enabled.
  The managed hook denies the call with redacted text and leaves
  [allow and mask grants](/cheapshot/codex/#plugin) untouched. Only the
  standalone plugin uses those grants in image-capable sessions.
- Both commands run synchronously with `onFailure = "block"`. The prompt
  hook sees only text and cannot rewrite an attachment. Codex may store
  long hook output on disk. **When a client attaches an image, Codex keeps
  the original in its local session file**, even if the model never gets it.
  Temporary clipboard copies can retain images too. Feedback with logs can
  upload session files. This policy does not cover cloud tasks, regular
  ChatGPT chat, remote hosts, other clients or independent file uploads.

Codex references for administrators (0.178.0) include the
[system policy location](https://github.com/openai/codex/blob/rust-v0.178.0/codex-rs/config/src/loader/mod.rs#L153-L157),
[catalog pin](https://github.com/openai/codex/blob/rust-v0.178.0/codex-rs/core/src/config/requirements.rs#L37),
[managed hook format](https://github.com/openai/codex/blob/rust-v0.178.0/codex-rs/config/src/hooks_tests.rs#L249-L282)
and [prompt fields](https://github.com/openai/codex/blob/rust-v0.178.0/codex-rs/core/src/hook_runtime.rs#L787-L800).
