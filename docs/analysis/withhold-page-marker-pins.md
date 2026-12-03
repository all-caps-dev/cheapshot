# Withheld line pins: a page-marker rule and a rule named REDACTED (CHE-198)

Date: 2026-11-30 (UTC 2026-11-30T16:56Z).
Tree: main at `2b15cbe`. No file under `Sources` changed.

## Verdict

Neither shape leaks a secret into the `--json` line array. Both behave as the earlier reviews described, and both are now pinned.

A custom rule that matches `--- page 1 ---` withholds every line of every page, on a two-page and a three-page document. That is the item 4 availability loss in `docs/analysis/CHE-143-followups.md`: the body lines are safe in the redacted `text`, but the rebuild check compares against page markers rebuilt from `page.n`, so it never matches and `Pipeline.withheld` replaces every line's text. The cost is real, the safety is intact.

The control where the rule eats the marker's newline also withholds every line, because the marker positions no longer line up.

A custom rule named REDACTED keeps its lines. A kept line can read exactly `[REDACTED]`, the same string a withheld line holds, so the line array alone cannot tell them apart (CHE-142). In the pinned fixture the plain sibling lines (`intro`, `outro`) show the page was not replaced by `Pipeline.withheld`, and the rebuild check shows the kept lines equal the redacted `text` exactly. A page where every line redacts to `[REDACTED]` would read the same kept or withheld, and its rebuild would match either way, so nothing tells those two apart; that is the CHE-142 cost, not a leak. No raw secret survives.

Every pin that asserts today's behaviour passes on main. One pin asserts the item 4 fix instead, so it fails on main; it is wrapped in `XCTSkipUnless(ProcessInfo.processInfo.environment["CHEAPSHOT_PIN_GAPS"] == "1")` and is skipped by default. No `XCTExpectFailure` is used.

## How each result happens

- `PDFSource.text(of:)` writes each page marker from `page.n`: `"--- page \($0.n) ---\n" + Layout.text($0.lines)` (`Sources/CheapshotCore/PDF/PDFSource.swift:86`, `:87`).
- `Pipeline.redactPages` redacts each page's lines (`Sources/CheapshotCore/Pipeline/Pipeline.swift:148`), then rebuilds `PDFSource.text(of: out)` and compares it with the redacted document `text` (`Pipeline.swift:149`). On any difference it withholds every line of every page (`Pipeline.swift:150`) through `Pipeline.withheld` (`Pipeline.swift:155`).
- A rule matching `--- page 1 ---` changes the marker in `text` but not in the rebuilt document, so the comparison fails and every page is withheld.
- A rule named REDACTED is uppercased by `RuleFile` (`Sources/CheapshotPortable/Redaction/RuleFile.swift:181`), and `Redactor` replaces its hits with `[\(name)]` (`Sources/CheapshotPortable/Redaction/Redactor.swift:295`). That is exactly `Pipeline.withheldLineText`, `[REDACTED]` (`Pipeline.swift:100`). The redacted `text` and the rebuilt page both hold the same token, so the equality at `Pipeline.swift:149` passes and the lines are kept.

## Shapes and results

| Shape | Fixture | Result on main | Leak | Test |
|---|---|---|---|---|
| Marker rule, two pages | Rule `--- page 1 ---`, fake address on page 1 | Every line of both pages is `[REDACTED]`; n, bbox, confidence and fenced kept | None | `testTwoPageDocumentWithMarkerRuleWithholdsEveryLine` (`Tests/CheapshotCoreTests/RedactLinesPageMarkerPinTests.swift:83`) |
| Marker rule, three pages | Same rule, fake address on page 2 | Every line of all three pages is `[REDACTED]`; geometry kept | None | `testThreePageDocumentWithMarkerRuleWithholdsEveryLine` (`:102`) |
| Marker newline eaten | Rule `--- page 1 ---\n` | Every line of both pages is `[REDACTED]`; geometry kept. Page 1 withheld and no page 1 text kept is the invariant; page 2 withheld is today's behaviour | None | `testMarkerRuleThatEatsTheNewlineWithholdsEveryLine` (`:122`) |
| Marker rule eats a body line | Rule `--- page 1 ---\n[^\n]*`, a token on page 1's first line | The token is in no kept line; page 1 is fully `[REDACTED]`; geometry kept; must stay so after item 4 | None | `testMarkerRuleThatEatsABodyLineNeverKeepsThatLine` (`:150`) |
| Rule named REDACTED | Rule name REDACTED, pattern `[0-9a-f]{20}` | Lines kept; the hit line reads exactly `[REDACTED]`; `PDFSource.text(of:)` equals the redacted `text` | None | `testRuleNamedRedactedCanKeepALineThatReadsAsTheWithheldMarker` (`:170`) |
| Item 4 gap pin | Marker rule, body lines should come from the redacted `text` | Fails on main with 3 assertions (page 1's two lines, page 2's lines); skipped unless `CHEAPSHOT_PIN_GAPS=1` | None | `testMarkerRuleKeepsBodyLinesFromTheRedactedText` (`:192`) |

## Red run and green run

- The new tests were written before any source change (there is none to make). Run without the gap flag: 6 tests executed, 1 skipped, 0 failures. These are pins of main's behaviour, so there was no red from them.
- The gap pin also checks that the marker rule fired, that the page count is 2, and the exact body lines it expects after item 4 (page 1 `intro one` and a redacted `mail ...` line, page 2 `second page`, `closing`), so an empty, reshaped or partly withheld result cannot pass it: a page count or line count other than two on either page fails with `unexpected shape`.
- Red run through the opt-in path (2026-11-30T19:32Z): `CHEAPSHOT_PIN_GAPS=1 swift test --skip-build --filter testMarkerRuleKeepsBodyLinesFromTheRedactedText`. Result: 1 test, 3 failures, at `RedactLinesPageMarkerPinTests.swift:209`, `:210` and `:212`, each showing the withheld `["[REDACTED]", "[REDACTED]"]`. With `CHEAPSHOT_PIN_GAPS=0` the pin is skipped. This is the only pin that fails on main.
- Verify: `swift build --build-tests && swift test --filter 'RedactLinesPageMarkerPinTests' && test -s docs/analysis/withhold-page-marker-pins.md`. Result: build complete; 6 tests, 1 skipped, 0 failures; the doc exists and is non-empty.

## What a later item 4 fix changes here

The two marker-rule tests assert today's all-lines withhold. When item 4 lands, those two expected arrays become a deliberate test change: the body lines should come from the redacted `text`, and the gap pin should pass with its skip guard removed.

In the newline control only the page 2 assertion changes (it is marked as today's behaviour: a correct fix may keep page 2, which has no hit). Its page 1 assertions and the body-eating pin do not change. When a rule's match eats the newline or a body line, that line is merged into the marker in `text`, so a kept copy of it would not be a whole line of `text`, and per-page `redactLines` would show text the document view hides (the CHE-132 invariant). Both must keep asserting an all-lines withhold for page 1 after the fix; a fix that makes either fail is unsafe, not a pin to update. Until then the pins make the current cost visible and keep it from changing silently.

## Item 4 landed (CHE-142, 2026-12-03)

`Pipeline.redactPages` now takes each line's text from the redacted document `text` at its slot, skipping the marker, fence and page-separator slots, so a marker rule no longer touches the body lines. The deliberate test changes made with it:

- The two marker-rule tests are renamed `testTwoPageDocumentWithMarkerRuleKeepsBodyLines` and `testThreePageDocumentWithMarkerRuleKeepsBodyLines`, and assert the body lines with the address redacted.
- The gap pin `testMarkerRuleKeepsBodyLinesFromTheRedactedText` runs with its `CHEAPSHOT_PIN_GAPS` guard removed, and passes.
- The newline control is renamed `testMarkerRuleThatEatsTheNewlineWithholdsItsPage`. Its page 1 assertions are unchanged (all lines withheld, no page 1 text kept); page 2, which has no hit and whose marker is intact, is now kept.
- `testMarkerRuleThatEatsABodyLineNeverKeepsThatLine` passes unchanged: page 1 is still fully withheld.

When the document's line count does not match its slots, each page is placed by its marker as written in `text` (found in order, each after a blank line). A page is kept only when its own marker and the next page's marker, or the end of text, are both found and its line count matches its slots; any other page is withheld. Two guards keep that placement exact (both from the Neon review of #149). A raw line whose text equals one of the document's markers could stand in for the real marker and keep one page's lines with another page's text, so when any raw line reads as a marker, every page is withheld instead of placed per page; the first page's marker is only taken at the top of `text`. And a raw line ending in CR joins the LF written after it into one Character, so the laid-out text no longer splits line for line; such a document (or image) is withheld whole. Redaction always leaves a token, so it cannot add a line break or turn a line into a marker. Pins: `testPDFRawMarkerLineWithholdsEveryPageWhenLinesDoNotLineUp`, `testPDFRawFirstMarkerLineWithholdsEveryPageWhenLinesDoNotLineUp`, `testPDFLineEndingInCRWithholdsEveryPage`, `testImageLineEndingInCRWithholdsEveryLine` and `testImageRuleEndingOnAnInLineCRKeepsTheLine` (`Tests/CheapshotCoreTests/RedactLinesFromTextTests.swift`).
