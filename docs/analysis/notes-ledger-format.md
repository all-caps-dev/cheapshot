# Ledger file format and migration

Read-only analysis of `Sources/CheapshotPortable/Ledger/Ledger.swift` and
`Sources/CheapshotPortable/Ledger/LedgerMigration.swift`, written for CHE-639 at origin/main
`a63fa96d`; citations checked against the current tree origin/main `e5a2ec19` (neither file, nor
any other cited file, changed between the two). The card names `Sources/CheapshotCore/Ledger/`,
which does not exist; the files live under `Sources/CheapshotPortable/Ledger/`. No source file
changed. Every claim below cites a file and line in the tree.

## Summary

The ledger is a newline-delimited JSON file named `ledger.jsonl` (`Sources/CheapshotPortable/Ledger/Ledger.swift:171`),
one `LedgerEntry` object per line (`Sources/CheapshotPortable/Ledger/Ledger.swift:168-170`). Each line is encoded with
`JSONEncoder` and `.sortedKeys` (`Sources/CheapshotPortable/Ledger/Ledger.swift:286`), so key order is deterministic and
alphabetical, which the coding test pins (`Tests/CheapshotPortableTests/LedgerEntryCodingTests.swift:26-34`).
Every line ends with a single `0x0A` (`Sources/CheapshotPortable/Ledger/Ledger.swift:289-291`), and appends go out as one
`write(2)` on an `O_APPEND` descriptor with mode `0644` (`Sources/CheapshotPortable/Ledger/Ledger.swift:351-355`), or one
`WriteFile` with `FILE_APPEND_DATA` on Windows (`Sources/CheapshotPortable/Ledger/Ledger.swift:339-349`).

The base fields are `ts`, `mode`, `inputs`, `image_tokens`, `text_tokens`, `saved`, `redactions`
(`Sources/CheapshotPortable/Ledger/Ledger.swift:7-13`, key names at `Sources/CheapshotPortable/Ledger/Ledger.swift:42-48`). Five optional fields widen a line:
`raw`, `passthrough_reason`, `rules_off`, `session`, `via` (`Sources/CheapshotPortable/Ledger/Ledger.swift:16-32`). Unset
optionals are omitted from the JSON rather than written as null, which the test asserts
(`Tests/CheapshotPortableTests/LedgerEntryCodingTests.swift:79-81`). `saved` is computed as
`max(0, imageTokens - textTokens)` when an entry is built (`Sources/CheapshotPortable/Ledger/Ledger.swift:55`), but a stored
`saved` read back from disk is kept as written and never recomputed
(`Tests/CheapshotPortableTests/LedgerEntryCodingTests.swift:40-46`).

`LedgerMigration.swift` does not change the ledger line format. It imports old v0.4.x daily TSV
files from `~/.claude/cheapshot-ledger` (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:5-7`) into `ledger.jsonl` as
ordinary `LedgerEntry` lines (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:75`), deduplicates them against lines the
ledger already holds (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:90-98`), and then writes a marker file named
`migrated-tsv.json` beside the ledger (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:11`, `Sources/CheapshotPortable/Ledger/LedgerMigration.swift:104-106`).
The TSV files themselves are left in place (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:32-37`).

TLDR: `ledger.jsonl` is sorted-key JSON, one entry per LF-terminated line, appended in a single
write; migration only appends equivalent lines and records which directories it imported in
`migrated-tsv.json`.

## Format

### Location

Two functions state the path rule. The shipped CLI (macOS only, `Package.swift:19-31`) and the
rules-file fallback use `Ledger.resolveURL` (`Sources/CheapshotPortable/Ledger/Ledger.swift:176-185`,
`Sources/CheapshotCLI/Runner.swift:240`, `Sources/CheapshotCore/Pipeline/Pipeline.swift:31`), which
knows only rules 1 and 2 below. `Ledger.location` (`Sources/CheapshotPortable/Ledger/Ledger.swift:203-231`)
adds the Windows rule for the portable target; no code under `Sources/` calls it at `e5a2ec19`, only
the tests:

1. `$CHEAPSHOT_HOME/ledger.jsonl` when `CHEAPSHOT_HOME` is set and non-empty, on either platform
   (`Sources/CheapshotPortable/Ledger/Ledger.swift:181-183`, `Sources/CheapshotPortable/Ledger/Ledger.swift:212-215`, `Sources/CheapshotPortable/Ledger/Ledger.swift:222-223`).
2. macOS: `<home>/Library/Application Support/cheapshot/ledger.jsonl`
   (`Sources/CheapshotPortable/Ledger/Ledger.swift:184`, `Sources/CheapshotPortable/Ledger/Ledger.swift:219`). A missing home with no `CHEAPSHOT_HOME` throws
   (`Sources/CheapshotPortable/Ledger/Ledger.swift:216-218`).
3. Windows: `%LOCALAPPDATA%\cheapshot\ledger.jsonl`, never falling back to the macOS rule
   (`Sources/CheapshotPortable/Ledger/Ledger.swift:220-230`). A missing `LOCALAPPDATA` and `CHEAPSHOT_HOME` throws
   (`Sources/CheapshotPortable/Ledger/Ledger.swift:226-228`).

The Windows long-path `\\?\` prefix is added only at the `CreateFileW` call
(`Sources/CheapshotPortable/Ledger/Ledger.swift:335-342`, `Sources/CheapshotPortable/Ledger/Ledger.swift:249-256`).

### Line shape

A line is a compact JSON object. With every optional field absent, the sorted key order is
`image_tokens`, `inputs`, `mode`, `redactions`, `saved`, `text_tokens`, `ts`; the coding test walks
that order with `raw` and `rules_off` set, so it checks them in their sorted places too
(`Tests/CheapshotPortableTests/LedgerEntryCodingTests.swift:29`). When
present, the optional keys sort as `passthrough_reason`, `raw`, `rules_off`, `session`, `via`
around those names, because `.sortedKeys` orders every key alphabetically
(`Sources/CheapshotPortable/Ledger/Ledger.swift:286`). Example of a fully populated, non-pass-through line:

```json
{"image_tokens":1200,"inputs":1,"mode":"image","raw":true,"redactions":3,"rules_off":2,"saved":1100,"session":"abc","text_tokens":100,"ts":"2026-12-07T06:25:59Z","via":"read_hook"}
```

Field meanings and presence rules:

| Key | Type | Written when | Source |
|---|---|---|---|
| `ts` | string, `yyyy-MM-dd'T'HH:mm:ss'Z'` UTC | always | `Sources/CheapshotPortable/Ledger/Ledger.swift:68-76`, format test `Tests/CheapshotPortableTests/LedgerEntryCodingTests.swift:95-99` |
| `mode` | string | always | `Sources/CheapshotPortable/Ledger/Ledger.swift:8` |
| `inputs` | integer | always | `Sources/CheapshotPortable/Ledger/Ledger.swift:9` |
| `image_tokens` | integer | always | `Sources/CheapshotPortable/Ledger/Ledger.swift:10` |
| `text_tokens` | integer | always | `Sources/CheapshotPortable/Ledger/Ledger.swift:11` |
| `saved` | integer, `max(0, image_tokens - text_tokens)` at construction | always | `Sources/CheapshotPortable/Ledger/Ledger.swift:12`, `Sources/CheapshotPortable/Ledger/Ledger.swift:55` |
| `redactions` | integer | always | `Sources/CheapshotPortable/Ledger/Ledger.swift:13` |
| `raw` | bool `true` | only when redaction was off for the run | `Sources/CheapshotPortable/Ledger/Ledger.swift:14-16`, set at `Sources/CheapshotCore/Pipeline/Pipeline.swift:857-862` |
| `passthrough_reason` | string, one of `allow`, `passthrough_env`, `error`, `over_cap`, `no_text` | only on a `mode: "passthrough"` line | `Sources/CheapshotPortable/Ledger/Ledger.swift:17-19`, `Sources/CheapshotPortable/Ledger/Ledger.swift:37`, `Sources/CheapshotPortable/Ledger/Ledger.swift:62-64` |
| `rules_off` | integer | only when built-in rules were switched off | `Sources/CheapshotPortable/Ledger/Ledger.swift:20-22`, set at `Sources/CheapshotCLI/Runner.swift:247` and `Sources/CheapshotCLI/RedactCommand.swift:191` |
| `session` | opaque string, caller-supplied | only when `--session` was non-empty | `Sources/CheapshotPortable/Ledger/Ledger.swift:23-28`, `Sources/CheapshotPortable/Ledger/Ledger.swift:57` |
| `via` | string, one of `read_hook`, `prompt_hook`, `mcp`, `cli`, `auto_ocr` (the CLI rejects anything else; `auto_ocr` added 2026-12-10) | only when `--via` was set | `Sources/CheapshotPortable/Ledger/Ledger.swift:29-32`, `Sources/CheapshotPortable/Ledger/Ledger.swift:40`, `Sources/CheapshotPortable/Ledger/Ledger.swift:58`, `Sources/CheapshotCLI/Options.swift:276-277` |

Modes seen in the tree: `image` and `pdf` (`Sources/CheapshotCore/Pipeline/Pipeline.swift:850-853`),
`video` (`Sources/CheapshotCLI/Runner.swift:1025`), `redact` (`Sources/CheapshotCLI/RedactCommand.swift:186`),
and `passthrough` (`Sources/CheapshotPortable/Ledger/Ledger.swift:63`).

An empty `session` or `via` passed to the initializer is stored as nil (`Sources/CheapshotPortable/Ledger/Ledger.swift:57-58`),
and `summaryBySession` treats an empty id read from disk as untagged as well
(`Sources/CheapshotPortable/Ledger/Ledger.swift:445-446`), reported as `(untagged)` (`Sources/CheapshotPortable/Ledger/Ledger.swift:160`).

### Escaping and encoding

String values are escaped by Foundation's `JSONEncoder` with no output options beyond
`.sortedKeys` (`Sources/CheapshotPortable/Ledger/Ledger.swift:286`); there is no custom escaping layer. `session` is opaque and
stored verbatim (`Sources/CheapshotPortable/Ledger/Ledger.swift:23-28`, `Sources/CheapshotPortable/Ledger/Ledger.swift:490-491`). Only the terminal table sanitizes
it: control, format and Unicode line/paragraph separator scalars become `?`
(`Sources/CheapshotPortable/Ledger/Ledger.swift:492-499`). The stored JSON keeps the original text.

### Append behaviour

`append(_:)` encodes one entry and appends a newline (`Sources/CheapshotPortable/Ledger/Ledger.swift:288-292`).
`append(contentsOf:)` builds one buffer for every entry, and if the existing file's last byte is
not `0x0A` it writes a newline first, so a new line is not glued to a cut-off fragment
(`Sources/CheapshotPortable/Ledger/Ledger.swift:304-313`, `Sources/CheapshotPortable/Ledger/Ledger.swift:316-322`). An empty array writes nothing and creates no
file (`Sources/CheapshotPortable/Ledger/Ledger.swift:305`). The write is one syscall; a short write throws
(`Sources/CheapshotPortable/Ledger/Ledger.swift:354-355`, `Sources/CheapshotPortable/Ledger/Ledger.swift:348-349`), so a failed append can leave earlier bytes and
a fragment without a trailing newline (`Sources/CheapshotPortable/Ledger/Ledger.swift:294-303`).

### Read behaviour

`entries()` reads the file as strict UTF-8 and drops any line that fails to decode, returning
the rest (`Sources/CheapshotPortable/Ledger/Ledger.swift:359-364`). `entriesSkippingUndecodable()` reads raw bytes and decodes
each LF-split line on its own, so a fragment cut inside a multibyte character is skipped instead
of failing the whole read (`Sources/CheapshotPortable/Ledger/Ledger.swift:366-375`). Only migrate's dedupe uses the tolerant
reader (`Sources/CheapshotPortable/Ledger/Ledger.swift:368-370`); the summary path uses the strict one, so a mid-character
fragment makes `--ledger` throw (`Sources/CheapshotPortable/Ledger/Ledger.swift:298-300`).

### How the format is consumed

`summary(days:)` filters out `passthrough` lines before counting runs, tokens and savings, and
reports them separately as `passthroughs` (`Sources/CheapshotPortable/Ledger/Ledger.swift:385-408`). Lines with
`via == "prompt_hook"` are split out of `saved` into `savedAlongside`, and the real rate is
computed without their image tokens (`Sources/CheapshotPortable/Ledger/Ledger.swift:393-407`). An absent or unknown `via` counts
as real savings (`Sources/CheapshotPortable/Ledger/Ledger.swift:393-395`). `summaryByMode` and `summaryBySession` use the same
exclusions and the same real split (`Sources/CheapshotPortable/Ledger/Ledger.swift:421-437`, `Sources/CheapshotPortable/Ledger/Ledger.swift:442-462`,
`Sources/CheapshotPortable/Ledger/Ledger.swift:412-417`).

## Migration

### Trigger and source

Migration runs through `cheapshot --ledger --migrate` (`Sources/CheapshotCLI/Options.swift:257`,
`Sources/CheapshotCLI/Options.swift:362-363`) and imports from the fixed directory
`<home>/.claude/cheapshot-ledger` (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:5-7`,
`Sources/CheapshotCLI/Runner.swift:259`). The CLI prints how many lines were imported, how many
matched existing lines, and how many did not parse (`Sources/CheapshotCLI/Runner.swift:266-285`).

### Steps

1. No-op when the directory does not exist or when the marker already covers it
   (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:52-53`).
2. List `*.tsv` files in sorted order, skipping entries that exist and are directories
   (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:54-62`).
3. Read every file as UTF-8 before any append, so a decode failure leaves `ledger.jsonl`
   untouched (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:64-70`, `Sources/CheapshotPortable/Ledger/LedgerMigration.swift:114-120`). Only UTF-8 is
   accepted; invalid UTF-8 throws (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:116-118`).
4. Split lines on `\n`, `\r\n` and lone `\r`, and drop one leading UTF-8 BOM so it cannot land
   in the first timestamp (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:122-139`).
5. Parse each line with at least 7 tab-separated fields. Columns are used as `ts`, `mode`,
   `inputs`, `image_tokens`, `text_tokens`, and `redactions`; the sixth column, the TSV's own
   `saved`, is not read (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:32-33`, `Sources/CheapshotPortable/Ledger/LedgerMigration.swift:70-76`). A line
   that does not parse, or whose numeric columns are not integers, is counted as `dropped` and
   skipped (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:71-74`).
6. If no rows parsed, stop without writing a marker (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:78-81`).
7. Deduplicate: read every decodable line already in the ledger with
   `entriesSkippingUndecodable()`, count them under their encoded bytes, then skip a parsed row
   when a matching line is still available. Identical TSV rows therefore import as many times as
   they appear, and matches are counted as `alreadyPresent` (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:83-97`,
   `Sources/CheapshotPortable/Ledger/LedgerMigration.swift:39-48`). The comment notes a live run with the same second and counts
   and no `--session`/`--via` can be mistaken for an already-imported row
   (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:86-89`).
8. Append only the rows that are not already present, in one `append(contentsOf:)` call
   (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:98`), then write the marker (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:101-107`).

### What the marker contains

The marker is written next to the ledger, as `migrated-tsv.json`
(`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:11`), atomically and with sorted keys (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:106`). Its
object is `{"from": <directory path>, "sources": [<every imported directory>], "count": <parsed
entry count>, "at": <ISO timestamp>}` (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:101-105`). `isMigrated(from:)`
returns true when the marker exists and lists the directory; a marker written before CHE-332
holds only `from` and still counts; a marker that cannot be read counts as covering every
directory, so a corrupt marker blocks future imports rather than risking double counting
(`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:13-20`, `Sources/CheapshotPortable/Ledger/LedgerMigration.swift:23-30`). The marker is only written after
a real import, so a run that imported nothing leaves it absent for a later retry
(`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:78-81`). A marker write that fails after the appends leaves rows with no
marker; the rerun's dedupe is what keeps them from being counted twice
(`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:83-89`).

### Effect on disk

Migration appends `LedgerEntry` lines to `ledger.jsonl` and creates or replaces
`migrated-tsv.json` in the same directory. It never edits or deletes the TSV files
(`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:32-37`). Imported rows carry no `session`, `via`, `raw`, `rules_off` or
`passthrough_reason` (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:75`), so they count as real savings under the
summary rules (`Sources/CheapshotPortable/Ledger/Ledger.swift:393-395`).

## Open questions

1. **`via` is validated by the CLI, not by `LedgerEntry`.** `--via` outside `viaValues` is a usage
   error (`Sources/CheapshotCLI/Options.swift:276-277`), so a CLI typo never reaches the ledger. The
   initializer itself accepts any non-empty string (`Sources/CheapshotPortable/Ledger/Ledger.swift:57-58`),
   and `summary` treats an unknown value as real savings
   (`Sources/CheapshotPortable/Ledger/Ledger.swift:393-395`), so only a library caller or a
   hand-edited line could carry an unknown value. Low stakes; is a check in the initializer worth it?
2. **The marker's `count` is not what its name suggests.** It records how many TSV rows parsed
   (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:104`), not how many were imported after dedupe
   (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:99`). No reader consumes it (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:23-30`), and the
   one test that checks it uses a fixture where the two numbers are equal
   (`Tests/CheapshotPortableTests/LedgerMigrationOrderTests.swift:89`). Is it meant as an audit
   number, and should it be the imported count or split into imported and matched?
3. **The TSV `saved` column is discarded, on purpose.** Parsing reads columns 0, 1, 2, 3, 4 and 6 but never
   column 5 (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:71-75`), and the initializer recomputes `saved` from the
   tokens (`Sources/CheapshotPortable/Ledger/Ledger.swift:55`). A v0.4.x row whose stored savings differ from
   `image_tokens - text_tokens` changes value on import. This is intended and pinned: the test
   feeds TSV savings of 0 and 999 and asserts the recomputed values
   (`Tests/CheapshotPortableTests/LedgerMigrationOrderTests.swift:5`,
   `Tests/CheapshotPortableTests/LedgerMigrationOrderTests.swift:46`). Settled; kept for the record.
4. **A corrupt marker disables migration.** `isMigrated` returns true when the marker cannot be
   parsed (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:16-20`), which is the conservative choice against double
   counting, and a test pins it (`Tests/CheapshotPortableTests/LedgerMigrationResumeTests.swift:182`).
   There is no message or repair path beyond the CLI's "already migrated" line, which does name
   the marker path (`Sources/CheapshotCLI/Runner.swift:262-264`). Should a broken marker be
   reported as broken instead?
5. **Two concurrent migrates can import twice.** Migrate checks the marker
   (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:53`), snapshots the ledger
   (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:91-92`) and appends afterwards
   (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:98`), with no lock. Two `--migrate`
   runs started together would each see no marker and none of the other's rows, and both append.
   (A live run that appends between the snapshot and the append is not a duplicate: its line is a
   different run and belongs in the ledger. The known overlap in that direction is the reverse
   one the comment names, a live line taken as an already-imported row,
   `Sources/CheapshotPortable/Ledger/LedgerMigration.swift:86-88`.) A one-time manual command makes
   this unlikely; is it worth a lock?
6. **No schema version field.** Lines carry no version marker, and evolution relies on absent
   optionals being ignored (`Sources/CheapshotPortable/Ledger/Ledger.swift:14-32`, `Sources/CheapshotPortable/Ledger/Ledger.swift:26-27`). A consumer cannot tell a
   line written before a field existed from one written without it, by design
   (`Sources/CheapshotPortable/Ledger/Ledger.swift:26-27`). Is a version key ever needed, or is the "absent means default" rule
   the permanent contract?
7. **The exact escaped bytes are not pinned.** The encoder uses Foundation defaults
   (`Sources/CheapshotPortable/Ledger/Ledger.swift:286`). The round trip is pinned: a session id
   holding a newline, ESC, DEL, a C1 control and bidi characters is appended and read back verbatim,
   which also proves the newline was escaped and did not split the line
   (`Tests/CheapshotPortableTests/LedgerTests.swift:289`), and the ledger suites run on Windows too
   (`Sources/CheapshotPortable/Ledger/Ledger.swift:330-332`). What no test pins is the byte form
   itself (for example whether `/` is written as `\/`), so Darwin and corelibs lines for the same
   entry could differ byte for byte. Migrate's dedupe is not affected: it re-encodes the decoded
   ledger lines with the same encoder before comparing
   (`Sources/CheapshotPortable/Ledger/LedgerMigration.swift:90-92`). Low value; a byte-level pin
   would only matter to an outside tool that diffs raw lines.
