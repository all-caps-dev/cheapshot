# Run Antigravity through cheapturn in T3, Orca, Zed or JetBrains

**Send text first in every T3 thread, including tests.** T3 can send the first message's attachments to its title model outside the proxy.

The launcher starts Antigravity through cheapturn so pasted and dragged images reach the agent as text. This setup is experimental. Redaction can miss secrets. [Check which apps and files bypass the proxy](README.md#what-the-proxy-covers) before sharing, especially PDFs, audio and video, which pass unchanged. A cold read can take up to 45 seconds.

## Generate the launcher

Use macOS 13+, Node 22.18+, cheapturn 0.7.1+ and the Antigravity CLI.

1. Put the real `agy` and cheapturn's second name, `cheapshot`, on your shell's `PATH`. For an alias or wrapper, give `--agy` the real executable's path. To select cheapturn yourself, add `--cheapshot /path/to/cheapturn`.
2. From the repository root, generate the launcher.

   ```sh
   node agy-proxy/src/make-launcher.ts "$HOME/.cheapshot/agy-proxy" --agy "$(command -v agy)" --log "$HOME/.cheapshot/agy-proxy/proxy.log"
   ```

3. Copy the **absolute path** printed. It ends in `/agy`. Keep the output folder off PATH and separate from the real CLI. Keep this checkout in place.

## Connect a client

### T3 Code

Set **Settings → Providers → Antigravity → Binary path** to the printed path. T3 supplies `acp` and its profile flags. Start a new Antigravity thread with text only. After an image, expand **Worked for** to see the saving.

### Orca native chat

Set **Settings → Agents → Antigravity → Command** to the printed path. The tested setup also set `CHEAPSHOT_AGY_BIN` there to the real `agy`. Check the log for savings. Orca hides the line.

Only native chat with this command passed the paste and drag checks. The default command skips the launcher. **Orca's terminal sent the original** in a paste test on 2026-12-21.

### Zed (untested)

Merge this entry into `settings.json`. Replace `/path/to/agy` with the printed path and select **Antigravity via cheapturn** for the new thread.

```json
{
  "agent_servers": {
    "Antigravity via cheapturn": {
      "type": "custom",
      "command": "/path/to/agy",
      "args": ["acp"]
    }
  }
}
```

### JetBrains (untested)

In AI Chat, choose [Add Custom Agent](https://www.jetbrains.com/help/ai-assistant/acp.html#add-custom-agent). Merge this entry into `~/.jetbrains/acp.json`. Replace `/path/to/agy` with the printed path and select **Antigravity via cheapturn** in AI Chat.

```json
{
  "agent_servers": {
    "Antigravity via cheapturn": {
      "command": "/path/to/agy",
      "args": ["acp"]
    }
  }
}
```

## Check the setup by hand

Make a PNG with large text reading `key AKIA` immediately followed by 16 capital letters. Use only that made-up image. Convert GIFs to PNG because T3 may send only the original file's path.

Open `$HOME/.cheapshot/agy-proxy/proxy.log`. Each start should add `cheapshot-agy-proxy/1 initialized`. **If it's missing, check the agent and launcher path before attaching anything.**

1. **T3 paste.** Send text first in a new thread. Paste the PNG and ask for the text. Expect `[AWS_KEY]` without the 16-letter suffix and a fresh line like this. The saving can vary.

   ```text
   cheapturn agy-proxy: session/prompt: 1 image item(s) sent as redacted text; image items forwarded: 0; tokens saved: 90
   ```

2. **T3 drag.** Drag the PNG from Finder into that thread and send. Check for the same label and another conversion line.
3. **T3 file access.** Ask “Open the attached file and describe its colors.” The agent should have no path to open or should decline.
4. **T3 failed read.** From the repository root, temporarily replace the launcher with one that always fails reads.

   ```sh
   node agy-proxy/src/make-launcher.ts "$HOME/.cheapshot/agy-proxy" --agy "$(command -v agy)" --cheapshot /usr/bin/false --log "$HOME/.cheapshot/agy-proxy/proxy.log"
   ```

   Restart the agent, send text first and paste the PNG. Expect `cheapturn: image not read, message not sent`, no sign-in prompt and `rejected, nothing forwarded` in the log. **[Restore the launcher](#generate-the-launcher) and restart the agent before continuing.**
5. **Zed paste.** Choose the custom entry for a new thread. Repeat the paste and both checks from step 1.
6. **Ledger.** Check the record of reads on your Mac. Expect an `agy-proxy` row with at least one run per image sent through cheapturn in steps 1, 2 and 5.

   ```sh
   cheapturn --ledger --by-session
   ```

After every `agy`, T3, Orca, Zed or Node update, repeat steps 1 and 5. Paste once in Orca chat if you use it.

## When to regenerate

T3 builds its own environment and accepts only `agy` or `antigravity` as the executable name. The launcher stores absolute paths to Node, the proxy in this checkout, Antigravity, cheapturn and the optional log. Without `--log`, logs go only to standard error.

Since #397 (on `main` 2026-12-21, released in v0.7.3), the launcher prefers a stable Node link like `/opt/homebrew/bin/node` across Homebrew upgrades. **For older launchers, update the checkout and generate again.** Regenerate and restart the agent whenever a path changes.
