# Advisory review: PR #72, Cookie head after an unclosed or doubled quote (CHE-146)

Reviewed commit: `ce8487d4a58b89751dc848fc8a11672309bc37a0`, "redact: Cookie values after `sid=" ` and `sid=""` are redacted (CHE-146) (#72)", 2026-11-29.
Scope: advisory only. This is not a pre-push-review and it ships nothing. It reads the commit (`git diff ce8487d~1 ce8487d`) and the tree at origin/main `e6b98f94`. Line numbers for the PR's own code and tests are from `git show ce8487d:<path>`; current-tree citations say so. The builder's read was static. In the morning review, the concrete inputs quoted below were run through `cheapshot --text` built from origin/main `e6b98f94` (not ce8487d, so later rules are in play); each such result says "measured on main".

## Summary

PR #72 changes `Sources/CheapshotPortable/Redaction/CookieChain.swift`, adds one test to `Tests/CheapshotPortableTests/CookieChainTests.swift`, and raises the suite floor in `scripts/check-redaction-tests.sh`. The change moves rule 4's unquoted head past two OCR shapes: inline White_Space after a `"` that never closes (`Cookie: sid=" <v>`, item 5) and an empty or WS-only quoted pair followed by a value (`Cookie: sid=""<v>`, `Cookie: sid=" "<v>`, item 6). A moved head stops at the next cue start and, when it reaches one, is a hit if accepted and then hands that cue its own chain (`CookieChain.swift:396-408`, ce8487d). For every chain-end path a moved head reaches, the code resyncs instead of ending, so a later `;` pair is not lost (`CookieChain.swift:442, 453-456, 476`, ce8487d).

I found no input where ce8487d redacts less than ce8487d~1. Every changed path either adds a hit or replaces an end with main's rule 8 resync, and the moved head cannot swallow a cue because its limit is the next cue start (`CookieChain.swift:397-408`, ce8487d). The item 6 else path is main's rule 7 path verbatim (`CookieChain.swift:361-371`, ce8487d). The property is argued here, not pinned by a committed test at this commit; that is test gap 1.

The remaining misses are boundaries, not regressions. A value after the header's own closing quote plus a space (`-H "Cookie: sid=" <v>`) still stays, because the item 5 skip is suppressed when the quote closes the header (`CookieChain.swift:381-392`, ce8487d); the doc states it (`CookieChain.swift:47-51`, ce8487d). A space right after `=` with no quote (`Cookie: sid= <v>`) still stays; that shape is outside this PR and was fixed later by #80's loose pairs, CHE-146 item 2 (`Tests/CheapshotPortableTests/CookieChainTests.swift:444`, current tree; measured on main: `Cookie: sid= <v>` prints `Cookie: sid= [SECRET]`).

## Correctness risks

1. **The header's own closing quote suppresses item 5.** `headerCloses` is true when Q is `"` and the `"` after `=` is followed by WS, so `v0` stays at the quote and the item 5 skip never runs (`CookieChain.swift:381-392`, ce8487d). `-H "Cookie: sid=" <v>` therefore still leaves `<v>`: the head is empty, and rule 6d ends the chain at the header close (`CookieChain.swift:442`, ce8487d). It still does on main (measured: the line prints unchanged). A doubled quote is not this case: in `-H "Cookie: sid=""<v>` the first `"` is followed by `"`, so it does not close (`CookieChain.swift:284-286`, ce8487d), the pair is the empty quoted head, and item 6 reads `<v>` (measured on main: `curl -H "Cookie: sid=""[SECRET]`). The exclusion is documented (`CookieChain.swift:47`, ce8487d) and is not a regression: ce8487d~1 did the same. It is a remaining miss for the "unclosed quote" family, and no test pins the bare-value form (test gap 2).

2. **A space right after `=` with no quote is not moved.** For `Cookie: sid= <v>`, `h0` is the space, no quote is there to trigger the item 5 skip, the head is empty, and rule 6f resyncs from the space; with no `;` the chain ends and `<v>` stays (`CookieChain.swift:382, 387-392, 461-463`, ce8487d). This is pre-existing and outside the PR's stated shapes; the later loose-pairs rule covers it (`Tests/CheapshotPortableTests/CookieChainTests.swift:440-456`, current tree, CHE-146 item 2). No action here.

3. **A moved head takes the rest of the segment, so a following `name=value` with a dropped `;` is redacted whole.** `Cookie: sid="" token=abc123` reads `token=abc123` as one unquoted head (`CookieChain.swift:396-408, 465-476`, ce8487d) and the validator accepts it, so the name `token=` is hidden with the value (`Validators.swift:148-172`, ce8487d: 12 characters, not letters only). Measured on main: `Cookie: sid="" token=abc123` prints `Cookie: sid="" [SECRET]`, so the name still goes today; the later loose-pairs rule hides the value only (`CookieChain.swift:147-148`, current tree), but its ranges are unioned with this head's. This is a widening only: late hits are recorded on the same text and replaced at the end (`Sources/CheapshotPortable/Redaction/Redactor.swift:94-110`, current tree), so a hidden name cannot hide another rule's cue. Cosmetic, not a leak.

4. **The item 5 skip crosses U+2028 and U+2029.** `isInlineWS` is `isWS` minus LF and CR only (`CookieChain.swift:137, 141`, ce8487d), so the skip treats the Unicode line and paragraph separators as inline WS: `Cookie: sid="\u{2028}<v>` redacts `<v>` (measured on main). The scanner's line model is LF and CR throughout, so this is consistent, and it only widens. Minor.

5. **The item 6 skip can land on a comma.** The skip skips inline WS and `"` up to the next cue (`CookieChain.swift:354-360`, ce8487d), and a `,` is a value unit (`CookieChain.swift:143`, ce8487d), so `Cookie: sid="",<v>` reads `,<v>` as one head. A long value is accepted with its comma (measured on main: `Cookie: sid="",<v>` prints `Cookie: sid=""[SECRET]`). If that head is refused (a short value), the chain ends at the line end (6c, `CookieChain.swift:435-437`, ce8487d) or, when text follows, rule 6f resyncs (`CookieChain.swift:461-463`, ce8487d), and `<v>` stays. ce8487d~1 did the same, and a comma is a list separator, so the miss is narrow. Minor.

## Test gaps

1. **The "never less than pre-PR main" property is not pinned.** The two differential tests at this commit compare against the regex (`CookieChainTests.swift:244-295` and `313-359`, ce8487d). A change that covers the regex but drops a hit ce8487d~1's scanner made would pass. The differential fuzz against main's scanner that the commit message cites was not committed with the PR (the current tree records its size as 400,000 strings, `Tests/CheapshotPortableTests/CookieChainDifferentialTests.swift:19`). The later frozen-copy differential test freezes ce8487d as its oldest baseline (`CookieChainDifferentialTests.swift:3, 74-76`, current tree), so it catches later losses but not a loss introduced by this PR.

2. **No test for a header-closing quote followed by a space and a bare value.** `curl -H "Cookie: sid=" ; note=<S>` is pinned as unchanged (`CookieChainTests.swift:51-52`, ce8487d), but `curl -H "Cookie: sid=" <S>` has no `;` and no later pair, so nothing pins that the item 5 skip stays suppressed there (risk 1). The current tree pins only the quoted-argument form (`curl -H "Cookie: sid=" "<v>"`, `Tests/CheapshotPortableTests/CookieChainTests.swift:136`, current tree), not the bare value.

3. **No test for a refused moved head followed by a `;` pair.** The tests pin the accepted case (`Cookie: a=1; sid=" <S>; b=2` at `CookieChainTests.swift:68-69`, `Cookie: a=1; sid=""<S>; b=2` at `72-73`, and the doubled/space combinations at `80-82`, ce8487d). `Cookie: sid="" x; b=<S>` or `Cookie: sid=" x; b=<S>` exercises the 6b path with `accepted` false, which must still read the later pair (`CookieChain.swift:428-433`, ce8487d), and is untested. Both redact `b` on main today (measured).

4. **No test for the item 5 skip stopping at a cue with no value before it.** `Cookie: sid=" Cookie: b=<S>` should skip the space, stop at the cue, and let the cue's chain read `b` (`CookieChain.swift:387-392, 405-408`, ce8487d). The cue-stop tests (`CookieChainTests.swift:111-114`, ce8487d) all put a value before the cue.

5. **No test for the 6f `headerClosed` resync on a moved head.** The 6d and 6e resync paths are pinned (`CookieChainTests.swift:101-106`, ce8487d), but the tail's header-close path (`CookieChain.swift:465-476`, ce8487d) has no fixture where a moved head's tail reaches the header's own closing quote.

6. **No test for a comma-led head after an empty pair.** `Cookie: sid="",<S>` exercises the item 6 skip landing on a comma (`CookieChain.swift:354-360`, ce8487d) and the refusal path; it is not pinned.

7. **No test for the other White_Space separators.** The tests cover space (`CookieChainTests.swift:67`, ce8487d) and the gap loop tab, NBSP, ideographic space and space+NBSP (`CookieChainTests.swift:76-77`, with NBSP again at `84, 87`, ce8487d), but not U+0085, U+2028 or U+2029, which `isInlineWS` admits (`CookieChain.swift:141`, ce8487d; risk 4). The superset fuzz feeds U+2028 and U+0085 (`CookieChainTests.swift:257`, ce8487d), but it only checks that the scanner covers the regex, so nothing asserts the item 5 skip over them.

8. **The floor only proves a test ran.** `scripts/check-redaction-tests.sh:10` (ce8487d) raises the count to 97 and names 13 CookieChain tests, but nothing ties the count to the moved-head paths; a test that asserts nothing would still pass the floor.

## Follow-ups

1. **Commit the pre-PR differential.** Add a frozen copy of `CookieChain` at ce8487d~1 to the differential suite, or run the 400,000-string fuzz against it, so the "never less than main" property is a test and not a review note. The later suite (`CookieChainDifferentialTests.swift`, current tree) freezes ce8487d, not ce8487d~1.

2. **Decide the header-close boundary and pin it.** Either leave `-H "Cookie: sid=" <v>` unredacted (the current behavior, consistent with the header ending at its quote) and add a test, or widen item 5 to skip a space after the header's closing quote when a value unit follows, which is a widening and needs tests for the bare-value and `;` forms.

3. **Add tests 3 to 7 above.** They are cheap, and this file runs on every platform as part of the Windows redaction gate (`CookieChainTests.swift:5-6`, ce8487d), so they pin the resync and cue-stop paths there too.

4. **Note the second read in the linearity paragraph.** The item 6 `allSatisfy` scans a quoted pair's content after the closing-quote search already read it (`CookieChain.swift:330, 359`, ce8487d). It is a constant second read and stays linear, but the "Linear" paragraph (`CookieChain.swift:99-105`, ce8487d) does not mention it.

5. **Leave the `sid= <v>` shape to the loose-pairs rule.** It is outside this PR and covered later (`CookieChainTests.swift:444`, current tree).

## Verdict

sound with follow-ups

The moved head is correct: it cannot swallow a cue, it resyncs where main ended, and I found no input where ce8487d redacts less than ce8487d~1. The follow-ups are the missing pre-PR differential and the boundary tests, not a defect this PR added: the one shape that still shows a value (risk 1) is a documented boundary, unchanged from ce8487d~1 and still the same on main (measured).
