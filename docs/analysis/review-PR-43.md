# Advisory review: PR #43, hook names `cheapshot mask` only on a 0.6.1+ binary

Reviewed commit: `24838e2` (plugin 0.1.3). Current tree at review time: `e6b98f94`. Line numbers
below are from the current tree unless the commit is named. This is an advisory read only: no
source or test file was changed. Nothing here replaces `pre-push-review`.

The builder ran `sh plugin/tests/test-hook.sh` on the tree it started from, with 0 failures. That
suite is shell only (fake binary, no Vision). Risk 2 was measured in the morning review against
the hook at `e6b98f94` with the repo's fake binary.

## Summary

The commit closes the plugin-side half of the 0.6.1 Security gap. A v0.6.0 `cheapshot mask` that
reads a screenshot blank paints nothing, writes the original unmasked image as its "masked" copy,
and allows it for Read (`CHANGELOG.md`, 0.6.1 Security). Plugin 0.1.2 ships before the 0.6.1
binary, so plugin users could hit that path.

The change does four things:

1. Adds `mask_ok_jq` (`plugin/hooks/cheapshot-read.sh:528-535`), a jq filter that prints `1` only
   for a plain `X.Y.Z` at or above 0.6.1. Missing, non-string, unparseable and pre-release values
   below 0.6.1 print `0`. Build metadata is ignored.
2. Derives `mask_ok` from the `version` field of the hook's own `--json` read
   (`plugin/hooks/cheapshot-read.sh:752-753`) and, when it is not `1`, removes the mask hint from
   the user message (`:851-853`), adds an upgrade line (`:854-860`, `:901`), and gives the model
   the ask-the-user line instead of the mask line (`:889-893`).
3. Refuses a mask allow entry when `cheapshot --version` on the hook's PATH is below 0.6.1 or
   unknown: the entry is used up, the Read falls through to normal handling, and the user is told
   why (`plugin/hooks/cheapshot-read.sh:544-546`, `:573-579`, note at `:577`).
4. Updates the plugin skill's rule 2 to run mask only when the hook named it
   (`plugin/skills/cheapshot/SKILL.md`), and updates the fake binary and tests
   (`plugin/tests/fake-bin/cheapshot:25`, `:96-98`; `plugin/tests/test-hook.sh:187-222`,
   `:911-971`).

Behaviour is fail closed: anything that is not a plain `X.Y.Z` of at least 0.6.1 is treated as
old. That widens what is hidden, never narrows it: an unsafe masked copy is refused and the model
gets redacted text, or the ask-the-user line, instead.

The version parse handles the odd strings named in the task correctly:

- Pre-release below the cut: `0.6.1-dev` is old (`plugin/hooks/cheapshot-read.sh:533-534`), tested
  at `plugin/tests/test-hook.sh:960`. `0.7.0-dev` is new (`:961`).
- Missing, null, numeric, empty or garbage: coerced to `""`, no regex match, prints `0`
  (`plugin/hooks/cheapshot-read.sh:529-531`), tested at `plugin/tests/test-hook.sh:963-967`.
- `0.10.x` and `0.6.10`: compared as number arrays, so they sort above 0.6.1
  (`plugin/hooks/cheapshot-read.sh:532-534`), tested at `plugin/tests/test-hook.sh:954-955`.
- Build metadata such as `0.6.1+157ccf4.20261029` is ignored (`plugin/hooks/cheapshot-read.sh:530`),
  tested at `plugin/tests/test-hook.sh:958-959`. `Sources/CheapshotCore/Version.swift:5-9` shows
  that is the shape a `make build` produces.
- `\A` and `\z` are the right anchors (`plugin/hooks/cheapshot-read.sh:530`, rationale at `:747`);
  jq's `$` would accept a trailing newline, tested at `plugin/tests/test-hook.sh:971`.

Both sides of the 0.6.1 cut are covered for the hint and for the mask entry: old releases
(`plugin/tests/test-hook.sh:950-951`), new releases (`:953-956`), pre-release both sides
(`:960-961`), unknown both ways (`:963-971`), a refused mask entry on 0.6.0, 0.6.1-dev and garbage
(`:187-203`), the blank-copy case the fix exists for (`:204-214`), and the same entry still allowed
on 0.6.1 (`:215-222`). No source change narrows redaction.

POSIX sh portability: the added code introduces no bashism. `${mask_note:-}` keeps `set -u`
(`plugin/hooks/cheapshot-read.sh:48`) safe at the call sites (`:160`, `:169`). `head -n 1`,
`printf`, `[ ]` and `case` are POSIX. The hook runs under `sh` and `dash` in the tests
(`plugin/tests/test-hook.sh:28-30`), and `bounded` already handles dash by skipping `set -m`
(`plugin/hooks/cheapshot-read.sh:229`, `:232`). The `for v in ...` loop and the
`FAKE_VERSION="$v" run_hook` form (`plugin/tests/test-hook.sh:190-196`) follow the pattern the
existing tests already use (`:802`, `:807`).

## Correctness risks

1. The version check reads the hook's PATH binary, not the binary that wrote the entry.
   `plugin/hooks/cheapshot-read.sh:544-546`, known limit stated at `:540-543`. Concrete failure:
   the user runs `cheapshot mask` on a 0.6.0 binary at T, upgrades with brew at T+1, and the model
   Reads the copy at T+2 inside the 5-minute entry life. The hook now sees 0.6.1 and honours an
   entry whose copy may be the unmasked original. The same happens with a dev build invoked by
   absolute path while the PATH binary is new. This is the only unsafe direction I found, and it
   is narrow. Severity: low, documented.

2. The refused-mask deny path says to upgrade twice. `mask_upgrade`
   (`plugin/hooks/cheapshot-read.sh:756`) and `mask_note` (`:577`) are both appended to the same
   user message at `:862` and `:901-905`, so the user gets two `brew upgrade` sentences (measured:
   a mask entry with `FAKE_VERSION=0.6.0` prints `brew upgrade` twice in the systemMessage, on both
   the text path and the blank-copy path). The test at `plugin/tests/test-hook.sh:201`
   only checks that the note and the command appear, not how many times. Severity: cosmetic.

3. A refused old mask entry is dropped silently when the Read passes through. `mask_note` is
   appended in `deny()` (`plugin/hooks/cheapshot-read.sh:159-163`) and `ask()` (`:169`) but not in
   `hint()` (`:152-155`). The pass-through sites are `:826-829` and the `hint` calls at `:420` and
   `:462`. Failure: a refused mask entry followed by a photo-shaped blank read tells the user
   "reading it as pixels" without saying the mask was refused. Severity: low.

4. `oldmask` is set but never read (`plugin/hooks/cheapshot-read.sh:547`, `:576`). Dead variable.
   Severity: cleanup only.

5. The version check runs before the copy and hash check (`plugin/hooks/cheapshot-read.sh:573`
   before `:580-594`). On an old binary, a missing or tampered mask copy is blamed on the version,
   and a missing copy then reaches `failed()`'s hint at `:420`, which drops the note. The entry is
   used up correctly either way. Severity: low, message accuracy.

6. The version check spends the hook's read budget. `mask_binary_ok` runs
   `bounded cheapshot --version` (`plugin/hooks/cheapshot-read.sh:545`), and `bounded` is bounded
   by the same `deadline` as the OCR read (`:67-68`, `:225-247`). A hung `--version` can leave the
   read to return 124, which fails closed but ends in a timeout/ask instead of the redacted text.
   `--version` is normally instant. Severity: low.

7. Mask-entry detection depends on the entry having no fourth field. The check at
   `plugin/hooks/cheapshot-read.sh:573` treats a 3-field line as a mask entry, which matches
   `Sources/CheapshotCLI/Runner.swift:537` and `Sources/CheapshotCLI/Runner.swift:447-449` today. If `cheapshot mask` ever writes a copy
   path too, the version check would silently stop applying to mask entries. Severity: low today,
   a coupling to watch.

8. The parse accepts four-component or prefixed versions as old (`plugin/hooks/cheapshot-read.sh:530`).
   `0.6.1.0`, `v0.6.1` and `0.6.1 (beta)` all count as old. That is fail closed and only costs
   the hint. `0.6.1-rc1` is old even though it contains the #29 gate (`:533-534`, rationale at
   `:748-750`). Intentional. Severity: none.

No path redacts or paints less than main. Refusing an old mask entry hides more, not less; the
model gets redacted text or the ask-the-user line.

## Test gaps

1. The "any failure counts as old" branch of `mask_binary_ok` is unexercised. The fake exits
   before its `--version` case when `FAKE_EXIT` is non-zero (`plugin/tests/fake-bin/cheapshot:63-68`
   against `:96-98`), so `plugin/hooks/cheapshot-read.sh:545` never sees an empty or failed
   `--version` in a test with a live mask entry.

2. `mask_binary_ok` is not tested on the new side with build metadata or `0.10.x`. The mask-entry
   loop at `plugin/tests/test-hook.sh:190` covers `0.6.0`, `0.6.1-dev`, `garbage` and `0.6.1` only.
   `0.10.0`, `0.6.10` and the `0.6.1+...` stamp are tested through the JSON path
   (`plugin/tests/test-hook.sh:954-958`), not through `--version`. The two paths share
   `mask_ok_jq` today, so this is coverage, not a live defect.

3. A four-field image allow entry on an old binary is untested. The 6s cases
   (`plugin/tests/test-hook.sh:224-263`) run with the fake's default `FAKE_VERSION=0.6.1`
   (`plugin/tests/fake-bin/cheapshot:25`). Nothing proves the `[ -z "$copy" ]` guard at
   `plugin/hooks/cheapshot-read.sh:573` exempts a stripped-copy allow on 0.6.0, so a future edit
   could start refusing safe entries without a test catching it.

4. The note on a pass-through hint is untested. All 6v cases end in deny
   (`plugin/tests/test-hook.sh:187-214`). No case exercises a refused mask entry followed by
   `hint()` at `plugin/hooks/cheapshot-read.sh:826-829`, `:420` or `:462`.

5. The 0.6.1 blank-copy case is untested. `plugin/tests/test-hook.sh:215-222` allows the entry
   with a text result; no case combines `FAKE_VERSION=0.6.1` with `FAKE_EMPTY_TEXT=1`.

6. Duplicate upgrade advice is not asserted. `plugin/tests/test-hook.sh:201` checks presence only;
   the count check at `:981` covers a different path (legacy binary, no mask entry).

7. The "no extra process on the normal path" claim (`plugin/hooks/cheapshot-read.sh:538-539`) is
   not asserted. The `FAKE_LOG` checks use `grep -qx` (`plugin/tests/test-hook.sh:240`, `:831`),
   which would still pass if a stray `--version` line were appended.

8. The PATH-limit cannot be tested with one fake binary, so it is a documented gap rather than a
   missing test (`plugin/hooks/cheapshot-read.sh:540-543`).

Both sides of the 0.6.1 cut are covered for the two behaviours that matter: the hint and the mask
entry. The gaps above are edge coverage, not a missing side of the cut.

## Follow-ups

1. Have `cheapshot mask` record its writer's version in the entry
   (`Sources/CheapshotCLI/Runner.swift:447-449`, `:537`) and check that field in the hook instead
   of the PATH binary
   (`plugin/hooks/cheapshot-read.sh:544-546`, `:573`). That closes risk 1 and makes risk 7
   moot.
2. Append `mask_note` in `hint()` (`plugin/hooks/cheapshot-read.sh:152-155`) or at the
   pass-through sites (`:826-829`), so a refused mask entry is never dropped silently.
3. Suppress `mask_upgrade` when `mask_note` is already set (`plugin/hooks/cheapshot-read.sh:577`,
   `:756`, `:862`, `:901-905`), so the user gets one upgrade instruction.
4. Remove `oldmask` (`plugin/hooks/cheapshot-read.sh:547`, `:576`), or use it to pick the
   message.
5. Run the version check after the copy and hash check, or word the note so a tampered or missing
   copy is not blamed on the version (`plugin/hooks/cheapshot-read.sh:573` against `:580-594`).
6. Add the tests from the gaps: a failing `--version` with a live mask entry; `0.10.0` and a
   build stamp through `mask_binary_ok`; a four-field image allow on 0.6.0; a refused mask entry
   on a pass-through hint; a 0.6.1 blank copy; a count of `brew upgrade` occurrences on the
   refused-mask path.
7. Optional wording: the CHANGELOG (`CHANGELOG.md:133`) says "not a plain `X.Y.Z`" and then says build metadata is
   ignored, which reads as a contradiction. It is accurate in behaviour, so this is a docs nit
   only.

## Verdict

sound with follow-ups

The gate is fail closed, the parse is correct on pre-release, missing, unparseable and `0.10.x`
values, POSIX sh portability is preserved, and both sides of the 0.6.1 cut are tested. No path
redacts or paints less than main. The one unsafe direction is the documented PATH limit, which is
narrow and needs a binary change to close; the rest are message-quality and coverage follow-ups.

Verify command: `test -s docs/analysis/review-PR-43.md && test "$(grep -c '^## ' docs/analysis/review-PR-43.md)" -ge 5`
