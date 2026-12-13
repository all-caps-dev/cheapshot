# Pipeline read path, stage by stage (CHE-658)

Advisory note. Nothing in `Sources` or `Tests` changed. Written against origin/main `a63fa96d`; rechecked at `e5a2ec19`, where no cited file changed. Every
claim cites a file and line; `Pipeline.swift` means `Sources/CheapshotCore/Pipeline/Pipeline.swift`.

## Purpose

`Pipeline` is the shared read path for the CLI and the native app: an image, a PDF or text goes in,
and redacted text, redaction counts, token counts, per-line arrays and ledger lines come out
(`Pipeline.swift:1-8`). It prints nothing and chooses no output format; the CLI turns its results
into text or `--json`, and an app would turn them into a window (`Pipeline.swift:7-8`). The package
exposes it as a library (`Package.swift:30-37`), and the CLI is a thin caller of it
(`Sources/cheapshot/Cheapshot.swift:7`, `Sources/CheapshotCLI/Runner.swift:665-666`).

The invariant is that no returned line text may show what the redacted document text hides. Line
text is taken from the already-redacted `text` at its slot, or every line on the page is withheld
(`Pipeline.swift:100-156`, `Pipeline.swift:173-222`). Redaction off is an explicit `.raw` case, not
a missing redactor (`Pipeline.swift:80-90`, `Runner.swift:206-211`).

TLDR: one dispatcher and one redactor feed every reader; per-line output is rebuilt from the redacted document text, and a mismatch withholds instead of revealing.

## Flow

### 1. Which rules apply

- `rulesSource` resolves the rules file in a fixed order: an explicit path, then `$CHEAPSHOT_RULES`,
  then `rules.json` next to the ledger when that file exists; nil means built-in rules only
  (`Pipeline.swift:28-34`). The first two are marked `named: true`; the fallback is not
  (`Pipeline.swift:29-33`).
- `ruleSelection` reads a named file strictly, so a missing or broken file, a version above 2, an
  unknown preset or an unknown rule name throws (`Pipeline.swift:62-64`, documented at
  `Pipeline.swift:53-57`). The default file is read leniently: a failure warns and keeps every
  built-in rule, and an unknown preset or rule inside it warns and is ignored (`Pipeline.swift:65-71`).
  An unknown `presetOverride` throws either way (`Pipeline.swift:73`).
- `redactor(rules:warn:)` is the pre-v2 entry: it applies `.allRules`, so a file's `preset` and
  `disabled` list cannot weaken it without a mark (`Pipeline.swift:45-47`, `Pipeline.swift:36-40`).
- The CLI returns a nil redactor only for `--raw`, prints the `RulesMark` notice when a file
  switches a built-in off, and keeps `mask` on all rules (`Runner.swift:83-91`,
  `Runner.swift:102-106`). `ruleSelection` wires the Pipeline calls and sends warnings to stderr
  (`Runner.swift:108-113`).
- `Pipeline.Redaction` has two cases: `.redact(Redactor)` and `.raw`, and `redact` dispatches to the
  redactor or returns the text with an empty report (`Pipeline.swift:80-98`).

### 2. Which reader runs

- `read(path:)` is the single entry point (`Pipeline.swift:734-763`). It types the input by its name
  through `UTType`, not by sniffing bytes (`Pipeline.swift:652-659`, rationale at
  `Pipeline.swift:637-642`). A path that is itself a symlink is typed by its target through any
  chain of links (`Pipeline.swift:663-669`).
- `.image` goes to `readImage(path:)` (`Pipeline.swift:741`), `.pdf` to `readPDF`
  (`Pipeline.swift:742-744`), and `.text` to `readTextFile`, with a fallback to the image decoder
  only when the text decode fails as `unreadableText` (`Pipeline.swift:745-754`). A nil kind goes to
  the image decoder, and a decoder failure is `unknownType`, never a text read
  (`Pipeline.swift:755-762`).
- `textFiles: false` removes the text reader, so a text name goes to the image decoder as a name
  with no type would (`Pipeline.swift:737-738`, documented at `Pipeline.swift:731-733`). The MCP
  server passes `--no-text-files` and fails closed if an older binary returns a text-shaped result
  (`mcp/src/args.ts:125`, `mcp/src/run.ts:40-46`, `mcp/src/run.ts:53-63`).
- The CLI computes the kind for its messages and then calls `Pipeline.read`
  (`Runner.swift:662`, `Runner.swift:665-666`), maps the errors (`Runner.swift:667-680`), and shapes
  the image, PDF and text results (`Runner.swift:681-712`). The clipboard path calls `readPDF`,
  `readImage(path:)` and `readImage(data:)` directly (`Runner.swift:851-890`). The `--text` lane
  calls `Pipeline.readText` with the markup format for a named file (`Runner.swift:598-635`).
- The masker's reported counts use `Pipeline.bandsShow`, so mask and the text path agree on which
  page the counts describe (`Masker.swift:1027-1034`).

### 3. Text read

- `readText` drops one trailing newline, then redacts the text, and for an RTF, HTML or XML name
  also redacts the decoded views through `redactMarkup` (`Pipeline.swift:275-284`). A `.raw` read
  stays verbatim (`Pipeline.swift:278-282`).
- `readTextFile` resolves the link target for the size check, refuses a FIFO or socket before
  opening it, refuses a file over 50 MB before reading, bounds the read at the cap plus one byte,
  decodes UTF-8 or UTF-16 with a byte order mark, and then reads the text with
  `markupFormat(ofPath:)` (`Pipeline.swift:775-800`; the cap is `Pipeline.swift:767`).
- `decodeText` accepts UTF-16 little- or big-endian only with a byte order mark, refuses a UTF-32LE
  mark, lets an odd tail fall through to UTF-8, fails a lone surrogate, and does not guess UTF-16
  without a mark (`Pipeline.swift:804-831`).
- `markupFormat` takes the target's format first, then every link name outward from the named path,
  capped at 40 hops (`Pipeline.swift:682-689`, `Pipeline.swift:694-705`,
  `Pipeline.swift:708-714`).

### 4. Image read

- `readImage(path:)` loads the image and its pixel size, `readImage(data:)` reads in-memory bytes,
  and `readImage(_:pixelSize:...)` reads decoded pixels (`Pipeline.swift:355-358`,
  `Pipeline.swift:361-364`, `Pipeline.swift:368-400`).
- The pixel read runs the checked, banded OCR with one shared budget (`Pipeline.swift:372-373`),
  redacts the laid-out text (`Pipeline.swift:376`), and on an image tall enough to band, reads main's
  unbanded page too (`Pipeline.swift:381-383`). If `bandsShow` says the banded output may show what
  main's hid, main's page and its redaction are emitted instead (`Pipeline.swift:384-389`).
- The result carries redacted per-line text taken from the emitted `text`
  (`Pipeline.swift:392`, `Pipeline.swift:149-156`), token counts, and the cold-start facts
  `retried`, `screenshotLike` and `thin` (`Pipeline.swift:394-399`).
- `bandsShow` fails toward main's page. It runs the string checks (`Pipeline.swift:571-597`), the
  spatial overlap checks (`Pipeline.swift:412-430`), and the span checks that compare the hidden
  spans of each altered row against the overlapping banded rows (`Pipeline.swift:514-540`,
  `Pipeline.swift:472-493`, `Pipeline.swift:505-512`).

### 5. PDF read

- `readPDF` reads the pages through `PDFSource` (text lane or scan lane per page, with the checked
  OCR and its status), redacts the document text, estimates image tokens from page size, and builds
  the per-page lines through `redactPages` (`Pipeline.swift:620-628`; result fields at
  `Pipeline.swift:601-614`).
- `redactPages` takes the fast slot path when the whole document lines up line for line
  (`Pipeline.swift:182-194`). Otherwise it finds each page marker as written, in order, keeps a page
  only between its own marker and the next page's marker, and withholds any page that does not line
  up (`Pipeline.swift:196-222`). A raw line that reads as a marker withholds every page on that
  fallback path (`Pipeline.swift:197-198`).
- `fill` maps slots to text and returns nil when the counts differ (`Pipeline.swift:236-243`).
  `withheld` and `withheldPages` keep the geometry and replace the text with
  `withheldLineText` (`Pipeline.swift:246-255`, `Pipeline.swift:101`).

### 6. Totals and ledger

- `Totals` keeps inputs, image tokens, text tokens and redactions per kind (`Pipeline.swift:838-846`).
  `ledgerEntries` writes one line per kind with inputs, pdf before image, and marks a raw run
  (`Pipeline.swift:850-862`).
- `savings` floors the saving at zero and reports 0 percent when the image cost is zero
  (`Pipeline.swift:866-870`).
- The CLI records reads through `record` and `Pipeline.ledgerEntry` (`Runner.swift:243-253`); the
  redact command writes its own ledger line (`RedactCommand.swift:185-196`).

TLDR: rules, dispatcher, reader, redaction, line placement, totals; each line array comes from the redacted text and is withheld when it cannot be matched.

## Edge cases

**Rules files.** A named file that is missing or broken is an error; a broken default file warns and
keeps the built-in rules (`Pipeline.swift:62-71`). Tests pin both directions
(`PipelineTests.swift:324-352`) and the CLI parity (`PipelineParityTests.swift:325-338`).

**Raw.** `.raw` leaves text, lines and pages exactly as read, and every result says `redacted: false`
(`Pipeline.swift:93-98`, `Pipeline.swift:115-116`, `Pipeline.swift:149-150`,
`Pipeline.swift:173-174`). Tests: `PipelineTests.swift:65-96`,
`RedactLinesWithheldTests.swift:151-158`.

**Typing by name.** A name decides the reader, so a junk.png stays `unreadableImage` and never falls
back to text (`Pipeline.swift:741`, `Pipeline.swift:745-762`;
`PipelineTests.swift:493-507`). An unknown name goes to the image decoder, and an unknown type is
never read as text (`Pipeline.swift:755-762`; `PipelineTests.swift:436-459`). A text file named
`.pdf` is read as a PDF (`PipelineTests.swift:748-754`). `--pages` is refused by the CLI on any
non-PDF input (`Runner.swift:640-644`), and the API ignores it for other kinds
(`Pipeline.swift:728-729`).

**Symlinks.** A link is typed by its target, a dangling link by its own name, and a dot path is not
resolved (`Pipeline.swift:652-669`; `PipelineTests.swift:519-582`). Markup decoding follows the link
chain, a markup name anywhere in the chain is enough, and a link loop ends at 40 hops
(`Pipeline.swift:682-705`; `MarkupTextLeakTests.swift:182-264`). `textFiles: false` keeps text out
even when the link's own name says image (`Pipeline.swift:737-738`;
`PipelineTests.swift:477-489`, `PipelineTests.swift:549-555`; `RunnerTests.swift:174-210`).

**Text file limits.** A FIFO or socket under a text name is refused before the open, so the image
decoder is never handed it (`Pipeline.swift:785-788`; `PipelineTests.swift:643-656`). The size check
uses the link target, and the bounded read stops a file that grows or a device that never ends
(`Pipeline.swift:779-797`; `PipelineTests.swift:598-673`). The over-cap message rounds up and omits
the size when the bounded read found it (`Pipeline.swift:299-317`, `Pipeline.swift:789-797`;
`PipelineTests.swift:630-668`).

**Encodings.** UTF-16 with a mark is decoded and redacted; a UTF-32LE mark is refused; an odd tail,
a lone surrogate, and UTF-16 without a mark all fail as text (`Pipeline.swift:804-831`;
`PipelineTests.swift:679-744`; `StdinDecodeTests.swift:35-70` for the text lane).

**Markup.** Escaped or markup-split secrets in RTF, HTML and XML are redacted in the decoded views;
raw stays verbatim, and a file with nothing hidden reads as its source, redacted
(`Pipeline.swift:275-284`; `MarkupTextLeakTests.swift:57-175`).

**Line arrays.** A rule that eats a newline, a line whose own text holds a newline, a line ending in
CR, or a raw and redacted split that cancel out, withholds every line of the page
(`Pipeline.swift:115-132`; `RedactLinesWithheldTests.swift:56-145`;
`RedactLinesFromTextTests.swift:97-121`). A rule keyed on a fence line that only the layout inserts
keeps its lines from `text` (`Pipeline.swift:149-156`; `RedactLinesFromTextTests.swift:69-93`,
`RedactLinesWithheldTests.swift:164-192`). A rule that matches a page marker keeps the body lines,
while one that eats the marker's newline withholds that page (`Pipeline.swift:186-222`;
`RedactLinesPageMarkerPinTests.swift:84-143`). A page that does not line up withholds only itself,
and a rule across a page break withholds both pages it touches (`Pipeline.swift:196-222`;
`RedactLinesFromTextTests.swift:138-170`). A body line that reads like a marker withholds every page
on the fallback path (`Pipeline.swift:197-198`; `RedactLinesFromTextTests.swift:190-274`). An empty
page still writes one empty slot, so it does not shift the pages after it
(`Pipeline.swift:178-181`; `RedactLinesFromTextTests.swift:174-186`).

**Image reads.** Lines under the confidence floor are dropped from the text and from the line array
(`Pipeline.swift:373`; `PipelineTests.swift:194-210`). `retried` with `.empty` marks a likely cold
OCR failure, and `thin` marks text the kept pass left unread (`Pipeline.swift:334-348`;
`PipelineTests.swift:99-116`, `RunnerTests.swift:434-454`). The band guard emits main's page when in
doubt, including when the banded page cannot rebuild its own redacted text
(`Pipeline.swift:412-430`; `PipelineBandsGuardTests.swift:115-162`). The span checks catch a
band-only secret standing in for a misread row, a partly hidden value, a leaked tail, and one tall
banded line that cannot pay for two rows (`Pipeline.swift:514-540`;
`PipelineBandsGuardTests.swift:171-276`).

**PDF reads.** The whole-document slot path and the per-page fallback are both reachable; marker
rules and forged markers are covered above (`Pipeline.swift:173-222`). PDF image tokens are an
estimate from each page's size, not a measurement (`Pipeline.swift:609-612`, `Pipeline.swift:624`;
`PipelineTests.swift:244-269`).

**Totals.** PDFs and images are counted apart, pdf lines come first, a raw run is marked, and zero
image tokens gives zero percent (`Pipeline.swift:838-870`; `PipelineTests.swift:273-302`).

TLDR: every failure direction is toward more redaction; a line or page that cannot be matched to the redacted text is withheld, never shown as read.

## Test coverage

| Area | Tests | What they pin |
|---|---|---|
| CLI parity with the frozen v0.6.0 CLI | `PipelineParityTests.swift:151-162` harness, `:260-394` cases | Byte-identical stdout, stderr, exit code and ledger for image, PDF, text, raw, rules, symlink-free names and failures |
| Text read, rules and dispatcher | `PipelineTests.swift:57-96`, `:306-352`, `:381-507`, `:598-754`; `RunnerTests.swift:87-174`, `:296-341` | Trailing newline, raw, rules precedence, type dispatch, unknown names, size cap, UTF-16, the file lane and the text lane agreeing |
| Symlinks and markup | `PipelineTests.swift:519-582`; `MarkupTextLeakTests.swift:57-270` | Target typing, link chains, escaped or split secrets in RTF, HTML and XML, raw verbatim |
| Image read | `PipelineTests.swift:169-240`; `RedactImageTests.swift:680-695` | Redaction, counts, tokens, floor, path/data/pixel agreement, unreadable bytes, parity with mask and the read path |
| Band guard and OCR callers | `PipelineBandsGuardTests.swift:12-276`; `BandsTextPathTests.swift:22-53`; `OCRCallerPinTests.swift:29-70` | String, spatial and span checks, the banded text path, and the OCR call-site table |
| Line arrays | `RedactLinesWithheldTests.swift:56-256`; `RedactLinesFromTextTests.swift:69-274`; `RedactLinesPageMarkerPinTests.swift:84-216` | Withhold on newline or CR, fence-keyed rules, per-page withhold, page breaks, forged markers, a rule named REDACTED |
| PDF read | `PipelineTests.swift:82-116`, `:244-269`; `PipelineParityTests.swift:295-303`; `RunnerTests.swift:537-682` | Raw, OCR status through redaction, counts and tokens, parity, lanes, force OCR, password failure |
| CLI shapes and clipboard | `RunnerTests.swift:406-514`, `:760-838`; `ClipboardTests.swift:135-286`; `ClipboardOutTests.swift:98-358`; `LineJSONEdgeTests.swift:26-74`; `StdinDecodeTests.swift:35-70` | JSON shapes, line JSON, stats nouns, non-finite boxes, clipboard reads and writes, stdin decoding |
| Mask parity | `RedactImageTests.swift:680-695`; `MaskFenceLayoutTests.swift:50-59` | Boxes and counts match `Masker.mask` and `Pipeline.readImage`; fence rules painted on both paths |
| Redactor baseline | `Tests/CheapshotPortableTests/GoldenTests.swift:17-87` | Every built-in rule against its golden case, with secrets assembled around the join marker |

Gaps found while reading, none of them a leak:

- No test pins the 40-hop `linkChain` cap at its boundary (`Pipeline.swift:697`); the loop test at
  `MarkupTextLeakTests.swift:260-263` shows a two-link loop ends, not the cap itself.
- `read(path:)` types the input once and each reader resolves symlinks again (`Pipeline.swift:737`,
  `Pipeline.swift:663`, `Pipeline.swift:779`); no test swaps a link between the two.
- The lines overload's main-page rebuild guard (`Pipeline.swift:418`) has no direct test; the banded
  side is covered at `PipelineBandsGuardTests.swift:157-162`.
- A directory whose name types as text is not tested; it fails closed as `unreadableText` at the
  open (`Pipeline.swift:794`); see follow-up 1.

## Follow-ups

1. **A directory with a text extension fails closed (checked, no change needed).** `readTextFile`
   opens the path with `FileHandle(forReadingAtPath:)`, which returns nil for a directory, so it
   throws `unreadableText` (`Pipeline.swift:794`). In `try? handle.read(upToCount:) ?? Data()` the
   `try?` covers the whole expression, so a read that throws is also `unreadableText`, never empty
   bytes (`Pipeline.swift:796`). `read(path:)` then tries the image decoder and rethrows
   `unreadableText` (`Pipeline.swift:750-753`). A test pinning this would still be cheap.
2. **The kind is resolved twice.** The CLI computes `Pipeline.kind(ofPath:)` for its error message
   and then `Pipeline.read` resolves the path again (`Runner.swift:662`, `Pipeline.swift:737`), and
   `readTextFile` resolves the target a third time (`Pipeline.swift:779`). A link swapped mid-run can
   change which reader runs or which error is printed. Both readers redact, so no leak; low risk.
3. **A force unwrap on the PDF fast path.** `redactPages` writes `fill(...)!` at
   `Pipeline.swift:190`. The guard and count check at `Pipeline.swift:182-186` make nil impossible today, but a
   future slot change would crash instead of withholding. `?? withheldPages(document)` would keep
   the fail-closed shape.
4. **The plain line overload checks counts, not the document text.** `redactLines(_:with:)` is
   `package` and checks the raw split count and CR endings only, by design
   (`Pipeline.swift:115-132`, documented at `Pipeline.swift:104-114`). `CLI.lineJSON(_:redactor:)`
   uses it (`Runner.swift:202-204`). Production image and PDF results use the matching overload, so
   no leak today; a future caller could keep a line the document view hides.
5. **A CRLF-ended text file loses its final line break, like an LF one** (changed by CHE-806).
   A redacted read turns CRLF and lone CR into LF first (`LineEnds.lf`, called from
   `Pipeline.readText`), so `hasSuffix("\n")` is true for a trailing CRLF and the final break is
   dropped as a trailing LF is; the CLI's `text + "\n"` then gives no blank line. Before CHE-806
   `"\r\n"` was one Character, `hasSuffix("\n")` was false and the whole CRLF stayed. A `.raw`
   read is not normalised: it keeps its CRs, so a trailing CRLF still stays there.
6. **One guard serves both the read path and mask's counts.** `Masker` calls
   `Pipeline.bandsShow` for the report it shows (`Masker.swift:1027-1034`), so a change to that guard
   moves the text path and the counts mask reports together. Worth a pin on both sides if either is
   touched.
