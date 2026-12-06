# Docs check: README usage and flags against the CLI option parser (CHE-561)

Advisory only. Nothing was changed outside this file. Sources read in full:
`README.md` and `Sources/CheapshotCLI/Options.swift`. The binary's own usage text in
`Sources/CheapshotCLI/Output.swift` was read as a cross-check, and
`Sources/CheapshotCLI/Runner.swift` was checked where the README describes a behaviour
the parser does not encode. No reviewed commit: every citation is checked against the
current tree origin/main 6f0ac742 (review pass, 2026-12-06).

## Summary

`README.md` documents 18 of the parser's options and subcommands (the ones in the
`Use`, `Redaction`, `Video`, `PDF` and `Ledger` blocks, plus `allow`). The parser in
`Sources/CheapshotCLI/Options.swift` accepts 26 more options or subcommands (the 25 rows
below, one of which holds both `mask` and its `--out`; two spellings of one option, such as `-h` and `--help`, count once, and a subcommand counts apart from its flags) that the README never names, including the whole `redact` and `mask` commands and
their flags. Three README statements are narrower than the binary: the exit-3 line, the
rules file form and `--session` on an empty value. Five more describe behaviour the parser
does not own but `Runner.swift`, the core or the hook does; the review confirmed each, so
they are listed as checked, not as mismatches. No README flag is missing from the parser,
and no default the README states is wrong. The README is therefore accurate about the default path (image
and PDF OCR with redaction) but incomplete for video tuning, rules v2, `redact`, `mask`,
clipboard output and the ledger's `--migrate`. This is a documentation gap, not a code
bug; the parser's own usage text in `Output.swift` lists most of the missing flags.

## Flags missing from the README

Each row is a parser option or subcommand that `README.md` never names. The README
column points at the section where the option belongs. A `mask` or `redact` flag gets a
row only when its name appears nowhere in the README or in another row, so `mask --rules`,
`--all-rules`, `--min-conf` and `redact --rules`, `--min-conf`, `--pages`, `--json`,
`--no-ledger` are left out.

| Option or command | Parser (Options.swift) | What it does | README (omitted at) |
|---|---|---|---|
| `--raw` | Options.swift:251 | turns redaction off for this run | README.md:32 |
| `--stats` | Options.swift:253 | prints token savings to stderr | README.md:32 |
| `--no-ledger` | Options.swift:254 | does not record this run in the ledger | README.md:32 |
| `--min-conf` | Options.swift:261 | confidence floor for redaction, default 0.3 | README.md:32 |
| `--scene` | Options.swift:262 | video scene-change threshold, default 0.25 | README.md:54 |
| `--max-frames` | Options.swift:263 | video frame cap, default 200 | README.md:54 |
| `--dedupe` | Options.swift:264 | drops a screen similar to the last, default 0.90 | README.md:54 |
| `--preset` | Options.swift:266 | replaces the rules file's preset for this run | README.md:46 |
| `--all-rules` | Options.swift:267 | ignores every toggle and preset, runs every built-in rule | README.md:46 |
| `--no-text-files` | Options.swift:268 | sends text names to the image decoder (the MCP server passes it) | README.md:32 |
| `--list-rules` | Options.swift:269 | lists built-in rules as on, off or partial | README.md:46 |
| `--migrate` | Options.swift:257 | with `--ledger`: migrates the ledger file | README.md:67 |
| `--clipboard-out` | Options.swift:284 | with `--clipboard`: puts the masked result back on the clipboard | README.md:35 |
| `--version` | Options.swift:184 | prints the version and exits | README.md:31 |
| `-h`, `--help` | Options.swift:183 | prints the usage text | README.md:31 |
| `mask` command and its `--out` | Options.swift:191, Options.swift:125, Options.swift:139 | writes a masked PNG copy of one image and allows that copy | README.md:32 |
| `redact` command | Options.swift:192, Options.swift:482 | writes a redacted copy of each image or PDF to a chosen destination | README.md:62 |
| `redact --out-dir` | Options.swift:515 | redact destination folder (required with `--beside` absent) | README.md:62 |
| `redact --beside` | Options.swift:532 | writes each redacted copy next to its original | README.md:62 |
| `redact --on-clash` | Options.swift:533 | suffix, skip or error when a copy name is taken | README.md:62 |
| `redact --quality` | Options.swift:567 | JPEG and HEIC quality, also the PDF page-picture quality | README.md:62 |
| `redact --max-pages` | Options.swift:588 | fails a PDF above this page count | README.md:62 |
| `redact --dpi` | Options.swift:598 | PDF page-picture resolution | README.md:62 |
| `redact --dry-run` | Options.swift:609 | runs the engine and names each copy, writes nothing | README.md:62 |
| `--note-passthrough` | Options.swift:193 | internal hook note recorded on the ledger line | README.md:71 |

The README's `Use` block (README.md:30-36) lists five invocations. The parser's own
usage text (`Output.swift:15-49`) lists thirteen, including `allow`, `mask`, `warm`,
`--clipboard-out` and `--list-rules`, so the README is shorter than the binary it
documents.

## README claims the parser does not back

No README flag is absent from the parser and no stated default is wrong. Three README
statements are narrower than what the binary does:

1. **Exit 3 is "`--clipboard` only" (README.md:38).** The parser also builds the
   `.redact` command (Options.swift:648), and `redact` exits 3 when a copy is refused
   (`RedactCommand.swift:227`; usage text `Output.swift:110` and `Output.swift:114`).
   `cheapshot warm` also exits 3 when the warm-up fails (`Warm.swift:21`), though that
   command is for the plugin hook. The README sentence should say "`--clipboard` or
   `redact`".

2. **`--session <id>` is "written verbatim and never interpreted" (README.md:71).** The
   parser treats an empty value as unset (`o.session = v.isEmpty ? nil : v`,
   Options.swift:270), so `--session ""` is dropped rather than written verbatim. The
   claim is true for a non-empty id only; a minor wording point.

3. **The rules file "is a JSON array" (README.md:46).** The parser also accepts
   `--preset` (Options.swift:266) and `--all-rules` (Options.swift:267), and the binary's
   usage text says the rules file may be a version 2 object with `version`, `preset`,
   `disabled` and `presets` (`Output.swift:55-62`). The README presents the array form
   only, which is narrower than what the binary accepts.

Checked and backed outside the parser (not mismatches; the README is accurate):

- **`--cleanshot` falls back to ~/Desktop (README.md:33, README.md:38).** README.md:38
  means CleanShot's export folder, not a folder argument; the parser takes only an
  optional count (Options.swift:301-304). The folder and the fallback are
  `Runner.swift:1051-1053`.
- **An empty or unreadable `--newest` folder exits 1 (README.md:38).** The parser takes
  the folder and count (Options.swift:292-300); `Runner.swift:51-66` returns 1 and names
  the folder.
- **`--pages` on a non-PDF input is exit 2 (README.md:62).** The parser takes `--pages`
  for any input (Options.swift:280); `Runner.swift:640-643` refuses a non-PDF with exit 2.
- **`--video` needs ffmpeg (README.md:26).** The parser has no ffmpeg check
  (Options.swift:282); the frame source is `Sources/CheapshotCore/Video/FFmpegFrameSource.swift`.
- **Environment variables (README.md:71, README.md:82).** No `case` reads them in
  Options.swift:250-309, by design: `$CHEAPSHOT_RULES` is read in
  `Sources/CheapshotCore/Pipeline/Pipeline.swift:30`, and `CHEAPSHOT_STRICT`,
  `CHEAPSHOT_PASSTHROUGH` and `CHEAPSHOT_NO_WARM` belong to the plugin hooks.

## Follow-ups

1. **README.md:31 says "OCR one file".** That comment describes the one-file example,
   so it is not wrong; the parser also accepts a list (`case files([String])`,
   Options.swift:18, and `o.command = .files(positional)`, Options.swift:373). Optional:
   add a multi-file example.

2. **README.md:32 should mention the other default-path flags.** `--raw`, `--stats`,
   `--no-ledger`, `--min-conf` and `--no-text-files` (Options.swift:251-268) are the
   flags a user is most likely to reach for next to `--json`. Add one line or link to
   the docs site's flag list.

3. **README.md:46 should document rules v2.** The parser accepts `--preset`
   (Options.swift:266), `--all-rules` (Options.swift:267) and `--list-rules`
   (Options.swift:269), and the rules file can be a version 2 object
   (`Output.swift:55-62`). A short paragraph would close the gap.

4. **README.md:54 should list the video tuning flags.** `--scene`
   (Options.swift:262), `--max-frames` (Options.swift:263) and `--dedupe`
   (Options.swift:264) are absent, though the video section is the natural place for
   them.

5. **README.md:62 should introduce the `redact` command.** The parser has a full
   `redact` subcommand (Options.swift:192, Options.swift:482) with `--out-dir`,
   `--beside`, `--on-clash`, `--quality`, `--dry-run`, `--pages`, `--max-pages` and
   `--dpi` (Options.swift:515-609). The PDF section mentions `--force-ocr` but never
   `redact`.

6. **README.md:32 should mention `mask`.** The parser has a `mask` subcommand
   (Options.swift:191, Options.swift:125) that writes a masked PNG and allows only that
   copy, with `--out` (Options.swift:139). It is a user-facing command with no README
   entry.

7. **README.md:35 should mention `--clipboard-out`.** The parser accepts it
   (Options.swift:284) and refuses it without `--clipboard` (Options.swift:358). The
   clipboard paragraph is the right place for the round-trip behaviour.

8. **README.md:38 should state the redact exit 3.** `RedactCommand.swift:227` returns 3
   for a refused redact copy (built at Options.swift:648; usage text `Output.swift:110`
   and `Output.swift:114`), which the README's "3 (`--clipboard` only)" line omits.
   Fixing this also fixes mismatch 1 above.

9. **README.md:96 says the docs site "has every flag".** That holds for the main
   parser: `site/src/content/docs/use.md` covers `--raw`, `--stats`, `--min-conf`, the
   video tuning flags, `--preset`, `--list-rules`, `--migrate`, `--clipboard-out` and
   `mask`, so most rows above are a README choice, not a missing reference. It does not
   hold for `redact`: no page under `site/src/content/docs/` documents the `redact`
   command or its flags (Options.swift:482-609), so README.md:96 is false for that
   command. Add a `redact` section to the docs site (and a line in the README).

10. **README.md:71 should document `--migrate`.** The parser accepts `--migrate` with
    `--ledger` (Options.swift:257) and refuses it without (Options.swift:363). The
    ledger paragraph names `--days`, `--by-mode` and `--by-session` but not `--migrate`.

11. **`--note-passthrough` (Options.swift:193) is internal but still in the parser.**
    It is fine to leave it out of the README, but the docs site's flag reference should
    say it is for the hook, not a user flag.
