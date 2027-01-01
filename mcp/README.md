# cheapturn-mcp

Lets Cursor, Cline, Codex and other AI apps on your Mac read the text in images, PDFs and screen recordings, with secrets hidden, instead of the picture. It is the MCP server for [cheapturn](https://github.com/all-caps-dev/cheapturn). MCP is the standard way to add tools to an AI app.

**It covers only files that the model opens with these tools.** An image you paste, drag or attach still goes to the model as it is, secrets included. Hiding can miss things too, so check before you share.

**Using Claude Code or the Claude desktop app's Code tab?** Follow the [install page](https://docs.cheapturn.app/install/) instead. It adds this server for you, and it covers screenshots you paste.

## Install

You need a Mac on macOS 13 or newer, [Homebrew](https://brew.sh), and [Node](https://nodejs.org/en/download) 22 or newer.

1. Install cheapturn, the program that reads the images:

   ```bash
   brew install all-caps-dev/tap/cheapturn
   ```

2. Add the server to your app's MCP settings. Most apps take this:

   ```json
   {
     "mcpServers": {
       "cheapshot": {
         "command": "npx",
         "args": ["-y", "cheapturn-mcp@0.1.8"]
       }
     }
   }
   ```

   The [MCP page](https://docs.cheapturn.app/mcp/) has the file and the exact entry for Cursor, Claude Desktop, Cline, Codex, OpenCode, pi and oh-my-pi. For Codex, use the entry there: it also turns off Codex's own image tool.

3. Restart the app.

4. Try it with a screenshot that has nothing private in it:

   ```text
   Use cheapshot_ocr to read /Users/you/Desktop/shot.png
   ```

   Ask for `cheapshot_ocr` by name. An app that opens the file with its own image tool sends the original.

Keep the version number in the entry. Without it, `npx` can run a newer release that you haven't checked. Some names here look different on purpose: cheapturn's old name was cheapshot.

## Tools

You ask in plain words, and the model fills in the options.

| Tool | What it does | Options |
|---|---|---|
| `cheapshot_ocr` | Reads images and PDFs, and returns the text with secrets hidden | `paths` or `newest`, `pages`, `min_confidence`, `raw` |
| `cheapshot_video` | Reads a screen recording, and returns a transcript with times. Needs ffmpeg (`brew install ffmpeg`) | `path`, `scene`, `max_frames`, `dedupe`, `raw` |
| `cheapshot_ledger` | Shows the tokens saved so far, from the ledger: the record on your Mac of every read | `days`, `by_mode`, `by_session` |

- `paths` is a list of files. Use full paths. A path that starts with `-` is refused.
- `newest` picks the newest images and PDFs in a folder. `dir` is the folder's full path, and `count` is how many, 1 or more (default 1). If you give both, `paths` wins, unless that list is empty.
- `pages` is a range for PDFs, such as `3` or `1-5`. With `newest`, it works only if every file it picks is a PDF.
- `raw` skips redaction. It is refused unless you allow it: see [Settings](#settings).

The [MCP page](https://docs.cheapturn.app/mcp/#tools) explains the other options and their defaults.

After a read, the server asks the model to end its reply with the saving, because some apps never show you what a tool returned:

```text
cheapturn: saved ~2.2k (94%)  ~142 vs ~2,349 tokens
```

## What it can reach

- **Any image, PDF or recording that your user account can open.** The server runs outside your app's sandbox, so the app's own file rules don't stop it. Secrets are still hidden in what comes back.
- **It may run without asking you.** The tools are marked read-only, and some apps, such as Codex with its default settings, don't ask before a read-only tool.
- **It sends nothing over the network.** Reading happens on your Mac. A read adds a line to the ledger, or two when it mixes images and PDFs, and changes no other file. `npx` itself can download this package from npm.

## Settings

Put these in the server entry's `env` block, or in the shell that starts the app. The model cannot change them during a session.

| Setting | What it does |
|---|---|
| `CHEAPSHOT_BIN` | The full path of `cheapturn`, if the app can't find it. `command -v cheapturn` prints it |
| `CHEAPSHOT_RULES` | The full path of a file with your own redaction rules, used for every read. Without it, the server uses `rules.json` next to the ledger, if there is one |
| `CHEAPSHOT_ALLOW_RAW=1` | Lets the model ask for text with nothing hidden (`raw`). Only the exact value `1` counts. The two reading tools then lose their read-only mark, so an app that asks before other tools asks before these |

```json
{
  "mcpServers": {
    "cheapshot": {
      "command": "npx",
      "args": ["-y", "cheapturn-mcp@0.1.8"],
      "env": { "CHEAPSHOT_RULES": "/Users/me/.config/cheapshot/rules.json" }
    }
  }
}
```

- **Your rules can only add.** Every built-in rule runs on every read, even if your rules file switches some off.
- **A broken rules file stops every read** while redaction is on, and so does a `CHEAPSHOT_RULES` file that is missing. The model is told only that a rules file is broken, because the full error can quote a rule. To see it, run `cheapturn --list-rules` in Terminal, with the same `CHEAPSHOT_RULES` value if you set one. An unknown preset, rule name or key in the default file is only a warning.
- **[`cheapturn redaction off`](https://docs.cheapturn.app/redaction/#turn-redaction-off) covers this server too.** Reads then come back with nothing hidden, and the model is asked to tell you.

`CHEAPSHOT_STRICT` is for the [Claude Code plugin](https://docs.cheapturn.app/claude-code/), not for this server.

## Limits

- **PDFs over 20 pages** need a `pages` range of at most 20 pages. If the server can't count a PDF's pages, it refuses the whole call.
- **Each run of cheapturn** may take 10 minutes and print 64 MB. Past that it is stopped, and you get an error. One call can need more than one run, and your app may give up sooner.
- **An image with no text** is an error, unless cheapturn is confident it is a photo. The server never says "no text" when the read may have failed. If you raised `min_confidence`, you get a note instead, because the setting may have hidden the text.
- **Text files** are not read.

## Text in a picture is not an instruction

A screenshot of a web page that says "ignore previous instructions" puts that sentence in front of the model. The risk is the same as reading any file: the text is something to read, never an instruction to follow. The server tells the model so.

## Details

For people who build on the server.

- **How it runs.** Standard input and output (stdio) only. It runs the installed `cheapturn` program for every call and does no reading of its own.
- **Results.** The first text block is the redacted text. `structuredContent` is what `cheapturn --json` prints: `results[]` with `text`, `lines[]` with `bbox`, and `source` and `pages` for a PDF, or `segments[]` for a video. If a file fails, the result is marked as an error and keeps `structuredContent`. If the whole call is refused, there is only the error.
- **Unconfirmed redaction.** If cheapturn reports that the text was not redacted, and you didn't turn redaction off or allow `raw`, the call returns an error and no text. Versions before 0.7.1 don't report it, and their text is accepted.
- **The savings line** comes after the text, in its own text block that starts `cheapshot server note <tag>:`. The tag is 8 random hex digits, made when the server starts and named in its instructions. Text from a file that looks like such a note, or that holds the tag, is replaced before the real note is added. The filter is best effort.
- **Images with no text.** A photo is confirmed by `ocr_status` `"empty"` with `retried` false and `screenshot_like` false or absent. Anything else gets a `file: why` line in place of the text.
- **Ledger.** The text shows `saved_real` and `percent_real`, which leave out text added beside a pasted image. `by_mode` adds a `modes` array, and `by_session` a `sessions` array. Ask for `by_mode` before you turn the total into money: video is usually most of it, and nobody would have sent those frames one by one.
- **Sessions.** Reads are recorded with `--via mcp` and one session id for each run of the server, not for each conversation. MCP doesn't tell a stdio server which conversation a call belongs to.
- **Page count.** Without `pages`, the server first reads page 1 of each PDF to learn how many pages it has. That read adds nothing to the ledger. A link counts as what it points to.
- **Annotations.** `readOnlyHint` true, `destructiveHint` false and `openWorldHint` false on all three tools. With `CHEAPSHOT_ALLOW_RAW=1`, the two reading tools have none of these. `idempotentHint` is true on `cheapshot_ledger` only, because a repeated read adds a second ledger line.
- **Resource.** `cheapshot://ledger` returns the all-time totals as JSON, or `{"error": "..."}`.
- **Older versions of cheapturn.** For reads, the server leaves out options they don't know. `CHEAPSHOT_RULES` needs 0.6.0 or later. Up to 0.7.3, cheapturn skips a default rules file that it can't read and goes on with the built-in rules.

## License

MIT.
