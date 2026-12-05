# Advisory review: PR #25 (CS-92a), --json output docs

Reviewed commit `bfb4352` (`git diff bfb4352~1 bfb4352`), a docs-only change: the new
"JSON output" section in `site/src/content/docs/use.md` and one corrected
`cheapshot_ocr` row in `site/src/content/docs/mcp.md`. The comparison target is the
`--json` encoder in the current tree at `e6b98f94`, as the card asks. Nothing ships from this
review.

## Summary

- PR #25 added the JSON output section at `site/src/content/docs/use.md:136` and the
  `cheapshot_ocr` returns row at `site/src/content/docs/mcp.md:115`.
- At `bfb4352` the field list matched the encoder then. Image entries carried
  `file`, `text`, `redactions`, `image_tokens`, `text_tokens`, `lines`,
  `ocr_status`, `retried` and `screenshot_like` (`bfb4352:Sources/CheapshotCLI/Runner.swift:486-492`).
  PDF entries carried `source` and `pages` (`bfb4352:Sources/CheapshotCLI/Runner.swift:455-461`).
  `lineJSON` wrote `confidence` (`bfb4352:Sources/CheapshotCLI/Runner.swift:83`). The
  "three more fields" count was correct at merge.
- Against the current tree, every documented field name and presence still matches the
  encoder: `imageEntry` (`Sources/CheapshotCLI/Runner.swift:701-712`), `pdfEntry`
  (`Sources/CheapshotCLI/Runner.swift:717-723`) plus `source`
  (`Sources/CheapshotCLI/Runner.swift:645`), the top-level payload
  (`Sources/CheapshotCLI/Runner.swift:215-218`), `lineJSON`
  (`Sources/CheapshotCLI/Runner.swift:158-164`) and `rules`
  (`Sources/CheapshotCLI/Options.swift:388-393`). The current doc says four image fields,
  including `thin`, which matches the current encoder. That update came after merge, from
  CHE-227 (`ff67df31`).
- The `mcp.md` row also matches the current server: `structuredContent` is the parsed
  `--json` payload passed through unchanged (`mcp/src/server.ts:117`), so every field the
  row names (`text`, `lines[]` with `bbox` and `confidence`, `redactions`, PDF `source` and
  `pages`) reaches the caller as the binary wrote it.
- The redaction safety advice is correct and is the PR's strongest part. A non-empty
  `redactions` means a rule hit, and an empty map does not clear the pixels, because lines
  under the confidence floor and text OCR never saw are not checked
  (`site/src/content/docs/use.md:226-235`; lines under the floor are dropped before a line is
  built, `Sources/CheapshotCore/OCR/OCR.swift:411` and `:115`, so redaction never sees them).
- What is stale now is mostly retry semantics and entry shapes added after `bfb4352`
  (clipboard, the CLI text lane, the CHE-229 bbox guard). None of these hides less than
  before; they misdescribe when a field is present or what a value means.

## Correctness risks

1. `empty` with `retried` true is not always a screenshot-like image. `use.md:172` says it
   is one. The encoder retries an empty pass on any image when the pass was cold, whatever
   `screenshot_like` says (`Sources/CheapshotCore/OCR/OCR.swift:317`, comment at
   `Sources/CheapshotCore/OCR/OCR.swift:234-237`). So `empty` plus `retried` can carry
   `screenshot_like: false`. The operational advice, treat it as a likely OCR failure,
   still holds.

2. The retry description omits the thin-coverage path. `use.md:158` calls `retried` "the
   cold start retry", and `use.md:175-178` explains `ok` plus `retried` only by the cold
   short-pass rule (under 85% of the fast probe's line count). The encoder also retries
   whenever `ReadCoverage.isThin` says the fast probe saw text the pass left unread,
   whatever the image or clock (`Sources/CheapshotCore/OCR/OCR.swift:309`, in `needsRetry` at
   `Sources/CheapshotCore/OCR/OCR.swift:304-310`). `ok` plus `retried` can come from a warm
   thin retry, which the doc does not explain.

3. `screenshot_like` type and gating are understated. `use.md:159` calls it "the image
   heuristic that gated that retry" and never says it is a boolean or what true means. The
   encoder writes `read.screenshotLike`, a Bool (`Sources/CheapshotCLI/Runner.swift:709`,
   `Sources/CheapshotCore/Pipeline/Pipeline.swift:334`), and the retry code says most
   retries are gated on it, not all (`Sources/CheapshotCore/OCR/OCR.swift:234-239`). A
   caller can wrongly conclude that `retried` implies `screenshot_like: true`.

4. `thin` overstates what a true value proves. `use.md:160-163` says thin true means some
   lines are missing. `ReadCoverage.isThin` returns true when the fast probe failed
   (`Sources/CheapshotPortable/OCR/ReadCoverage.swift:40-41`), and the encoder documents
   thin as also true when the probe failed (`Sources/CheapshotCore/OCR/OCR.swift:196-203`).
   So thin true can mean "the probe could not clear this read", not confirmed missing
   text. Mask still refuses such a read, so the conservative direction is preserved.

5. The failed-entry key set is wrong for clipboard failures. `use.md:149` says "A failed
   entry carries only `file` and `error`". That holds for the file lane
   (`Sources/CheapshotCLI/Runner.swift:613`, `Sources/CheapshotCLI/Runner.swift:630`,
   `Sources/CheapshotCLI/Runner.swift:635`) but not for `--clipboard`: `fail` keeps
   whatever entry it was given and adds `error`
   (`Sources/CheapshotCLI/Runner.swift:758-766`), and a blank read passes its image entry
   (`Sources/CheapshotCLI/Runner.swift:876`), so the failed entry still carries
   `ocr_status`, `retried`, `image_tokens` and `text_tokens` beside `error`
   (`Tests/CheapshotCLITests/ClipboardModeTests.swift:295-298` asserts the first two and
   `error`). A caller that assumes the
   two-key shape will be surprised.

6. `lines[].text` is not always the recognized line text. `use.md:148` lists `lines[]` as
   one object per recognized line with `n`, `text`, `bbox` and `confidence`. When a rule
   spans lines and the split cannot rebuild the text, every line keeps `n`, `bbox` and
   `confidence` and its text becomes `[REDACTED]`
   (`Sources/CheapshotCore/Pipeline/Pipeline.swift:101`,
   `Sources/CheapshotCore/Pipeline/Pipeline.swift:249-250`,
   `Sources/CheapshotCLI/Runner.swift:158-164`). The doc never says the text can be
   withheld.

7. `source.pages` and `pages[]` can disagree under `--pages`. `use.md:204-206` calls
   `source.pages` the document's page count and then describes `pages[]` as the pages. The
   encoder sets `source.pages` to the full document count
   (`Sources/CheapshotCore/PDF/PDFSource.swift:69`,
   `Sources/CheapshotCore/PDF/PDFSource.swift:82`) but fills `pages[]` from only the
   requested range (`Sources/CheapshotCore/PDF/PDFSource.swift:71`,
   `Sources/CheapshotCore/PDF/PDFSource.swift:76`). A caller comparing the length of
   `pages[]` to `source.pages` will misread a partial read.

8. A PDF text-lane bbox's origin is not stated. `use.md:207` says text-lane bbox is "in
   PDF points", but only the image bbox sentence at `use.md:151-152` names the top-left
   origin. The encoder converts PDFKit selection bounds to a top-left origin
   (`Sources/CheapshotCore/PDF/PDFSource.swift:191`) and sets confidence 1.0
   (`Sources/CheapshotCore/PDF/PDFSource.swift:197`). A caller assuming PDF's bottom-left
   origin will place lines upside down.

9. A bbox can be zeroed. `use.md:151-152` says bbox is four ints but does not say an
   unusable box comes back as `[0, 0, 0, 0]`. `jsonBBox` zeroes any box with a non-finite
   or out-of-Int32 edge (`Sources/CheapshotCLI/Runner.swift:166-180`). A caller can read
   that as a real zero-size line rather than "no usable bounds".

10. The "converse" paragraph omits `--raw`. `use.md:230-235` lists lines under the floor
    and OCR-missed text as reasons an empty `redactions` is not pixel-safe, but a `--raw`
    run also writes an empty map by design (`Sources/CheapshotCLI/Runner.swift:81-82` makes
    no redactor, and the image entry reads `report.counts` at
    `Sources/CheapshotCLI/Runner.swift:702`). Measured on a build of `e6b98f94` with `--text`:
    `server at 192.0.2.10 port 22` gives `"redactions": {"IPV4": 1}`, and with `--raw` gives
    `"redactions": {}` and the address in `text`. A reader could take `{}` on a raw run as
    "checked and clean".

## Test gaps

1. No test pins the documented key set. `Tests/CheapshotCLITests/RunnerTests.swift:390-414`
   checks most image fields (`file`, `lines`, `image_tokens`, `text` and the four status
   fields) but not `redactions` or `text_tokens`, and nothing fails on an extra key, so a
   field added after `bfb4352` (as `thin` was) is not caught until someone writes its own
   assertion. A golden key-set test per
   entry shape would catch doc drift.

2. No JSON-level test covers `empty` plus `retried` with `screenshot_like` false. The unit
   case exists (`Tests/CheapshotCoreTests/OCRRetryTests.swift:85`), but the only
   retried-empty JSON test is the screenshot-like blank image
   (`Tests/CheapshotCLITests/RunnerTests.swift:418-433`), so risk 1 is untested where the
   doc's claim would be checked.

3. No JSON-level test drives `thin` true with `retried` false through the pipeline. The
   `thin(emitting:)` unit is covered, failed probe included
   (`Tests/CheapshotCoreTests/OCRRetryTests.swift:47-55`), but `testImageEntryCarriesThin`
   (`Tests/CheapshotCLITests/RunnerTests.swift:438-445`) builds the entry by hand, so the
   banded-main path that recomputes thin
   (`Sources/CheapshotCore/Pipeline/Pipeline.swift:388-391`) is not covered by a JSON test.

4. No test asserts `source.pages` against `pages[]` on a `--pages` subset.
   `Tests/CheapshotCLITests/RunnerTests.swift:535` asks for pages 1-2 on a two-page PDF, so
   `source.pages` and the length of `pages[]` agree. `PipelineParityTests.swift:299-301` does
   read single pages of a longer PDF, but only checks the output matches the frozen CLI, so
   risk 7 is never stated as an expectation.

5. No test asserts a text-lane bbox or confidence in the JSON.
   `Tests/CheapshotCLITests/RunnerTests.swift:542-552` checks lane, `n`, width, height and
   text, but not bbox units or the 1.0 confidence, so risk 8 is unpinned.

6. No test asserts the clipboard failure entry's key set.
   `Tests/CheapshotCLITests/ClipboardModeTests.swift:290-298` checks `ocr_status`,
   `retried` and `error` but not the token fields, so the shape in risk 5 is pinned only in
   part.

7. Withheld line text is covered end to end, but only as parity.
   `testLineJSONWithholdsLineTextWhenACustomRuleEatsANewline`
   (`Tests/CheapshotCLITests/RunnerTests.swift:485-495`) calls `CLI.lineJSON` directly.
   `PipelineParityTests.swift:169-185`, called at `PipelineParityTests.swift:329`, runs the
   whole CLI with `--json` on an image and a PDF and fails unless every `lines[].text` is the
   withheld constant, so the payload is pinned. The gap is the doc, not the tests (risk 6).

8. The MCP test does not pin the documented payload. `mcp/test/server.test.ts:46-57` checks
   `version`, the two token totals, `file` and the length of `lines`, not `bbox`,
   `confidence` or `redactions`, so the `mcp.md:115` claim that
   `structuredContent` is the binary's `--json` payload is not covered field by field.

## Follow-ups

- Rewrite `use.md:158-178`: say `screenshot_like` is a boolean, that `retried` can be true
  on a cold non-screenshot-like read and on a warm thin retry, and that `ok` plus `retried`
  has both paths. Leave the safety advice as written.
- Rewrite `use.md:160-163`: a failed probe also reports `thin` true, meaning "not cleared",
  not confirmed missing lines.
- Scope `use.md:149` to file inputs and name the clipboard failure shape.
- Document the `[REDACTED]` line-text withholding at `use.md:148`.
- State at `use.md:204-206` that `source.pages` is the document total while `pages[]`
  follows `--pages`.
- State the top-left origin for PDF text-lane boxes and the `[0, 0, 0, 0]` zeroed-box case
  at `use.md:151-152` and `use.md:207`.
- Add the text-input shape: a file-lane text read and a `--text` read have no `lines[]`,
  `ocr_status`, `retried`, `screenshot_like` or `thin`, and `image_tokens` is 0
  (`Sources/CheapshotCLI/Runner.swift:661-666`). The current section never says this.
- Add a golden key-set test per entry shape and the missing retry, `--pages` subset, PDF
  bbox and clipboard key-set tests listed above.
- For the morning review: PR #25 was accurate at `bfb4352`. The drift came from later
  merges (CHE-227 `thin`, 0.6.5 clipboard, the CLI text lane, CHE-229 `jsonBBox`), so these
  are doc-maintenance follow-ups, not defects in the PR itself.

## Verdict

sound with follow-ups
