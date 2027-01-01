# Install cheapturn (for coding agents)

You are installing cheapturn for the person you are working with. It reads the text in images on their Mac and hides secrets, so you get the text instead of the picture.

**Show them the full plan of changes and get their approval before you run or write anything.**

Two rules for the whole install:

- Never set `CHEAPSHOT_ALLOW_RAW`. Redaction stays on.
- Do the steps in order. Do step 3 if you are Claude Code, or step 4 if you are another agent, not both.

## 1. Check macOS

```bash
sw_vers -productVersion
```

It must be 13 or newer. If it isn't, stop and tell them.

## 2. Install or update the program

See what is there first:

```bash
command -v cheapturn cheapshot
```

- **Neither is there.** Install it:

  ```bash
  brew install all-caps-dev/tap/cheapturn
  ```

- **`cheapturn` is there.** Don't run `brew install`: Homebrew upgrades an outdated formula on install. Go to the next step.

- **Only `cheapshot` is there.** It is version 0.7.3 or older, from before the rename. Update it before step 2:

  ```bash
  brew update
  brew upgrade all-caps-dev/tap/cheapturn
  ```

  Then take out the two old plugins. Setup in step 2 installs the new ones, `cheapturn` and `cheapturn-paste`. Old and new must not both be on.

  ```bash
  claude plugin uninstall cheapshot@all-caps-dev
  claude plugin uninstall cheapshot-paste@all-caps-dev
  ```

  If their permission rules have the old name, such as `Bash(cheapshot allow:*)` or `mcp__plugin_cheapshot_cheapshot__cheapshot_ocr`, offer to add the same rules for `cheapturn` and `mcp__plugin_cheapturn_cheapshot__cheapshot_ocr`, deny rules above all. A rule covers only the name in it.

Reading video also needs ffmpeg. Ask first, then run `brew install ffmpeg`.

## 3. If you are Claude Code: connect the plugins

1. Run setup:

   ```bash
   cheapturn setup
   ```

   With no terminal to ask in, it prints the commands it would run, changes nothing, and ends with "Not protected yet". That is expected here. If there is nothing to change, it goes straight to the result.

2. Show them that list. After they approve, run:

   ```bash
   cheapturn setup --yes
   ```

   It ends with "Protected", "Protected, except for some pastes" and what to change, or "Not protected yet" and the reason. Pass that on word for word.

3. If the plugins were already installed, update them too, after the program in step 2. Setup installs `cheapturn-paste` if it was missing, but it doesn't update a plugin that is there.

   ```bash
   claude plugin marketplace update all-caps-dev
   claude plugin update cheapturn@all-caps-dev
   claude plugin update cheapturn-paste@all-caps-dev
   ```

4. Tell them to start a new session.

Tell them what they now have:

- `cheapturn` reads image files named by path.
- `cheapturn-paste` sends screenshots pasted or dragged into a prompt as redacted text instead of pixels. Its `#pixels` sends a masked copy of the paste: a copy with the secrets it found covered.
- `#pixels` on a Read and `#originals` need plugin 0.3.10 with cheapturn 0.8.0.
- Both plugins also work in the Claude desktop app's Code tab and in T3 Code, from that one install.
- **Not covered:** the desktop app's Chat, claude.ai and mobile run no local hooks, so a screenshot pasted there still goes as pixels.

## 4. If you are another agent: add the MCP server

1. Check for Node 22 or later, which provides `npx`:

   ```bash
   node --version
   ```

   If it is missing, ask them to get it from https://nodejs.org/en/download.

2. Prepare this stdio MCP server for your own MCP config: command `npx`, args `["-y", "cheapturn-mcp@0.1.8"]`.

   If you are Codex, also set `view_image = false` under `[features]` in `~/.codex/config.toml`. If that table exists, add the line to it.

3. Show them the config change before you save it.

Tell them what this covers:

- A file is read as redacted text only when you call `cheapshot_ocr` on its path. If you open it with your own image tool, the model gets the original.
- **Not covered:** a screenshot they paste or drag into your app still goes to the model as a picture.

## 5. Test it

This needs no screen capture. Run it and show them the output:

```bash
echo 'API_KEY=AKIAIOSFODNN7EXAMPLE' | cheapturn --text -
```

It should print `API_KEY=[AWS_KEY]`.

Then check that Vision, the Mac's text reader, works:

```bash
cheapturn warm
```

It prints nothing when all is well. The first time can take up to a minute.
