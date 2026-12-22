---
title: T3 Code with Claude
description: Use the cheapshot plugin in T3 Code's Claude threads, what happens to attached images, and how to type #pixels there.
---

[T3 Code](https://github.com/pingdotgg/t3code) uses the Claude Code installed
on your Mac, along with your login, skills, and plugins ([T3
docs](https://github.com/pingdotgg/t3code/blob/4486ca2462680419078d820f6ca87bab9561d630/docs/user/providers-claude.md)).
Once you install cheapshot and its two plugins for Claude Code, they work in
T3 Code's Claude threads too.

## Set up

1. Install Claude Code, cheapshot, and both plugins. Follow the **Terminal** tab
   on the [install page](/cheapshot/install/). Already have them in Terminal or
   the desktop app? Skip to step 2, because T3 Code shares the same install.
2. Check your Claude provider. In T3 Code, open **Settings → Providers** and
   make sure Claude Code is set up and signed in.
3. Start a new thread and pick a Claude model.

If a thread was already open, open the command palette (**Command-K**) and run
**Restart agent session**. Your next message then has the plugin.

If T3 Code runs your threads on another computer, that machine must be a Mac
with cheapshot and the plugin installed. Use file paths on that Mac.

## Read a screenshot

Type the image path in your message:

```text
Read /Users/you/Desktop/shot.png
```

Claude gets the words, with secrets replaced by labels. A notice in the thread
shows what it saved:

```text wrap
PreToolUse:Read says: cheapshot: saved ~2.2k (94%)  ~142 vs ~2,349 tokens. #pixels to show the agent the image
```

After several images, the end of the line names the two newest and counts
the rest, such as `#pixels to show the agent shot.png, a.png +2`.

## Attached images

The setup above installs [`cheapshot-paste`](/cheapshot/claude-code/#pasted-images)
at user scope alongside `cheapshot`, so you can paste, drag or attach a
screenshot in a new Claude thread. By default Claude gets redacted
text and layout hints. T3 Code shows the result in a `Prompt dropped by a
hook:` notice when the plugin replaces the image with text.

:::caution
Without `cheapshot-paste`, an attached image can go straight to Claude,
secrets included. Save the screenshot as a file and type its path instead.
:::

## Show Claude the picture

For a masked copy that shows layout or colour, start with a
[Read by path](#read-a-screenshot).

1. Type `#pixels` and nothing else.
2. Press **Escape** if a list of pull requests opens. T3 Code uses `#` for pull
   requests, so pressing Return while that list is open can put one in your
   message.
3. Press **Return** to send.

Claude gets a copy with secrets covered. You can also name a specific file,
such as `#pixels /Users/you/Desktop/shot.png`. See [Masked
images](/cheapshot/claude-code/#masked-images) for the rest, including what a
masked copy can miss.

Without `cheapshot-paste`, typing `#pixels` in the same message as an attached
image does not hide it: the original image still goes with that message. With
`cheapshot-paste` 0.1.3 or later, it sends a masked copy instead. If T3 loads the
plugin from its own `--plugin-dir` folder, update that copy too: in testing, an old
copy there sent the original image.

## Send Claude the original

To send the unredacted image once, type `#originals` (press **Escape** if the
pull request list opens), read the list of what would go out, then type
`#originals` and the code it shows, such as `#originals 4827`. Any other message
cancels. See [Originals](/cheapshot/claude-code/#originals) for the limits.

## A second Claude account

A Claude provider in T3 Code can have its own **CLAUDE_CONFIG_DIR path**. Plugins
belong to one config folder, so install cheapshot in that one too. Put your
folder in place of `~/.claude-work`:

```bash
CLAUDE_CONFIG_DIR=~/.claude-work claude plugin marketplace add all-caps-dev/cheapshot
```

```bash
CLAUDE_CONFIG_DIR=~/.claude-work claude plugin install cheapshot@all-caps-dev
```

```bash
CLAUDE_CONFIG_DIR=~/.claude-work claude plugin install cheapshot-paste@all-caps-dev --scope user
```

## Other models in T3 Code

The Claude Code plugin works only in Claude threads. `#pixels` is not available in
the others.

- **Antigravity:** make cheapshot's
  [agy-proxy launcher](https://github.com/all-caps-dev/cheapshot/blob/main/agy-proxy/clients.md)
  and set it as the **Binary path** in **Settings → Providers → Antigravity**.
  Pasted and dragged images then arrive as redacted text.
- **Codex:** install the [Codex image guard](/cheapshot/codex-image-guard/). Pasted
  and dragged images are blocked; the model sees only the file names.
- **Any other provider:** add the [MCP server](/cheapshot/mcp/) and give the agent
  a file path instead of attaching the image.

**In Antigravity and Codex threads, send text first.** T3 can send the first
message's attachments to the model that writes the thread title, and cheapshot
can't stop that. [Supported apps](/cheapshot/install/#supported-apps) has the test
results.

## Sources

Checked on 2026-12-15 against T3 Code at commit `4486ca2`:

- [Claude provider](https://github.com/pingdotgg/t3code/blob/4486ca2462680419078d820f6ca87bab9561d630/docs/user/providers-claude.md):
  setup, plugins and the config folder.
- [Composer](https://github.com/pingdotgg/t3code/blob/4486ca2462680419078d820f6ca87bab9561d630/docs/user/composer.md):
  attachments, the `#` list and Restart agent session.
- [Claude adapter](https://github.com/pingdotgg/t3code/blob/4486ca2462680419078d820f6ca87bab9561d630/apps/server/src/orchestration-v2/Adapters/ClaudeAdapter.ts)
  and [attachment line](https://github.com/pingdotgg/t3code/blob/4486ca2462680419078d820f6ca87bab9561d630/packages/provider-core/src/server/attachmentPrompt.ts):
  how an attached image is sent.
