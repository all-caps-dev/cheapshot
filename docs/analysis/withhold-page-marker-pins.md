# Withheld line pins: a page-marker rule and a rule named REDACTED (CHE-198)

Date: 2026-11-30 (UTC 2026-11-30T16:56Z).
Tree: main at `2b15cbe`. No file under `Sources` changed.

## Verdict

Neither shape leaks a secret into the `--json` line array. Both behave as the earlier reviews described, and both are now pinned.

A custom rule that matches `--- page 1 ---` withholds every line of every page, on a two-page and a three-page document. That is the item 4 availability loss in `docs/analysis/CHE-143-followups.md`: the body lines are safe in the redacted `text`, but the rebuild check compares against page markers rebuilt from `page.n`, so it never matches and `Pipeline.withheld` replaces every line's text. The cost is real, the safety is intact.

The control where the rule eats the marker's newline also withholds every line, because the marker positions no longer line up.

A custom rule named REDACTED keeps its lines. A kept line can read exactly `[REDACTED]`, the same string a withheld line holds, so the line array alone cannot tell them apart (CHE-142). The rebuild check does tell them apart: the kept page rebuilds the redacted `text` exactly, which proves the text came from the redaction and not from `Pipeline.withheld`. No raw secret survives.

Every pin that asserts today's behaviour passes on main. One pin asserts the item 4 fix instead, so it fails on main; it is wrapped in `XCTSkipUnless(ProcessInfo.processInfo.environment["CHEAPSHOT_PIN_GAPS"] != nil)` and is skipped by default. No `XCTExpectFailure` is used.

## How each result happens

- `PDFSource.text(of:)` writes each page marker from `page.n`: `"--- page \($0.n) ---\n" + Layout.text($0.lines)` (`Sources/CheapshotCore/PDF/PDFSource.swift:86`, `:87`).
- `Pipeline.redactPages` redacts each page's lines (`Sources/CheapshotCore/Pipeline/Pipeline.swift:148`), then rebuilds `PDFSource.text(of: out)` and compares it with the redacted document `text` (`Pipeline.swift:149`). On any difference it withholds every line of every page (`Pipeline.swift:150`) through `Pipeline.withheld` (`Pipeline.swift:155`).
- A rule matching `--- page 1 ---` changes the marker in `text` but not in the rebuilt document, so the comparison fails and every page is withheld.
- A rule named REDACTED is uppercased by `RuleFile` (`Sources/CheapshotPortable/Redaction/RuleFile.swift:181`), and `Redactor` replaces its hits with `[\(name)]` (`Sources/CheapshotPortable/Redaction/Redactor.swift:295`). That is exactly `Pipeline.withheldLineText`, `[REDACTED]` (`Pipeline.swift:100`). The redacted `text` and the rebuilt page both hold the same token, so the equality at `Pipeline.swift:149` passes and the lines are kept.

## Shapes and results

| Shape | Fixture | Result on main | Leak | Test |
|---|---|---|---|---|
| Marker rule, two pages | Rule `--- page 1 ---`, fake address on page 1 | Every line of both pages is `[REDACTED]`; n, bbox, confidence and fenced kept | None | `testTwoPageDocumentWithMarkerRuleWithholdsEveryLine` (`Tests/CheapshotCoreTests/RedactLinesPageMarkerPinTests.swift:81`) |
| Marker rule, three pages | Same rule, fake address on page 2 | Every line of all three pages is `[REDACTED]`; geometry kept | None | `testThreePageDocumentWithMarkerRuleWithholdsEveryLine` (`:100`) |
| Marker newline eaten | Rule `--- page 1 ---\n` | Every line of both pages is `[REDACTED]`; geometry kept | None | `testMarkerRuleThatEatsTheNewlineWithholdsEveryLine` (`:120`) |
| Marker rule eats a body line | Rule `--- page 1 ---\n[^\n]*`, a token on page 1's first line | The token is in no kept line; page 1 is fully `[REDACTED]`; geometry kept; must stay so after item 4 | None | `testMarkerRuleThatEatsABodyLineNeverKeepsThatLine` (`:142`) |
| Rule named REDACTED | Rule name REDACTED, pattern `[0-9a-f]{20}` | Lines kept; the hit line reads exactly `[REDACTED]`; `PDFSource.text(of:)` equals the redacted `text` | None | `testRuleNamedRedactedCanKeepALineThatReadsAsTheWithheldMarker` (`:162`) |
| Item 4 gap pin | Marker rule, body lines should come from the redacted `text` | Fails on main with 2 assertions, one per page; skipped unless `CHEAPSHOT_PIN_GAPS` is set | None | `testMarkerRuleKeepsBodyLinesFromTheRedactedText` (`:183`) |

## Red run and green run

- The new tests were written before any source change (there is none to make). Run without the gap flag: 6 tests executed, 1 skipped, 0 failures. These are pins of main's behaviour, so there was no red from them.
- The gap pin was then run with its skip removed for one run, to record the gap. Result: 1 test, 2 failures, both at `RedactLinesPageMarkerPinTests.swift:193`, each reading `body lines should come from the redacted text, not be withheld: ["[REDACTED]", "[REDACTED]"]`, one for page 1 and one for page 2. The skip guard was restored afterwards. This is the only pin that fails on main.
- Verify: `swift build --build-tests && swift test --filter 'RedactLinesPageMarkerPinTests' && test -s docs/analysis/withhold-page-marker-pins.md`. Result: build complete; 6 tests, 1 skipped, 0 failures; the doc exists and is non-empty.

## What a later item 4 fix changes here

The two marker-rule tests assert today's all-lines withhold. When item 4 lands, those two expected arrays become a deliberate test change: the body lines should come from the redacted `text`, and the gap pin should pass with its skip guard removed.

The newline control and the body-eating pin do not change. When a rule's match eats the newline or a body line, that line is merged into the marker in `text`, so a kept copy of it would not be a whole line of `text`, and per-page `redactLines` would show text the document view hides (the CHE-132 invariant). Both must keep asserting an all-lines withhold for page 1 after the fix; a fix that makes either fail is unsafe, not a pin to update. Until then the pins make the current cost visible and keep it from changing silently.
