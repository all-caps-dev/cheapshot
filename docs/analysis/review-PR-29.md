# Review of PR #29: mask refuses a blank OCR read instead of writing the original (CHE-24, stacked on #27)

Advisory review of squash commit `23d35359`, merged. Nothing here ships code; no source or test
file was changed. Read with `git log -p -1 23d35359`, the commit tree, the current tree at
`ee45fc9c`, and the commits that landed after it (5b1767c5 CHE-34/CHE-64, c8904747 CHE-133,
58489736 CHE-209, e6812975 CHE-220, 3f20a598 CHE-65, ee45fc9c CHE-351/CHE-353). (origin/main
has since moved to cb45f325; current-tree line numbers here are at ee45fc9c.) The commit is
stacked on #27, so the gate is reviewed on top of what `mask` looked like before it: an ungated
run that painted nothing on a blank read, wrote the "masked" copy, and allowed it.

**TLDR:** The gate does what it says. A screenshot-like image whose checked read is not ok and
whose confidence-0 passes paint no box is caught before any copy or allow entry is written.
The catch is real for the blank case; the residual risks are a partial read that drops a
specific risky row (the thin gate exists only for the checked read, needs at least 5 probe
rows, and never sees a row no probe saw), the thin gate never re-measuring main's page on a
banded image, and a photo-side gap that was real at the commit and is now closed by later
commits, not by this one.

## Summary

The commit adds the checked OCR read (`OCR.recognizeLayoutChecked`, cold-start retry included)
to `mask` (Sources/CheapshotCore/Mask/Masker.swift:224 at `23d35359`), and a pure decision gate:

```
static func refusesBlank(screenshotLike: Bool, status: OCR.Status, boxes: [MaskBox]) -> Bool {
    screenshotLike && status != .ok && boxes.isEmpty
}
```

(Sources/CheapshotCore/Mask/Masker.swift:215-217 at `23d35359`). When it fires, `mask` throws
`blankRefusal` (Masker.swift:198 at the commit) before any copy is written or any allow entry
is made, so a blank read cannot hand back the original. The same change also switches the
redaction report the user sees from an unretried `OCR.recognizeLayout` to the checked read's
`lines` (Masker.swift:230 at the commit), so mask's counts match a plain `cheapshot --json` run.

Two deliberate choices shape the gate:

- **Keyed on `boxes`, not lines.** If the checked read cold-failed and a warmer pass saw only
  clean lines above the floor, there is nothing to paint and the copy would be the original,
  so it still refuses (Masker.swift:211-213 at the commit). A gate keyed on the warm passes'
  line count would let that through.
- **Keyed on `screenshotLike`, not `retried`.** Faint text under a high `--min-conf` is kept
  out of the checked lines but is still seen by the confidence-0 passes, which paint it as
  low-confidence, so `boxes` is non-empty and the gate lets it through (Masker.swift:210-211 at
  the commit; the CLI test `testFaintTextUnderAHighFloorIsMaskedNotRefused` pins exactly this,
  MaskTests.swift:540-556 at the commit / Tests/CheapshotCLITests/MaskTests.swift:671-699 today).

The refusal text is worded to avoid both failure modes: it does not claim there was no text
(the gate also fires when the warm passes saw clean text but produced no box) and it never
names the `cheapshot allow` command (Masker.swift:198 at the commit; the CLI test pins both,
MaskTests.swift:457-474 at the commit / Tests/CheapshotCLITests/MaskTests.swift:494-510 today).

The refusal is also the only failure ordering that keeps the copy out of the world: `mask`
throws before the CLI writes anything (Runner.swift:500-501 today, unchanged in ordering since
the commit), so no `$TMPDIR/cheapshot-masked` copy and no allow entry survive a refusal.

Both tests at the commit pin the end state: exit 1, nothing on stdout, the reason on stderr,
no copy in the default folder, no allow file, and in `--json` mode the same error object shape
as any other mask failure (commit: MaskTests.swift:457-474 and :475-497; current: MaskTests.swift:494-510 and :512-534). MaskGateTests pins the
pure gate, including the boxes-not-lines rule (Tests/CheapshotCoreTests/MaskGateTests.swift).

After the commit, later work extended the same fail-closed idea: CHE-34 retried cold empty
reads whatever the classifier said; CHE-64 widened the gate to `(screenshotLike || retried) &&
status != .ok && boxes.isEmpty` (current Masker.swift:667-669) and added the blank first-read
and blank re-read refusals; CHE-133 added the thin gate; CHE-209 added the under-half re-read
refusal; CHE-65 moved mask's decode and the `maskForFile` seam; CHE-351/353 clipped boxes and
made non-finite boxes never painted. The relevant behavior below is stated as of the current
tree, with the commit where each change landed.

## Correctness risks

1. **A partial read that drops a risky row is not refused by the gate (current tree, low to medium).**
   The gate keys on `status != .ok && boxes.isEmpty` and `refusesBlank` is told nothing about
   how much of the image this read covered (Masker.swift:667-669). A partial read that keeps
   some lines (status .ok) never enters the gate; a partial read that comes back empty only
   refuses when the warm passes produce no boxes (`boxes.isEmpty`). The thin gate (added after
   the commit, CHE-133; `if checked.thin { throw ... }` at Masker.swift:927) is the real backstop,
   and it refuses a kept read that covers under 85% of at least 5 usable probe boxes or no probe at
   all (Sources/CheapshotPortable/OCR/ReadCoverage.swift:29-46). But it only guards the checked read: it never sees a row that no
   probe box covered, and it does not re-measure main's page on a banded image (see risk 3). The
   consequence is not a blank copy, it is a partially copied one: a risky row that Vision fails to
   return in every pass (floor read, layout, plain with and without correction, banded passes) is
   neither painted nor refused, and the masked copy is written and allowed. The all-empty first
   read is caught by `confirmedPasses` (Masker.swift:854-874), which re-runs once and then throws
   `blankFirstReadRefusal`, but a first read that leaves only a clean line or two painted is not
   re-run just because it is almost useless. The re-read loop cannot rescue it either: it only
   catches lines an earlier read saw outside the painted area (`rereadProvesNothing`, Masker.swift:823-841,
   which at the first site is all-empty only). A secret that Vision misses everywhere is the
   known residual hole of any OCR-based mask; this PR closes the blank half of it. Worth
   recording as a follow-up, not a fix.

2. **The `retried` rule silently depended on the commit's narrow retry trigger.** At
   `23d35359`, `shouldRetry` retried only screenshot-like images (OCR.swift:84 and :113-114 at the commit:
   "Only screenshot-like images are retried"). A cold empty read on a photo (not screenshot-like)
   was neither retried nor gated, so the copy was the original and it was allowed. That was a
   real hole in the commit as merged. It is fixed by CHE-34/CHE-64 (5b1767c5): the retry now
   fires on a cold empty pass whatever the classifier says (current OCR.swift:300-309), and the
   gate refuses `retried` reads too (current Masker.swift:668). The photo-side blank read is
   closed; the warm photo read is still deliberately allowed (an empty read there is an answer),
   and no gate at all covers it: a warm photo read with zero boxes is masked, written and
   allowed, which is the intended photo path (testBlankSmallImageKeepsTheOldPath).

3. **The thin gate does not re-measure main's page on a banded image (current tree, low).**
   On a banded image, mask paints from `mainShown` (main's unbanded page, Masker.swift:909) and
   the report comes from main's page when `Pipeline.bandsShow` picks it (Masker.swift:935-939).
   The text path re-measures thin against the page it actually emits, so `thin` describes main's
   page when the guard picks it (`thin: checked.thin(emitting: mainEmitted)`, Pipeline.swift:395,
   CHE-227). Mask throws on `checked.thin` (Masker.swift:927), which is the banded read's verdict,
   and never measures main's page. A banded image whose main page is thin (a small number of
   rows read on the downscaled page) but whose banded read is fine passes the gate. The copy's
   paint still comes from the confidence-0 passes (phase 1's `.main` set and phase 2's banded
   set), so this is a report and honesty gap, not a secret leak: the risky rows the main page
   misses are still painted by the passes. But the two pages disagree about how complete the
   read was, and neither the code nor the tests say so.

4. **The refusal is only as strong as the ordering of `mask` vs. the CLI writes.** If a future
   change writes the copy or the allow entry before `mask` returns, the refusal becomes
   advisory. The current code keeps `maskForFile` before any write (Runner.swift:500-501), and
   the copy is removed if the allow entry fails (Runner.swift:536-545), so a refusal cannot
   leave an orphaned copy. Nothing pins this ordering with a dedicated test, but the blank
   and thin CLI tests (MaskTests.swift:494-510 and 535-567) would turn red on a reordering.

5. **The faint-text case is not covered by the gate alone.** The gate lets a not-ok read with
   boxes through by design (Masker.swift:660-666 today), and the CLI faint test (MaskTests.swift:671-699)
   confirms the copy is written and differs from the source. The design relies on the
   confidence-0 passes seeing faint text Vision missed at the floor. That is the intended
   behavior and the test pins it, but the gate's own comment claims the passes "still see it"
   (Masker.swift:662-664). If the confidence-0 passes ever stopped rescuing faint text, the gate
   would start refusing faint text again, and the CLI faint test (MaskTests.swift:671-699) would
   turn red; the gap is that only the gate comment states the dependency.

6. **The refusal path makes a copy no agent should see, but says nothing after a
   low-confidence box exists.** Not a risk to the gate itself: a read that returns some boxes
   (any box at all, even one low-confidence box) writes the copy. Faint text is the intended
   case, but the same applies to a read whose boxes are all for lines the floor would have
   dropped, so a one-box copy is an allowed copy. That is correct as designed; the risk is that
   it is easy to over-read this as a blank-read bypass (gate: Masker.swift:667-669).

## Test gaps

1. **No unit test pins the boxes-not-lines rule through `mask`.** MaskGateTests pins the pure
   decision (Tests/CheapshotCoreTests/MaskGateTests.swift:13-27 for the empty and retried
   cases; MaskGateTests testCleanLinesButZeroBoxesAfterAColdCheckedReadStillRefuses), but
   the integration wiring (checked read, gate, refusal, report from checked.lines) is pinned
   only by the CLI tests, which are end-to-end but do not drive a scripted OCR source for the
   gate. CHE-64 added the scripted-source seam for blank reads (MaskTests.swift:595-613,
   615-644), and MaskDifferentialTests.swift:586-599 scripts a not-ok read with boxes through
   `mask`, but only for a non-screenshot-like retried read; no scripted case covers the
   screenshot-like faint path. A scripted case for
   "screenshot-like, not ok, boxes painted" would pin the gate's role in mask without Vision.

2. **The thin gate is not pinned for the banded path it was added to.** MaskGateTests has the
   thin cases (Tests/CheapshotCoreTests/MaskGateTests.swift, thin section) with a one-band
   `page()`, and MaskTests has the thin CLI case (MaskTests.swift:535-567). No case pins that the
   thin refusal fires, or picks the wrong page, on a banded image, where the page used for the
   report differs from the page used for the gate (see Correctness risk 3).

3. **No CLI test pins the ordering of gate-then-nothing-else.** The blank tests pin exit 1 and
   the absence of a copy/allow entry for the blank and thin cases; a test that fails if the
   CLI writes the copy or allow line before `mask` returns, rather than pinning only the
   end state, would close Correctness risk 4.

4. **The commit's own test comment claims the size floor makes the blank fixture
   screenshot-like** (MaskTests.swift:420-427 at the commit), but no test pins the floor itself: the fixture is
   `makeBlankFixture(width: 480, height: 360)`, well above the heuristic's 200 floor, so an all-white
   image at or just under the floor is untested. The test's
   preconditions (screenshot-like check in testBlankScreenshotLikeImageFailsClosed) are
   asserted at runtime, so a wrong fixture would fail the test rather than prove nothing.
   Still, the faint-text test's precondition `XCTAssertTrue(OCR.isScreenshotLike(img))`
   (MaskTests.swift:676) is the one that makes the faint case meaningful, and no test pins a
   faint-text fixture below the floor.

5. **The faint-text, not-refused case is not pinned for a deliberately tiny floor and a
   realistic image.** testFaintTextUnderAHighFloorIsMaskedNotRefused uses a 900x300 fixture
   and `--min-conf 0.99` (MaskTests.swift:671-699). Neither the floor nor the fixture is
   varied; nothing pins that the same fixture below the floor, or with a less extreme floor,
   behaves as the gate comment says (Masker.swift:662-664).

## Follow-ups

1. **Re-measure `thin` against the page mask actually emits.** In the banded branch, use
   `checked.thin(emitting: mainShown)` (the pipeline's own pattern, Pipeline.swift:395) or pin
   in a test why `checked.thin` is sufficient; the asymmetry with the text path today is
   undocumented.

2. **Record the hidden-row gap.** A risky row that no pass and no probe sees is neither painted
   nor refused; the copy is written with the row showing. Consider a second gate that refuses on
   the probe's own coverage-of-rows, or document it in RedactionGapTests with an
   `XCTExpectFailure`, so the limit is named.

3. **Pin the gate's integration through `mask` with a scripted source.** A case that drives
   the gate for the faint-text path (screenshot-like, not ok, boxes painted) would close Test
   gap 1. CHE-64's scripted-source seam is the precedent.

4. **Pin the CLI ordering.** A test in the blank/thin family that fails if the CLI writes the
   copy or allow line before `mask` returns, rather than only after it; the blank tests pin the
   end state, not the order.

5. **Vary the faint-text fixture.** A floor/fixture pair that is deliberately below the floor
   (or just above it) would close Test gap 5 and tighten the fixture precondition.

6. **The blank refusal can overclaim a retry.** `blankRefusal` (Masker.swift:641) says "even after a
   retry". A screenshot-like checked read that is empty on its first pass is always retried
   (OCR.swift:317), so the checked-status call is honest. But the second `refusesBlank` call
   (Masker.swift:922) fires on main's empty page when the checked read was ok and never retried,
   so the message can promise a second pass that did not run. The gate's own comment
   (Masker.swift:651) has the same claim ("after the retry"). Either drop the wording or gate the
   message on `checked.retried`.

## Verdict

sound with follow-ups

The gate does what it says and does it in the right order: a blank screenshot-like read with no
painted boxes is refused before any copy or allow entry is written, the refusal text never hands
the model the allow command, and the faint-text case is deliberately allowed and tested. The
blank and cold-blank-non-screenshot paths are closed end to end at the current tree (tests
MaskTests.swift:494-510, 595-613, and 615-644; gate Masker.swift:667-669; thin gate Masker.swift:927).
The risks that remain are a partial read dropping a risky row that no pass or probe sees
(known, inherent), the banded-path thin-gate asymmetry (low, undocumented), a narrow comment
that is stale since CHE-64, and the test gaps above. None of these is a reason to revert the
PR; they are follow-ups.
