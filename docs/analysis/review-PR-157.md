# Advisory review: PR #157, cheapshot_ledger splits savings by session (CHE-231)

Reviewed commit: `3a0c19eebfa2bd1b9d601ebad0ace2f38637a488`, "mcp: cheapshot_ledger can split savings by session (CHE-231) (#157)", merged 2026-12-04. Scope: advisory only. It ships nothing, changes no source or test file, and is a static read of the commit and the tree at origin/main `566127e3` (the base of this review's branch). No build or test was run for it; the morning review rechecked every file:line citation against `3a0c19ee` and `566127e3` (the commit's `mcp/src/server.ts` lines sit 7 lower at `566127e3`, and the citations here use the `566127e3` numbers). The binary side of the feature (`--by-session`) is not part of this commit: it came in `9eb7e82d` ("ledger: --session tags a run, --by-session groups by it (#2)"), and it is read here only to answer whether the split totals.

TLDR: The MCP tool relays a split the binary already computes and already reconciles in its own tests. The MCP layer's own fixture does not reconcile (its session rows sum to 41205 against a 41200 total), so the new tests prove the rendering, not the totals; the only new MCP input is a zod boolean, so session input is validated at the schema, and the ids are escaped for display. Sound with follow-ups.

## Summary

PR #157 adds `by_session` to `cheapshot_ledger`:

- the input type (`mcp/src/args.ts:21`) and the flag it appends (`mcp/src/args.ts:131`);
- the tool description and schema (`mcp/src/server.ts:242-247`);
- a `by session:` text block, guarded on a real `sessions` array (`mcp/src/server.ts:268-281`);
- `quoteSessionId`, which JSON-quotes an id and escapes C1 controls, U+2028/U+2029, format characters and astral format characters as surrogate pairs (`mcp/src/server.ts:151-154`);
- docs in the MCP README (`mcp/README.md:29`) and the site MCP page (`site/src/content/docs/mcp.md:117`);
- tests (`mcp/test/ledger-by-session.test.ts:6-27`, `mcp/test/server.test.ts:140-164`) and fixture branches in the shared fake binary (`mcp/test/fake-bin/cheapshot:103-111`). The plugin copy at `plugin/tests/fake-bin/cheapshot:103-111` is byte-identical (checked with `cmp`), and `scripts/check-plugin.sh` enforces that.

**Does the by-session split total correctly?** On the binary side, yes, in the ordinary case. `summaryBySession` (`Sources/CheapshotPortable/Ledger/Ledger.swift:256-274`) groups the same non-passthrough lines that `summary` counts (`Sources/CheapshotPortable/Ledger/Ledger.swift:212-233`, with the pass-through filter at `:215`), and `Tests/CheapshotPortableTests/LedgerTests.swift:141-143` and `Tests/CheapshotCLITests/RunnerTests.swift:941` assert that the rows sum to the flat `saved` and `runs`. The MCP text does no arithmetic of its own: it prints the payload's numbers (`mcp/src/server.ts:277-280`). Caveats: the per-row `percent` is per row and is not additive (the fake fixture shows 90, 64, 70 and 50 against a flat 85, `mcp/test/server.test.ts:145-150`; `mcp/test/fake-bin/cheapshot:110`); the MCP fixture does not reconcile (Test gap 1); the reconciliation tests cover `saved` and `runs` only, not `inputs`, image tokens, text tokens or redactions (Test gap 6); and a concurrent append between the two file reads in `Runner.runLedger` can make the rows exceed the flat total in one payload (Correctness risk 3).

**Is session input from MCP validated?** The only new input the caller controls is `by_session`, a zod boolean (`mcp/src/server.ts:247`), and `ledgerArgs` appends the literal flag only when it is truthy (`mcp/src/args.ts:131`). No caller-supplied string reaches the command line, so there is no option-injection surface here (contrast the path guards at `mcp/src/args.ts:71`). Session ids are not MCP inputs: they are read from the ledger and only displayed, and `quoteSessionId` makes a line break, a mode name or a bidi override in an id unable to pass for another line or reorder its row (`mcp/src/server.ts:151-154`; `mcp/test/ledger-by-session.test.ts:16-27`). The one hole is that the `sessions` array is cast without checking its elements (Correctness risk 2). The older-binary path is handled by refusing the call, not by dropping the flag (Correctness risk 5).

## Correctness risks

1. **The session block has no total, and its percentages do not add (low).** The text prints the flat summary line with the window percent (`mcp/src/server.ts:258`) and then per-session rows with per-row percents (`mcp/src/server.ts:277-280`). The CLI's own table prints a `TOTAL` row under the split (`Sources/CheapshotPortable/Ledger/Ledger.swift:322-323`), but the MCP text does not, and nothing says the rows sum to the line above. A model that adds the session rows to the mode rows double counts, since both splits cover the same window; a model that adds the percentages gets nonsense (90 + 64 + 70 + 50 against a flat 85 in the fixture, `mcp/test/server.test.ts:145-150`; `mcp/test/fake-bin/cheapshot:110`). The `by session:` header (`mcp/src/server.ts:277`) prevents the first confusion, and the summary line gives the correct flat percent, so this is presentation, not arithmetic.

2. **An unchecked `sessions` element throws before the summary is returned (low, robustness).** `payload.sessions as Array<Record<string, unknown>>` (`mcp/src/server.ts:275`) is a TypeScript cast, not a runtime check, and the map dereferences `m.session` (`mcp/src/server.ts:278`). An element that is `null` makes the handler throw; an element that is a primitive reads its fields as undefined and prints zeros. The binary always emits objects (`Sources/CheapshotCLI/Runner.swift:287-291` maps a dictionary per row, and a null session becomes `NSNull`), so this cannot happen with this binary, but a future or foreign writer would lose the whole summary. Filter the array to objects before mapping, or read `m?.session`.

3. **The split is computed from a second read of the ledger (low, pre-existing).** `runLedger` takes the flat summary (`Sources/CheapshotCLI/Runner.swift:268`) and then reads the file again for the JSON split (`:287`) or the text split (`:296`). Each call re-reads `ledger.jsonl` and re-takes the `days` cutoff from a fresh clock (`Sources/CheapshotPortable/Ledger/Ledger.swift:205-210`). A run that appends between the two reads lands in the session rows but not in the flat total, so the rows can exceed `saved` in the same payload, and a window boundary can move by milliseconds. The CLI has had the same race with `--by-mode`; this PR relays it. The fix belongs in the binary: read the entries once and derive both summaries from that array.

4. **Per-session `saved` mixes real savings with prompt_hook savings (low).** `summaryBySession` sums each line's `saved` with no `via` split (`Sources/CheapshotPortable/Ledger/Ledger.swift:263-273`), so a session whose lines are `via: prompt_hook` counts text added beside a pasted image as if pixels had been kept. The top-level payload carries `saved_real` and `saved_alongside` (`Sources/CheapshotCLI/Runner.swift:274-275`; `Sources/CheapshotPortable/Ledger/Ledger.swift:220-232`), but the session rows have only `saved` (`Sources/CheapshotCLI/Runner.swift:287-291`), and the MCP text calls it "tokens saved" (`mcp/src/server.ts:277-279`). The tool description's money warning is about video frames (`mcp/src/server.ts:237-241`), not this share. Numerically the rows still reconcile with the flat `saved`; the risk is in what `saved` means per session.

5. **A binary that predates the flag loses the whole summary (low).** `--by-session` is not in `runCheapshot`'s droppable set (`mcp/src/run.ts:68`), so an older binary answers exit 2 with `cheapshot: unknown option --by-session`, which comes back as an error result (returned at `mcp/src/server.ts:255`, as the comment at `:268-270` says). The model can retry without `by_session`, and the comment states this on purpose, but the cost is that asking for a split turns a working summary into an error. The alternative, dropping the flag and reporting the plain summary, is a product choice; either way it is untested (Test gap 2).

6. **The comment overstates what the binary's table does (nit).** The comment says the binary "drops C1 and Cf the same way" (`mcp/src/server.ts:148`), but `displayLabel` replaces them with `?`, not drops them (`Sources/CheapshotPortable/Ledger/Ledger.swift:302-306`). The escaping here is stronger (it keeps the id recoverable via `JSON.parse`), so the behavior is right and only the wording is off.

7. **A missing `session` key is labelled as untagged (nit).** `m.session == null` (`mcp/src/server.ts:278`) treats both `null` and an absent key as untagged. Today the binary always writes the key, as `NSNull` for untagged (`Sources/CheapshotCLI/Runner.swift:288`), so the text and `structuredContent` agree. A future binary that omits the key would print `(untagged)` while the payload has no key, which reads as "no session" either way, so this is a pin rather than a defect.

## Test gaps

1. **The fake session fixture does not reconcile, and no MCP test checks that it does.** In `mcp/test/fake-bin/cheapshot:110` the session rows sum to 41205 saved, 32 runs, 32 inputs, 48010 image tokens and 6805 text tokens, against a flat 41200, 31, 31, 48000 and 6800. The both-flags fixture at `mcp/test/fake-bin/cheapshot:105` is worse: one session row of 36000 against a 41200 total. The sibling by_mode test asserts the invariant (`mcp/test/server.test.ts:130`, `sc.modes.reduce(...) === sc.saved`), but the by_session test (`mcp/test/server.test.ts:140-156`) only checks rendered strings and `sessions.length`. This is the main gap behind the review's first focus: the MCP layer cannot show that its rows total correctly because its fixture does not.

2. **The exit-2 path is untested.** `mcp/src/server.ts:268-270` says an older binary refuses the flag and the call comes back as an error, but no test drives it. The fake binary already supports `FAKE_EXIT` and `FAKE_STDERR` (`mcp/test/fake-bin/cheapshot:6, 9`), and `FAKE_NOSESSION` is the precedent for a rejected flag (`mcp/test/fake-bin/cheapshot:11, 37-41`), so a `FAKE_NOBYSESSION` branch and a test are cheap.

3. **No test of an empty or missing `sessions` array with the flag on.** The guard at `mcp/src/server.ts:276` exists so a binary that takes `--by-session` but reports no split prints nothing, and that branch has no test. The default-call test (`mcp/test/server.test.ts:133-138`) checks `modes` only; it does not assert that `sessions` is absent.

4. **`quoteSessionId` has no case for `"`, `\` or a lone surrogate.** `mcp/test/ledger-by-session.test.ts:16-27` covers a newline, C1 controls, the separators, format characters and astral format characters, but not the two characters `JSON.stringify` itself escapes, nor a lone surrogate (well-formed `JSON.stringify` escapes those). The server test does not assert that the raw id in `structuredContent` is verbatim (`mcp/test/server.test.ts:153-155` checks only `length` and the null row).

5. **An id that literally reads `(untagged)` is untested.** The quoting at `mcp/src/server.ts:278` keeps it distinct from the untagged bucket, but no fixture uses it, so the property is unpinned.

6. **The binary-side reconciliation is partial.** `Tests/CheapshotPortableTests/LedgerTests.swift:141-143` and `Tests/CheapshotCLITests/RunnerTests.swift:941` assert `saved` and `runs` only. `inputs`, image tokens, text tokens and redactions are summed by the same code (`Sources/CheapshotPortable/Ledger/Ledger.swift:263-273`) but no test compares their row sums with the flat summary.

7. **The both-flags fixture cannot catch a dropped row.** `mcp/test/fake-bin/cheapshot:105` carries a single session row, so the ordering test (`mcp/test/server.test.ts:158-164`) would still pass if a row went missing. The session-only fixture at `:110` has four rows, so only that test would notice.

## Follow-ups

1. **Make the fixture reconcile and assert it.** The smallest change is to set the by-session fixture's flat fields to the rows' sums (saved 41205, runs 32, inputs 32, image_tokens 48010, text_tokens 6805; percent stays 85), or trim a row so the sums land on the existing 41200/31/31/48000/6800. Then add `assert.equal(sc.sessions.reduce((a, s) => a + (s.saved as number), 0), sc.saved)` beside the by_mode assertion at `mcp/test/server.test.ts:130`, and do the same for runs, inputs and the token counters. Fix the both-flags fixture (`mcp/test/fake-bin/cheapshot:105`) to carry rows that add to its total, so the ordering test also guards the split.

2. **Guard the element type.** Filter `sessions` to non-null objects before mapping (`mcp/src/server.ts:275-278`), or read `m?.session`, so a malformed payload degrades to zeros or a skipped row instead of an error that loses the whole summary.

3. **Test the exit-2 path**, and decide whether the tool should retry once without the flag and return the plain summary. If it keeps erroring, say so in `mcp/README.md:33` and on the site page, the way the by_mode prose already explains an older binary (`site/src/content/docs/mcp.md:137`).

4. **Carry `saved_real` and `saved_alongside` per session**, or print the prompt_hook share under the block, so a session whose savings are text beside a pasted image is not quoted as pixels kept (`Sources/CheapshotPortable/Ledger/Ledger.swift:263-273`; `Sources/CheapshotCLI/Runner.swift:274-275`).

5. **Print a total under `by session:` or say the rows sum to the line above**, and state in the description that percentages are per row and both splits cover the same window, so mode rows and session rows are not added together (`mcp/src/server.ts:242-247, 277-280`).

6. **Add the missing tests from Test gaps 2 to 5**: an empty or missing `sessions`, the default call with no `sessions` key, `"` and `\` and a lone surrogate in `quoteSessionId`, an id that reads `(untagged)`, and a verbatim raw id in `structuredContent`.

7. **Document `by_session` properly.** The site page has a "Splitting the ledger by mode" section with an example (`site/src/content/docs/mcp.md:121-138`) and the table row (`:117`) is the only by_session mention; the README prose (`mcp/README.md:33`) covers `by_mode` only. Add the parallel section, including the older-binary refusal.

8. **Add a CHANGELOG entry under Unreleased.** `CHANGELOG.md:3` says cheapshot-mcp changes belong in this file and `CHANGELOG.md:5` has an Unreleased section; this PR has no entry. `mcp/package.json:3` stays at 0.1.4, and `CHANGELOG.md:92` says mcp stays at 0.1.4, so decide whether this ships as 0.1.4 behavior or needs a version bump.

9. **Consider tagging MCP-originated runs with `--session`.** No `--session` is passed anywhere in `mcp/src/args.ts`, so every read the server makes is untagged and lands in the `(untagged)` bucket. If the point of the split is attribution, the server's own runs cannot yet be attributed.

10. **Fix the comment at `mcp/src/server.ts:148`** to say the binary's table replaces C1 and Cf with `?`, and note the two-read race (`Sources/CheapshotCLI/Runner.swift:268, 287`) for a later binary change.

## Verdict

sound with follow-ups

This is a display-only change: it redacts and paints nothing, so it cannot hide less than main. The split it exposes is computed and tested on the binary side (`Sources/CheapshotPortable/Ledger/Ledger.swift:256-274`; `Tests/CheapshotPortableTests/LedgerTests.swift:141-143`), the only new MCP input is a schema-checked boolean, and session ids are escaped so they cannot forge a line (`mcp/src/server.ts:151-154`). The follow-ups that matter are the non-reconciling MCP fixture (Test gap 1, Follow-up 1), the unchecked element cast (risk 2), the untested exit-2 path (risk 5, Test gap 2), and the prompt_hook share hidden inside per-session `saved` (risk 4). None of them is a live defect against this binary.
