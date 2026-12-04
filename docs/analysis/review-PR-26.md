# Review of PR #26: the hook decides PDF from the result and the .pdf name (CS-03)

Advisory review of squash commit `96196b2` (PR #26, merged 2026-11-27). Nothing here ships code;
no source or test file was changed. The commit was read with `git log -p -1 96196b2`.

**Scope.** The CS-03 change to `plugin/hooks/cheapshot-read.sh` and the tests it adds to
`plugin/tests/test-hook.sh`. The focus is the result shapes the hook can misread as PDF or not-PDF
(a `.PDF` name, a name with no extension, a PDF named `.png`), POSIX sh portability, and which
tests pin each case.

**Citations.** The hook and its tests have moved a long way since `96196b2` (CHE-253, CHE-248,
CHE-201, CHE-240 and others), so line numbers below are the current tree at `e6b98f94` unless a
line is marked as the commit's (the hook, its tests, `Pipeline.swift` and `Runner.swift` are
unchanged between `9675151a`, where this review was written, and `e6b98f94`). At `96196b2` the added hook block sat at
`plugin/hooks/cheapshot-read.sh:312-411` and the added tests at `plugin/tests/test-hook.sh:624-717`
(per the diff hunks `@@ -309,9 +312,37 @@` and `@@ -624,5 +624,94 @@`). The same block is at
`plugin/hooks/cheapshot-read.sh:777-903` and `plugin/tests/test-hook.sh:815-902` in the current
tree, and the later commits changed the mask-hint and model-line plumbing around it, not the
result-shape gate itself.

**What was run.** The builder ran `sh plugin/tests/test-hook.sh` and `dash plugin/tests/test-hook.sh`,
both ending `0 failure(s)`. The suite runs the hook through `${HOOK_SH:-sh}` (`test-hook.sh:28-30`), so on this
Mac the hook ran under `sh` in both runs. No CI job sets `HOOK_SH`; the `plugin-and-mcp` job runs the suite with plain `sh` on ubuntu-latest, where `sh` is dash, so CI covers the hook under dash only by that default. No
build and no `swift test` were run for this review.

**TLDR:** The gate is monotone. It never lets a read through that main denied: a pass now needs
either a `.pdf` name (which main already passed when empty) or the same photo-shaped `ocr_status`
main already honoured. Every other path denies more than main, so rule 4 holds. The open items are
a fail-closed regression on a pre-2026-09-12 binary, one header comment that claims more than the
jq checks (`thin`), a `.png` symlink to a PDF that can never get the PDF pass, misleading advice for a
PDF named `.png` or with no extension, and test gaps (`.PDF` has no test at all). Verdict: sound
with follow-ups.

## Summary

PR #26 makes the PDF handling depend on two things at once: the binary's result shape and the
file's own `.pdf` name. The hook classifies each result as `pdf` (a whole-number `.source.pages` of
1 or more and neither `ocr_status` nor `retried`), `img` (no `.source.pages` key), or `bad`
(anything else), at `plugin/hooks/cheapshot-read.sh:794-801`. It then sets `is_pdf=pdf` only when
`kind` is exactly `pdf` and `ext` is `pdf` (`cheapshot-read.sh:802-803`). A mixed, malformed or
mismatched result is forced to `ocr=unknown` (`cheapshot-read.sh:805-808`), so an empty one is
denied in every mode (`cheapshot-read.sh:861-863`) and one with text is flagged
(`cheapshot-read.sh:870-875`). Only `is_pdf=pdf` keeps the no-text pass-through
(`cheapshot-read.sh:826-830`). The mask hint is cleared for a `.pdf` name or a `tgt_pdf` link
(`cheapshot-read.sh:851-853`), and the mask upgrade advice is skipped for those and for
`is_pdf=pdf` (`cheapshot-read.sh:901`). The commit's
message and the block comment (`cheapshot-read.sh:777-793`) state the same rule.

The gate is correct in the direction that matters. A pass at `cheapshot-read.sh:826` happens only
when `is_pdf=pdf`, which needs a `.pdf` name, which main passed when empty anyway, or when
`ocr=blank`, which is computed by the same NOV-160 code main ran for an image
(`cheapshot-read.sh:810-819`). I found no path where CS-03 passes a read that main denied, so the
change can only widen what is kept out of the model. The tests pin the shapes it was built for:
a `.pdf` with an image result (`test-hook.sh:827-837`), a real PDF result that reads empty
(`test-hook.sh:841-845`), a `.PNG` with a PDF-shaped result (`test-hook.sh:852-868`), and the
malformed page counts and mixed arrays (`test-hook.sh:871-888`).

The weaknesses are all on the edges, not in the gate: a binary old enough to omit `.source.pages`
loses the PDF pass, an image-named symlink to a PDF cannot use the result it just got, the comment
overstates what the jq checks, and two result shapes the task names (`.PDF` and no extension) are
handled or skipped without a test.

## Correctness risks

1. **A `.pdf` read by a binary that predates `.source.pages` loses the no-text pass-through (low,
   fail-closed).** A result with no `.source.pages` key is `img` (`cheapshot-read.sh:797`), so a
   `.pdf` falls into the NOV-160 path (`cheapshot-read.sh:810-819`), finds no `ocr_status`,
   `retried` or `thin`, and is marked `legacy` (`cheapshot-read.sh:812`). An empty read then fails
   the pass at `cheapshot-read.sh:826` and is denied with the legacy "update" line at
   `cheapshot-read.sh:840-842, 861-863`, where main passed any
   `.pdf` (the removed line `if [ "$ext" = pdf ] || [ "$ocr" = blank ]` in the commit diff). The
   field was added at `c869fe27` (2026-09-12) and is present in every tag from `v0.5.0-alpha`
   onward (`git show v0.5.0:Sources/CheapshotCLI/Runner.swift:265`; the current writer is
   `Sources/CheapshotCLI/Runner.swift:645`), so only a dev build older than that is affected. The
   deny is stricter than main, which rule 4 allows, but it is a user-visible regression for that
   window. A version gate on the JSON `version` field, or treating a `.pdf` result with no OCR
   status fields at all as a PDF, would remove it.

2. **An image-named symlink to a PDF can never get the PDF pass, though the binary's result proves
   it read the PDF path (low).** The hook already knows the target is a `.pdf` (`tgt_pdf`,
   `cheapshot-read.sh:130-134`), and `Pipeline.kind(ofPath:)` types a symlink by its target
   (`Sources/CheapshotCore/Pipeline/Pipeline.swift:642-654`), so `x.png -> big.pdf` returns a
   PDF-shaped result. But the gate requires `$ext = pdf` (`cheapshot-read.sh:803`), so `kind=pdf`
   with `ext=png` is forced to `ocr=unknown` (`cheapshot-read.sh:805-808`) and an empty read is
   denied (`cheapshot-read.sh:826, 861-863`). This is not a regression: main also denied it (an
   image name never got the PDF pass). The block comment says the ambiguity is deliberate because
   "the target's bytes may be an image" (`cheapshot-read.sh:789-790`), but when `kind=pdf` the
   binary has already opened it as a PDF and reported pages, so `tgt_pdf` could join the gate
   safely. Follow-up, not a defect.

3. **The header comment says "no OCR status fields" but the jq only excludes `ocr_status` and
   `retried` (low, drift since CS-03).** The phrase is in the header at `cheapshot-read.sh:20` and
   in the commit message; the block comment at `cheapshot-read.sh:779-780` names only `ocr_status`
   and `retried`, so it matches the jq. The test is `((has("ocr_status") or has("retried")) | not)`
   at `cheapshot-read.sh:799`. When CS-03 merged those were the only two status fields; CHE-248
   (`4860f586`) later added `thin` to the NOV-160 check (`cheapshot-read.sh:812`) but not to the
   PDF test. `thin` is written on every image result (`Sources/CheapshotCLI/Runner.swift:701-713`),
   and a result with `.source.pages` plus `thin` and neither of the other two is classified `pdf`.
   Verified with the exact jq program: `{"source":{"pages":3},"thin":true}` returns `pdf`. The
   real binary never writes `thin` on a PDF result (`Runner.swift:717-723`), so this is inert
   today; a wrapper that adds it to a PDF result would still get the leniency. Either add `thin`
   to the excluded set at `cheapshot-read.sh:799` or reword `cheapshot-read.sh:20`.

4. **A PDF named `.png` is denied with reinstall advice, and CS-03 never sees it (low,
   pre-existing).** The hook runs for a `.png` name (`cheapshot-read.sh:120-122`), but the binary
   types by extension (`Pipeline.swift:648-651`) and does not fall back to text for a name that
   says image (`Pipeline.swift:630`), so a PDF named `.png` fails as an unreadable image
   (`Sources/CheapshotCLI/Runner.swift:626-632`; measured on a build of `e6b98f94`: a real PDF
   copied to `x.png` prints `cheapshot: cannot read x.png`, exit 1). `failed()` then gives the image reinstall line
   (`cheapshot-read.sh:443-448`), which blames the install for what is a wrong extension. There is
   no PDF-shaped result for the gate to read, so CS-03 cannot rescue this case. A `%PDF-` content
   sniff, in the binary or the hook, would fix the advice and the read together.

5. **A PDF with no extension is never read at all (low, pre-existing).** The extension is empty,
   so `cheapshot-read.sh:120-122` exits 0 before any binary run; the raw PDF goes to the model.
   `Pipeline.kind(ofPath:)` also returns nil for an empty extension (`Pipeline.swift:649`), so the
   binary cannot read it as a PDF either: it offers the file to the image decoder
   (`Pipeline.swift:627-630`). CS-03's decision is never reached for such a name. Same
   follow-up as risk 4.

6. **The ambiguous-empty deny says "Look at the image first" for a `.pdf` (nit).** The message at
   `cheapshot-read.sh:861-862` is shared by every empty deny. Main passed a `.pdf` when empty, so
   this sentence is new for PDFs, and a PDF is not an image. "Look at the file first" or "look at
   the PDF" would read correctly for both.

7. **A `.PNG` holding a PDF-shaped result still offers `cheapshot mask` (nit).** The mask hint is
   cleared only for a `.pdf` name or a `tgt_pdf` link (`cheapshot-read.sh:851-853`), so an empty
   plain `.PNG` with `kind=pdf` keeps it in the user's deny line (`cheapshot-read.sh:862`). With
   text, the model's line takes the image branch and tells the agent to run `cheapshot mask`
   (`cheapshot-read.sh:887, 898`), and the test pins exactly that
   (`test-hook.sh:860-862`, "image mask line"). `mask` passes its own name check for a `.png`
   (`Runner.swift:494`) and then tries to decode the bytes as an image (`Runner.swift:499`). This
   is reachable only with an odd or wrapped binary (the real binary types a `.png` as an image and
   never returns `.source.pages` for it), so it is usually harmless. Clearing the hint and taking
   the ask-the-user model line when `kind=pdf` would match how a `tgt_pdf` link is handled
   (`cheapshot-read.sh:847-848, 885-887`).

8. **POSIX sh portability: no defect found.** The CS-03 additions use only `[ ]`, `{ }`, `&&`,
   `||` and `case` (`cheapshot-read.sh:802-805`), all POSIX. The hook runs `set -u` only
   (`cheapshot-read.sh:48`) and every variable the block reads (`kind`, `is_pdf`, `maskhint`) is
   assigned before use. There are no arrays, `[[`, `local` or `pipefail`. The jq `and` operator
   short-circuits on the left (verified: `false and error("boom")` prints `false`), so a
   non-number `.source.pages` never reaches `floor`; the string `"3"` yields `bad` with no jq
   error, as the test expects (`test-hook.sh:872`). One note for later: `is_pdf=pdf` as the last
   command of an `&&` list (`cheapshot-read.sh:803`) is POSIX but would abort the hook if `set -e`
   were ever added.

## Test gaps

1. **`.PDF` has no test.** The extension loop covers jpg, JPEG, webp, gif, PNG, heic, HEIF, tif,
   tiff and bmp but not `pdf` or `PDF` (`test-hook.sh:105-110`), and no `.PDF` string appears
   anywhere in `plugin/tests/test-hook.sh` (grep). The hook lowercases the extension
   (`cheapshot-read.sh:120`) and so does the binary (`Pipeline.swift:648`), so `.PDF` works, but
   nothing pins it. The fake binary routes on the literal `*".pdf "*` (`plugin/tests/fake-bin/cheapshot:130`),
   which is case-sensitive, so a `.PDF` PDF-result test has to use `FAKE_RAW` with the `pdfshape`
   helper (`test-hook.sh:818-823`).

2. **A `.pdf` result with no `.source.pages` has no test.** The existing PDF tests always carry
   the field (`test-hook.sh:593-594, 841-845`), and no test feeds `FAKE_EMPTY_TEXT` (no `source`,
   no `ocr_status`) to a `.pdf` (grep finds no such line). That is the pre-2026-09-12 binary path
   that now denies (risk 1).

3. **A non-object or missing `.source` has no test.** 15d varies the page value but always keeps
   `.source` an object with a `pages` key (`test-hook.sh:871-888`). Verified with the exact jq
   program: `{"source":null}` and `{"source":"x"}` both return `img`, which for a `.pdf` means the
   NOV-160 path.

4. **`thin` alongside `.source.pages` has no test.** The "both shapes" case uses `ocr_status` and
   `retried`, not `thin` (`test-hook.sh:879`), and the CHE-248 thin tests are image cases. Verified:
   `{"source":{"pages":3},"thin":true}` returns `pdf` (risk 3).

5. **`pages` 1.0 has no test.** 15d covers 0, null, `"3"`, false, -1 and 1.5
   (`test-hook.sh:872`), but not a whole-valued float; `1.0 == floor(1.0)` passes the gate and no
   test pins it.

6. **The `.pdf` ambiguous-empty deny is not checked for "brew upgrade".** 15c asserts no upgrade
   advice for a `.PNG` (`test-hook.sh:854-855`); the `.pdf` ambiguous-empty case asserts only that
   mask is absent (`test-hook.sh:894-896`). The `[ "$ext" != pdf ]` guard that keeps the mask
   upgrade line off a `.pdf` (`cheapshot-read.sh:854`) has no test, so a `.pdf` deny could gain
   upgrade advice without a test noticing. (The legacy deny in risk 1 carries the update line on
   purpose, `cheapshot-read.sh:842`.)

7. **The CHE-253 symlink case has no short PDF-shaped test.** The CHE-253 tests use `FAKE_EXIT`,
   `FAKE_PAGES`, a spent budget and a missing binary (`test-hook.sh:352-388`). The one PDF-shaped
   reply behind a `.png` link has 42 pages (`test-hook.sh:382`) and is stopped by the page limit
   before CS-03's gate. None feeds a short `pdfshape` result to a `.png` link to a `.pdf`, which is
   exactly the `tgt_pdf` plus `kind=pdf` combination in risk 2.

8. **A `.pdf` with an image-shaped `"ok"` status and empty text has no test.** 15a covers
   `unknown` (`test-hook.sh:827`) and the photo shape (`test-hook.sh:837`); an `ocr_status "ok"`
   with empty text fails the pass at `cheapshot-read.sh:826` and is denied at
   `cheapshot-read.sh:861-863`, and is not covered.

9. **The test list has a duplicate number and a stale header.** The CS-03 block is headed "# 15."
   (`test-hook.sh:815`) and the CHANGELOG 0.6.1 block below it is also "# 15."
   (`test-hook.sh:904`). The CS-03 header also says "a .png holding a PDF result is handled as a
   PDF" (`test-hook.sh:817`), which the code (`cheapshot-read.sh:803, 805-808`) and the 15c tests
   below it (`test-hook.sh:846-850`) contradict.

## Follow-ups

1. Let `tgt_pdf` join the PDF gate when `kind=pdf` (`cheapshot-read.sh:803, 130-134`;
   `Pipeline.swift:642-654`), or state in the comment why the result is still treated as
   ambiguous.
2. Add `thin` to the excluded status fields at `cheapshot-read.sh:799`, or reword the "no OCR
   status fields" claim at `cheapshot-read.sh:20`.
3. Add the tests from gaps 1, 2, 3, 4, 5, 6, 7 and 8. Gap 1 needs `FAKE_RAW`; gap 2 needs a
   result with no `source` key; gap 7 needs `pdfshape` behind a `.png` symlink.
4. Content-sniff `%PDF-` in the hook or the binary, so a PDF named `.png` or with no extension is
   read and described correctly (risks 4 and 5).
5. Say "the file" or "the PDF" instead of "the image" in the shared empty deny
   (`cheapshot-read.sh:861-862`).
6. Clear the mask hint and use the ask-the-user model line when `kind=pdf`, as for a `tgt_pdf`
   link (risk 7).
7. Fix the duplicate "# 15." numbering (`test-hook.sh:815, 904`) and the stale header line
   (`test-hook.sh:817`).
8. If `set -e` is ever added, rewrite `cheapshot-read.sh:802-803` as an `if` block.
9. Optional: version-gate the PDF pass for a pre-2026-09-12 binary (risk 1).

## Verdict

**sound with follow-ups.**

The gate does what the commit says, and it only ever keeps more out of the model than main did. A
pass after the change needs either a `.pdf` name, which main already passed when empty, or the
same photo-shaped `ocr_status` main already honoured; every other shape is denied or flagged. The
code is POSIX-clean and the builder's suite runs passed under `sh` and `dash`. The open items are
a fail-closed regression on a pre-2026-09-12 binary, one header comment that claims more than the
jq checks, a symlink
case that misses a pass it could safely take, misleading advice for a PDF named `.png` or with no
extension, and the test gaps above, `.PDF` among them. None of them hides less than main, so none
blocks the merge; follow-ups 1 to 8 would close them.
