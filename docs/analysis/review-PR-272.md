# Review: PR #272 (a0fd800b): warm-hook retry, token rule docs and Tokens docs-table note

Advisory review of merged PR #272, squash commit a0fd800b on main. Read only; no file outside this doc was changed. Line numbers are from the commit's tree (`git show a0fd800b:<path>`). Later commits changed the two site docs (`site/src/content/docs/use.md`, `site/src/content/docs/introduction.mdx`) and three of the plugin files (`plugin/hooks/cheapshot-read.sh`, `plugin/hooks/cheapshot-warm.sh`, `plugin/tests/test-warm.sh`), so read each cited line at a0fd800b, not on today's main. The commit changes 8 files, +168/-29.

## Summary

The commit carries three cards.

1. CHE-364 (`plugin/hooks/cheapshot-warm.sh`, `plugin/hooks/cheapshot-read.sh`, `plugin/tests/test-warm.sh`, `Tests/CheapshotCoreTests/WarmUpTests.swift`): after a first `cheapshot warm` that exits 3 in under `retry_under` (20 s), the warm hook sleeps `retry_pause` (2 s) and tries once more, keeps `warm.pid` through the pause and the retry, and removes the stamp only while it still holds this run's epoch (`cheapshot-warm.sh:106-121`). The read hook's `warm_stale` comment now states the 85 s worst case (`cheapshot-read.sh:89-93`). The arithmetic holds: 20 + 1 + 2 + 60 + 2 = 85, under the 90 s `warm_stale` (`OCR.warmBudget` is 60 at `Sources/CheapshotCore/OCR/OCR.swift:80`, `VisionGate.cancelGrace` is 2 at `Sources/CheapshotCore/OCR/VisionGate.swift:31`), and `WarmUpTests.swift:82-91` asserts the sum. The retry is bounded by the first try's duration, so a slow failure is not retried (`cheapshot-warm.sh:115`), and the new stamp check stops a failed run from deleting a later run's stamp (`cheapshot-warm.sh:119-121`, tested by `test-warm.sh:301-311`).

2. CHE-721 (`site/src/content/docs/introduction.mdx`, `site/src/content/docs/use.md`): the site now teaches the 28 px patch rule, the high tier (2576 px, 4,784 tokens) and the standard tier (1,568 px, 1,568 tokens), the default and `CHEAPSHOT_IMAGE_TIER`. The figures check out against the code and the existing tests: 2880x1800 shrinks to 2420x1512 at the high tier (87 x 54 = 4,698, `Tests/CheapshotPortableTests/TokensTests.swift:69-70`), 3840x2160 hits the 4,784 cap (2576x1449, `TokensTests.swift:61-63`), and the older-rule 1,018 to 37 example and the table are explicitly labelled as such (`introduction.mdx:36-37`, `introduction.mdx:45-47`).

3. CHE-722 (`Sources/CheapshotPortable/Tokens.swift`, `Tests/CheapshotPortableTests/TokensTests.swift`): a doc comment records that Anthropic's table lists 1269x952 for 2000x1500 while the reference code gives 1270x952, and the new test pins 1270x952 (`Tokens.swift:62-65`, `TokensTests.swift:37-43`). The two sizes are both 1,564 tokens (46 x 34), which the existing `testDocsTableLargeImages` already pins as a count (`TokensTests.swift:30`).

The review rounds are visible in the shipped shape: the later-run stamp guard, the named `retry_under` and `retry_pause`, the sum test and the read hook comment all come from the Neon and bot rounds named in the merge message. The findings below are low severity; none of them requires a code change.

## Findings

1. `site/src/content/docs/use.md:141-143` says "Any other value prints one warning line on stderr and falls back to counting at high." That is not true for every run. The warning is emitted at `Sources/CheapshotCLI/Runner.swift:37-39`, after `cheapshot warm` has already returned at `Runner.swift:9`, after `--help`, `--version`, `--ledger`, `--allow`, `--note-passthrough` and `--list-rules` have returned at `Runner.swift:17-28`, and after a rules load error returns at `Runner.swift:31-32`. State: `CHEAPSHOT_IMAGE_TIER=bogus cheapshot --ledger` prints no warning; `CHEAPSHOT_IMAGE_TIER=bogus cheapshot --rules missing.json shot.png` exits 2 with only the rules error; `CHEAPSHOT_IMAGE_TIER=bogus cheapshot warm` prints nothing. Effect: a reader who tests the sentence with `--ledger` sees no warning and may think the variable is ignored. Fix: qualify the sentence, for example "a run that reads input prints one warning line", or list the commands that skip it.

2. `plugin/hooks/cheapshot-warm.sh:12-13` still says "at most one warm-up every 90 s". After CHE-364, a first try that exits 3 under `retry_under` runs a second `cheapshot warm` 2 s later (`cheapshot-warm.sh:115-118`), and `test-warm.sh:264-270` asserts exactly that (two `warm` calls). State: a cold Vision start that fails fast with exit 3. Effect: the throttle sentence is false unless read together with the retry paragraph at `cheapshot-warm.sh:29-44`; a reader who takes line 12 as the invariant can think the retry breaks the throttle. Fix: say "at most one warm-up run every 90 s, with one retry inside a run".

3. `plugin/hooks/cheapshot-warm.sh:121-122`: the epoch guard on stamp removal was added only to the exit-3 path. The older-binary fallback at line 122 still runs `rm -f "$1/warm.stamp"` unconditionally. State: an older binary's fallback read fails while the stamp has been replaced by a later run (the clock jumps forward past `every=90` during the 25 s fallback, so a later prompt starts its own warm-up). Effect: the earlier run deletes the later run's stamp and the next prompt warms again; the same reasoning the commit uses at lines 119-121 is not applied here. Fix: give the fallback branch the same epoch check.

4. `site/src/content/docs/use.md:137-138` says "Every token figure here counts at the high tier by default". The `--json` payload also carries `text_tokens`, and `Tokens.text` (`Sources/CheapshotPortable/Tokens.swift:93`) does not depend on the tier. State: `CHEAPSHOT_IMAGE_TIER=standard cheapshot --json --text notes.txt` reports the same `text_tokens` as at high. Effect: the sentence is literally false for text figures. Fix: "Every image token figure here...".

5. `plugin/hooks/cheapshot-read.sh:91-92` says "one try is its 60 s budget plus 2 s grace (OCR.warmBudget)". `OCR.warmBudget` is only the 60 s; the 2 s grace is `VisionGate.cancelGrace` (`Sources/CheapshotCore/OCR/VisionGate.swift:31`). State: a reader who looks up `OCR.warmBudget` for the 62 s finds 60. Effect: the parenthetical is attached to the wrong term. Fix: "60 s budget (OCR.warmBudget) plus 2 s grace (VisionGate.cancelGrace)".

6. `plugin/hooks/cheapshot-warm.sh:39-40` says "A second exit 3 removes the stamp ... a pass keeps it". A second try that exits with any non-zero status other than 3 also removes the stamp and skips the fallback (`cheapshot-warm.sh:121`). State: the retry exits with a non-zero status other than 3 (a signal exit, 128 and up, for example), because `Warm.run` otherwise returns only 0, 2 with arguments, or 3 on failure (`Tests/CheapshotCLITests/WarmTests.swift:2`). Effect: the header's "Any other failure ... falls back" at lines 41-43 is not true on the retry path. Fix: say the retry's non-zero exit removes the stamp and does not fall back.

## Test coverage

Tests added or changed by the commit:

- `Tests/CheapshotCoreTests/WarmUpTests.swift:82-91`: `testTheWarmUpRetryEndsBeforeItsPidFileCountsAsStale`, reads `warm_stale`, `retry_under` and `retry_pause` from the hook scripts and asserts `under + 1 + pause + 60 + 2 < 90`. It pins the sum, not the individual numbers.
- `Tests/CheapshotPortableTests/TokensTests.swift:37-43`: `testDocsTableMismatchFollowsReferenceCode`, pins 1270x952 for 2000x1500 at the standard tier.
- `plugin/tests/test-warm.sh:261-270` (case 19, changed): two `warm` calls, both exit 3, stamp removed, no fallback read.
- `plugin/tests/test-warm.sh:272-286` (case 19b): exit 3 then 0, retried after a pause of at least 2 s, stamp kept.
- `plugin/tests/test-warm.sh:288-299` (case 19c): a try that takes 25 s on the fake clock is not retried, stamp removed.
- `plugin/tests/test-warm.sh:301-311` (case 19d): both tries exit 3, a later run's stamp is kept.
- `plugin/tests/test-warm.sh:206-235`: the `retry` stub and the fake `date` that lets 19c model a 25 s try without a real wait.

Changed branches with no test:

- `cheapshot-warm.sh:115`, the `[ "$d" -ge 0 ]` false branch: no case sets a negative `FAKE_SKEW`, so a clock that steps back is not exercised. A regression that retries on a negative `d` would pass every test.
- `cheapshot-warm.sh:115`, the boundary `d == 20`: 19c uses 25, so a `-le` instead of `-lt` would pass; counted the way the hook header and `WarmUpTests` count it (`retry_under + 1`, one second more under `-le`), the run would then be 22 + 2 + 62 = 86 s (strictly, under 85 s of real time), still under 90, so no test catches it.
- `cheapshot-warm.sh:121`, a second try that exits with a non-zero status other than 3: no test. `Warm.run` only returns 0, 2 with arguments, or 3 on failure (`Tests/CheapshotCLITests/WarmTests.swift:2`), so the state needs a crash or a signal exit; the branch removes the stamp and skips the fallback.
- `cheapshot-warm.sh:122`, the fallback branch's stamp removal with a later run's stamp: case 18 (`test-warm.sh:254-259`) covers the removal, but the branch has no epoch guard, so the later-run state cannot be tested there.
- The read hook comment (`cheapshot-read.sh:89-93`) is a comment; nothing tests it. `WarmUpTests.swift:82-91` pins the inequality, so a later change to `retry_under` or `retry_pause` that keeps the sum under 90 passes while the comment's "85 s" goes stale. With the shipped values, `retry_under` can move from 20 down to 1 and `retry_pause` from 2 up to 6 without a test failing, while the comments say 20, 2 and 85.
- `TokensTests.swift:37-43` pins 1270x952; the docs table's 1269x952 is never computed, so a later table change makes the comment at `Tokens.swift:62-65` stale with no failing test.

What is covered nearby: the existing `testHighTierSquareRetinaAndTall` (`TokensTests.swift:66-77`) already asserts the 2880x1800 high-tier 4,698 figure the intro uses, and `testHighTierDocsTable` (`TokensTests.swift:56-64`) pins the 4,784 cap, so the site's headline numbers rest on tests, not only on arithmetic. The intro's 235,000 and one-million figures are multiplications of 4,698 and are not separately tested. No redaction or masking code changed in this commit, so the existing GoldenTests, CookieChainTests, RedactorTests and Mask tests are untouched.

## Verdict

Advisory verdict: the change is sound and meets its three goals. The retry bound holds with 5 s of margin, the stamp guard and the test cases cover the states the merge message names, and the site figures match the code and the existing tests. The six findings are low severity: five are documentation precision issues and one is a rare stamp-removal inconsistency in the older-binary fallback. No change is required for the merged code to stand; the fallback guard in finding 3 is a follow-up. The largest test gaps are the untested negative-`d` branch, the untested boundary at 20 s, and the fact that `retry_under` and `retry_pause` are pinned only through their sum, so the read hook's "85 s" comment can go stale without a failing test.
