# Review of PR #212: HTML decode leaks and RTF glued keys (CHE-403, CHE-434)

Advisory review of squash commit `023a5c4d`, merged. Nothing here ships code; no source or test
file was changed. Read with `git log -p -1 023a5c4d` against the current tree `6f0ac742` (the
CHE-488/CHE-489 follow-up, #216, changed the RTF reader views and the RTF backstop; the split-view
functions cited below are unchanged but moved, so every `MarkupDecode.swift` line number is
`023a5c4d`'s, with the current tree's number in brackets where it differs). In the source, `MarkupDecodeTests`
has 67 tests on the current tree and 59 at the commit, matching
`scripts/test-floors/redaction/MarkupDecodeTests:1`. The test
diff removes no line, so no existing expected output changed. The commit message also lists the
CHE-289 and CHE-288 commits; those are already on main (`Finder` at MarkupDecode.swift:199,
`TagScanner` at :222 in the parent), so this diff carries only the CHE-403/CHE-434 parts, and its
floor change is 44 to 59, not the "34 -> 37" and "37 -> 42" the message quotes.

## Summary

The commit does two things. First, it adds `fjlig` (two scalars, `fj`) and `shy` (nothing) to the
named references (MarkupDecode.swift:412, 415) and drops every soft hyphen, raw or written
`&shy;`, `&#173;` or `&#xAD;`, from the decoded views (MarkupDecode.swift:426-437, 482). Second, it
adds the split views: `textUnits` and `plainValues` cut markup source into runs of text
(MarkupDecode.swift:306-384), `splitViewEdits` joins pairs of runs that meet word to word and
writes a mask back into the source (MarkupDecode.swift:1263 [1489]), and the RTF twin
`rtfSplitViewEdits` does the same on the separated RTF view, with a `groupMark` added to `rtfView`
(MarkupDecode.swift:527-535, 1156 [1382]). `redactMarkup` runs the split views after the existing
views (MarkupDecode.swift:920 [1035]) and returns their result only when `maskCheck` passes
(MarkupDecode.swift:992 [1171]); otherwise it returns `pass.text`, the output of the views that
existed before this commit.

The split-view part of the change is monotone by construction. `redactMarkupViews` (MarkupDecode.swift:1073 [1252]) is the
old `redactMarkup` minus the split views, with `hidden` bookkeeping that does not change which view
wins, and the `groupMark` argument is nil for every existing caller of `rtfView` (MarkupDecode.swift:535,
and `rtfText` at MarkupDecode.swift:516), so the existing views produce the same text. The split
views only run after them, and every path either returns `pass.text` or a text the backstop passed.
The decoded views are built from already redacted text, but the new `fjlig` and `shy` decoding
is not monotone: it can add a match, and it can also remove one main's decoded view made, by gluing
a key to a following letter (Correctness risk 6). The other way the change can mask less than main
is a false pass from the backstop, which is a word heuristic (Correctness risks 1 and 2).

The new tests pin the intended shapes end to end: a glued key through an inline tag, a comment and
a block tag (Tests/CheapshotPortableTests/MarkupDecodeTests.swift:462-474), a key split between a
quoted attribute value and the body or by a tag open at the end of the file (:476-484), two glued
keys where the first edit shifts the meetings (:514-524), the RTF glued key in a formatting and a
destination group (:526-537), the mask placement beside a second key (:553-565), the Neon N1-1,
N1-2 and N1-4 shapes (:620-668), the Claude bot review's per-edit rejection (:675-714), and the
U+FDD0 source case (:592-598). The report note (MarkupDecode.swift:914-919 [1029-1034], `redactMarkup`'s
doc comment) is pinned by `testReportCountsAMaskTheWinningViewDrops`
(Tests/CheapshotPortableTests/MarkupDecodeTests.swift:487-495).

## Correctness risks

1. **The backstop never checks a word shorter than four scalars, and allows a glued word on a
   substring match (low to medium).** `maskCheck` skips every word under four scalars
   (`where w.word.count >= 4`, MarkupDecode.swift:1046 [1225]), and a word glued to a mask passes
   when `containsEach` finds it anywhere in `before` (MarkupDecode.swift:1056 [1235]), which is a
   substring search, not a word match. Failure scenario: a split edit leaves a one to three scalar
   fragment of a masked secret beside its mask (`[AWS_KEY]IO`), and the fragment is never compared;
   or it leaves `AKIA` from a masked key beside a mask in a file that also shows `AKIAZZZZ`, and
   `AKIA` passes because it is a substring of the shown word. Both are narrow because
   `splitPairEdit` replaces whole masked stretches (MarkupDecode.swift:1376 [1602]), so a fragment
   appears only when `maskedStretches` (MarkupDecode.swift:1420 [1646]) puts a boundary inside a
   masked stretch.

2. **Any bracketed uppercase word in the text is read as a mask, so a real bracketed word is not
   checked (low).** `maskEnd` accepts `[` plus `A-Z`, `0-9`, `_` or `-` plus `]`
   (MarkupDecode.swift:996-1000 [1175-1179]). Failure scenario: a split-view result shows, in
   brackets, uppercase text the earlier views masked (`[AKIAIOSFODNN7EXAMPLE]`; an AWS key is all
   `A-Z0-9`); `words` skips it as a mask (MarkupDecode.swift:1007 [1186]), so the backstop passes
   a result that shows it. A bracketed word that was already shown (`[HTTP]`, `[1]`) is the
   harmless case of the same skip. The same shape is what makes the N1-4 test
   pass (bracketed text in a masked stretch, Tests/CheapshotPortableTests/MarkupDecodeTests.swift:620-668),
   so the leniency is intentional; it is only wrong for a bracketed word that is not a mask.

3. **The split views' worst case is quadratic, and the timing tests only measure a regular pattern
   (low to medium).** Each pass re-parses the whole file (`textUnits`, MarkupDecode.swift:1282 [1508])
   and re-redacts the whole joined view (MarkupDecode.swift:1300 [1526]), and the pass count is
   `2 * textUnits(source).count + 2` (MarkupDecode.swift:1278 [1504]; RTF: MarkupDecode.swift:1179
   [1405]). A file that forces one edit per pass costs O(runs x file size). `testSplitViewsReadManyMaskedKeysInLinearTime`
   (Tests/CheapshotPortableTests/MarkupDecodeTests.swift:575-588) repeats one pattern, so a few passes
   cover all 5,000 pairs; it does not pin a crafted alternating pattern that needs a pass per pair.
   The bound is still a cap, so it terminates; the doc's "in about the time those views take" is
   measured, not proved.

4. **The per-edit check and the whole-result check do not read the same text, so an accepted pair can
   still fail the whole-result check and cost every mask (low, it costs masking, not safety).** For
   HTML the `accept` text puts a space between the mask and its neighbour (MarkupDecode.swift:1330-1333 [1556-1559]), which matches the
   final check on the source, where a tag separates them. For RTF it glues the neighbour to the mask
   (MarkupDecode.swift:1227 [1453]), so it is more lenient than the final check on the separated
   view, where a mark separates them. A pair the RTF per-edit check accepts can still fail the final
   check (MarkupDecode.swift:939-940 [1093-1094]); the loop retries once with the per-edit check
   (MarkupDecode.swift:934 [1084]), and if that result fails too, every split mask is dropped and
   `pass.text` stands. The CHANGELOG documents the HTML version of this (CHANGELOG.md:35, the
   `Smith` example); the RTF mismatch is not documented.

5. **The RTF backstop re-parses the output as RTF source, which can change the word set (low).**
   `before` includes `MarkupDecode.rtfText(pass.text)` and `rtfText(pass.text, separated: true)`
   (MarkupDecode.swift:929-930 [1046-1047]). When the output is the joined view, a literal `\` or `{` in it is
   read as RTF syntax, so a word can be truncated or merged, and a leaked fragment can pass on the
   changed word. The joined output normally has no braces, but it can hold one from `\{`, which
   `rtfView` decodes as text.

6. **Dropping the soft hyphen and decoding `fjlig` can glue a key to a following letter that
   main's decoded view kept apart, so a key main masked shows (high, reproduced).** On main, `shy` and
   `fjlig` were not named references (the commit adds them, MarkupDecode.swift:412), so `&shy;`
   and `&fjlig;` stayed literal in the decoded view, and a raw or numeric soft hyphen stayed as
   U+00AD; every view now drops U+00AD (MarkupDecode.swift:426-437) and writes `fj`. Failure
   scenario: `AKIA&#73;OSFODNN7EXAMPLE&shy;X` (or `...EXAMPLE&fjlig;`). The source pass misses
   the key because of `&#73;`; main's decoded view read `AKIAIOSFODNN7EXAMPLE&shy;X`, where
   AWS_KEY's trailing `\b` (Sources/CheapshotPortable/Redaction/Rule.swift:196) holds before `&`,
   and masked it; the commit's decoded view reads `...EXAMPLEX`, the `\b` fails, no view masks
   it, and `pass.text` shows the key. `maskCheck` only gates the split views, so nothing catches it.
   Reproduced on macOS, 2026-12-06, with `cheapshot --text <file.html>` built at `ae53a2e` (the
   parent of `023a5c4d`) and at `6f0ac742`: `<p>AKIA&#73;OSFODNN7EXAMPLE&shy;X</p>` gives
   `<p>[AWS_KEY]&shy;X</p>` at the parent and is unchanged on main, key showing;
   `<p>AKIA&#73;OSFODNN7EXAMPLE&fjlig;</p>` gives `<p>[AWS_KEY]&fjlig;</p>` at the parent and is
   unchanged on main; the control `<p>AKIA&#73;OSFODNN7EXAMPLE&amp;X</p>` gives `<p>[AWS_KEY]&X</p>`
   on both. This is a shipped fail-open regression, live on main.

## Test gaps

1. No test pins a fragment under four scalars (MarkupDecode.swift:1046 [1225]). The split tests glue `ID` (two scalars, which the filter skips) or `user`
   (Tests/CheapshotPortableTests/MarkupDecodeTests.swift:462-474) to the key, so none pins that a
   fragment of a masked key under four scalars is compared.

2. No test pins the substring leniency for a glued word (MarkupDecode.swift:1056 [1235]).
   `testSplitViewsNeverUnmaskOrDropAKey` calls `showsNothingMasked` directly
   (Tests/CheapshotPortableTests/MarkupDecodeTests.swift:620-668) for two shapes, neither of which
   is a glued word that is a substring of an unrelated shown word.

3. No test pins a real bracketed word (`[HTTP]`, `[1]`) as text beside a split pair, so `maskEnd`'s
   over-acceptance (MarkupDecode.swift:996-1000 [1175-1179]) is not caught.

4. No test pins the `>32 distinct lengths` fallbacks: `maskCheck` (MarkupDecode.swift:1055 [1234])
   and `containsEach`'s `maxLengths` branch (MarkupDecode.swift:1467 [1693]). A file with more than
   32 distinct piece lengths takes a path no test reaches.

5. No test pins the group-mark fallback when the source holds all 32 noncharacters U+FDD0 to U+FDEF,
   where `rtfSplitViewEdits` returns nil and the split views are skipped (MarkupDecode.swift:1160-1161
   [1386-1387]). Only U+FDD0 is pinned (Tests/CheapshotPortableTests/MarkupDecodeTests.swift:592-598).

6. No test pins a soft hyphen or `fjlig` that glues a key to a following letter. The soft-hyphen
   cases end the key at a tag (Tests/CheapshotPortableTests/MarkupDecodeTests.swift:450-458), where
   AWS_KEY's trailing `\b` holds (Sources/CheapshotPortable/Redaction/Rule.swift:196);
   `AKIA&shy;IOSF...X` joins to `...EXAMPLEX`, the `\b` fails, and the key still shows. Main also
   showed that one, but a key whose source match fails for another reason and that main's decoded
   view masked before a following `&shy;` or `&fjlig;` now shows (Correctness risk 6), and the
   CHANGELOG does not list it (CHANGELOG.md:35 lists a soft hyphen in RTF as not covered, not this).

7. No test asserts the whole output for a file with a second secret beside a split pair, so an
   unmasked email or token would go unnoticed. `testGluedKeyBesideASecretAnEarlierViewMasked`
   (Tests/CheapshotPortableTests/MarkupDecodeTests.swift:567-572) checks only the key and the AWS_KEY
   count; `testRejectedSplitEditKeepsTheOtherMasks` (Tests/CheapshotPortableTests/MarkupDecodeTests.swift:675-714)
   does check the token in one case.

8. No test pins the fallback paths where the split view writes masks but the re-run shows no change
   (MarkupDecode.swift:939 [1093], 959 [1113]) or the whole result fails the check
   (MarkupDecode.swift:940 [1094], 960 [1114]). A mask written into a part the output does not
   render takes the first path.

9. No test pins `plainValues` with an unclosed quote or two quoted values in one tag
   (MarkupDecode.swift:367-384); the attribute tests use one value per tag
   (Tests/CheapshotPortableTests/MarkupDecodeTests.swift:476-484).

10. No test pins an RTF pair whose neighbour is a fragment of a masked stretch, where the per-edit
    check accepts the pair and the final check then rejects the whole result
    (MarkupDecode.swift:1227 [1453] against :939-940 [1093-1094]). `testRejectedSplitEditKeepsTheOtherMasks`
    (Tests/CheapshotPortableTests/MarkupDecodeTests.swift:675-714) covers the RTF case where the pair
    is rejected, not the accept-then-reject path.

## Follow-ups

1. **Check fragments of masked stretches, not only whole words.** For each word under four scalars
   that sits beside a mask, require `before` to hold it as a whole word (a substring check passes
   coincidental fragments, `IO` in `SESSION`), and record any known gap in
   `RedactionGapTests` with `XCTExpectFailure(strict: true)` if it is left open. This addresses
   Correctness risk 1 and Test gap 1.

2. **Make the glued-word allowance word-based where the word is a fragment.** Accept it only when
   `before` holds it as a whole word, or track where it came from (an unedited source word) instead
   of a substring search: a substring of an unmasked word `before` shows still passes risk 1's
   `AKIA` beside `AKIAZZZZ`, since every word `before` shows is unmasked. This removes the
   coincidental-substring pass (Correctness risk 1, Test gap 2). Keep
   the change monotone: the new allowance must be a subset of the old one.

3. **Stop treating a bracketed word as a mask unless the redactor produced it.** Build the mask set
   from the report's rule names, or require the name to be in the loaded rule list. This addresses
   Correctness risk 2 and Test gap 3. Keep the current `[NAME]` acceptance for an earlier view's
   mask, which the aligner needs (MarkupDecode.swift:852-858 [962-968]).

4. **Add tests for the fallback branches:** more than 32 distinct piece lengths (Test gap 4), all 32
   noncharacters in the source (Test gap 5), and the `again.text == pass.text` and failed-check
   paths (Test gap 8).

5. **Add a timing case with an alternating pattern that needs one edit per pass,** so the pass cap is
   measured, not assumed (Correctness risk 3; no test gap above covers it).

6. **Make the RTF per-edit `around` match the final check** (separate the neighbour with a mark, or
   read the actual separated view), or document the mismatch (Correctness risk 4, Test gap 10).

7. **Soft hyphen and `fjlig` beside a key.**
   - 7a (optional, for the gap main also had): add a test for a soft hyphen or `fjlig` gluing a key
     to a following letter, and either accept the gap in the CHANGELOG or widen AWS_KEY's trailing
     boundary (Test gap 6).
   - 7b (required, for the regression): add a `RedactionGapTests` pin with
     `XCTExpectFailure(strict: true)` for the reproduced inputs, and keep main's decoded view (soft
     hyphen and `fjlig` left as they were) as an additional view, so the new decoding only adds masks
     (Correctness risk 6). Accepting the gap in the CHANGELOG does not close 7b. No card tracks 7b
     yet.

8. **Add an exact-output test for a file with an email or token beside a split pair** (Test gap 7).

## Verdict

needs fix (Correctness risk 6); risks 1 to 5 are follow-ups

The split views are additive and gated: every split-view result must pass a backstop, and a failure
falls back to `pass.text`, the output of the views before the split views, so no split-view path can
show a secret those views masked unless the backstop is wrong. `pass.text` itself is not always
main's output: the new soft-hyphen and `fjlig` decoding unmasks a key main's decoded view masked
(Correctness risk 6, reproduced on main), the one regression outside the backstop, and it needs a fix:
a `RedactionGapTests` pin with `XCTExpectFailure(strict: true)` to track it, and a fix such as keeping
main's decoded view as an extra view (follow-up 7b). The backstop is wrong only in narrow ways: a fragment
under four scalars, a glued word that is a substring of an unrelated shown word, and a bracketed word
that is not a mask (Correctness risks 1 and 2). The remaining findings are cost and robustness, not
leaks: a quadratic worst case the timing tests do not pin (risk 3), a per-edit check that can be
stricter or more lenient than the final check (risk 4), and an RTF backstop that re-parses the output
as source (risk 5). The new tests pin the intended shapes end to end, the report note, and the Neon
and Claude bot review cases, and the test diff changes no existing expected output.
Risks 1 to 5 are follow-ups, not a reason to revert; risk 6 is a shipped regression and needs the fix above.
