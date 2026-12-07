# CLI exit codes and user-facing error messages

Advisory inventory (CHE-580). Read-only: no source file changed. Built on 6f0ac742; every citation is checked against the current tree origin/main e5a2ec19 (the CLI sources are unchanged between the two; README lines moved and are cited as they stand now). Scope is the command line entry point (`Sources/cheapshot/Cheapshot.swift`, `Sources/CheapshotCLI/Runner.swift`, `Sources/CheapshotCLI/Output.swift`, `Sources/CheapshotCLI/RedactCommand.swift`, `Sources/CheapshotCLI/Warm.swift`) and the tests and README lines that pin it.

## Summary

The CLI returns four distinct exit codes: 0, 1, 2 and 3. Code 0 is success, 1 is a failed input or a failed run, 2 is a usage error, and 3 is used by three unrelated paths: a redact refusal, a clipboard cold-start retry or unconfirmed mask, and a failed `warm`. There is no shared enum or constant for these numbers; each return site writes the literal.

Every error message is written to stderr by the CLI itself and prefixed `cheapshot:`. Messages never carry recognized text: the redact lane routes every path through `printable` (`Sources/CheapshotCLI/RedactCommand.swift:547`) and the clipboard lane never prints a copied file's path (`Sources/CheapshotCLI/Runner.swift:845`).

The README pins only the four code meanings (`README.md:53`) and the `--pages` usage error (`README.md:73`). It still says code 3 is `--clipboard` only, which is out of date: `redact` and `warm` also exit 3 (`Sources/CheapshotCLI/RedactCommand.swift:227`, `Sources/CheapshotCLI/Warm.swift:21`). The built-in usage text's EXIT CODES block lists redact and clipboard under 3 but not warm (`Sources/CheapshotCLI/Output.swift:112`); warm's exit 3 is stated only on its own command line in the same text (`Sources/CheapshotCLI/Output.swift:48`).

## Exit codes

| Code | Condition that returns it | Pinned by |
|---|---|---|
| 0 | Successful completion. Help and version (`Sources/CheapshotCLI/Runner.swift:17`), passthrough (`:24`), list-rules (`:152`), ledger (`:264`, `:286`, `:323`), allow (`:365`, `:394`), mask (`:593`), text (`:634`), an image run with no failures (`:737`), clipboard after a successful write (`:971`, `:978`), video (`:1033`), redact with no refusal and no failure (`Sources/CheapshotCLI/RedactCommand.swift:229`), warm success (`Sources/CheapshotCLI/Warm.swift:20`). | README (`README.md:53`); tests `Tests/CheapshotCLITests/RunnerTests.swift:91`, `Tests/CheapshotCLITests/WarmTests.swift:52` |
| 1 | A failed input or a failed run. Unreadable or empty `--newest` folder (`Sources/CheapshotCLI/Runner.swift:60`, `:66`), ledger summary failure (`:324`), allow failure (`:363`, `:375`, `:381`, `:384`, `:389`), mask failure (`:525`), text read failure (`:608`, `:618`), JSON emit failure (`:138` for `--list-rules --json`, `:585` for `mask --json`, `:629`, `:717`, `:974`, `:1021`), any failed image or PDF input (`:737`), missing video or transcribe failure (`:996`, `:1004`, `:1009`), redact with a failure and no refusal (`Sources/CheapshotCLI/RedactCommand.swift:228`). An older binary that does not know `warm` treats it as a path and exits 1 (`Sources/CheapshotCLI/Warm.swift:8`). | README (`README.md:53`); tests `Tests/CheapshotCLITests/RunnerTests.swift:125`, `Tests/CheapshotCLITests/MaskTests.swift:288`, `Tests/CheapshotCLITests/RedactCommandTests.swift:329` |
| 2 | Usage error. Argument parse failure or `UsageError` (`Sources/CheapshotCLI/Runner.swift:12`, `:13`), rules file that cannot load (`:32`, `:121`), `--clipboard` without a redactor (`:44`), `allow` without a foreground terminal (`:360`), `--pages` on a non-PDF input (`:643`), `redact` with no usable rules (`Sources/CheapshotCLI/RedactCommand.swift:98`), `warm` with any argument (`Sources/CheapshotCLI/Warm.swift:18`). | README (`README.md:53`, `README.md:73`); tests `Tests/CheapshotCLITests/LedgerViaTests.swift:113`, `Tests/CheapshotCLITests/MaskTests.swift:460`, `Tests/CheapshotCLITests/RedactCommandTests.swift:709`, `Tests/CheapshotCLITests/WarmTests.swift:31` |
| 3 | Three unrelated paths. Redact: any copy refused, which wins over a failure (`Sources/CheapshotCLI/RedactCommand.swift:227`). Clipboard: a blank read after a retry (`Sources/CheapshotCLI/Runner.swift:883`, `:902`) or a mask OCR could not confirm (`:938`). Warm: the warm-up failed (`Sources/CheapshotCLI/Warm.swift:21`). | README (`README.md:53`); usage text (`Sources/CheapshotCLI/Output.swift:114`); tests `Tests/CheapshotCLITests/RedactCommandTests.swift:290`, `Tests/CheapshotCLITests/ClipboardModeTests.swift:307`, `Tests/CheapshotCLITests/ClipboardOutTests.swift:227`, `Tests/CheapshotCLITests/WarmTests.swift:62` |

Return-site details that are easy to miss:

| Site | Behavior | Source |
|---|---|---|
| Redact exit precedence | 3 when anything was refused, else 1 when anything failed, else 0; skips count as success, and a failed stdout, stderr or JSON write adds one failure | `Sources/CheapshotCLI/RedactCommand.swift:221`, `:226` |
| Clipboard write ordering | Once the clipboard is replaced the run exits 0: the `--json` result is built before the write (`:956-959`), so nothing that can fail runs after it (`:969-971`). Every failure before the write exits 1 or 3 and leaves the clipboard untouched. The write itself is the one exception: `replace` clears first, so a failed write exits 1 with the clipboard empty (`:963-965`). The JSON emit failure at `:974` is the plain lane without `--clipboard-out` and never touches the clipboard | `Sources/CheapshotCLI/Runner.swift:960`, `:964` |
| Warm compatibility | 3 means "warm is known and failed"; 1 and 2 are read by the hook as an older binary without `warm` | `Sources/CheapshotCLI/Warm.swift:6` |
| Ledger `--migrate` | Always 0, including the already-migrated, empty and unparsed-line reports | `Sources/CheapshotCLI/Runner.swift:264`, `:286` |
| Note passthrough | Always 0 after recording | `Sources/CheapshotCLI/Runner.swift:22` |

## Error messages

All user-facing messages below go to stderr, prefixed `cheapshot:`, and end with a newline. Lines marked "try" append `try: cheapshot --help`.

| Area | Message template | Source | Exit |
|---|---|---|---|
| Argument parse | `cheapshot: <UsageError.message>` plus the try line | `Sources/CheapshotCLI/Runner.swift:12` | 2 |
| Argument parse, other error | `cheapshot: <error>` | `Sources/CheapshotCLI/Runner.swift:13` | 2 |
| Rules file | `cheapshot: <error>` when a named rules file is missing or bad | `Sources/CheapshotCLI/Runner.swift:32`, `:121` | 2 |
| Rules warning | `cheapshot: warning: <warning>` | `Sources/CheapshotCLI/Runner.swift:111` | 0 |
| Rules mark | One stderr notice when a rules file switches built-in rules off | `Sources/CheapshotCLI/Runner.swift:89` | 0 |
| Clipboard guard | `cheapshot: --clipboard always redacts` | `Sources/CheapshotCLI/Runner.swift:44` | 2 |
| Newest directory | `cheapshot: cannot read directory <dir>: <reason>` | `Sources/CheapshotCLI/Runner.swift:59` | 1 |
| Newest empty | `cheapshot: no images or PDFs in <dir>` | `Sources/CheapshotCLI/Runner.swift:65` | 1 |
| Input missing | `cheapshot: no such file <path>` | `Sources/CheapshotCLI/Runner.swift:655` | 1 |
| Input unreadable | `cheapshot: cannot read <file>` | `Sources/CheapshotCLI/Runner.swift:672` | 1 |
| PDF input error | `cheapshot: <error>`; image input error as `cheapshot: <file>: <error>` | `Sources/CheapshotCLI/Runner.swift:678` | 1 |
| OCR retry blank | `cheapshot: <file>: no text found after a retry (a likely OCR failure)` | `Sources/CheapshotCLI/Runner.swift:694` | 0 |
| Pages flag misuse | `cheapshot: --pages applies to PDF input only, not <file>` plus the try line | `Sources/CheapshotCLI/Runner.swift:642` | 2 |
| Text stdin | `cheapshot: cannot read stdin` or `cheapshot: cannot read stdin: not UTF-8, or UTF-16 with a byte order mark` | `Sources/CheapshotCLI/Runner.swift:606` | 1 |
| Text file | `cheapshot: cannot read <path>` | `Sources/CheapshotCLI/Runner.swift:617` | 1 |
| JSON serializer | `cheapshot: <OutputError>` or the serialization error, for example `--json payload is not a valid JSON object` (`Sources/CheapshotCLI/Output.swift:158`) | `Sources/CheapshotCLI/Runner.swift:217` | 1 |
| Ledger append | `cheapshot: ledger not written: <error>` | `Sources/CheapshotCLI/Runner.swift:252` | unchanged |
| Ledger summary | `cheapshot: <error>` | `Sources/CheapshotCLI/Runner.swift:324` | 1 |
| Allow, not a person | `cheapshot: allow must be run by a person in a terminal (needs a foreground terminal on stdin and stdout)` | `Sources/CheapshotCLI/Runner.swift:359` | 2 |
| Allow, strip failure | `cheapshot: allow: <error>; nothing was allowed` | `Sources/CheapshotCLI/Runner.swift:375` | 1 |
| Allow, private folder | `cheapshot: allow: <why>; nothing was allowed` | `Sources/CheapshotCLI/Runner.swift:381` | 1 |
| Allow, copy write | `cheapshot: allow: cannot write <dest>: <why>; nothing was allowed` | `Sources/CheapshotCLI/Runner.swift:384` | 1 |
| Allow, bad path | `cheapshot: refusing to allow a path with a control character, bidi override, tag character or variation selector in it` | `Sources/CheapshotCLI/Runner.swift:478` | 1 |
| Allow file open | `cheapshot: cannot open <path>: <errno>` | `Sources/CheapshotCLI/Runner.swift:486` | 1 |
| Allow file write | `cheapshot: short write to <path>` | `Sources/CheapshotCLI/Runner.swift:489` | 1 |
| Mask | `cheapshot: no such file <path>`, `mask works on images, not PDFs: <path>`, `cannot read image <path>`, `--out is the source image; mask never overwrites it`, `cannot write <dest>: <why>`, `could not allow the masked copy; removed <dest>` | `Sources/CheapshotCLI/Runner.swift:522` | 1 |
| Clipboard unsupported | `cheapshot: --clipboard is not supported on this platform` | `Sources/CheapshotCLI/Runner.swift:809` | 1 |
| Clipboard changed | `cheapshot: the clipboard changed while it was being read; try again` | `Sources/CheapshotCLI/Runner.swift:834` | 1 |
| Clipboard multi-file | `cheapshot: more than one file is copied to the clipboard; copy one file and try again` | `Sources/CheapshotCLI/Runner.swift:837` | 1 |
| Clipboard gone | `cheapshot: the file copied to the clipboard can no longer be found (deleted or on an unmounted volume)` | `Sources/CheapshotCLI/Runner.swift:841` | 1 |
| Clipboard file vanished | `cheapshot: the file copied to the clipboard no longer exists` | `Sources/CheapshotCLI/Runner.swift:848` | 1 |
| Clipboard folder | `cheapshot: the item copied to the clipboard is a folder, not an image or PDF` | `Sources/CheapshotCLI/Runner.swift:850` | 1 |
| Clipboard read | `cheapshot: cannot read the PDF copied to the clipboard`, `cannot read the file copied to the clipboard as an image`, `cannot read the image on the clipboard`, `clipboard image: <error>` | `Sources/CheapshotCLI/Runner.swift:855` | 1 |
| Clipboard empty | `cheapshot: no image on the clipboard (clipboard text is never read; use: pbpaste \| cheapshot --text -)` | `Sources/CheapshotCLI/Runner.swift:906` | 1 |
| Clipboard blank | `cheapshot: no text found in the <file\|PDF\|clipboard image> copied to the clipboard[ after a retry (likely a cold start; try again)]` | `Sources/CheapshotCLI/Runner.swift:864`, `:883`, `:902` | 1 or 3 |
| Clipboard mask | `cheapshot: could not confirm a safe masked copy (OCR read blank, perhaps a cold start, or risky text kept showing after masking); clipboard left untouched` | `Sources/CheapshotCLI/Runner.swift:938` | 3 |
| Clipboard mask reload | `cheapshot: could not load the clipboard image again to mask it; clipboard left untouched` | `Sources/CheapshotCLI/Runner.swift:930` | 1 |
| Clipboard mask error | `cheapshot: could not make the masked copy (<error>); clipboard left untouched` | `Sources/CheapshotCLI/Runner.swift:942` | 1 |
| Clipboard mask encode | `cheapshot: could not encode the masked copy; clipboard left untouched` | `Sources/CheapshotCLI/Runner.swift:945` | 1 |
| Clipboard JSON | `cheapshot: could not build the --json result (<error>); clipboard left untouched` | `Sources/CheapshotCLI/Runner.swift:958` | 1 |
| Clipboard changed before write | `cheapshot: clipboard changed during the read; left untouched` | `Sources/CheapshotCLI/Runner.swift:961` | 1 |
| Clipboard write | `cheapshot: could not write the clipboard; it is now empty and the original is gone (copy it again)` | `Sources/CheapshotCLI/Runner.swift:965` | 1 |
| Video | `cheapshot: no such video <path>`, `cheapshot: <error>`, `cheapshot: no frames extracted` | `Sources/CheapshotCLI/Runner.swift:995`, `:1003`, `:1008` | 1 |
| Redact rules | `cheapshot: redact: the rules redact nothing (none given, or one did not compile)` plus the try line | `Sources/CheapshotCLI/RedactCommand.swift:97` | 2 |
| Redact duplicate input | `cheapshot: warning: <path> was given more than once; it is redacted once` | `Sources/CheapshotCLI/RedactCommand.swift:116` | 0 |
| Redact progress | `cheapshot: <file> page <done> of <total>` | `Sources/CheapshotCLI/RedactCommand.swift:142` | unchanged |
| Redact row | `cheapshot: <status> <file>: <reason>: <message>` for skipped, failed and refused rows | `Sources/CheapshotCLI/RedactCommand.swift:521` | per run |
| Redact refusal text | Five fixed sentences, one per `RefusedReason`, each ending `nothing was written` | `Sources/CheapshotCLI/Output.swift:128` | 3 |
| Redact naming text | `the file name cannot be used for an output (...)`, `this file type cannot be redacted`, `the output name is one of the inputs; an output never replaces an input`, `the output name already exists; nothing was replaced`, `every output name up to -<n> is taken`, `the output would land outside the chosen folder` | `Sources/CheapshotCLI/RedactCommand.swift:466` | 1 or 0 |
| Redact unsafe path | `the path holds a control or line-separator character; nothing was read or written` | `Sources/CheapshotCLI/RedactCommand.swift:531` | 1 |
| Redact folder | `cannot create <path>: <ancestor> is not a folder`, `cannot write into <path>: permission denied`, `cannot create <path>: <ancestor> is not writable` | `Sources/CheapshotCLI/RedactCommand.swift:580`, `:585`, `:586` | 1 |
| Redact summary | `cheapshot: <n> written[, <n> skipped], <n> refused, <n> failed (<n> boxes, <n> redactions, metadata removed from <n>)`; a dry run says `dry run, nothing written: <n> would be written` | `Sources/CheapshotCLI/Output.swift:146`, called at `Sources/CheapshotCLI/RedactCommand.swift:198` | per run |
| Redact stdout failure | `cheapshot: could not write to stdout; every copy counted as written in the summary is complete on disk` | `Sources/CheapshotCLI/RedactCommand.swift:217` | 1, or 3 when any copy was refused (`Sources/CheapshotCLI/RedactCommand.swift:221`) |
| Warm arguments | `cheapshot: warm takes no arguments: it reads only its built-in image` plus the try line | `Sources/CheapshotCLI/Warm.swift:17` | 2 |
| Warm failure | `cheapshot: warm-up failed: <error>` | `Sources/CheapshotCLI/Warm.swift:21` | 3 |

Success-path notes that are not errors but share the same channel:

| Note | Source |
|---|---|
| `cheapshot: allowed <path> for 5 minutes` and the stripped-copy explanation | `Sources/CheapshotCLI/Runner.swift:391`, `:393` |
| `cheapshot: the clipboard now holds <what> only (clipboard history and Universal Clipboard may still hold the original)` | `Sources/CheapshotCLI/Runner.swift:968` |
| `cheapshot: <n> <noun>  <n> image tokens -> <n> text tokens  (saved <n>, <n>%)` under `--stats` | `Sources/CheapshotCLI/Runner.swift:234` |
| `cheapshot: <n> redaction(s), <n> text tokens` under `--stats` | `Sources/CheapshotCLI/Runner.swift:633` |

## Follow-ups

1. Exit code 3 is overloaded: redact refusal (`Sources/CheapshotCLI/RedactCommand.swift:227`), clipboard cold-start retry and unconfirmed mask (`Sources/CheapshotCLI/Runner.swift:883`, `:938`), and warm failure (`Sources/CheapshotCLI/Warm.swift:21`). A caller that only sees the number cannot tell a refusal from a retryable cold start from a warm-up failure. Consider separate codes or a documented machine-readable reason in `--json`.
2. The README's exit-code line (`README.md:53`) says 3 is `--clipboard` only and omits `redact` and `warm`; it should be brought in line with the source. The built-in usage text is closer: its EXIT CODES block (`Sources/CheapshotCLI/Output.swift:112`) lists redact and clipboard, and warm's exit 3 is on warm's own line (`Sources/CheapshotCLI/Output.swift:48`), so adding warm to the block is optional tidying.
3. (Struck in review: the usage text already states the redact precedence, "Exit 3 when any copy was refused ..., else 1 when any failed" at `Sources/CheapshotCLI/Output.swift:110`, matching `Sources/CheapshotCLI/RedactCommand.swift:224`. The README does not state it.)
4. Exit codes are literals at each return site, with no shared `enum CLIExit`. A single constant set would make the inventory and future changes easier to keep in sync.
5. `--json` error objects are not uniform across lanes. Images, mask, clipboard, video and redact rows carry an `error` key, while `allow`, ledger and usage errors print stderr only. A caller that always asks for JSON still has to parse stderr for those.
6. The `--clipboard always redacts` guard (`Sources/CheapshotCLI/Runner.swift:44`) is defensive only: `Options` already refuses `--raw` with `--clipboard`, so the branch is unreachable through the public parser (`Sources/CheapshotCLI/Options.swift:345`). Harmless, but worth noting so a future edit does not treat it as live policy.
