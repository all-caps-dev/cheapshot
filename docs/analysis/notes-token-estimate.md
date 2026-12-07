# Notes: token estimate and where it is used (CHE-661)

Advisory note. Read-only: no source or test file was changed. Built on main a63fa96d, rebased on e5a2ec19. Every line
reference is to the rebased tree. Every token figure cheapshot prints is an estimate, not a measurement
of an API bill.

## Purpose

`Sources/CheapshotPortable/Tokens.swift` holds the two estimators the whole repo uses.

- `Tokens.image(width:height:)` (Tokens.swift:5-11) applies the rule of thumb `(w * h) / 750`
  after scaling the long edge down to 1568 px, as its comment states (Tokens.swift:4).
- `Tokens.text(_:)` (Tokens.swift:14) uses about four characters per token and never returns
  zero, as its comment states (Tokens.swift:13).

They feed the CLI's `--stats` line (Runner.swift:232-235), the `--json` fields `image_tokens`
and `text_tokens` (Runner.swift:221-225), the ledger's `saved` value (Ledger.swift:50-56), and
the MCP ledger tool (mcp/src/server.ts:257-273). The point of the estimate is to say what
reading text instead of pixels would have cost; cheapshot does not run a tokenizer.

## Flow

| Step | Where | What happens |
|---|---|---|
| Estimate definitions | Tokens.swift:5-11, 14 | Image cost from pixel size; text cost from grapheme count. |
| Image read | Pipeline.swift:355-400 | Decode, OCR, redact (Pipeline.swift:376), then bill `Tokens.image` on the pixel size (Pipeline.swift:394) and `Tokens.text` on the redacted text (Pipeline.swift:395). `pixelSize` defaults to the image size and differs only for a reader that reports another size, such as an SVG (Pipeline.swift:366-368). |
| Image CLI path | Runner.swift:662-697, 742-754 | The dispatcher returns the read; `imageEntry` copies both token fields into the JSON result (Runner.swift:742-754). |
| Text read | Pipeline.swift:275-284 | Drops one trailing newline (Pipeline.swift:276), redacts (Pipeline.swift:277-282), then bills `Tokens.text` on the redacted output (Pipeline.swift:283). |
| Text CLI path | Runner.swift:625-633 | The `--text` run prints the text, its `text_tokens` in JSON (Runner.swift:628-629), and a redaction plus text-token line under `--stats` (Runner.swift:633). |
| PDF read | PDFSource.swift:57, 129-138, 141-163; Pipeline.swift:620-628 | Each page is rendered at 2x (PDFSource.swift:57), its pixel size comes from the media box times that scale (PDFSource.swift:129-138), and `Pipeline.readPDF` sums `Tokens.image` over every page (Pipeline.swift:624) plus `Tokens.text` over the redacted document text (Pipeline.swift:626). The `imageTokens` field is documented as an estimate of reading every page as a 2x image (Pipeline.swift:609). |
| PDF CLI path | Runner.swift:682-691, 758-764 | `pdfEntry` copies the summed fields into the JSON result (Runner.swift:758-764). |
| Video read | VideoTranscriber.swift:41-74 | Each frame that OCR succeeds on adds `Tokens.image` from the frame's pixels (VideoTranscriber.swift:56). Segments keep only trimmed, non-duplicate text (VideoTranscriber.swift:60-63). |
| Video CLI path | Runner.swift:991-1033 | Builds the transcript body (Runner.swift:1012-1014), emits `image_tokens` and `text_tokens` (Runner.swift:1017-1021), and prints the stats line with the saving (Runner.swift:1027-1031). |
| Run totals | Pipeline.swift:838-846, 850-855; Runner.swift:715-717, 733-735 | Totals are kept apart by kind (Pipeline.swift:838-846), one ledger line is written per kind present (Pipeline.swift:850-855), and the JSON totals include text files while the stats savings line leaves them out (Runner.swift:715-717, 733-735). |
| Saving math | Pipeline.swift:866-870; Runner.swift:228-235 | `saved` is `imageTokens - textTokens` floored at zero, and `pct` is that over the image tokens, truncated (Pipeline.swift:866-870). |
| Ledger entry | Ledger.swift:50-56 | The entry stores its own `saved` with the same floor (Ledger.swift:55). |
| Ledger summary | Ledger.swift:385-407, 412-417, 421-436 | Sums tokens and saved over the window, splits out `prompt_hook` text (Ledger.swift:393-407), and computes the real rate over non-prompt-hook image tokens (Ledger.swift:412-417, 421-436). |
| MCP display | mcp/src/server.ts:236-273 | Reads `saved_real` and `percent_real` first, falling back to `saved` and `percent` for older binaries (mcp/src/server.ts:260-267). |

## Edge cases

- Any non-positive image dimension returns zero (Tokens.swift:6; TokensEdgeTests.swift:11-16).
  A tiny image can also round to zero: 1x1 is 1/750 and rounds to 0 (TokensEdgeTests.swift:18).
  Text has a floor of one instead (Tokens.swift:14; TokensEdgeTests.swift:41-43).
- The 1568 px cap scales both axes when either side is over it (Tokens.swift:8-9). Portrait and
  landscape of the same pixel count scale the same way (TokensEdgeTests.swift:31-36). The
  product is computed after the scale, so it is bounded by 1568 squared and cannot overflow Int.
- Rounding is half away from zero: 15x25 gives 1 and 25x75 gives 3, and ten characters give
  three text tokens (Tokens.swift:10, 14; TokensEdgeTests.swift:21-24, 49-51).
- Text counts grapheme clusters, not bytes or a model tokenizer's pieces: combining accents and
  ZWJ emoji count as one grapheme each (Tokens.swift:14; TokensEdgeTests.swift:54-70).
- Counting happens after redaction in every lane (Pipeline.swift:276-283, 376-395, 623-626), so
  a placeholder such as `[EMAIL]` changes the text estimate. This only changes the number, never
  how much is hidden.
- A trailing newline is dropped before the text count (Pipeline.swift:276), so a file ending in
  one newline is billed as its last line without that newline.
- PDF text-lane pages are still costed as if read as a 2x image (Pipeline.swift:624;
  PDFSource.swift:57, 129-138). That is the estimate the `PDFRead` comment names
  (Pipeline.swift:609), not a measurement. A locked PDF throws before any saving is recorded
  (PDFSource.swift:88-92; RunnerTests.swift:629-655).
- Video `imageTokens` counts every frame OCR succeeded on, including blank frames and frames
  dropped as duplicates (VideoTranscriber.swift:55-62; VideoTranscriberTests.swift:28-34;
  VideoDedupeTests.swift:47-56, 60-68, 71-79). `textTokens` counts only the kept transcript
  (Runner.swift:1012-1014). Frames OCR failed on are excluded from both counts
  (VideoTranscriber.swift:50-55; RunnerTests.swift:840-855).
- The stats saving leaves text-file tokens out of both sides, so a text file cannot dilute an
  image saving (Runner.swift:733-735; RunnerTests.swift:229-241), while the JSON run totals
  include every result (Runner.swift:715-717; RunnerTests.swift:247-259).
- Saving is floored at zero and the percent is truncated (Pipeline.swift:866-870;
  RunnerTests.swift:872-882). The ledger floors each line at zero too, so a text-heavy run
  cannot offset another run's saving (Ledger.swift:55; LedgerMigrationOrderTests.swift:74;
  LedgerTests.swift:140).
- Zero image tokens gives zero percent rather than a division (Pipeline.swift:868;
  RunnerTests.swift:873-875).
- Pass-through lines are excluded from the summary (Ledger.swift:387-388). Text added beside a
  pasted image is reported as `saved_alongside` and left out of `saved_real` and `percent_real`
  (Ledger.swift:393-407, 412-417; LedgerViaTests.swift:150-179, 182-203, 250-279). The MCP tool
  falls back to the unsplit values when an older binary prints no real fields
  (mcp/src/server.ts:260-267).
- Video rows are flagged as the least comparable mode: a frame is one of thousands nobody would
  have uploaded individually (Ledger.swift:114-116), so the MCP description says to split by
  mode before quoting a total as money (mcp/src/server.ts:240-242).

## Test coverage

- Estimator arithmetic: TokensTests.swift:5-17 covers the downscale rule and text rounding;
  TokensEdgeTests.swift:9-70 covers non-positive and tiny sizes, the cap boundary, rounding,
  the text floor, and grapheme counting.
- Callers: PipelineTests.swift:62, 183-184, 229, 267-268, 402, 422, 693 pin that text, image,
  pixel-size override, PDF, dispatch, and UTF-16 reads bill `Tokens` on the redacted output.
- CLI: RunnerTests.swift:575-576 pins 2533 tokens per 1224x1584 page and 5066 for two pages;
  RunnerTests.swift:678 pins the PDF ledger image tokens; RunnerTests.swift:840-855 pins the
  video stats and JSON fields; RunnerTests.swift:860-868 pins that a failed frame is not an
  input; RunnerTests.swift:872-882 pins the savings floor and truncation.
- Video: VideoTranscriberTests.swift:28-34 pins that blank frames count tokens, and
  VideoDedupeTests.swift:47-56, 60-68, 71-79 pin that duplicate and blank frames still count
  image tokens.
- Ledger: LedgerTests.swift:133-160, 174-180 pins saved and percent aggregation;
  LedgerMigrationOrderTests.swift:74 pins the per-line floor; LedgerEntryCodingTests.swift:41-43,
  61, 78 pins that decoding does not recompute saved and that a zero-token line saves zero;
  LedgerViaTests.swift:150-203, 250-279 pins the real split and the mode and session rows.
- MCP: mcp/test/server.test.ts:53-55 asserts the token fields pass through;
  mcp/test/run.test.ts:166-170 and mcp/test/fake-bin/cheapshot:86, 92, 150 use synthetic
  payloads, so they test display, not the arithmetic.
- Existing gap report: docs/analysis/test-gaps-tokens-layout.md:12 records that Tokens.swift is
  fully reached by tests.

Not covered, by this read: no test pins `Tokens.image` with extreme Int dimensions, though the
downscale bounds the product; no test pins a blank image read's `textTokens` of 1 directly,
though `Tokens.text("")` covers the floor (TokensEdgeTests.swift:41); and no test pins the
savings percent arithmetic on a real image stats line, only the helper (RunnerTests.swift:872-882)
and the text-file exclusion comparison (RunnerTests.swift:229-241).

## Follow-ups

Advisory only. No source change is needed for this card.

1. Label the numbers as estimates where they are shown as money or achievement. The MCP tool
   title is "Tokens saved so far" (mcp/src/server.ts:236); consider "estimated tokens saved" or
   a README line. File a card if the wording matters.
2. Consider a card to pin the two untested edges above: blank image text tokens and the stats
   percent arithmetic. Both are inferred today, not asserted.
3. Consider a card on video wording: `imageTokens` counts frames nobody would upload, so a
   by-mode split is the honest figure (mcp/src/server.ts:240-242). The stats line already names
   frames and distinct screens (Runner.swift:1027-1031), which mitigates it.
4. No defect found. The arithmetic matches the comments, the callers bill redacted output, and
   every existing test pins the current behaviour.
