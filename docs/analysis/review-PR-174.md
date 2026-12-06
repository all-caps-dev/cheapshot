# Advisory review: PR #174, the no-known-size oversize text read message (CHE-354)

Reviewed commit: `e7451d41c29b3e1dc097f4609035218ce86ec51e`, "Say "over the 50 MB limit" when an oversize text read has no known size (CHE-354) (#174)", 2026-12-05.
Scope: advisory only. This is not a pre-push-review and it ships nothing. Tree: reviewed commit `e7451d41` (parent `532d4580`) plus current tree origin/main `6f0ac742`. Every line number below is a current-tree (`6f0ac742`) line. The reviewed code in `Pipeline.swift` is unchanged since `e7451d41`; a later commit replaces one doc-comment line with three at `Pipeline.swift:617-619`, which leaves the error enum at `Pipeline.swift:288-318` where it was and moves the read two lines down (the nil throw was line 795 at `e7451d41`, it is 797 now). `PipelineTests.swift` gained an unrelated 20-line test at line 98 after `e7451d41`, so the test lines cited here are 20 higher than at `e7451d41`; `RunnerTests.swift` gained one line at line 23, so its lines are one higher. `CHANGELOG.md:88` is the current-tree line (79 at `e7451d41`). No source or test file was changed by this review.

## Summary

PR #174 changes `Pipeline.ReadError.textTooLarge(bytes:)` from `Int` to `Int?` (`Pipeline.swift:299`). The known-size path still carries the attribute size and prints it unchanged (`Pipeline.swift:789-790`, `313-314`); the bounded read that catches a file which grew after the size check, or a link to a device, now throws the case with `nil` (`Pipeline.swift:796-797`), and the description prints `text file too large (over the 50 MB limit); use cheapshot --text` for that case (`Pipeline.swift:314-315`). The endless-source test now expects the nil payload and the exact new message (`PipelineTests.swift:635-636`), and the CHANGELOG records the public payload change (`CHANGELOG.md:88`).

The change is narrow and does what the commit says. The known-size message is byte-identical to main's, the nil case replaces a fabricated 51 MB figure with an accurate lower-bound statement, and no redaction code is touched, so the change cannot mask less than main. The one compatibility concern is the public `Int?` payload; the remaining items are low-value test coverage, not defects. Nothing in the change makes output less safe.

## Correctness risks

1. **The public payload changed from `Int` to `Int?`, a source-breaking API change.** `Pipeline.ReadError` is public and `textTooLarge(bytes:)` is a public case (`Pipeline.swift:299`). External code that matches `case .textTooLarge(let bytes)` and uses `bytes` as an `Int` stops compiling. The CHANGELOG names the break (`CHANGELOG.md:88`), and no in-repo caller reads the payload as `Int` outside the description (`Pipeline.swift:309`) and the tests, so the repository itself is fine. The risk is to downstream consumers of CheapshotCore.

2. **The nil message drops the one size fact the code does know.** The bounded read stops at `textFileLimit + 1` bytes (`Pipeline.swift:796-797`), so the file is known to be at least 50 MB plus one byte, yet the message states only "over the 50 MB limit" (`Pipeline.swift:314-315`). This is the stated intent (the true size is unknown), but a user diagnosing a growing log gets no number. Not a defect; a deliberate precision loss.

3. **The rounded limit is baked into both message forms.** `mb(Pipeline.textFileLimit)` rounds up (`Pipeline.swift:311-313`), so a future non-whole-number cap would be stated rounded in the nil form as well (`Pipeline.swift:314`). This is pre-existing rounding behavior, unchanged for the known-size form and inherited by the new nil form. Not introduced by this PR.

4. **The nil branch covers more than one cause.** Any oversize file the attribute check did not catch reaches the nil throw (`Pipeline.swift:797`): a link to a device (size 0), a file that grew after the check (`Pipeline.swift:792-797`), and a file whose attributes could not be read at all (`attributesOfItem` returns nil at `Pipeline.swift:780`, so the check at `Pipeline.swift:789` is skipped) that the bounded read then finds over the cap. The message is accurate for each ("over the limit") but does not say which happened. A coarser diagnosis, not wrong behavior.

5. **The change cannot mask less than main.** Only the error description (`Pipeline.swift:309-315`) and the throw payload (`Pipeline.swift:797`) change; no redaction path is modified. For a non-nil payload the `over` expression is `"\(mb($0)) MB, limit \(limit) MB"`, the same text main produced from `mb(bytes)` and `mb(textFileLimit)` (`Pipeline.swift:313-314`). Every existing expected message and every redaction test is untouched.

## Test gaps

1. **Struck in review (false): "the nil path is untested on Windows".** The test that pins the nil payload and the exact message (`PipelineTests.swift:627-638`) does sit inside `#if !os(Windows)`, but `CheapshotCoreTests` and `CheapshotCore` are Apple-only targets that the manifest leaves out on Windows (`Package.swift:18-33`), and the file says it runs on macOS and the iOS Simulator (`PipelineTests.swift:5`). `Pipeline` never builds on Windows, so there is no Windows nil path to test; the message is pinned on every platform that has it (`PipelineTests.swift:636`).

2. **The dispatch path is not tested with an endless source (low value).** `testAnEndlessSourceStopsAtTheCap` calls `readTextFile` directly (`PipelineTests.swift:633`), not `Pipeline.read(path:)`. The dispatcher's catch matches only the `unreadableText` case (`Pipeline.swift:750-753`), so no `textTooLarge` payload, nil or not, can reach the image decoder, and `testTextFileOverTheCapIsRefused` already pins through `Pipeline.read(path:)` that an oversize text file is refused and not decoded as an image (`PipelineTests.swift:598-604`). Only the nil payload through `read(path:)` is unpinned.

3. **The CLI rendering of the nil message is untested.** `testTextFileOverTheCapIsAnErrorEntry` covers only the known-size path (`RunnerTests.swift:132-144`). `Runner.swift` puts `\(error)` into the JSON entry and stderr (`Runner.swift:676-678`). No CLI test feeds a device or a grown file, so the nil wording is pinned only at the Pipeline layer.

4. **The "grew after the size check" case is proxied, not directly tested.** The device link reaches the same nil throw (`PipelineTests.swift:630-638`, `Pipeline.swift:797`), but the regular-file growth path named in `CHANGELOG.md:88` is never exercised. The shared branch makes this low value, but the scenario the commit describes is not itself pinned.

5. **The attribute-failure path is untested.** When `attributesOfItem` returns nil (`Pipeline.swift:780`), the size check is skipped and the bounded read decides. No test forces that state, so the route from a nil attributes result to the nil throw (`Pipeline.swift:797`) is unpinned.

## Follow-ups

1. Optional: a `Pipeline.read(path:)` assertion on the device link next to `PipelineTests.swift:630-638`, to pin the nil payload through the dispatcher too (`Pipeline.swift:750-753`). Low value: the catch cannot match `textTooLarge`, and the known-size case is already pinned through `read(path:)` (`PipelineTests.swift:598-604`).
2. Optional: a CLI test with a device link so the nil message is pinned end to end (`RunnerTests.swift:132-144`).
3. If downstream consumers matter, note that no shape here is fully source-compatible. A separate case would keep `textTooLarge(bytes: Int)` intact, but adding any case to the public `ReadError` (`Pipeline.swift:288`) still breaks downstream exhaustive `switch` statements, since `Package.swift` builds `CheapshotCore` from source without library evolution; and a plain `Int` payload has no honest value for the unknown-size read. The CHANGELOG already documents the break (`CHANGELOG.md:88`), so leaving the `Int?` change as shipped is reasonable.

(Struck in review: a Windows-only description test, since `CheapshotCore` does not build on Windows (`Package.swift:18-33`); and a `readTextFile` doc-comment note, since the case's own doc comment already says `bytes` is nil when only the bounded read found the file over the cap (`Pipeline.swift:296-298`), and the `readTextFile` comment links to that case (`Pipeline.swift:770`).)

## Verdict

sound with follow-ups.

The change does what the commit says: the known-size message is unchanged, the nil case now says "over the 50 MB limit" instead of a fabricated 51 MB, and no redaction path is touched, so it cannot mask less than main. The one real compatibility risk is the public `Int?` payload change, which `CHANGELOG.md:88` documents. The follow-ups are optional low-value tests for the dispatch and CLI paths, not fixes.
