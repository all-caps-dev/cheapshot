# Launch local Codex through cheapturn on macOS

**Wait for verification before you paste or drag.** This experimental launcher starts the ChatGPT desktop app with the [cheapturn proxy](README.md) for one session. Pasted and dragged images reach local Codex as text. The launcher leaves the app bundle, shell settings and Dock launch unchanged.

Only **local Codex threads** use this setup. Regular ChatGPT chats, cloud tasks and remote hosts are outside it. The proxy log cannot tell you what the app uploaded before Send. Local sessions and clipboard files can retain originals. Sending feedback with logs can upload session files.

## Before you start

1. Check for macOS 13+, cheapturn 0.7.1+ and Node 22.18+. Record your versions. The targets are ChatGPT 26.1212.42035 and Codex CLI 0.178.0 or 0.179.0. The last hand test used ChatGPT 26.1215.40051 and CLI 0.179.0 on 2026-12-20.
2. [Set up the Codex image guard](https://docs.cheapturn.app/codex-image-guard/#install) for **both** the installed CLI and the app's bundled engine. Check the managed prompt hook in **Settings → Hooks**. Without the managed text-only model list, a normal launch or an ignored override may let images through.
3. Make a test PNG with large text reading `key AKIA` immediately followed by 16 capital letters. Use only this made-up image. Redaction can miss secrets.

Complete the [four image guard checks](https://docs.cheapturn.app/codex-image-guard/#check-the-setup) first. The next two checks cover the launcher and the Dock.

## Check 5. Launch, paste and drag

### Launch and verify

1. Quit ChatGPT with Command-Q. From the repository root, with the real Codex CLI on `PATH`, run the launcher.

   ```sh
   CHEAPSHOT_CODEX_BIN="$(command -v codex)" node codex-proxy/src/desktop.ts
   ```

   For an alias or wrapper, set `CHEAPSHOT_CODEX_BIN` to the real executable's absolute path. If ChatGPT is elsewhere, set `CHEAPSHOT_DESKTOP_BIN` to the absolute path inside its bundle. The default is `/Applications/ChatGPT.app/Contents/MacOS/ChatGPT`.
2. Open a new **local** Codex thread within 60 seconds. Open the private log at the path printed in the terminal.
3. Wait for `Verified cheapshot-codex-proxy/1 on model/list.` Repeat verification after every restart or engine change.

**If verification fails, stop.** The launcher exits with an error but the app may still be running its bundled engine. Quit, check the paths and any custom host command, then relaunch.

### Check paste and drag

1. Paste the test image itself with Command-V. Ask Codex to quote the text and send.
2. In a new local thread, drag the PNG from Finder and repeat.
3. For **each** send, require `[AWS_KEY]` in the answer and a fresh log line containing `1 image item(s) sent as redacted text; image items forwarded: 0; tokens saved:`. A rejection or missing line fails the check.

## Check 6. Launch from the Dock

Quit with Command-Q, open ChatGPT from the Dock and start a fresh local Codex thread on the same model. Paste the test image. Expect **“This model does not support image inputs”** and no attachment. **If it attaches, do not send.** Check the managed text-only list before continuing.

After every app update, first confirm a normal launch blocks paste and drag and the hook is still managed. Repeat checks 5 and 6. After CLI updates, [regenerate the list and restart the daemon](https://docs.cheapturn.app/codex-image-guard/#install) first.

## Details

The launcher checks the proxy and the real CLI, sets `CODEX_CLI_PATH` to the proxy and adds Node's directory to the app's `PATH`. After a marked `model/list` reply, the proxy writes its marker and process ID in a new private temporary folder. The launcher checks that process is alive without starting a separate engine.

## Automated checks

From the repository root, run two tests with a fake app and engine. They check verification and refusal to launch without the proxy. Neither starts ChatGPT.

```sh
node --test codex-proxy/test/desktop.test.ts
```
