# Advisory review: PR #126, scratch path and writePrivateFile tests (CHE-165, CHE-166)

Reviewed commit: `aec61a23c82e551d338a42b05d0fd31c65d63ae5`, "tests: pin scratch paths and writePrivateFile (CHE-165, CHE-166) (#126)", 2026-12-03.
Scope: advisory only. This is not a pre-push-review and it ships nothing. It reads the commit and the current tree at origin/main `e6b98f94`. Line numbers cited as "at aec61a2" are from the commit; the rest are from the current tree. Neither test file changed after the commit (`git diff aec61a2 e6b98f94 -- Tests/CheapshotCLITests/PrivateFileWriteTests.swift Tests/CheapshotCLITests/ScratchPathTests.swift` is empty). The builder reports a `swift build` and a filtered run of the three classes on macOS; the morning review measured the `open` and `standardizingPath` behaviour quoted in risk 4 and test gap 3 with a scratch program using the same calls.

## Summary

PR #126 adds two test files and changes no source: `git diff aec61a2~1 aec61a2 --stat` lists `Tests/CheapshotCLITests/PrivateFileWriteTests.swift` (69 lines) and `Tests/CheapshotCLITests/ScratchPathTests.swift` (63 lines).

`PrivateFileWriteTests` pins `CLI.writePrivateFile` (`Runner.swift:360` at aec61a2, `Runner.swift:396` now) through four cases: a new path gets mode 0600 and the exact bytes, empty data included (`PrivateFileWriteTests.swift:26-37`); an existing path is refused with "File exists" and keeps its bytes (`PrivateFileWriteTests.swift:40-48`); a symlink to a missing target is refused and the target is not created (`PrivateFileWriteTests.swift:53-61`); a missing parent is reported as "No such file or directory" (`PrivateFileWriteTests.swift:64-68`).

`ScratchPathTests` pins the paths `allow` and `mask` build: `CLI.allowFile` (`ScratchPathTests.swift:20-24`), `CLI.scratchURL` (`ScratchPathTests.swift:28-55`), `CLI.defaultMaskURL` (`ScratchPathTests.swift:50-53`), and the constants `allowSeconds`, `maskSweepAge` and `absolutePath` (`ScratchPathTests.swift:58-61`). Every case runs against an injected `CLIIO` with a fake home (`ScratchPathTests.swift:12-16`), so nothing touches the real home, ledger or allow file.

On the first focus question, permissions: mode 0600 is proven at the unit level (`PrivateFileWriteTests.swift:31`, `:36`, `:47`) and end to end on the production paths (`MaskTests.swift:262`, `:268` for a mask at `--out` and at the default folder; `StripMetadataTests.swift:222-223` for the allow copy in a 0700 folder). That is real proof, with the umask caveat in risk 2.

On the second focus question, no symlink following: the refusal is proven, but the mechanism is not. The file says so itself (`PrivateFileWriteTests.swift:4-7`, `:50-52`): `O_CREAT|O_EXCL` alone already refuses a symlink at the path, so all four cases pass with `O_NOFOLLOW` removed. At aec61a2 the flags were inline in the call (`Runner.swift:361` at aec61a2), so no test could see the flag set. The current tree moved them into `CLI.privateFileFlags` (`Runner.swift:392`) and added `PrivateFileFlagsTests` (`PrivateFileFlagsTests.swift:18-24`, `:29-47`, `:51-61`) in b6960e0 (#138), which closes that gap. At the commit under review the claim rested on the doc comment only (`Runner.swift:358-359` at aec61a2).

On cleanup: both classes remove what they create (`PrivateFileWriteTests.swift:17`); `ScratchPathTests` creates nothing at all, since every function it calls only computes a URL (`Runner.swift:312-315`, `:475-485`).

The builder reports that `swift test --filter 'CheapshotCLITests\.(PrivateFileWriteTests|ScratchPathTests|PrivateFileFlagsTests)'` executed 11 tests, 0 failures (4, 4 and 3 tests in the three classes). These suites are macOS-only in CI (`ci.yml:46`, `:58`; the Windows job builds only `CheapshotPortable`, `ci.yml:166-168`).

## Correctness risks

1. **Dropping `O_NOFOLLOW` would not fail any test at this commit.** Every case in `PrivateFileWriteTests` passes with `O_CREAT|O_EXCL` alone: a symlink at the destination returns EEXIST either way (`PrivateFileWriteTests.swift:57`), which the header states (`PrivateFileWriteTests.swift:4-7`, `:50-52`). At aec61a2 the flag set existed only inside the call (`Runner.swift:361` at aec61a2), so no test pinned it. The current tree fixes this (`Runner.swift:392`, `PrivateFileFlagsTests.swift:18-24`, `:29-47`), but at the commit being reviewed the "no symlink following" claim was documented, not tested.

2. **The 0600 assertion depends on the process umask.** The tests read the mode of the file the call created (`PrivateFileWriteTests.swift:31`, `:36`, `:47`; `MaskTests.swift:262`, `:268`; `StripMetadataTests.swift:222`). Under a umask of 077, a request for 0644 also lands at 0600, so the assertions pass with the mode argument loosened. No class sets umask, and the mode is not exposed as a constant the way the flags are. macOS defaults to 022, so this is latent rather than live.

3. **Exact libc error strings are pinned.** `PrivateFileWriteTests.swift:45`, `:57` and `:66` compare against "File exists" and "No such file or directory" verbatim. Those come from `strerror` (`Runner.swift:400`), so a libc or locale change breaks the test without a code change. CI runs these suites on macOS only (`ci.yml:46`, `:58`), where the messages are English, so the exposure is small; a Windows run, where UCRT localises `strerror`, would make it larger.

4. **`absolutePath` is pinned on one lexical case.** `ScratchPathTests.swift:61` asserts `/a/./b/../c.png` becomes `/a/c.png`. `/a` does not exist, so the test exercises the lexical branch only. It does not pin the relative-path branch (`Runner.swift:426`), what a leading tilde does (it is not expanded: `~/x` is joined to the working directory, measured), or the `/private` handling the hook depends on: `standardizingPath` strips a leading `/private` (`/private/tmp/x` becomes `/tmp/x`, measured), while Read may pass `/private/tmp/...`, so the hook also tries the path with that prefix removed (`plugin/hooks/cheapshot-read.sh:516-518`, `:552`). That pairing is pinned only from the shell side (`plugin/tests/test-hook.sh:319-327`). A change that stopped `absolutePath` stripping `/private` would keep `ScratchPathTests` green.

5. **The scratch folder's privacy is proven elsewhere, not by this file.** `scratchURL` builds a path and creates nothing (`Runner.swift:475-485`), so `ScratchPathTests` proves naming only. The folder's 0700 mode and its refusal of loose permissions or a symlink are pinned by `StripMetadataTests.swift:223`, `:227-236` and `MaskTests.swift:338-357` (symlink), `:361-387` (loose permissions), `:396` (0700); refusal of a folder another user owns has no test. The split is reasonable, but `ScratchPathTests` on its own is not evidence that a scratch copy lands somewhere private.

6. **The short-write path is unpinned and reports the wrong cause.** `writePrivateFile` unlinks and returns "short write" when `write` does not report `data.count` (`Runner.swift:403`), and a write error (-1) lands in the same branch with the same text. No test reaches it because a single write to a regular file completes. The behaviour is fail-closed (the file is removed), so it is not a leak, but the message is imprecise and nothing pins it.

## Test gaps

1. **No umask control.** Nothing sets umask around the mode assertions (`PrivateFileWriteTests.swift:26-37`; `MaskTests.swift:257-268`), so risk 2 stays invisible.

2. **A symlink whose target exists is never written through.** The symlink case uses a dangling link (`PrivateFileWriteTests.swift:53-61`), which is the more dangerous one, but the case `O_NOFOLLOW` exists for is a link to a real file. Neither is exercised through `writePrivateFile` with a live target.

3. **A directory at the destination is untested.** `writePrivateFile` refuses anything already at the path (`Runner.swift:399-400`), and only a regular file (`PrivateFileWriteTests.swift:40-48`) and a dangling link (`:53-61`) are pinned. A directory there is refused with EEXIST, "File exists" (measured with the same `open` flags), and has no case.

4. **`absolutePath` has one test only.** No test covers a relative path (`Runner.swift:426`), a leading tilde, a trailing slash, or a path under `/private` (`ScratchPathTests.swift:61`).

5. **`scratchURL` has no case for a source with no extension or a non-png extension.** The copy is always `.png` (`Runner.swift:484`), and the tests use `.png` and `.tar.gz` sources only (`ScratchPathTests.swift:29`, `:48`). A HEIC or a PDF name goes through the same path with no test.

6. **A stem that sanitises to empty or to leading underscores is unpinned.** The sanitising map replaces every disallowed scalar (`Runner.swift:480`), so a name of only punctuation becomes `_` repeats and the copy name starts with `_`. No case covers it.

7. **The random suffix length is not pinned.** The suffix is one to eight hex digits (`Runner.swift:483`) and the regex accepts any non-empty run of them (`ScratchPathTests.swift:33-34`), so a suffix that became a constant would still pass; only a collision test would catch it.

8. **Cleanup failures are swallowed.** `tearDownWithError` uses `try?` (`PrivateFileWriteTests.swift:17`), so a per-test directory under the real `NSTemporaryDirectory` (`PrivateFileWriteTests.swift:12-14`) that could not be removed leaves no trace.

9. **Nothing pins that `scratchURL` does not create the folder.** A future change that created it with default permissions would keep `ScratchPathTests` green (`Runner.swift:475-485`).

10. **The short-write branch has no test** (`Runner.swift:403`), as in risk 6.

## Follow-ups

1. Keep `PrivateFileFlagsTests` as the proof for `O_NOFOLLOW` (`PrivateFileFlagsTests.swift:18-24`); it is already in the tree, so nothing is owed for this PR's scope.

2. Make the 0600 proof umask-independent. Set umask 077 around the mode assertions, or expose the mode the way `privateFileFlags` is exposed (`Runner.swift:392`) and assert it directly.

3. Assert errno or a substring instead of the exact `strerror` text (`PrivateFileWriteTests.swift:45`, `:57`, `:66`), or keep the exact text and record that these suites are macOS-only (`ci.yml:46`, `:58`).

4. Extend `ScratchPathTests` to the relative-path branch and a `/private` path, mirroring `plugin/tests/test-hook.sh:319-327` in Swift.

5. Add a symlink-to-existing-target case and a directory-at-destination case to `PrivateFileWriteTests` (gap 2 and gap 3).

6. Make cleanup fail loudly, for example by asserting removal in `tearDownWithError` (`PrivateFileWriteTests.swift:17`), so a leaked directory is visible.

7. Pin the `--out` folder's mode, or state that the folder is the caller's (`Runner.swift:507-508`), since `createDirectory` with `.posixPermissions: 0700` (`Runner.swift:522-523`) applies only on creation and does not repair an existing folder.

## Verdict

sound with follow-ups

The tests do what they claim for the observable contract: a new file lands at 0600 with the exact bytes, an existing path or a symlink is refused and left alone, a missing parent is reported, and the scratch paths and constants are pinned against drift. The one claim the commit cannot prove on its own is that the refusal comes from `O_NOFOLLOW` rather than `O_EXCL`, which the file states plainly and which b6960e0 (#138) later closed with `PrivateFileFlagsTests`. The follow-ups are the umask guard, the libc-string brittleness, the thin coverage of `absolutePath` and `scratchURL` edge cases, and the silent cleanup. None of them lets a secret reach a wider audience or a copy land in the wrong place.
