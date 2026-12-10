# Advisory review: PR #35, a multi-line custom rule reads past code fences (CS-05 gap 4)

Reviewed commit: `69ee904766663c1178514988e4b294ac77db0901`, "redact: a multi-line custom rule sees past code-fence lines (CS-05 gap 4) (#35)", 2026-11-28.
Scope: advisory only. It ships nothing and does not stand in for pre-push-review. It reads the commit and the tree at `b4fdcb6` (origin/main on 2026-12-10, when this review was written); every bare citation is at that tree, and the commit's own lines are marked `69ee904`. `FenceFreeView` itself is unchanged since the commit (`git log -L` over its body, `69ee904..b4fdcb6`, lists no commit); the second reading's hit list gained `joiningOverlaps` for hits inside one Character (#117, CHE-243), and `FenceTrack` gained soft cue hits and the late-hit recording later (CHE-625, CHE-132), and the `--json` `lines` fallback the commit documented as a known limit was replaced by the withhold-all-lines rule in #67 (`CHANGELOG.md:242`, CHE-132). Evidence is a static read plus two test runs on this tree and seven probes through the real `Redactor` (the probe file was deleted before the commit).

Focus: can fence lines still hide a multi-line match, and are the mask boxes right after fence lines are skipped.

## Summary

The commit gives every custom rule a second reading of the text with its code-fence lines taken out: alongside its own plain pass, on the text that pass reads (`Sources/CheapshotPortable/Redaction/Redactor.swift:174-181`), and again after every rule (`:304-317`). Builtins are excluded (`:60`, `:68`, `:89`), which `testNewRulesStayOnOneLine` (`Tests/CheapshotPortableTests/RedactorTests.swift:603`) backs: no builtin crosses a newline. A new hit is replaced and counted once; a hit that crosses a fence is written `[NAME]` per covered line with the fence lines kept, so the page keeps its line count (`Redactor.swift:578-599`), and an early hit is replaced last so a custom rule never takes a builtin's cue before that builtin reads it (`Redactor.swift:318`, `:405-463`). The mask side paints the fence run and the lines on either side (`Sources/CheapshotCore/Mask/Masker.swift:389-405`).

Can a fence line still hide a multi-line match? Not for the path the card names. `Layout.text` writes its fence as ```` ``` ```` at column 0 (`Sources/CheapshotPortable/OCR/Layout.swift:397-401`), which `isFence` (`Redactor.swift:691-705`) always removes, and the gap-4 test through the real layout passes (`RedactionGapTests.swift:157`, `RedactorTests.swift:810`). A fence line that is itself in the image is a heuristic: `isFence` accepts CommonMark fences only (up to three spaces, three or more backticks with no other backtick after them, or three or more tildes). Probed on this tree, a fence OCR reads with a bullet or a tab indent is not removed, and the secret stays:

```
rule k\nv
"k\n• ```\nv"  -> "k\n• ```\nv"   (unchanged)
"k\n\t```\nv"  -> "k\n\t```\nv"   (unchanged)
```

A rule written with a bare `\n` does not match a CRLF break, fence or no fence: `\n` does not match the `\r` before it, so `creds-begin\n[0-9a-f]{20}` leaves `creds-begin\r\n  ~~~\r\n```\n<hex>` unchanged (`RedactorTests.swift:826-827`, pinned as intended). The fence reading itself handles CRLF: a rule written `creds-begin\r?\n...` matches across an all-CRLF fence, keeps three lines and counts one hit (`testLineKeepingSplitsOnRealLinesWithCRLF`, `RedactorTests.swift:1024`, case at `:1034-1036`). The pipeline's CR guard (`Sources/CheapshotCore/Pipeline/Pipeline.swift:116-157`) covers only the `--json` `lines` array. The main text paths pass CRLF text to the redactor as it is: `Pipeline.readText` (`Pipeline.swift:276-285`), which the CLI reaches at `Sources/CheapshotCLI/Runner.swift:632` and a path read reaches at `Pipeline.swift:822`, and `Pipeline.readPDF` (`Pipeline.swift:651`), whose page text can hold `"\r\n"` (`Pipeline.swift:118-120`). So a bare-`\n` rule misses on an ordinary Windows-saved text file, with no fence involved (risk 2).

Are the mask boxes right after fence lines are skipped? The mask does not use the redactor's UTF-16 offsets: `flag` paints by OCR line index (`Masker.swift:368-405`), and the line-keeping token keeps one line per line, so the index that held a secret still holds its token. The offset mapping back to the original text (`Redactor.swift:707-735`) is what decides which line is replaced; it is correct at both edges of the view, including a leading fence (a span starting at view offset 0 maps to the first kept unit, not to the fence) and a trailing fence run (the end maps to the last kept unit, so the trailing fence is not swallowed), and `testTrailingFenceRunLeavesNoStrayNewline` (`RedactorTests.swift:1054`) pins the `\z` case. The mask tests paint the fence run and both neighbours (`MaskFenceTests.swift:9`), keep the whole-page check running when a hit crosses a fence (`:32`), and the layout fuzz read 1,337 pages, 811 of them fenced, with 0 leaks (seed 148, backstop on and off). Probed through the `Redactor` only, a three-line rule across a fence keeps four lines and one count (`"[R]\n```\n[R]\n[R]"`, counts `["R": 1]`). The mask window reads one line on each side of the fence run (`Masker.swift:397-399`), so it cannot match a three-line rule whose third line lies past the window; that case rests on the whole-page check and the backstop, which no probe or test here covers. Also probed, a rule whose two lines are separated by a non-fence line is not joined (`"k\n```\na\n```\nv"` stays unchanged), so the view does not glue unrelated blocks together.

The measured runs on this tree, 2026-12-10 (the one skipped test is `MaskFenceLayoutTests.testLargeGeometryFuzzLeaksNothing`, which runs only with `CHEAPSHOT_LARGE_FUZZ=1`; the seed-148 fuzz below ran):

```
sh scripts/check-redaction-tests.sh
== redaction tests: exit 0, executed 414, testGoldenCases passed: yes
ok: 414 redaction tests ran and passed, every suite at its floor, golden cases among them
   RedactorTests: ran 50, floor 50
   GoldenTests: ran 4, floor 4
   GoldenRulesTests: ran 11, floor 11

swift test --filter 'CheapshotCoreTests.(MaskFenceTests|MaskFenceLayoutTests|PipelineTests)'
Executed 64 tests, with 1 test skipped and 0 failures
fence fuzz: seed 148 backstop off: 1337 pages, 811 fenced, 654 redact, 0 leak
fence fuzz: seed 148 backstop on: 1337 pages, 811 fenced, 654 redact, 0 leak
```

## Correctness risks

1. **OCR fence variants still hide a match.** `isFence` (`Redactor.swift:691-705`) is CommonMark, applied to whatever OCR read. A fence line with a leading bullet (`• ``` `), a tab indent, two backticks, or a backtick after the run is not removed, so a rule that spans the fence does not match (probe above). The redactor test pins `"    ```"` (four spaces), ` `` ` and `` ```a`b `` as non-fences (`RedactorTests.swift:829-832`), but not a bullet or a tab. This is the main remaining way a fence hides a multi-line match. The fences `Layout.text` writes itself are always ` ``` ` at column 0, but a fence line that is in the image is written into the text output as OCR read it (`Layout.swift:395-401`), so the miss affects the text output and `cheapshot mask` alike on a screenshot of a code block.

2. **A rule written with a bare `\n` does not match a CRLF line break.** This holds with or without a fence between the lines: `\n` does not match the `\r` before it (`RedactorTests.swift:826-827`). It is not a fence-reading gap: a rule written with `\r?\n` matches across a CRLF fence with the line count kept (`RedactorTests.swift:1034-1036`). This is reachable through the product's own paths, not a corner case: the CR guard (`Pipeline.swift:118-125`, `:155`) covers only the `--json` `lines` array, while `Pipeline.readText` (`Pipeline.swift:276-285`, reached from `Runner.swift:632` and `Pipeline.swift:822`) and `Pipeline.readPDF` (`Pipeline.swift:651`; PDF page text can hold `"\r\n"`, `Pipeline.swift:118-120`) pass CRLF text to the redactor unchanged. So a custom rule written `creds-begin\n[0-9a-f]{20}` leaves the hex in the output of `cheapshot` reading a CRLF text file. The fix belongs in the rule (write `\r?\n`) or in a CR normalisation before redaction (follow-up 2).

3. **A rule that names the fence line, or any plain multi-line hit, still collapses lines.** Probed, `k\n```\nv` on `"k\n```\nv"` becomes one `[R]` with both newlines gone, and `k\nv` on `"```\nk\nv"` becomes `"```\n[R]"` (the plain pass matched before the fence reading could keep lines). That is the commit's documented known limit, and the `--json` array no longer falls back to per-line redaction: it withholds every line on such a page (#67, `CHANGELOG.md:242`, `Pipeline.swift:104-133`). The mask path falls back to `spanLines` (`Masker.swift:528-550`), whose LCS is a heuristic; the tests pin the fail-closed backstop (`Masker.swift:609-625`), so this is a quality limit, not a leak.

4. **Cost grows with the number of custom rules.** `FenceFreeView(text)` is built once per custom rule in each of the two readings (`Redactor.swift:174`, `:306`), and the regex runs over the whole document per rule. `testCustomRuleAcrossManyFencesIsFast` (`RedactorTests.swift:856`) measures one rule on 100,000 characters against 2 s; a rules file with many multi-line rules on a long page multiplies both the view construction and the regex passes. The text is rebuilt only when a rule hits, so hoisting the view is possible.

5. **The mask window over-paints by design.** `Masker.swift:392-405` paints the whole window (the line before, the fence run, the line after) whenever the joined window redacts differently from its lines alone. A hit inside one line redacts the same alone, so the window fires only on a cross-line reading: a match across the fence, or one whose context is on the other side, such as `(?<=after-marker\n)[0-9a-f]{20}`. In the second case the context line holds no secret but is painted, as is the fence line, which can carry an info string (```` ```bash ````). That is fail-closed, so it is cosmetic, but it can mask a clean line next to a fence.

6. **Overlapping custom rules across a fence lose a name.** `FenceTrack.apply` (`Redactor.swift:405-463`) merges overlapping pending hits into one span named for the rule that starts first, and takes back the swallowed tokens' counts. Probed, `WIDE` and `CORPPW` sharing an address across a fence produce one `[WIDE]` and one count; `CORPPW` is not counted. That matches the plain path's rule precedence, but a user reading the report sees only one label.

## Test gaps

1. **No test that the view does not join across a non-fence line.** The probe shows `"k\n```\na\n```\nv"` is not joined for `k\nv`, but no committed test pins it. A change to the removal (for instance removing a fence without its newline) could start gluing lines from two different blocks and no test would notice.

2. **No mask test for OCR fence variants.** `MaskFenceTests.swift:9` uses clean ` ``` ` lines. A bullet, a tab indent or a two-backtick line is not a fence for `Redactor.isCodeFenceLine` (`Redactor.swift:469-471`), so the window never runs; nothing pins that behaviour on the mask path.

3. **No mask test for a fence run at the top or bottom of the page.** `Masker.swift:397` only runs the window when `i > 0` and `end + 1 < texts.count`. At the page edge there is no line on one side, so nothing crosses, but the skip is untested.

4. **No test of several custom rules on one fence-heavy page.** The timing test uses one rule; the precedence and count behaviour of several rules with overlapping fence-crossing hits is only covered by the `WIDE`/`CORPPW` case in `RedactorTests.swift:957`, and not for cost.

5. **No test of a leading `^` anchor past a leading fence line** (the trailing `\z` case is tested at `:1054`).

6. **The mask window's own painting is not compared with the text output's boxes on a real OCR'd fence line.** The layout fuzz is strong (0 leaks over 1,337 pages), but it uses synthetic pages; a real screenshot with OCR reading ` ``` ` is not pinned.

## Follow-ups

1. Decide the OCR fence shapes: accept a bullet or quote before the run, a tab indent, and a backtick run followed by a stray backtick, or state in the redaction docs that only CommonMark fences are read past. Widening the detector risks treating prose lines as fences, so the change needs its own golden and mask tests.
2. Normalise CR before redaction on the text and PDF paths (`Pipeline.readText`, `Pipeline.readPDF`), or warn when a loaded custom rule has a bare `\n`. Either way, tell rule authors in the custom-rule docs to write `\r?\n` for a line break in a multi-line rule, since a bare `\n` does not match a CRLF break (`RedactorTests.swift:826-827`).
3. Hoist the `FenceFreeView` construction out of the per-rule loop, or cache it against the text, and add a cost test with several custom rules on a fence-heavy page.
4. Add the missing tests above: unrelated blocks not joined, OCR fence variants on the mask path, a fence run at each page edge, several rules on one page, a three-line rule across a fence on the mask path, and a leading `^` anchor.
5. If the window's over-paint is worth narrowing, paint only the lines `spanLines` marks and keep the fence run painted; otherwise leave it, since fail-closed is the safe direction.

## Verdict

sound with follow-ups.

The gap the card names is closed on the path it names: a custom rule now matches across the ` ``` ` line `Layout.text` writes, with the line count kept, the builtin cues preserved, one count per hit, and the mask painting the fence run and its neighbours. Builtins are unchanged, which the golden-across-fences test and the full redaction suite back. What remains is the honest edge of a heuristic: a fence OCR reads in a shape `isFence` does not know still hides the match, a rule written with a bare `\n` still misses a CRLF break, including on a CRLF text file or PDF read through the pipeline (write `\r?\n`, or normalise CR first), and a rule that names the fence line still collapses the page (mask falls back to `spanLines`, and the `--json` array now withholds every line). None of these lets a fence-crossing rule's secret through on the path the commit fixed.
