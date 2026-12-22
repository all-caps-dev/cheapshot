# Launch local Codex through cheapshot on macOS

Use this launcher for **local Codex threads** in the ChatGPT desktop app. It starts one app instance with the [stdio proxy](README.md) as its Codex executable. It leaves the app bundle, shell settings and Dock launch unchanged.

## Before you start

- Use macOS 13 or newer, cheapshot 0.7.1 or newer and Node 22.18 or newer. The target versions are ChatGPT 26.1212.42035 and Codex CLI 0.178.0 or 0.179.0, last hand-tested on 2026-12-20 with ChatGPT 26.1215.40051 and Codex CLI 0.179.0. Record your installed versions before checking.
- Keep a managed text-only model list and the managed prompt hook in place for **both** the installed CLI and the app's bundled engine. Check Settings > Hooks. Without the text-only list, a normal launch or an ignored override may let images through.
- Make a synthetic PNG with large text reading `key AKIA` followed immediately by 16 capital letters. Use only that image for these checks. Redaction is best-effort.

## Check 5. Launch, paste and drag

1. Fully quit ChatGPT with Command-Q. From the repository root, run the following with the real Codex CLI on your shell's PATH.

   ```sh
   CHEAPSHOT_CODEX_BIN="$(command -v codex)" node codex-proxy/src/desktop.ts
   ```

   Use an absolute path to the real executable if `codex` is an alias or wrapper. The app defaults to `/Applications/ChatGPT.app/Contents/MacOS/ChatGPT`. For a different installation, set `CHEAPSHOT_DESKTOP_BIN` to the absolute path of the executable inside the bundle.
2. Open a new **local** Codex thread within 60 seconds. Wait for the terminal to print `Verified cheapshot-codex-proxy/1 on model/list.` It also prints the private log path for this run. Open that file in a text viewer.
3. Copy the synthetic image itself and paste it with Command-V. Ask the model to quote the text and send. Repeat in a new local thread by dragging the PNG from Finder.
4. For **each** send, require both an answer containing `[AWS_KEY]` and a new log line containing `1 image item(s) sent as redacted text; image items forwarded: 0; tokens saved:`. A rejection or a missing log line fails the check even if the answer looks right.

The launcher checks the proxy and real CLI before starting the app. It sets `CODEX_CLI_PATH` to the proxy and adds the current Node executable's directory to the app's PATH. After writing a marked `model/list` reply to the app, the proxy records its marker and process ID in a fresh private temporary directory. The launcher checks that process is still running. No separate probe engine is started.

**If verification fails, do not paste or drag.** The launcher exits nonzero. The app may still be open with its bundled engine. Quit it, check the paths and any custom host command, then relaunch. Verification covers that startup only. Repeat it after a restart or engine change.

## Check 6. Launch from the Dock

Quit with Command-Q, then open ChatGPT from the Dock. Start a fresh local Codex thread on the same model and paste the synthetic image. Expect **“This model does not support image inputs”** and no attachment. If it attaches, do not send. Check the managed text-only list before continuing.

After every app update, first check that a normal launch blocks both paste and drag and that the hook is still managed. Then repeat checks 5 and 6. After a Codex CLI update, [regenerate the text-only model list and restart the daemon](https://all-caps-dev.github.io/cheapshot/codex-image-guard/#install) first.

## Limits

The log covers only messages through this proxy. It cannot show whether the app uploaded anything before Send. Regular ChatGPT chats, Codex cloud tasks and remote hosts are outside this check. Local sessions and clipboard temporary files can retain images. Feedback with logs can upload session files.

## Automated checks

From the repository root, run the two launcher tests with a fake app and fake engine. They check the marked reply and refusal to launch without the proxy. Neither starts ChatGPT.

```sh
node --test codex-proxy/test/desktop.test.ts
```
