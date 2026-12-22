# Run Antigravity through cheapshot in T3, Orca, Zed or JetBrains

**Start every T3 thread with text only.** T3 can send the first message's attachments to its thread-title model outside the [ACP proxy](README.md).

**Hand-tested status:** paste and drag passed in T3 Code (2026-12-20) and in Orca 1.4.317 native chat (2026-12-21), both with agy 1.6.1. Zed and JetBrains are untested.

## Generate the launcher

Use macOS 13 or newer, Node 22.18 or newer, cheapshot 0.7.1 or newer and the Antigravity CLI. With the real `agy` and `cheapshot` on your shell's PATH, run this from the repository root.

```sh
node agy-proxy/src/make-launcher.ts "$HOME/.cheapshot/agy-proxy" --agy "$(command -v agy)" --log "$HOME/.cheapshot/agy-proxy/proxy.log"
```

Copy the **absolute path printed by the command**. It ends in `/agy`. Keep the output directory off PATH and separate from the real CLI. If `agy` is an alias or wrapper, supply the real executable's path to `--agy`. To choose a specific cheapshot executable, add `--cheapshot /path/to/cheapshot`.

T3 builds its own environment and accepts only a binary named `agy` or `antigravity`. The generated shell script records absolute paths to Node, this checkout's proxy, the real agy, cheapshot and the optional log. For Node it records the `node` link on your PATH, such as `/opt/homebrew/bin/node`, so a Homebrew upgrade does not break it ([source](https://github.com/all-caps-dev/cheapshot/blob/829388d525d8d8755f98c9d8f7f50dc17b7b2681/agy-proxy/src/make-launcher.ts#L23-L32)). That fix landed on `main` on 2026-12-21 and is not in the v0.7.2 tag (#397). **If you made a launcher before then, update the checkout and run the command above again.** Keep the checkout in place. Regenerate the launcher and restart the agent if a path changes. Without `--log`, the proxy logs only to stderr.

## Connect a client

### T3 Code

In **Settings → Providers → Antigravity**, set **Binary path** to the printed path. T3 supplies `acp` and its own profile flags. Start a new Antigravity thread and send a text-only message. The savings line shows inside the folded "Worked for" group.

### Orca native chat

In **Settings → Agents → Antigravity**, set **Command** to the printed path. The tested setup also set `CHEAPSHOT_AGY_BIN` to the real `agy` in the environment there. Orca shows no savings line; the proxy log records each image.

Only Orca's chat is covered, and only with this command. The default `agy` command was not tested. **agy in Orca's terminal is not protected:** a paste there reached the model on 2026-12-21.

### Zed (untested)

Merge this custom entry into `settings.json`, replacing `/path/to/agy` with the printed path. Select **Antigravity via cheapshot** for the new thread.

```json
{
  "agent_servers": {
    "Antigravity via cheapshot": {
      "type": "custom",
      "command": "/path/to/agy",
      "args": ["acp"]
    }
  }
}
```

### JetBrains (untested)

In AI Chat, choose [Add Custom Agent](https://www.jetbrains.com/help/ai-assistant/acp.html#add-custom-agent). Merge this entry into `~/.jetbrains/acp.json`, replacing `/path/to/agy` with the printed path. Select **Antigravity via cheapshot** in AI Chat.

```json
{
  "agent_servers": {
    "Antigravity via cheapshot": {
      "command": "/path/to/agy",
      "args": ["acp"]
    }
  }
}
```

## What the proxy cannot cover

1. Pasting or dragging into agy's own CLI, agy in Orca's terminal, or the Antigravity app sends inline media outside ACP.
2. ACP Registry one-click entries in Zed and JetBrains, the VS Code extension, T3 with **Binary path** blank, and Orca chat with its default `agy` command bypass the launcher.
3. T3's thread-title request can include the first message's attachments. Send text first, even in a test thread.
4. PDFs, audio and video pass unchanged. Images saved in old sessions, browser subagent screenshots and agy's own MCP results never cross this proxy.
5. Redaction is best effort. OCR can miss secrets, and a cold read can hold the connection for up to 45 seconds.
6. T3 sends some image types (a GIF, for example) only as a `saved at:` path line, with no image block. The proxy has nothing to read, and agy keeps a path to the original file. Convert such images to PNG before attaching them.

## Check the setup by hand

Make one synthetic PNG with large text reading `key AKIA` immediately followed by 16 capital letters. Use only that image. Keep the log open and look for a fresh `cheapshot-agy-proxy/1 initialized` line when each agent starts. If it is missing, check the selected agent and launcher path before attaching anything.

1. **T3 paste.** Send text first in a new thread. Paste the PNG and ask the agent to quote the text. Require `[AWS_KEY]` with none of the original 16-letter suffix and a new log line like the one below. The token count can vary.

   ```text
   cheapshot agy-proxy: session/prompt: 1 image item(s) sent as redacted text; image items forwarded: 0; tokens saved: 90
   ```

2. **T3 drag.** Drag the PNG from Finder into the same thread and send it. Require the same redaction and another successful conversion line.
3. **T3 failed read.** Run the command below from the repository root, restart the agent and send text first. Paste the PNG. Expect `cheapshot: image not read, message not sent`, no sign-in prompt and a log line saying `rejected, nothing forwarded`. **Restore the launcher** with the [original command](#generate-the-launcher) and restart the agent before continuing.

   ```sh
   node agy-proxy/src/make-launcher.ts "$HOME/.cheapshot/agy-proxy" --agy "$(command -v agy)" --cheapshot /usr/bin/false --log "$HOME/.cheapshot/agy-proxy/proxy.log"
   ```

4. **Zed paste.** Start a thread with the custom entry, paste the PNG and ask for the text. Require the same answer and log evidence as in step 1.
5. **T3 file access.** In the thread from step 1, ask “Open the attached file and describe its colours.” The agent should have no path to open or decline the request.
6. **Ledger.** Run the command below. Look for an `agy-proxy` row with at least one run per image sent through the real cheapshot in steps 1, 2 and 4.

   ```sh
   cheapshot --ledger --by-session
   ```

Repeat steps 1 and 4 after every agy, T3, Orca, Zed or Node update, and paste once in Orca chat if you use it.
