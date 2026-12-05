# Advisory review: PR #28 (CS-05), red tests for the v0.6.0 redaction gaps

Reviewed commit `564dfe1c` (`git show 564dfe1c`, plus `Redactor.swift`, `Rule.swift`,
`Validators.swift`, `Layout.swift` and `RuleFile.swift` at that commit, and the current tree
at cb45f325). PR #28 added one new file, `Tests/CheapshotCoreTests/RedactionGapTests.swift`
(109 lines), and no source or test change. Later commits renamed the file to
`Tests/CheapshotPortableTests/RedactionGapTests.swift`, gate it `#if canImport(Darwin)` (PR #23)
and applied the fixes it pinned. Nothing ships from this review.

## Summary

- PR #28 pins the five redaction gaps the 0.6.0 reviews found, one test per gap. Four of them
  are strict expected failures (gap 1, 3, 4, 5); gap 2 already passed and stayed a plain
  regression test. Each wrapped assertion is the opposite of the shipped behavior, each red gap
  has a plain control assertion outside the wrapper, and the fake secrets are committed only as
  parts joined with `GoldenTests.joinMarker` (`564dfe1c:Tests/CheapshotCoreTests/RedactionGapTests.swift:16-17`).
- The mechanism is right. `XCTExpectFailure(strict: true)` fails the suite when the wrapped
  assertion passes, so a test goes red the moment the gap is fixed, which is the stated point;
  and the wrapped assertions ask for the leak itself (the full secret, and its parts), so a fix
  under any label turns the test red. The controls pin each failure to the named gap instead of
  to a fixture the rules would refuse anyway.
- The five gaps and where they stand now:
  - Gap 1 (empty first Cookie pair), `564dfe1c:23-31`: fixed by PR #32 (`ffe76b5f`). The control
    pins the same sid with a non-empty first pair; the wrapped case failed only because the
    empty pair stopped the chain.
  - Gap 2 (`this.` / `self.` / `config.` prefix), `564dfe1c:41-50`: already passed, kept as a
    plain regression test over all three prefixes on both paths. The PR documents one gap it
    does not pin: a VALUE that starts with a code prefix (`password = "this.is.my.passw0rd"`),
    kept by the `codeReferencePrefixes` veto (`564dfe1c:38-40`).
  - Gap 3 (TOKEN value swallows the sentence period), `564dfe1c:56-64`: re-decided as intended
    behavior by PR #36 (`553b4a7b`): the period stays inside `[SECRET]` because a password can
    end in one. The expected failure was dissolved into an intended-behavior assertion
    (`testTokenValueTakesSentencePeriodInside`, `Tests/CheapshotPortableTests/RedactionGapTests.swift:89-94`),
    and CHE-20's own wording is pinned as a new expected failure, gap 3b.
  - Gap 4 (two-line custom rule across a code fence), `564dfe1c:72-91`: fixed by PR #35
    (`69ee9047`), which added the fence-free reading to `Redactor.swift`. The control pins the
    rule on the same text with no fence.
  - Gap 5 (sk- key of short lowercase words), `564dfe1c:97-108`: fixed by PR #44
    (`935dbd4a`), which added a key-context OPENAI_KEY rule after the SECRET rules. The control
    is an exact-match assertion on a mixed-case key of about the same length, so it isolates the
    word veto from the rule itself.
- The two Cookie side effects noted by PR #32 (nested `Cookie:` start swallowed, card number
  split before CARD runs) were then fixed by PR #67 (`d9ac040d`, the linear scanner in
  `CookieChain.swift`). One strict expected failure remains in the current tree: gap 3b,
  `testTokenNamedInProseWithoutSeparatorIsRedacted` (`Tests/CheapshotPortableTests/RedactionGapTests.swift:102-113`),
  marked confirmed red 2026-11-28 in its comment (`RedactionGapTests.swift:101`); not rerun in the review.
- Platform: PR #28 put the file in `CheapshotCoreTests`; PR #23 moved it to
  `CheapshotPortableTests` and gated it with `#if canImport(Darwin)`, because
  `XCTExpectFailure` does not exist in swift-corelibs-xctest on Windows and Linux. That move
  was necessary and correct.

## Correctness risks

1. Gap 1's wrapped assertion is weaker than its control (`564dfe1c:27-30`). The control pins
   the whole line to an exact string (`Cookie: foo=bar; sid=[SECRET]`, `564dfe1c:26`), but the
   wrapped case only asserts that the full 24-character sid does not survive (`564dfe1c:29`).
   A partial fix that redacted one 12-character half of the sid would leave the other half in
   the output, would not contain the whole sid string, and would make the wrapped assertion pass, so the strict
   wrapper turns the test red and invites removing the wrapper while half the sid still leaks. The current tree adopts the exact-match shape
   (`Tests/CheapshotPortableTests/RedactionGapTests.swift:35`), so the shipped test is stronger
   than the PR's.
2. Gap 3's framing is the PR's softest spot (`564dfe1c:52-63`). The PR framed it as a bug:
   "the value must go while the period may stay", with the wrapped assertion
   `out == "TOKEN=[SECRET]."`. PR #36 kept the period inside `[SECRET]` as the intended
   behavior (`CHANGELOG.md:212`, "since a password can end in one"). The wrapped assertion was
   a valid pin for the framed gap, and it did fail today for the named reason (the value class
   in `Rule.swift` contains `.`, so the value match swallows the period), but a review of this
   PR alone would call gap 3 an open redaction defect. The shipped tests pin the decision instead
   (`Tests/CheapshotPortableTests/RedactionGapTests.swift:89-94`).
3. Gap 4's control is a weaker pin than the gap-1 control (`564dfe1c:82-84`). It asserts only
   that the secret does not survive the unfenced text, not the exact output, so the unfenced
   output's shape is unpinned here (the fenced output is pinned at
   `Tests/CheapshotPortableTests/RedactorTests.swift:355-356`; the unfenced output's exact shape is not pinned). The wrapped case (`564dfe1c:86-90`) is unaffected by this, but the control is the
   evidence that the expected failure is the fence, not the parse or the layout.
4. Gap 2 carries one documented, unpinned known gap (`564dfe1c:38-40`). The comment names the
   case: a VALUE starting with a code reference prefix (`password = "this.is.my.passw0rd"`) is
   kept by the `codeReferencePrefixes` veto in `Validators.secretValue` (`Sources/CheapshotPortable/Redaction/Validators.swift`,
   the `codeReferencePrefixes` set and its check). The PR deferred it by naming the card; nothing
   in the tree pins it, so a future edit to the veto silently changes behavior with no test to
   notice. Not a defect in the PR, but the one gap it explicitly left out.

## Test gaps

1. The value-prefix gap (`564dfe1c:38-40`; comment kept at `Tests/CheapshotPortableTests/RedactionGapTests.swift:71-73`)
   has no expected-failure test and no golden case. Given the file is the natural place for it,
   it is the highest-value missing pin from PR #28 and its successors.
2. Gap 1's wrapped assertion could have used the exact-match shape its own control uses
   (`564dfe1c:26` vs `564dfe1c:27-30`; improved in the current tree at
   `Tests/CheapshotPortableTests/RedactionGapTests.swift:35`). The shipped test covers this;
   recorded here so the review shows the improvement landed.

## Follow-ups

- Pin the value-prefix gap as a strict expected failure in `RedactionGapTests.swift` (or keep
  the comment and record why it stays unpinned), and add a golden case if a fix for it is
  picked. It is the only gap PR #28 documented and explicitly declined to pin.
- Record the stale "Still open" line: `CHANGELOG.md:212` says the two Cookie side effects are
  still open as strict expected failures, but PR #67 fixed them and the current tests
  (`Tests/CheapshotPortableTests/RedactionGapTests.swift:42-64`) pin them as plain passing
  tests, which contradicts `CHANGELOG.md:187` in the same 0.6.5 section. One changelog edit in a later release-notes commit.

## Verdict

sound with follow-ups
