# Advisory review: PR #169, the CHE-149 Cookie tail

Reviewed commit: `f1c78e0703284349e4c332ac32b9e505d4a070a5`, "redact: judge the tail after two dropped closing quotes on one Cookie line (CHE-149) (#169)", 2026-12-04.

Scope: advisory only. This is not a pre-push-review and it ships nothing. It reads the commit and the current tree at origin/main `566127e3` (the base of this review's branch). Line numbers are from `f1c78e07`; the current tree holds the same block at `Sources/CheapshotPortable/Redaction/CookieChain.swift:1289-1388` because PR #170 (CHE-199) added cue code earlier in the file. `git diff f1c78e07 566127e3` has no hunk in the CHE-149 block, so the reviewed code is identical in both; the CHANGELOG entry cited as `CHANGELOG.md:27` is line 29 on the current tree (PRs #170 and #143 each added a bullet above it). Tests the builder reports running for this review, filtered (not rerun in the morning review): `CookieChainTests/testTwoDroppedClosingQuotesOnOneLine` (green), the `CookieChainTests` class (48 tests on the current tree, 47 at the reviewed commit, 0 failures), and `CookieChainDifferentialTests/testNeverLessThanMain` (0 losses against the three frozen main copies, 60,000 strings each, with 6,251, 4,327 and 1,481 scanner ranges widened). In the morning review every concrete input below was run through `cheapshot --text <file>` built from `e6b98f94` (the same cookie code as `566127e3`); "measured" marks those results.

## Summary

PR #169 adds rule 7's CHE-149 reading to the Cookie chain. When a quoted head, accepted or not, has an inside ending in `;` or `,`, SP*, a name, SP*, `=` and SP* (`endsWithPairName`, `Sources/CheapshotPortable/Redaction/CookieChain.swift:1196-1207`), the text after the head's closing quote, after any inline WS and further `"`, is judged as one more value up to the first `;`, line end, next cue start, `"` that closes, or the header's own `'` or backtick (`CookieChain.swift:1271-1281`). Each value run in that stretch is judged alone, and the whole stretch is masked when any run is accepted (`CookieChain.swift:1288-1293`). The doc comment states the reading at `CookieChain.swift:77-83`, the CHANGELOG entry is `CHANGELOG.md:27`, the new test is `Tests/CheapshotPortableTests/CookieChainTests.swift:487-532`, and the suite floor rises from 46 to 47 in `scripts/test-floors/redaction/CookieChainTests:1`.

The change is additive. The hit is appended to `out` at `CookieChain.swift:1293`, and the code then falls through to the existing CHE-146 item 6 path. The one call that could move the scan is `nextCueStart(t0)` at `CookieChain.swift:1273`. It sees the same position as the existing `nextCueStart(vk)` at `CookieChain.swift:1305`: the two skip loops (`CookieChain.swift:1272` and `CookieChain.swift:1306`) stop at the same unit because a cue starts with a letter, so it advances `ci` to the same index and nothing downstream changes. The differential fuzz above found 0 losses against main at `ce8487d`, `85b3121` and `af48ce4`, so the reading hides everything those three copies hid on the seeded corpus. None of them is the parent (`973bc57e`): #135 changed `CookieChain.swift` after `af48ce4`, so parity with the immediate parent rests on the additive argument above, not on the fuzz.

## Correctness risks

1. **A double-quoted shell header with escaped inner quotes never reaches the new reading, so both values still print.** Rule 4's quoted branch fires only when the unit right after `=` is `"` (`CookieChain.swift:1243`). In `curl -H "Cookie: uid=\"alpha9beta9; t=\"gamma9delta9\""` the unit after `uid=` is `\`, so the head is the single unit `\` (refused), rule 8 resyncs at the `;`, the head after `t=` is again `\`, and the second resync finds no `;` and ends the chain. `alpha9beta9` and `gamma9delta9` are never judged by the scanner (measured: the line prints unchanged; so does a plain `Cookie: uid=\"<v>; t=\"<v2>\"` line with 24-character hex values). The regex floor does not save them either: `referencePattern` (`CookieChain.swift:285-286`) takes `\` as the value through `valuePattern`'s unquoted arm (`CookieChain.swift:278`) and refuses it, and its `\G` chain cannot cross the `"` that follows. This is pre-existing (main leaks it too), but it sits inside the shape the PR claims to fix, and no test at `Tests/CheapshotPortableTests/CookieChainTests.swift:487-532` uses `\"`. Severity: gap, not a regression.

2. **A tail split into words the validator refuses still prints, and the CHANGELOG undersells which words those are.** The tail is judged one run at a time (`CookieChain.swift:1288-1293`), so `Cookie: uid="alpha9beta9; t="Qwertyui Asdfghjk` masks nothing after the head (measured: `Cookie: uid="[SECRET]"Qwertyui Asdfghjk`): `secretValue` refuses any value under 6 characters (`Sources/CheapshotPortable/Redaction/Validators.swift:317`) and any letters-only value under 10 (`Validators.swift:338`), so `Qwertyui` (8 letters) and `Asdfghjk` (8 letters) both fail. `CHANGELOG.md:27`'s known-gap sentence names only "pieces all under 6 characters"; the letters-only arm makes 6 to 9 letter pieces fail too, while a mixed piece of 6 to 9 characters is accepted (measured: `t="Qw3rty Asdfghjk` is masked), so that sentence is narrower than the behaviour. The same entry's general line, that a tail whose every word the validator refuses stays, does cover it. This is the deliberate cost of the word-by-word design (judging the whole tail would accept `see RFC 6265 section 4.1`, which the PR keeps), but the documentation should say so.

3. **The tail does not stop at a `,`, so it can mask across a comma-separated continuation.** The loop at `CookieChain.swift:1275` stops only at `;`, a line end, the next cue or a closing quote. `Cookie: a="1; t="alpha9beta9, c=epsilon9"` judges the whole stretch `alpha9beta9, c=epsilon9` and masks it when either run is accepted, including the `c=` name (measured: `Cookie: a="1; t="[SECRET]"`). That masks more, not less, but it can hide a later pair's name that main kept. Worth knowing, not a defect.

4. **The header-quote stop is narrower than the header's end.** The `'`/backtick stop at `CookieChain.swift:1278-1280` fires only when the quote is followed by the end, WS or a closer. `curl -H 'Cookie: uid="alpha9beta9; t="gamma9delta9'|jq .` has `|` after the `'`, so the tail runs past the header quote and masks `'|jq .` too (measured: `curl -H 'Cookie: uid="[SECRET]"[SECRET]`). Again more masking, but `CHANGELOG.md:27` says the tail stops at "the header's own `'`" without the condition.

5. **A head ending with `;` and no name is not judged.** `endsWithPairName` (`CookieChain.swift:1196-1207`) requires a name before the `=`, so `Cookie: uid="alpha9beta9; "gamma9delta9` (the pair name dropped with the quote) leaves `gamma9delta9` unjudged: the head is accepted and masked, the CHE-149 reading is skipped, and rule 8 finds no `;` before the line end (measured: `Cookie: uid="[SECRET]"gamma9delta9`, and the same with 24-character hex values). Rare shape, small leak.

6. **No loss of existing masking.** The new hit is appended and nothing is removed. `hit` trims trailing WS and only appends (`CookieChain.swift:1189-1193`), and `union` merges overlaps and only widens (`CookieChain.swift:391-401`). The `nextCueStart` mutation is a no-op as shown in Summary (every cue starts at the `c` of `cookie`, `CookieChain.swift:328`, `353`, `720`, never at inline WS or `"`). The differential fuzz agrees on the corpus, against the three older frozen copies only.

## Test gaps

1. **No escaped-quote test.** `CookieChainTests.swift:487-532` uses plain inner quotes only, so the shape in risk 1 (`curl -H "Cookie: uid=\"..."`) never runs the quoted branch at `CookieChain.swift:1243`.

2. **No backtick header test.** `CookieChain.swift:1278-1280` handles a `'` or a backtick, but the only curl tests use `'` (`CookieChainTests.swift:504-507`).

3. **No test for the `'` stop at the end of the input.** The `t1 + 1 >= n` arm at `CookieChain.swift:1279` has no case; every test has text after the closing `'`.

4. **No test for the `'` stop before a closer.** The `isCloser` arm at `CookieChain.swift:1279` has no case; no test uses `')`, `']` or `'}`.

5. **No test for the line-break stop.** The loop at `CookieChain.swift:1275` stops at a line break, but no test at `CookieChainTests.swift:487-532` puts a `\n` or `\r` inside the tail.

6. **The trailing-WS drop is tested in one shape only.** `hit` at `CookieChain.swift:1189-1193` trims trailing WS; only `CookieChainTests.swift:498` exercises it (the space before the next `Cookie:` cue). A space before the stopping `;`, a closing quote or the line end is not tested.

7. **No test pins the known over-mask.** A closed quoted value that ends in `; name=` (`Cookie: prefs="lang=en; tz="America/New_York"`, measured: `Cookie: prefs="[SECRET]"[SECRET]"`) is documented as a cost at `CHANGELOG.md:27` but has no case, so a future change can widen or narrow it unnoticed.

8. **No test for a letters-only tail piece of 6 to 9 characters.** Risk 2's `Qwertyui Asdfghjk` case is untested; every accepted value in the new test mixes letters and digits, 8 to 12 characters (`alpha9pass` to `epsilon9pass` at `CookieChainTests.swift:488-490`, `7Lmz2Kp4` at `:522`).

9. **No test for the bare-`;`-no-name shape.** Risk 5 (`Cookie: uid="alpha9beta9; "gamma9delta9`, `CookieChain.swift:1196-1207`) is untested.

10. **No test for the cut-stretch path.** A CHE-149 head inside a rule 10 cut stretch (`inCut` at `CookieChain.swift:1239`) is untested, so the interaction between the new hit and `cutUntil` is unpinned.

## Follow-ups

1. **Handle `\"`.** When the unit after `=` is `\` and the next is `"`, treat it as a quoted head and skip the `\` before the scan (`CookieChain.swift:1243`), or judge the tail from the escaped form. Without this, a common shell form still shows both values.

2. **Add the tests listed above**, in particular the escaped-quote case, the backtick header, the `'`-at-end and `'`-before-closer arms, a line break in the tail, the trailing-WS trim and the `prefs="lang=en; tz="` over-mask. They are cheap and they pin the reading on every platform.

3. **Widen the known-gap sentence at `CHANGELOG.md:27`** to say that letters-only pieces under 10 characters are refused too, not only pieces under 6.

4. **Decide whether the tail should stop at a `,`.** A cookie pair separator is `;`, and a comma is value data, so stopping at a comma would mask less; leaving it as is masks more and can hide a later pair's name (risk 3). Either way, say which in the doc comment at `CookieChain.swift:77-83`.

5. **Consider extending `endsWithPairName` to a bare `;` or `,` before the quote**, for the dropped-name shape in risk 5. It is a small widening and it only adds a hit.

6. **Raise the floor.** `scripts/test-floors/redaction/CookieChainTests:1` is 47, which matched the 47 tests at `f1c78e07`, but PR #170 added a 48th test without raising it, so on the current tree the floor is already one behind. Raise it to 48 now; until then one `CookieChainTests` test can be deleted or stop being discovered and the gate still passes.

## Verdict

sound with follow-ups.

The reading adds a hit and nothing else. The new code appends to `out`, the `nextCueStart` call is a no-op on `ci`, and the builder's differential run finds 0 losses against three older frozen main copies over 60,000 strings each; parity with the immediate parent rests on the append-only structure, which the morning review confirmed by reading the diff. The builder reports the new test and the `CookieChainTests` class green. The follow-ups are the escaped-quote header gap (risk 1, pre-existing and inside the claimed shape), the letters-only short-piece gap (risk 2, documented too narrowly), and the missing tests; none of them is a regression.
