# Writable outcomes and their assumptions

## Scope

This is a finite case proof for the pure decision in
[RedactOutcome.swift](../../Sources/CheapshotPortable/Redact/RedactOutcome.swift).
It takes the supplied facts as given. The argument about which Swift expressions
read those facts is manual. The case check uses Swift and XCTest. It says nothing
about the accuracy of OCR, where the facts came from or whether the same bytes
were subsequently published.

## Claim

Let C, A and B be the checked, any-pass and box counts. Define

- V = 0 ≤ C ≤ A and B ≥ 0.
- G = settled and verify-clean and metadata-clean.
- R = C > 0 or neither screenshot-like nor retried.
- P = screenshot-like or the no-text policy allows writing.

A decision writes exactly when V and G hold and one of these rows holds.
The matching row gives the reason.

| Reason | Condition |
| --- | --- |
| masked | B > 0 |
| no matches | B = 0, R, A > 0 |
| no text | B = 0, R, A = 0, P |
| blank | B = 0, not R, A = 0, P, blank, blank policy allows writing |

The separate P in the last row matters. A retried, uniform photo with no lines
or boxes passes the blank exception when blank writing is allowed. A no-text refusal policy
still refuses that photo. This is a counterexample to the stronger claim that a
blank exception alone suffices when the three gates pass.

## Reduction and proof

1. The malformed check rejects the complement of V before all other branches.
   For V, B > 0 excludes both preflight refusals and the blank exception's
   required shape. Exactly G then reaches masked.
2. For V and B = 0 the unread shape is exactly the complement of R. In this
   shape preflight requires blank, A = 0 and permission for blank screenshots.
   With R this part of preflight never refuses. In either case the second
   refusal excludes exactly A = 0 and not P.
3. Of the survivors only G passes all three early returns. The remaining
   unread shape gives blank. Under R, A = 0 implies C = 0 and thus a photo,
   giving no text. Otherwise A > 0 gives no matches. B, R and A partition
   the four rows, so they cannot overlap.

For an independent finite check, map negative counts to -1, zeros to 0 and
positive box counts to 1. For positive line counts use their ranks among the
distinct positive values of C and A, starting at 1. This preserves zero, sign
and every comparison of valid line counts. Negative line counts always refuse,
so their relative order is irrelevant. Neither decision nor specification uses
any other count operation. Every concrete triple therefore has a representative
in {−1, 0, 1, 2}² × {−1, 0, 1}. Six Booleans and two two-valued policy fields give
256 assignments per triple. The test checks the real decision and the table
for all 12,288 combinations, including disjointness and the converse direction.

Run from the package root.

```sh
swift test --filter RedactOutcomeTests
```

Revisit the reduction if the code starts using other comparisons, arithmetic,
new facts or policy cases. The Swift check alone cannot establish that the
representatives still cover every input.

## Solver check

[outcome-model.smt2](outcome-model.smt2) encodes the ordered decision and
the four independent predicates above. A discrepancy in either direction
would satisfy the first query. The second asks for a refused blank exception.
Expect **unsat** then **sat** with a retried photo and no-text permission off.

```sh
z3 docs/analysis/outcome-model.smt2
```

The solver proves equivalence for the model over unbounded integers. The Swift
functions compare counts without arithmetic, so the modeled domain includes
every machine integer. Translation from Swift is manual. The exhaustive Swift
check guards that correspondence separately.

## Adjacent contracts

Each row below names test evidence or a counterexample. None extends the
decision proof to the whole product. Test names identify coverage, not a claim
that all of these suites ran locally.

| Property | Status | Evidence |
| --- | --- | --- |
| Every built-in has a golden case and the built-in order is preserved | Tested | GoldenTests, GoldenRulesTests |
| Invalid regexes are rejected | Tested | RuleFileTests.testRejectsBadRegex |
| Cookie results cover frozen scanner ranges on generated inputs | Tested | CookieChainDifferentialTests |
| Layout preserves reading order and displayed line multiplicity on seeded Apple pages | Tested | LayoutMainOracleTests |
| Raw top is a strict weak ordering on arbitrary non-finite inputs | Counterexample | With tied row and x, −∞ and NaN compare equivalent, as do NaN and +∞, yet −∞ < +∞. See `git show 88f65a3f:docs/analysis/notes-layout-algorithm.md`. |
| OCR timeouts are distinct from empty reads and ordinary retryable errors | Tested | VisionGateTests, OCRColdRetryTests |
| An exhausted read budget starts no request | Tested | ReadBudgetTests |
| Garbled PDF text triggers OCR | Tested | PDFSourceTests |
| One refused PDF page prevents output | Tested | RedactPDFTests |
| Corrupt PNG CRCs and truncated JPEGs are rejected | Tested | MetadataScrubPNGTests, MetadataScrubJPEGTests |
| Source metadata canaries stay out of outputs | Tested | MetadataCanaryTests |
| Existing final files survive clashes and failed publication cleans up temporary files | Tested | PublishTests |
| Expired or already redeemed tickets are refused | Tested | PixelsTicketStoreTests |
| A changed clipboard prevents write-back | Tested | ClipboardOutTests |
| A partial ledger migration resumes without duplicating entries | Tested | LedgerMigrationResumeTests |
| Video compares against the last kept screen and reports failed frames | Tested | VideoDedupeTests, VideoTranscriberTests |
| Proxy image replacement preserves order and rejects failed reads in the tested paths | Tested | agy-proxy and codex-proxy proxy.test.ts |
| MCP returns structured redacted OCR results | Tested | mcp/test/server.test.ts |
| Unreadable paste images are held back | Tested | paste-plugin/tests/cheapshot-paste.test.ts |
| Successful classification as docs-only is required to accept skipped Mac jobs | Tested | scripts/test-ci-test-gate.sh |
