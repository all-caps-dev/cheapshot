---
title: T3 Code with Claude
description: Set up both Claude Code plugins in T3 Code. Read a screenshot by path, check attachments and choose when to share a picture.
---

[T3 Code](https://github.com/pingdotgg/t3code) uses the Claude Code login,
skills and plugins on your Mac. In Claude threads, the `cheapturn` plugin
reads files by path. You need `cheapturn-paste` for attached images.

Using [Codex or Antigravity](#other-models-in-t3-code)? **Send text only
in the first message.** T3 can send attachments to the model that writes
the thread title. Cheapturn cannot stop that.

## Set up

1. Follow the **Terminal** tab in the [install guide](/install/) for Claude
   Code, cheapturn and both plugins. Skip this if you already set them up
   in Terminal or the Claude desktop app.
2. In T3 Code, open **Settings → Providers**. Check that Claude Code is
   set up and signed in.
3. Start a new thread with a Claude model. In an existing thread, press
   **Command-K** and choose **Restart agent session**. The plugins load
   for your next message.

If your thread runs on another computer, use paths on that computer.
It must be a Mac with cheapturn and both plugins installed.

## Read a screenshot

Type the file path in your message.

```text
Read /Users/you/Desktop/shot.png
```

Claude gets text with detected secrets replaced by labels. Look for a
notice showing the saving in image tokens.

```text wrap
PreToolUse:Read says: cheapturn: saved ~2.2k (94%)  ~142 vs ~2,349 tokens. #pixels to show the agent the image
```

After several reads, the notice names the two newest files and counts
the rest, as in `#pixels to show the agent shot.png, a.png +2`.

## Attached images

:::caution
Without the `cheapturn-paste` plugin, an attachment can
go straight to Claude, secrets included. Even `#pixels` in the same message
cannot hide it. [Type the file path](#read-a-screenshot) instead.
:::

Setup installs both plugins for your user account. [See how pasting
works](/claude-code/#pasted-images). Paste, drag or attach
a screenshot in a new Claude thread. By default Claude gets redacted text
and layout hints. T3 shows the result in a
`Prompt dropped by a hook:` notice.

With `cheapturn-paste` 0.1.3 or later, include `#pixels` in the same
message to send a masked copy. If masking fails, cheapturn tries to
send text instead. **Update any copy in T3's `--plugin-dir` too.**
An older copy there sent the original in testing.

## Show Claude the picture

To show layout or color after a [read by path](#read-a-screenshot),
ask for a masked copy.

1. Type `#pixels` alone, or name a file with `#pixels /Users/you/Desktop/shot.png`.
2. If T3 opens its pull request list when you type `#`, press **Escape**.
   Otherwise **Return** can insert a pull request into your message.
3. Press **Return** to send.

Check before sharing. [Masked copies can still show secrets](/claude-code/#masked-images).
With [redaction off](/redaction/#turn-redaction-off), nothing is hidden.

## Send Claude the original

1. Type `#originals` alone. Press **Escape** if the pull request list opens.
2. Review the images and what cheapturn hid. Confirm only if you want
   Claude to see each offered image **unredacted** once.
3. Within five minutes, send `#originals` with the code shown, for example
   `#originals 4827`.

An ordinary message or a wrong code cancels the offer. `#pixels` and
`#pixels raw` leave it open. See [limits on sharing originals](/claude-code/#originals).

## A second Claude account

A Claude provider with its own **CLAUDE_CONFIG_DIR path** needs its own
plugins. Replace `~/.claude-work` with that folder.

Add the marketplace.

```bash
CLAUDE_CONFIG_DIR=~/.claude-work claude plugin marketplace add all-caps-dev/cheapturn
```

Install the file plugin.

```bash
CLAUDE_CONFIG_DIR=~/.claude-work claude plugin install cheapturn@all-caps-dev
```

Install the paste plugin for that account.

```bash
CLAUDE_CONFIG_DIR=~/.claude-work claude plugin install cheapturn-paste@all-caps-dev --scope user
```

## Other models in T3 Code

Only Claude threads use the Claude Code plugins and `#pixels`.
**Start Codex and Antigravity threads with text only.** Attachments
in the first message can reach the title model.

| Provider | Setup | Paste or drag after the first message |
| --- | --- | --- |
| Codex | Install the [Codex image guard](/codex-image-guard/). | The guard blocked both in tests. The model got the message and file names only. |
| Antigravity | Make the [agy-proxy launcher](https://github.com/all-caps-dev/cheapturn/blob/main/agy-proxy/clients.md). Set it as **Binary path** under **Settings → Providers → Antigravity**. | The model gets redacted text by default. |
| Others | Add the [MCP server](/mcp/). | Give the agent a file path instead of attaching an image. |

See [test results by app](/install/#supported-apps).

## Sources

Checked against T3 Code commit `4486ca2` on 2026-12-15.

- [Claude provider](https://github.com/pingdotgg/t3code/blob/4486ca2462680419078d820f6ca87bab9561d630/docs/user/providers-claude.md) covers setup, plugins and the config folder.
- [Composer](https://github.com/pingdotgg/t3code/blob/4486ca2462680419078d820f6ca87bab9561d630/docs/user/composer.md) covers attachments, the `#` list and Restart agent session.
- [Claude adapter](https://github.com/pingdotgg/t3code/blob/4486ca2462680419078d820f6ca87bab9561d630/apps/server/src/orchestration-v2/Adapters/ClaudeAdapter.ts)
  and [attachment line](https://github.com/pingdotgg/t3code/blob/4486ca2462680419078d820f6ca87bab9561d630/packages/provider-core/src/server/attachmentPrompt.ts) show how T3 sends an image.
