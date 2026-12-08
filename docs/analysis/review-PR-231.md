# Advisory review: PR #231, raise the read budget with CHEAPSHOT_READ_BUDGET

Reviewed commit: `b391f64f206b322898b4180d540ac1e0393708d5`, "Raise the read budget with CHEAPSHOT_READ_BUDGET (merge 1 of 3) (#231)", merged 2026-12-07 15:32:38 EST. The change is 147 insertions and 8 deletions across 11 files. This review is advisory only: it ships nothing, no source file was changed, and no Swift build or test was run. Every file:line below is as of the merged commit unless it says "current tree"; no later commit touched the source, test or hook files in this diff, while `CHANGELOG.md` moved the new entry from `:54` at the merge to `:68` on current main `8146e124` through later releases.

## Summary

The commit adds an opt-in environment variable that raises the per-read budget and the per-request deadline for a read outside the Claude Code hooks, from the existing 25 s up to 100 s, and makes both plugin hooks unset it:

1. `CHEAPSHOT_READ_BUDGET=<seconds>` is read by `OCR.userReadBudget`, which trims the value, requires a finite number in 25 to 100, and otherwise returns the 25 s default (`Sources/CheapshotCore/OCR/OCR.swift:50-69`). The default itself is unchanged at 25 s (`:48`).
2. `ReadBudget` treats a nil total as a user read, takes the environment value, and raises a nil request deadline to the same value when the budget rose; a named request deadline is kept and explicit totals ignore the environment (`Sources/CheapshotCore/OCR/VisionGate.swift:99-110`).
3. The Read hook unsets the variable beside its 30 s watchdog before it reads input (`plugin/hooks/cheapshot-read.sh:59-63`), so the binary's 25 s budget plus its 2 s grace stays inside that watchdog (`Sources/CheapshotCore/OCR/OCR.swift:39-46`).
4. The warm-up hook unsets it too (`plugin/hooks/cheapshot-warm.sh:41-44`), so its older-binary fallback read keeps the 25 s budget and cannot run past `warm_stale` in the Read hook (`:41-43`).
5. No redaction code is touched. The change is a timeout relaxation, and the hook unset keeps the existing timeout path (`Sources/CheapshotCore/OCR/OCR.swift:44-48`, `plugin/hooks/cheapshot-read.sh:60-62`).

The mechanism is narrow: the environment is read only when the caller names no total, so the warm-up and every explicit test budget stay at their old numbers (`Sources/CheapshotCore/OCR/VisionGate.swift:106-108`). The CLI and cheapshot-mcp reach it through the bare `ReadBudget()` call sites that already existed (current tree: `Sources/CheapshotCore/Pipeline/Pipeline.swift:372`, `Sources/CheapshotCore/Redact/RedactOCR.swift:23`, and the public wrappers at `Sources/CheapshotCore/OCR/OCR.swift:88`, `:159`, `:269`), and cheapshot-mcp returns text or an error, never pixels, as the doc comment at `Sources/CheapshotCore/OCR/OCR.swift:59` states (a comment, not the MCP code path itself).

## What changed

1. **New budget source and guard.** `OCR` gains `readBudgetEnvironmentKey`, `maxReadBudget = 100`, and `userReadBudget(environment:)` (`Sources/CheapshotCore/OCR/OCR.swift:50-69`). The guard accepts a trimmed finite value at or above `readBudget` and at or below `maxReadBudget`, and otherwise returns `readBudget` (`:63-69`). The default stays 25 (`:48`).
2. **ReadBudget wiring.** A nil `total` now means a user read and takes `OCR.userReadBudget`; a nil `requestDeadline` is raised to the same total when it rose, and a named one is kept (`Sources/CheapshotCore/OCR/VisionGate.swift:99-110`). The comment states the intent: only a call that names no total is a user read, and explicit totals keep the old defaults (`:106-108`).
3. **Read hook unset.** `unset CHEAPSHOT_READ_BUDGET` sits beside `budget=30` and before `input=$(cat)` (`plugin/hooks/cheapshot-read.sh:59-63`). The comment says a read longer than the watchdog would fail open, so the hook never passes it on (`:60-62`).
4. **Warm-up hook unset.** The same line is added before `input=$(cat)` (`plugin/hooks/cheapshot-warm.sh:41-44`), because the older-binary fallback read would otherwise inherit a raised budget and could run past `warm_stale` in the Read hook (`:41-43`).
5. **Tests and documentation.** A new `ReadBudgetEnvironmentTests` file covers the guard and the constructor (`Tests/CheapshotCoreTests/ReadBudgetEnvironmentTests.swift:1-72`). `WarmUpTests` now passes an empty environment so a developer's variable cannot change that answer (`Tests/CheapshotCoreTests/WarmUpTests.swift:34-36`). Two shell tests check the runtime unset: `plugin/tests/test-hook.sh:2121-2128` and `plugin/tests/test-warm.sh:269-278`. Both fake binaries gained a `FAKE_ENV_LOG` knob that logs the variable's value or "unset" on each call (`plugin/tests/fake-bin/cheapshot:27-30`, `mcp/test/fake-bin/cheapshot:27-30`). The changelog records the feature (`CHANGELOG.md:54`).
6. **No call sites changed.** The CLI and MCP paths already construct `ReadBudget()` with no total, which is the path the new default takes (current tree: `Sources/CheapshotCore/Pipeline/Pipeline.swift:372`, `Sources/CheapshotCore/Redact/RedactOCR.swift:23`; the nil-total branch is `Sources/CheapshotCore/OCR/VisionGate.swift:108`). The warm-up passes explicit values and is unaffected (current tree, `Sources/CheapshotCore/OCR/WarmUp.swift:20`; pinned by `Tests/CheapshotCoreTests/ReadBudgetEnvironmentTests.swift:41-42`).

## Risks

1. **The budget is per image read, so a PDF multiplies it.** The doc comment says each image is its own read and a PDF page gets a fresh budget (`Sources/CheapshotCore/OCR/OCR.swift:47`). A CLI or MCP PDF read with the variable set to 100 can spend up to 100 s per page. The MCP runner stops a whole binary run at 600 s (current tree, `mcp/src/run.ts:14`), so a long scanned PDF can hit that cap before the pages finish. It is a cost, not a leak: MCP returns text or an error, never pixels, so a stopped run fails closed (the doc comment at `Sources/CheapshotCore/OCR/OCR.swift:59` says so; this review did not trace the `mcp/src/` response path). The changelog says "raises the 25 s read budget for a CLI or cheapshot-mcp read" without saying per page (`CHANGELOG.md:54`). Medium-low.
2. **One request can now take the whole raised budget.** A nil request deadline is raised to the raised total (`Sources/CheapshotCore/OCR/VisionGate.swift:110`), where the default was 25 s (`Sources/CheapshotCore/OCR/OCR.swift:34`). A request that hangs without returning can therefore hold a CLI read for up to 100 s. The stuck-gate path still fails at once (current tree, `Tests/CheapshotCoreTests/VisionGateTests.swift:150-153`), so only a request that never answers until cancel waits longer. Low.
3. **The default constructor is now environment-sensitive in tests and the public API.** Only `WarmUpTests` was changed to pass an empty environment (`Tests/CheapshotCoreTests/WarmUpTests.swift:34-36`). Other tests still call bare `ReadBudget()` (current tree, six calls: `Tests/CheapshotCoreTests/OCRBandingMeasurementTests.swift:56`, `:58`, `:170`, `:191`, `Tests/CheapshotCoreTests/VisionGateTests.swift:150`, `Tests/CheapshotCoreTests/RedactImageTests.swift:618`), so a developer with the variable set changes those budgets. No current assertion should fail, because a raise only widens a limit, but the suite is no longer environment-independent. Low.
4. **The Swift hook check is a static text check.** `testTheHookUnsetsTheVariableBeforeItRunsTheBinary` reads the script, requires the `unset` line fewer than 6 non-blank lines from `budget=` (the split drops empty lines), and requires it before the first `bounded cheapshot` call (`Tests/CheapshotCoreTests/ReadBudgetEnvironmentTests.swift:54-71`). It proves the source, not runtime behaviour; the shell tests prove runtime (`plugin/tests/test-hook.sh:2125-2127`, `plugin/tests/test-warm.sh:274-277`). Moving the unset for a good reason fails the test, so the distance check is a maintenance cost rather than a bug. Low.
5. **Whitespace trimming is narrow.** `userReadBudget` trims `.whitespaces`, not newlines (`Sources/CheapshotCore/OCR/OCR.swift:65`), so a value carrying a trailing newline is ignored and the default stays 25. A shell assignment rarely adds one. Nit.
6. **The doc comment and the changelog describe different scopes.** `OCR.swift` says the variable is "for a read outside the Claude Code hook" (`Sources/CheapshotCore/OCR/OCR.swift:50-52`), which includes the public `OCR.recognize` path, while the changelog says "CLI or cheapshot-mcp" (`CHANGELOG.md:54`). Both are true today because the public path uses the same constructor, but a reader can take the changelog to mean an app's read cannot be affected. Nit.

## Test coverage

Covered, at the merged commit:

1. The unset default stays 25 (`Tests/CheapshotCoreTests/ReadBudgetEnvironmentTests.swift:9-12`).
2. In-range values, a padded value, the 25 floor and the 100 ceiling (`Tests/CheapshotCoreTests/ReadBudgetEnvironmentTests.swift:14-19`).
3. Invalid values: 10, 0, -5, 24.9, 100.1, 500, `abc`, empty, `nan`, `inf` and `60s` (`Tests/CheapshotCoreTests/ReadBudgetEnvironmentTests.swift:21-25`).
4. A raised total also raises the request deadline (`Tests/CheapshotCoreTests/ReadBudgetEnvironmentTests.swift:27-31`).
5. A named request deadline is kept (`Tests/CheapshotCoreTests/ReadBudgetEnvironmentTests.swift:33-37`).
6. Explicit budgets ignore the environment, for the warm-up and for a named total (`Tests/CheapshotCoreTests/ReadBudgetEnvironmentTests.swift:39-46`).
7. Without the variable the default is unchanged (`Tests/CheapshotCoreTests/ReadBudgetEnvironmentTests.swift:48-52`).
8. A static check that the Read hook unsets the variable before the binary runs (`Tests/CheapshotCoreTests/ReadBudgetEnvironmentTests.swift:54-71`).
9. `WarmUpTests` is made independent of a developer's environment (`Tests/CheapshotCoreTests/WarmUpTests.swift:34-36`).
10. A runtime check of the Read hook: with `CHEAPSHOT_READ_BUDGET=100` set, the fake binary logs "unset" for every call (`plugin/tests/test-hook.sh:2121-2128`).
11. A runtime check of the warm-up hook: the warm call and the older-binary fallback both see "unset" (`plugin/tests/test-warm.sh:269-278`).
12. The fake binaries log the variable on every call (`plugin/tests/fake-bin/cheapshot:27-30`, `mcp/test/fake-bin/cheapshot:27-30`).

Gaps:

1. No end-to-end test proves a CLI or MCP read actually runs past 25 s with the variable set. The unit tests prove the budget object (`Tests/CheapshotCoreTests/ReadBudgetEnvironmentTests.swift:27-31`), not a slow read. A slow synthetic read would slow the suite, so the omission is reasonable.
2. No MCP test uses the new `FAKE_ENV_LOG` knob (`mcp/test/fake-bin/cheapshot:27-30`); only the plugin tests read it (`plugin/tests/test-hook.sh:2124`, `plugin/tests/test-warm.sh:273`). The MCP runner hands its whole environment to the binary today (current tree, `mcp/src/run.ts:141`, `:145`), but nothing pins that, so a later env scrub there would drop the variable unnoticed.
3. Overstated as a gap: no test calls `deadline(for: nil)` with the variable set, but `deadline(for:)` is `requested ?? requestDeadline` (`Sources/CheapshotCore/OCR/VisionGate.swift:116`), so the property check at `Tests/CheapshotCoreTests/ReadBudgetEnvironmentTests.swift:30` already pins the request path, and `Tests/CheapshotCoreTests/WarmUpTests.swift:31`, `:39` pin `deadline(for: nil)` for the other two budgets.
4. No test covers a value with a trailing newline or a leading `+`; the list at `Tests/CheapshotCoreTests/ReadBudgetEnvironmentTests.swift:22` does not include them.
5. The runtime hook checks cover the current scripts only; a later re-export of the variable inside a hook would be caught only by a shell test, not by the Swift text check (`Tests/CheapshotCoreTests/ReadBudgetEnvironmentTests.swift:54-71`).

## Follow-ups

1. Say in the changelog or README that the budget applies per image read, so a multi-page PDF multiplies it, and consider a wall-clock cap for a multi-page CLI or MCP read (`CHANGELOG.md:54`, `Sources/CheapshotCore/OCR/OCR.swift:47`).
2. Add an MCP test that sets `CHEAPSHOT_READ_BUDGET` and uses the existing `FAKE_ENV_LOG` knob to prove the binary sees it through the MCP runner (`mcp/test/fake-bin/cheapshot:27-30`).
3. Make the remaining bare `ReadBudget()` tests pass `environment: [:]`, or set the variable in the test harness, so a developer's shell cannot change test budgets. `Tests/CheapshotCoreTests/WarmUpTests.swift:34-36` is the pattern.
4. Optional, low value: one `deadline(for: nil)` assertion in `Tests/CheapshotCoreTests/ReadBudgetEnvironmentTests.swift:27-31` would guard a later change to `deadline(for:)` (`Sources/CheapshotCore/OCR/VisionGate.swift:116`); today the property check already covers it.
5. Consider trimming `.whitespacesAndNewlines` (`Sources/CheapshotCore/OCR/OCR.swift:65`), or document that a newline-bearing value is ignored.
6. Optional wording fix: align the doc comment's scope with the changelog's (`Sources/CheapshotCore/OCR/OCR.swift:50-52`, `CHANGELOG.md:54`).

## Verdict

Sound. The change only relaxes a timeout and never touches redaction, so it cannot redact less than main did. The hook unset keeps the binary inside the watchdog and preserves the existing fail-closed timeout path. The costs are per-page multiplication, a longer single-request wait, and environment-sensitive tests; the test gaps are end-to-end timing, MCP environment propagation, and a trailing-newline value. None of them blocks the merge, which already happened.
