# Inventory: README command examples and the flags each uses (CHE-647)

Advisory only. No source file was changed. Sources read in full: `README.md` and
`Sources/CheapshotCLI/Options.swift`. `Sources/CheapshotCLI/Runner.swift` and
`Sources/CheapshotCLI/Warm.swift` were read to place the `warm` subcommand, which does not
go through the parser. Written at origin/main a63fa96d; every citation is as of
origin/main e5a2ec19. Between the two, #230 rewrote the README's lead (the Claude Code
section moved to the top and absorbed the plugin paragraph, and Install now follows it), so
every README line number moved; the flags the README names did not change.
`Sources/CheapshotCLI/` is the same at both commits.

## Summary

`README.md` names the `cheapshot` binary in 20 places, one row each below: 9 fenced
command lines (README.md:46, README.md:47, README.md:48, README.md:49, README.md:50,
README.md:62, README.md:70, README.md:78, README.md:79), 3 inline invocations in prose
(README.md:17 `allow`, README.md:19 `warm`, README.md:57 `--rules`), and 8 prose mentions
of a flag with no command line of its own (README.md:16, README.md:41, README.md:53,
README.md:65 twice, README.md:73, README.md:83, README.md:84). Eight more commands in the
README are not the `cheapshot` binary: two `brew install` lines (README.md:10,
README.md:35), two `make` steps (README.md:37, README.md:38), two `claude` plugin commands
(README.md:11, README.md:12) and two `npx` MCP launches (README.md:26 inline,
README.md:89).

Every flag the README attaches to `cheapshot` is defined in
`Sources/CheapshotCLI/Options.swift`: 17 distinct flags, each with a `case` line in the
parser. No flag in the README is unknown to the parser. The one command the README names
that `Options.swift` does not parse is the `warm` subcommand (README.md:19), handled
before the parser at `Sources/CheapshotCLI/Runner.swift:9` and in
`Sources/CheapshotCLI/Warm.swift:15`; it takes no flags.

The parser also defines 13 main-loop flags, 4 early words and 2 subcommands the README
never names: `--raw`, `--stats`, `--no-ledger`, `--min-conf`, `--scene`, `--max-frames`,
`--dedupe`, `--preset`, `--all-rules`, `--no-text-files`, `--list-rules`, `--migrate` and
`--clipboard-out`; `-h`, `--help`, `--version` and `--note-passthrough`; plus the `mask`
subcommand with its `--out` and the `redact` subcommand with its 7 own flags
(`--out-dir`, `--beside`, `--on-clash`, `--quality`, `--max-pages`, `--dpi`, `--dry-run`).
That gap is documented in `docs/analysis/docs-check-readme-cli.md` (whose README line
numbers predate #230); this file is the example-by-example view of the flags the README
does show.

## Examples

One row per place the README names the `cheapshot` binary, in README order. "Defined"
names the `Options.swift` line that parses the flag. A flag listed as "prose" is named in
the README text but not written into a command line.

| # | README | Command as written | Flags used | Defined in Options.swift |
|---|---|---|---|---|
| 1 | README.md:16 | prose: rules file from `--rules`, else `$CHEAPSHOT_RULES` | `--rules` | Options.swift:265 |
| 2 | README.md:17 | inline: `cheapshot allow <path>` | none (a subcommand) | Options.swift:185-189 |
| 3 | README.md:19 | inline: `cheapshot warm` | none (a subcommand) | not in Options.swift; Runner.swift:9 and Warm.swift:15 |
| 4 | README.md:41 | prose: "`--video` needs ffmpeg on your PATH" | `--video` (a requirement note) | Options.swift:282 |
| 5 | README.md:46 | `cheapshot shot.png` | none | n/a (a positional file) |
| 6 | README.md:47 | `cheapshot --json shot.png` | `--json` | Options.swift:252 |
| 7 | README.md:48 | `cheapshot --cleanshot` | `--cleanshot` | Options.swift:301 |
| 8 | README.md:49 | `cat notes.txt \| cheapshot --text -` | `--text` (value `-`, stdin) | Options.swift:281; stdin at Options.swift:16 and Runner.swift:598-611 |
| 9 | README.md:50 | `cheapshot --clipboard` | `--clipboard` | Options.swift:283 |
| 10 | README.md:53 | prose: exit codes for `--json`, `--clipboard`, `--newest`, `--cleanshot` | `--json`, `--clipboard`, `--newest`, `--cleanshot` | Options.swift:252, Options.swift:283, Options.swift:292, Options.swift:301 |
| 11 | README.md:57 | inline: `cheapshot --rules my-rules.json shot.png` | `--rules` | Options.swift:265 |
| 12 | README.md:62 | `cheapshot --video screen.mp4` | `--video` | Options.swift:282 |
| 13 | README.md:65 | prose: `--frames-at 2:00,13:20` (video section) | `--frames-at` | Options.swift:285 |
| 14 | README.md:65 | prose: `--chapters meta.json` (video section) | `--chapters` | Options.swift:290 |
| 15 | README.md:70 | `cheapshot --pages 3-5 report.pdf` | `--pages` | Options.swift:280 |
| 16 | README.md:73 | prose: `--json` reports the lane per page; `--force-ocr`; `--pages` on a non-PDF is a usage error | `--json`, `--force-ocr`, `--pages` | Options.swift:252, Options.swift:255, Options.swift:280 |
| 17 | README.md:78 | `cheapshot --ledger` | `--ledger` | Options.swift:256 |
| 18 | README.md:79 | `cheapshot --ledger --by-mode` | `--ledger`, `--by-mode`; prose `--by-session` | Options.swift:256, Options.swift:258; Options.swift:259 |
| 19 | README.md:83 | prose: `--session <id>`, `--via read_hook\|prompt_hook\|mcp\|cli` (`\|auto_ocr` since 2026-12-10), `--ledger --json` | `--session`, `--via`, `--ledger`, `--json` | Options.swift:270, Options.swift:271, Options.swift:256, Options.swift:252 |
| 20 | README.md:84 | prose: `--by-mode` combines with `--json` and `--days` | `--by-mode`, `--json`, `--days` | Options.swift:258, Options.swift:252, Options.swift:260 |

Non-`cheapshot` commands, listed so the inventory covers every fenced or inline command in
the README. None of their flags are read by `Options.swift`.

| # | README | Command as written | Flags used | Parsed by Options.swift |
|---|---|---|---|---|
| 21 | README.md:10 | `brew install all-caps-dev/tap/cheapshot` (Claude Code block) | `install` (a brew verb) | no, a brew command |
| 22 | README.md:11 | `claude plugin marketplace add all-caps-dev/cheapshot` | `add` (a claude verb) | no, the claude CLI |
| 23 | README.md:12 | `claude plugin install cheapshot@all-caps-dev` | `install` (a claude verb) | no, the claude CLI |
| 24 | README.md:26 | inline: `npx -y cheapshot-mcp@0.1.4` (T3 Code section) | `-y` (an npx flag) | no, npx runs the MCP package |
| 25 | README.md:35 | `brew install all-caps-dev/tap/cheapshot` (Install block) | `install` (a brew verb) | no, a brew command |
| 26 | README.md:37 | `make` | none | no, a make target |
| 27 | README.md:38 | `sudo make install` | `install` (a make target); `PREFIX=...` is a make variable | no, a make command |
| 28 | README.md:89 | `npx -y cheapshot-mcp@0.1.4` | `-y` (an npx flag) | no, npx runs the MCP package |

The 17 distinct `cheapshot` flags in the README are `--json`, `--cleanshot`, `--text`,
`--clipboard`, `--rules`, `--video`, `--frames-at`, `--chapters`, `--pages`,
`--force-ocr`, `--ledger`, `--by-mode`, `--by-session`, `--session`, `--via`, `--days` and
`--newest`. Every one has a `case` in the parser (`Options.swift:252`,
`Options.swift:301`, `Options.swift:281`, `Options.swift:283`, `Options.swift:265`,
`Options.swift:282`, `Options.swift:285`, `Options.swift:290`, `Options.swift:280`,
`Options.swift:255`, `Options.swift:256`, `Options.swift:258`, `Options.swift:259`,
`Options.swift:270`, `Options.swift:271`, `Options.swift:260`, `Options.swift:292`).

## Unknown flags

No flag the README attaches to `cheapshot` is unknown to
`Sources/CheapshotCLI/Options.swift`. Each of the 17 distinct flags above has a `case` in
the parser's main loop (`Options.swift:250-309`), including the three that appear only in
prose (`--force-ocr` at Options.swift:255, `--newest` at Options.swift:292 and `--days` at
Options.swift:260).

The one `cheapshot` word in the README that `Options.swift` does not parse is the `warm`
subcommand (README.md:19). It is routed before the parser at
`Sources/CheapshotCLI/Runner.swift:9`, and `Sources/CheapshotCLI/Warm.swift:16-18` refuses
any argument with exit 2, so it takes no flags at all. That is a subcommand, not an unknown
flag.

Two tokens could read as flags to a skimming reader and are not `cheapshot` flags:

- `-y` in `npx -y cheapshot-mcp@0.1.4` (README.md:26, README.md:89) belongs to `npx`.
- `PREFIX=...` in `sudo make install` (README.md:38) is a make variable, not an option.

The parser also defines flags the README never shows. They are not unknown, but they are
absent from the README's examples: `--raw` (Options.swift:251), `--stats`
(Options.swift:253), `--no-ledger` (Options.swift:254), `--min-conf` (Options.swift:261),
`--scene` (Options.swift:262), `--max-frames` (Options.swift:263), `--dedupe`
(Options.swift:264), `--preset` (Options.swift:266), `--all-rules` (Options.swift:267),
`--no-text-files` (Options.swift:268), `--list-rules` (Options.swift:269), `--migrate`
(Options.swift:257), `--clipboard-out` (Options.swift:284), `-h` and `--help`
(Options.swift:183), `--version` (Options.swift:184) and `--note-passthrough`
(Options.swift:193). The `mask` command and its `--out` (Options.swift:191,
Options.swift:139) and the `redact` command and its `--out-dir`, `--beside`, `--on-clash`,
`--quality`, `--max-pages`, `--dpi` and `--dry-run` (Options.swift:192, Options.swift:482,
Options.swift:515, Options.swift:532, Options.swift:533, Options.swift:567,
Options.swift:588, Options.swift:598, Options.swift:609) are also absent.

## Follow-ups

1. **No README example is broken.** Every flag in a `cheapshot` example is parsed. The
   inventory found no missing `case` and no typo in a flag name, so no README fix is
   required for correctness. Nothing keeps it that way: no test under `Tests/` and no
   script under `scripts/` compares the README's flags with the parser
   (`scripts/check-readme.sh:3-14` checks only the length, the section headings and a few
   fixed lines, such as the brew and plugin install lines), so a renamed flag
   would leave a stale README example with no failing check.

2. **Add the missing default-path flags to the `Use` block.** `--raw`
   (Options.swift:251), `--stats` (Options.swift:253), `--no-ledger` (Options.swift:254),
   `--min-conf` (Options.swift:261) and `--no-text-files` (Options.swift:268) sit beside
   `--json` in the parser and have no README example. This repeats follow-up 2 in
   `docs/analysis/docs-check-readme-cli.md`. The README is held to 100 lines
   (`scripts/check-readme.sh:4`) and is at 100 now, so a link to the docs site's flag list
   fits better than new lines.

3. **Give `mask` and `redact` an example each.** Neither command appears in a README
   command block. `mask` writes a masked PNG and allows only that copy
   (Options.swift:191, Options.swift:125, Options.swift:139); `redact` writes redacted
   copies to a chosen destination (Options.swift:192, Options.swift:482, Options.swift:515).
   This repeats follow-ups 5 and 6 in `docs/analysis/docs-check-readme-cli.md`.

4. **The video section names three of the parser's six video flags.** `--scene`
   (Options.swift:262), `--max-frames` (Options.swift:263) and `--dedupe`
   (Options.swift:264) have no README example, while `--video` (Options.swift:282),
   `--frames-at` (Options.swift:285) and `--chapters` (Options.swift:290) do.

5. **The ledger section shows `--by-mode` but not `--migrate`.** `--migrate`
   (Options.swift:257) is accepted only with `--ledger` and refused without
   (Options.swift:363), and no README example uses it. This repeats follow-up 10 in
   `docs/analysis/docs-check-readme-cli.md`.

6. **README.md:84 mentions `--days` in prose only.** `--days` (Options.swift:260) has no
   command block, so a reader has to infer the syntax from the sentence. A one-line
   example such as `cheapshot --ledger --by-mode --days 7` would show it.
