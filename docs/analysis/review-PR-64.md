# Review of PR #64: clipboard-out --json keeps the rules key on a weakened run (CHE-141)

Advisory review of squash commit `ee16c5f`, merged. Nothing in this document ships code; no
source or test file was changed. Read the commit with `git log -p -1 ee16c5f`, the current tree
at `e6b98f94`, the rules tests it depends on, and the clipboard-out tests it extends. Lines marked
"at `ee16c5f`" are from the commit; all others are from `e6b98f94`.

**Scope.** The one-line change to the `--clipboard-out` `--json` build, every other `--json`
emission path in `Runner.swift`, the weakened-run marks that `--preset`, a rules file's
`disabled` list and `--all-rules` produce, and whether a sibling JSON builder was left
unfixed.

**TLDR:** The change closes the only read-run `--json` path that dropped the weakened-run
`rules` mark: `--clipboard --clipboard-out --json` now passes `opts.rulesMark` exactly as the
plain `--clipboard` path and the `fail` helper already did. No read-run sibling is left
unfixed: every read-run JSON path goes through `payload` or `fail`. Outside the read runs, `mask`'s error
object is the one JSON builder that drops the mark, and `mask` cannot be weakened today, so it is a latent
hazard rather than a live bug. The real gaps are tests: the
new test drives only the `--preset` form and only the success path.

## Summary

At `ee16c5f` the clipboard-out success path built its JSON with
`Output.json(CLI.payload([entryOut], imageTokens: it, textTokens: tt))`
(`Sources/CheapshotCLI/Runner.swift:827` at `ee16c5f`, now `Sources/CheapshotCLI/Runner.swift:916`
in the current tree) and so omitted `rules: opts.rulesMark`. The commit adds that argument. The
plain `--clipboard` success path (`Runner.swift:844` at `ee16c5f`, now `Runner.swift:933`) and
the clipboard `fail` helper (`Runner.swift:674` at `ee16c5f`, now `Runner.swift:763`) already
passed the mark before the commit, so the change brings the last clipboard JSON path into line.

Every read-run `--json` emission in the current tree now passes `rules: opts.rulesMark`:
`Runner.swift:56`, `62` (newest errors), `575`, `588` (text), `676` (files), `763` (clipboard
fail), `916` (clipboard-out success, this commit), `933` (clipboard plain), `953`, `961`, `966`,
`980` (video). `payload` itself only adds the key when the mark is non-nil
(`Runner.swift:215-218`), so a default run is unchanged, which is what the new test's second
half asserts.

The three weakened-run inputs behave as designed. A `--preset` that switches built-ins off
makes `makeRedactor` return a mark (`Runner.swift:79-87` at `ee16c5f`; the `isWeakened` guard
is `Runner.swift:82`). A rules file's `disabled` list resolves the same way
(`Sources/CheapshotPortable/Redaction/RuleSelection.swift:94-101`). `--all-rules` returns a
selection with `disabled: []` (`RuleSelection.swift:88-90`), so it is not a weakened run and
correctly carries no `rules` key; the same is true of `mask`, whose `togglePolicy` forces
`.allRules` (`Runner.swift:98-103` at `ee16c5f`, now `Runner.swift:100-104`).

The commit is additive: it only adds a JSON key. `RulesMark.json` carries a preset name, rule
names and partial reasons (`Sources/CheapshotCLI/Options.swift:348-363` at `ee16c5f`, now `Options.swift:378-393`), no user
text, and all plain Foundation types. Nothing in the redaction or masking path changes, so the
change cannot redact or paint less than main.

## Correctness risks

1. **Mask's error JSON bypasses `payload` and cannot carry the mark (low, latent).** The mask
   `fail` helper emits a bare object, `emit(["version": cheapshotVersion, "file": path, "error":
   message], io)` (`Sources/CheapshotCLI/Runner.swift:435` at `ee16c5f`, now
   `Runner.swift:489`), while the mask success object adds the mark by hand
   (`Runner.swift:499` at `ee16c5f`, now `Runner.swift:554`). `mask` cannot be weakened today:
   `parseMask` refuses `--preset` (`Sources/CheapshotCLI/Options.swift:124-171`) and
   `togglePolicy` returns `.allRules` for `.mask` (`Runner.swift:98-103` at `ee16c5f`), so
   `opts.rulesMark` is always nil there. The hazard is future-facing: if mask were ever allowed
   to honour a rules file, the error path would silently drop the mark while the success path
   kept it. This is the sibling audit's answer: every read-run JSON path goes through `payload` or
   `fail`. Outside the read runs, this is the one JSON builder that drops the mark, and it is
   unreachable on a weakened run today.

2. **A passthrough ledger line never carries `rules_off` (nit, out of scope).** `record` runs
   for `--note-passthrough` before `makeRedactor` (`Sources/CheapshotCLI/Runner.swift:21` vs
   `:29` at `ee16c5f`; current tree `Runner.swift:23` vs `:31`), and `record` reads
   `opts.rulesMark` (`Runner.swift:210` at `ee16c5f`, now `Runner.swift:241`), which is still
   nil at that point. Failure scenario: `cheapshot --note-passthrough <reason>` with a
   `rules.json` preset writes a ledger line with no `rules_off`, even though the read it stands
   in for would be weakened. A passthrough is not a read, so treating it as unmarked is
   defensible; it is listed so the next reader does not read it as a missed mark.

3. **`--all-rules` does not suppress a bad `--preset` (low, pre-existing).** `resolve` validates
   the preset name before the all-rules override (`RuleSelection.swift:79-86`, then `:88-90`),
   so `--preset nope --all-rules` exits 2 rather than running every rule. That is intentional
   (a typo should not be hidden) and predates the commit. It matters to the "all-rules keeps
   the key" reading only in that an all-rules run is not weakened, so it correctly has no
   `rules` key.

4. **The fix cannot change what is hidden (none).** The mark is metadata on the JSON envelope;
   it does not touch `redactor`, `Pipeline.read`, or `Masker`. The new test also proves the
   default-run JSON has no key (`Tests/CheapshotCLITests/ClipboardOutTests.swift:152-154` at
   `ee16c5f`), so a default run's bytes are unchanged. This is the one risk direction that the
   change is guaranteed not to move.

## Test gaps

1. **Only the `--preset` form is driven.** The new test uses `--preset secrets-only`
   (`Tests/CheapshotCLITests/ClipboardOutTests.swift:145` at `ee16c5f`, now `:145`). A rules
   file's `disabled` list is asserted in `--json` only on the `--text` lane
   (`Tests/CheapshotCLITests/RulesFlagsTests.swift:122-151`; `:147` runs the files lane without
   `--json`), and the plain clipboard test uses a rules-file preset, not a `disabled` list
   (`Tests/CheapshotCLITests/ClipboardModeTests.swift:241`). A regression that set the mark for
   presets only would keep the new test green.

2. **Only the success path is driven on clipboard-out.** The clipboard `fail` helper
   (`Runner.swift:674` at `ee16c5f`, now `Runner.swift:763`) is shared by `--clipboard` and
   `--clipboard-out`, and its mark is already pinned on a weakened run for an empty clipboard
   (`Tests/CheapshotCLITests/ClipboardModeTests.swift:246-248`). What is not driven is a
   clipboard-out failure branch on a weakened run: the clipboard-out failure tests run with no
   preset and assert only `results[0].error`
   (`Tests/CheapshotCLITests/ClipboardOutTests.swift:159-195`). Because the helper is shared, this
   is a small gap.

3. **No `--all-rules` pin on this path.** Nothing asserts that
   `--preset secrets-only --all-rules --clipboard-out --json` carries no `rules` key. The
   all-rules override is tested only on `--text`
   (`Tests/CheapshotCLITests/RulesFlagsTests.swift:176-188`). The override is path-independent
   through `makeRedactor`, so this is a cheap regression pin, not a missing behavior.

4. **The mark's contents are under-asserted.** The new test checks only `mark["preset"]`
   (`Tests/CheapshotCLITests/ClipboardOutTests.swift:149` at `ee16c5f`). A regression that
   dropped `disabled` (or a `partial` entry) would still pass. The rules tests assert the exact
   `disabled` array and `partial` map (`RulesFlagsTests.swift:106-108`, `140-144`, `292-295`).

5. **The mask invariant is not pinned.** No test asserts that a `mask --json` run under a rules
   file that would weaken a normal run still carries no `rules` key on either the success or
   error path (`Runner.swift:435`, `499` at `ee16c5f`). Correctness risk 1 rests on this
   invariant; a test would make it explicit.

## Follow-ups

1. **Add a `disabled`-file case to `ClipboardOutTests`, and optionally a weakened failure
   case.** Run `--rules <file with disabled: ["IPV4"]> --clipboard --clipboard-out --json` and
   assert the `rules.disabled` array; running the changed-clipboard case with
   `--preset secrets-only` and asserting `rules` on the error object would also close test gap 2,
   though the shared `fail` helper is already pinned at `ClipboardModeTests.swift:246-248`.

2. **Pin the all-rules override on clipboard-out.** One case asserting
   `--preset secrets-only --all-rules --clipboard-out --json` has no `rules` key closes test
   gap 3 and guards the `RuleSelection.swift:88-90` behavior through this path.

3. **Make the two mask paths consistent.** Route mask's error object through `payload` with
   `rules: opts.rulesMark`, or assert in a test that mask can never be weakened. Either removes
   the latent sibling in Correctness risk 1; the test is the smaller change and does not touch
   the error object's shape.

4. **Decide whether a passthrough line should carry `rules_off`.** If it should, move
   `--note-passthrough` after `makeRedactor`; if it should not, say so in the comment near
   `Runner.swift:23`. This addresses Correctness risk 2.

5. **Tighten the new test's mark assertions** to the exact `disabled` and `partial` values, as
   the rules tests do, so test gap 4 cannot reopen.

## Verdict

sound with follow-ups

The change is correct and complete for the read-run `--json` paths: the clipboard-out success
path now matches the plain clipboard path and the `fail` helper, every other emission in
`Runner.swift` already passed the mark, and a default run still emits no key. No read-run
sibling is left unfixed. The follow-ups are tests that pin the `disabled` form, the clipboard-out failure
path, the all-rules override and the mark's contents, plus the mask error builder that cannot
be weakened today. None of them changes what is redacted or painted, and none is a reason to
revert.
