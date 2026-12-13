# Review: PR #298, mark runs whose default rules file had an unknown top-level key

Date: 2026-12-12 (UTC 2026-12-12T17:25Z).
Tree: written on origin/main 035289cd, rebased onto origin/main fce6e3da in the Claude review, in worktree `ds-nightly/worktrees/2026-12-12-day1210/CHE-829`.
Commit reviewed: 33849787, PR #298, CHE-486, merged. Read only: no file outside this doc changed.
Line numbers are at 33849787 unless marked otherwise (the Verdict gives the current main lines for the two stale docs).

## Summary

The commit makes a default `rules.json` with an unknown top-level key mark the run the way a
weakened run is marked. A misspelt `rules` key is read leniently, so every custom rule under it is
dropped, and before this commit the only signal was a stderr warning. `RuleFile` now records the
keys it ignored (`Sources/CheapshotPortable/Redaction/RuleFile.swift:127-136`), `RuleSelection`
carries them under every toggle policy (`Sources/CheapshotPortable/Redaction/RuleSelection.swift:34,86,99,111`)
and exposes `needsMark` (`:41`). The CLI then prints one stderr notice, adds `ignored_keys` (a count)
to the `--json` `rules` object (`Sources/CheapshotCLI/Options.swift:535`), and puts
`rules_ignored_keys` (a count) on the ledger line (`Sources/CheapshotCLI/Options.swift:563-566`).
The mark is built whenever `needsMark` is true (`Sources/CheapshotCLI/Runner.swift:101-104`), which
covers `--all-rules` and `mask`. A named file still exits 2, and a run with a clean file is
byte-identical to before.

Redaction cannot narrow. The resolved rule list is unchanged; the only addition to the selection is
the `ignoredKeys` array, which is read by the mark and never by the redactor
(`Sources/CheapshotPortable/Redaction/RuleSelection.swift:59-62`). No existing expected output is
edited, so GoldenTests, CookieChainTests, RedactorTests and the Mask tests have no expected output edited.

One code defect, since fixed on main, two documentation defects and one test-coverage gap (three
changed branches no test covers).

## Findings

1. `Sources/CheapshotCLI/PromptPixels.swift:142` keeps only `.0` of `CLI.makeRedactor`, so the
   `RulesMark` is discarded on the #pixels path. State that fails: a default `rules.json` of
   `{"version": 2, "Rules": [...]}` and a #pixels prompt. The masked copy is made without the
   custom rules, and only stderr says so: the person's notice, the ticket and the
   `mask --redeem` passthrough ledger line carry no mark. Fixed on main by 346aab58 (#307, CHE-821).

2. `site/src/content/docs/use.md:241` says "A run with every built-in rule on has no `rules` key."
   That is now false for a run with every built-in on and an ignored key. `Sources/CheapshotCLI/Runner.swift:101`
   builds the mark when `needsMark` is true, which includes ignored keys alone, and
   `Sources/CheapshotCLI/Options.swift:535` adds `ignored_keys` to the `rules` object. Input that
   fails the documented contract: a default `rules.json` of `{"version": 2, "Rules": []}`, every
   built-in on, any redacting command with `--json`. The output carries
   `"rules": {"preset": "everything", "disabled": [], "ignored_keys": 1}`, so a reader or consumer
   that treats a present `rules` key as "a built-in rule was off" misreads the run. The commit
   updated `site/src/content/docs/ledger.md` but not `use.md`.

3. `site/src/content/docs/redaction.md:219-227` still groups a default-file typo with an
   unreadable file as a stderr warning that is "easy to miss" ("Through the hook or the MCP server
   that warning is easy to miss."); the typo is now marked three ways, the unreadable file is not.
   `site/src/content/docs/redaction.md:211-215` describes the three-way mark only for a run with a
   built-in rule off. The commit's point is that the typo is now marked three ways, including under
   `--all-rules`, which is the hook and MCP policy (`Sources/CheapshotCLI/Runner.swift:101-104`,
   `Sources/CheapshotCLI/Options.swift:535,563-566`). State that fails it: a default `rules.json`
   of `{"version": 2, "Rules": []}` read through the hook with `--all-rules`. The run prints
   `cheapshot: custom rules may be missing: rules file key "Rules" was ignored, so nothing under it is loaded`,
   carries `ignored_keys` in `--json` and `rules_ignored_keys` on the ledger, but `redaction.md`
   tells the reader the only signal is a warning easy to miss.

4. Nit: `Sources/CheapshotCLI/Options.swift:556` says "custom rules may be missing" for every
   ignored key. Input that shows the wording wrong: a default file with a misspelt `presets` key,
   such as `{"version": 2, "Presets": {...}, "rules": [...]}`, with a valid `rules` key. No custom
   rule is lost, only the file's presets, yet the notice says custom rules may be missing. The
   count and the ledger mark are still correct; this is wording only.

## Test coverage

Tests the commit adds or changes:

| File:line | Test | What it pins |
|---|---|---|
| `Tests/CheapshotCLITests/MaskTests.swift:118` | `testMaskWithMisspeltRulesKeyIsMarked` | `mask` prints the notice, carries `ignored_keys`, writes no ledger line |
| `Tests/CheapshotCLITests/RulesFlagsTests.swift:253` | `testMisspeltRulesKeyInDefaultFileIsMarkedThreeWays` | stderr notice, `ignored_keys` in `--json`, `rules_ignored_keys` on the ledger |
| `Tests/CheapshotCLITests/RulesFlagsTests.swift:279` | `testIgnoredKeyIsMarkedUnderAllRules` | the mark under `--all-rules` |
| `Tests/CheapshotCLITests/RulesFlagsTests.swift:295` | `testIgnoredKeyAndRulesOffShareOneLine` | the combined built-in and ignored-key notice, and both ledger counts |
| `Tests/CheapshotCLITests/RulesFlagsTests.swift:313` | `testCleanDefaultFileLeavesOutputUnmarked` | a clean file adds no stderr, no `rules` key and no ledger mark |
| `Tests/CheapshotCLITests/RulesFlagsTests.swift:330` | `testIgnoredKeyNoticeStaysOneLine` | the ASCII escape for `\n`, U+2028 and U+0085 |
| `Tests/CheapshotCLITests/RulesFlagsTests.swift:341` | `testIgnoredKeyNoticeIsNotABrokenRulesLine` | the notice does not match the Read hook's broken-rules pattern |
| `Tests/CheapshotPortableTests/RuleFileLoadTests.swift:76` | `testLenientLoadRecordsIgnoredKeys` | ignored keys recorded, sorted, and the custom rules not loaded |
| `Tests/CheapshotPortableTests/RuleFileLoadTests.swift:86` | `testIgnoredKeyWarningIsOneLine` | the warning escapes a newline and U+2028 |
| `Tests/CheapshotPortableTests/RuleFileLoadTests.swift:98` | `testStrictLoadStillThrowsOnUnknownKey` | a named file still throws |
| `Tests/CheapshotPortableTests/RuleFileLoadTests.swift:106` | `testCleanFilesRecordNoIgnoredKeys` | a version 1 array and a clean version 2 object record nothing |
| `Tests/CheapshotPortableTests/RuleFileLoadTests.swift:116` | `testIgnoredKeysSurviveEveryPolicy` | `honour`, `allRules` and `locked`, and `isWeakened` unchanged |
| `plugin/tests/test-hook.sh:2028` | new hook case | the hook skips the notice and quotes the real read error |
| `scripts/test-floors/redaction/RuleFileLoadTests:1` | floor raised 3 to 7, one below the suite's 8 tests at this commit (main now 9/9 after #307) | the suite's floored test count |

Changed branches no test covers:

- `Sources/CheapshotCLI/RedactCommand.swift:191`: `mark.stamp(&line)` on the `redact` command's
  ledger line. The added ledger tests go through the text and PDF `files` path (`CLI.record` at
  `Sources/CheapshotCLI/Runner.swift:264`), and the existing redact mark test
  (`Tests/CheapshotCLITests/RedactCommandTests.swift:511`) covers only `rules_off`. No added test
  runs `cheapshot redact` with an ignored key, so the `rulesIgnoredKeys` branch of `stamp` on that
  command is uncovered.
- `Sources/CheapshotCLI/RedactCommand.swift:210` (unchanged, but its payload now carries `Options.swift:535`): `payload["rules"] = mark.json` on the `redact`
  command. No added test asserts `ignored_keys` in a `redact --json` payload; the existing test
  asserts `preset` only.
- `Sources/CheapshotCLI/Options.swift:554`: the escape of a key holding `"` or `\`. The escape test
  covers `\n`, U+2028 and U+0085 only.
Related gap, not a changed branch: `Sources/CheapshotCLI/Runner.swift:149-154`: `runListRules` is unchanged and its JSON object does
  not carry `ignored_keys`. No test pins `--list-rules` with an ignored key. The stderr warning
  still prints there, so this is a gap in the machine-readable signal, not a failure.

The hook filter is sufficient for the hook's own reads. `err_detail`
(`plugin/hooks/cheapshot-read.sh:645`) skips a line that starts `cheapshot: custom rules may be
missing: `. The hook always passes `--all-rules` (`plugin/hooks/cheapshot-read.sh:940`), so
`disabled` is empty on those reads and the notice is never joined after a built-in part. The
combined line can only be produced by an honouring CLI run, which does not go through `err_detail`.

## Verdict

Ship as is. The change only widens what is surfaced and cannot reduce redaction. It missed the
#pixels path (`PromptPixels.swift:142`), which main has since fixed in #307. Two documentation defects should be fixed in a follow-up docs change:
`site/src/content/docs/use.md:241` is now false for an ignored-key run, and
`site/src/content/docs/redaction.md:219-227` still calls the typo warning "easy to miss" and omits
the new mark. The `redact` command's `ignored_keys` JSON and `rules_ignored_keys` ledger branches,
and the `"` and `\` escape at `Options.swift:554`, want a test. The `Options.swift:556` wording is optional. Both docs are still stale on origin/main fce6e3da (`use.md:247`, `redaction.md:219-223` and `227-235`).
