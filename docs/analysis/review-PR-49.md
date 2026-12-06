# Advisory review of PR #49 (commit 505f85d4): OutputNaming in Portable (CHE-51)

## Summary

Scope: the reviewed commit `505f85d4` and the current tree origin/main `6f0ac742`. Citations are to the current tree unless marked `505f85d4:`. Paths are repo-relative; `Tests/...` means `Tests/CheapshotPortableTests/OutputNamingTests.swift`.

The commit adds `OutputNaming`, a pure planning layer that decides where each redacted copy goes (beside the input or in `--out-dir`) and what name it gets under `--on-clash suffix|skip|error`, plus 15 tests and a portable-test floor raise for `OutputNamingTests` from 0 to 15 (`505f85d4:scripts/check-redact-portable-tests.sh`). I read the full diff of `505f85d4`, the file and tests as they stand in the current tree, the helpers it leans on (`Sources/CheapshotPortable/Redact/RedactDefaults.swift:10-26`, `Sources/CheapshotPortable/Redact/ImageFormat.swift:45-72`), and the CLI caller added later (`Sources/CheapshotCLI/RedactCommand.swift`).

At `505f85d4` there was no CLI caller: `OutputNaming` was a library only. In the current tree the redact command calls `candidates` once per input (`RedactCommand.swift:285`) and keeps its own claims, so several edge cases this review first raised at the `OutputNaming` level (duplicate inputs, out-dir validation, the `claimed` row under `error`) are handled by the caller. Those are marked below.

The core invariants hold: a planned target is always a direct child of its folder (`Sources/CheapshotPortable/Redact/OutputNaming.swift:334-342`, swept in `Tests/...:119-149`), no target equals an input of the run by naming key (`OutputNaming.swift:454-456`, `:479-480`), and suffix never replaces a file. The commit is additive, so it cannot redact or paint less than main. The builder ran no tests (docs-only task); none were rerun in the review.

The current tree has later commits that narrowed `isBadName` (CHE-138, CHE-274, CHE-348) and added PDF support, so a few commit-era behaviours have since changed; those are called out where relevant.

TLDR: the naming and clash logic is sound and safe; what is left is one misleading CLI sentence, a path-length limit, and a missing CLI test for the `claimed` row, not redaction leaks.

## Correctness risks

1. **Struck (FALSE in the current tree): "under `--on-clash error`, a dry run under-reports a failure as `claimed`".** `decide` does report a later row that wants an earlier row's base name as `claimed` (`OutputNaming.swift:458`), and at `505f85d4` that was a documented API outcome with no caller (`OutputNaming.swift:45-51`). In the current tree the CLI turns it into `failed/claimed_by_earlier_input` under `error` (`skipped` under `skip`) without running the engine, in both a dry run and a real run (`RedactCommand.swift:287-290`, `:435-441`). The CLI claims a name only once a copy is written or would be written (`RedactCommand.swift:144-148`, `:347-358`, `:379`), so dry run and real run agree. The earlier citation of `OutputNaming.swift:520-528` as "fails at publish" was wrong: those lines are `plan`'s own row switch.

2. **Struck (FALSE in the current tree): "the same input listed twice is not deduplicated".** `plan` itself does not dedupe (`OutputNaming.swift:505`), but the only production caller dedupes first: `uniqueInputs` keeps each file once by device and inode, symlinks followed (`RedactCommand.swift:482-497`), and warns once per repeat (`RedactCommand.swift:114-117`). Pinned by `Tests/CheapshotCLITests/RedactCommandTests.swift:457-472`.

3. **OVERSTATED: a counter name over 255 bytes ends as `suffix_exhausted`, not `bad_name`.** `walk` ends quietly when a counter target is too long (`OutputNaming.swift:472-474`), and `plan` then reports `fail(.suffixExhausted)` (`:529-530`). This is the documented design (`:403-404`, `:464-467`) and is pinned (`Tests/...:393-395`). The real, smaller defect is the CLI sentence for that word: `"every output name up to -999 is taken"` (`RedactCommand.swift:472`), which is false when the walk stopped at, say, `-99` because longer names cannot exist. Scenario: a 239-byte stem with the base and `-2` to `-99` all taken; the user is told 999 names were tried. No write happens, so this is wording only.

4. **TRUE, low: the 255-byte cap is checked on the file name only, never on the full path.** `maxNameBytes` and `fitsOnDisk` (`OutputNaming.swift:271-280`) and the check in `target` (`:390-391`) bound one component; the comment at `:271-272` covers the Windows name cap but not a path cap. Scenario: a very deep `--out-dir` (macOS `PATH_MAX` is 1024 bytes) with a long name: the dry run plans `would_write`, and a real run's publish fails the row as `write` (`RedactCommand.swift:390-393`). Nothing is written to a wrong place; only the dry run's promise is wrong.

5. **OVERSTATED: a non-file `--out-dir` URL is reported as `escapes_folder`.** True at the API level: `folder(for:)` returns nil for a non-file URL (`OutputNaming.swift:352`) and `prepare` maps that to `.escapesFolder` (`:370`), a word that describes a path escape. It is unreachable from the CLI, which always builds the out-dir with `URL(fileURLWithPath:)` (`RedactCommand.swift:123`). The earlier claim that "a missing directory is not caught at all" is FALSE in the current tree: the CLI checks the folder is a folder and writable before the engine runs, in dry and real runs alike (`folderProblem`, `RedactCommand.swift:302-303`, `:574-594`), and creates a missing out-dir only when the first copy lands (`:362-366`). Pinned by `Tests/CheapshotCLITests/RedactCommandTests.swift:807-827` (out-dir is a regular file, or under one) and `:682-697` (missing out-dir created, symlinked out-dir works).

6. **TRUE, safe: `sameFolder` is decided by text, not by device and inode.** `folder(for:)` compares `key(folder) == key(own)` (`OutputNaming.swift:346-356`), and `key` is a folded, standardized path that does not resolve symlinks (`:288-290`). Scenario: `--out-dir` is a symlink to the input folder. `sameFolder` is false, so `.originalUnlessSameFolder` drops the marker, and `.originalName` plans the input's own name through the link. Rule 24 does not catch that by key (the spellings differ), but the CLI does: the dry run sees the name taken by `lstat` and, under skip and error, reports `collides_with_input` by device and inode (`RedactCommand.swift:347-356`); a real run's publish refuses it as `isInput` and suffix moves on (`RedactCommand.swift:385-389`). The hand-off to publish (CHE-73) is documented at `OutputNaming.swift:331-333`. Safe; only a naming surprise.

7. **Fixed after the commit: at `505f85d4`, `isBadName` refused every General_Category Cf character.** `505f85d4:Sources/CheapshotPortable/Redact/OutputNaming.swift:118-129` refused all of Cf, so a valid name with U+200D (a joined emoji) or U+200C (Persian) became `bad_name`. That is a refusal, never a leak. The current tree refuses only the characters that reorder, forge or hide text and accepts the rest (`OutputNaming.swift:144-154`, `:259-269`).

TLDR: no risk here can hide text or overwrite a file; two of the original risks are handled by the CLI caller, and what is left is a misleading `suffix_exhausted` sentence and a dry run that can promise a path too long to create.

## Test gaps

1. **OVERSTATED: `escapesFolder` from `prepare` is untested.** True at the API level: the tests call `child` directly (`Tests/...:139-146`) and pass a non-file input URL (`Tests/...:357-359`, which fails `bad_name`), but never a non-file out-dir, so `OutputNaming.swift:352` and `:370` are unpinned. The branch is unreachable from the CLI (`RedactCommand.swift:123`), so this is low value.

2. **Struck (FALSE in the current tree): duplicate inputs are untested.** `Tests/...:274-294` covers the same base name from two folders at the `OutputNaming` level, and the CLI's dedupe of the same file given twice, by another spelling or through a symlink, is pinned by `Tests/CheapshotCLITests/RedactCommandTests.swift:457-472`.

3. **Struck (FALSE in the current tree): an out-dir that is missing or is a regular file is untested.** `OutputNaming` is pure text and never asks the disk about the folder, by design (`OutputNaming.swift:1-3`). The CLI check is pinned by `Tests/CheapshotCLITests/RedactCommandTests.swift:807-827` and `:682-697`.

4. **TRUE, low: `.originalName` with a converted type that lands on an input name is not tested as a combination.** `Tests/...:289-291` covers a webp converted to PNG only under the default naming; `Tests/...:442-469` covers the naming policies only for a real JPEG. Scenario: inputs `/in/x.webp` and `/in/x.png`, `--out-dir` equal to `/in`, `.originalName`: the webp's target is `/in/x.png`, which rule 24 should move to `-2` or refuse (`OutputNaming.swift:454-456`, `:479-480`). The code path is the same key check that `Tests/...:151-202` pins for `.originalName` with a real PNG, so the risk is small.

5. **TRUE, low: the full-path length limit is untested.** `Tests/...:365-405` pins the 255-byte name cap and the NFD form, but every folder is short, so risk 4 has no test (and no code to test yet).

6. **OVERSTATED: counters above 999 through the public `outputName`.** `Tests/...:850-881` (at the commit `505f85d4:Tests/CheapshotPortableTests/OutputNamingTests.swift:602-633`) pins counters below 2 and counter 999. `outputName(forInputName:counter:)` is documented as pure text (`OutputNaming.swift:75-77`), builds any counter of 2 or more (`:84-118`), and has no caller in `Sources` outside `OutputNaming`, where `walk` bounds it to 999 (`:470`). Nothing to fix.

7. **TRUE, low: no CLI test pins the `claimed_by_earlier_input` row.** `Tests/...:544-568` pins `.claimed` at the `OutputNaming` level under skip and error, but nothing in `Tests/CheapshotCLITests` runs two inputs with one base name into one out-dir under `--on-clash skip|error` and checks the row is `skipped`/`failed` with reason `claimed_by_earlier_input`, in a dry run and a real run (`RedactCommand.swift:287-290`, `:435-441`). The earlier framing ("a real run turns it into a clash") was wrong: the CLI never reaches publish for that row.

TLDR: the tests pin naming, rule 24 and the clash policies well; the gaps left are a CLI test for the `claimed` row, the converted-type naming combination, and the full path length.

## Follow-ups

- Add a CLI test for `claimed_by_earlier_input` under `--on-clash skip` and `error`, dry run and real run (`RedactCommand.swift:287-290`, `:435-441`).
- Make the `suffix_exhausted` sentence true when the walk stopped early on name length, for example "no free output name fits" or naming the last counter tried (`RedactCommand.swift:472`, `OutputNaming.swift:472-474`).
- Optional: check the full output path length in `target`, next to `fitsOnDisk`, so a dry run never promises a path that publish cannot create (`OutputNaming.swift:271-280`, `:390-391`).
- Optional: one `OutputNaming` test for a converted type under `.originalName` landing on an input name (`OutputNaming.swift:454-456`).
- No action: duplicate inputs and out-dir validation are handled and tested in the CLI (`RedactCommand.swift:482-497`, `:574-594`); the commit-era all-Cf refusal (`505f85d4:Sources/CheapshotPortable/Redact/OutputNaming.swift:118-129`) is already narrowed in the current tree (`OutputNaming.swift:144-154`).

TLDR: one CLI test, one sentence fix, and an optional path-length check; none of them changes what is redacted.

## Verdict

sound with follow-ups.

The commit meets rules 22 to 24 on the cases it pins: targets stay direct children, no target is an input, suffix never replaces a file, and the clash policy is read in one place. Nothing in it widens or weakens redaction relative to main. The follow-ups are a missing CLI test for the `claimed` row, a `suffix_exhausted` message that can overstate how many names were tried, and an optional full-path length check; none of them can leave text unredacted or overwrite a copy.
