# Review of PR #51: `#if os(macOS)` guards in place of `canImport(AppKit)` (CS-12, CHE-43)

Advisory review of squash commit `ed9bbe3`, merged. Nothing in this document ships code; no source
or test file was changed. Read with `git log -p -1 ed9bbe3`, plus the current tree at `e6b98f94`. File:line citations are current-tree lines unless they
say otherwise; the build and its local checks were run by the builder.

**Scope.** The two guard swaps in `ImageLoader` and `PDFSource`, the matching test guard and
`Package.swift` comment, the new `canImport(AppKit)` grep added to `scripts/check-ios-core.sh`, its
self-test, and whether the guard fails closed on a regression.

**TLDR:** No `canImport(AppKit)` is left in Sources, Tests or Package.swift, the grep guard fails
closed on a match, an error or a missing grep, and the iOS path is kept through the unchanged
`#elseif canImport(UIKit)`. The only behavior change is on Mac Catalyst, which nothing builds; the
guard matches the literal token, so a bare `import AppKit` in a shared source file is caught only by
the post-merge iOS build.

## Summary

The commit replaces `#if canImport(AppKit)` with `#if os(macOS)` at ImageLoader.swift:9 and
ImageLoader.swift:118 (the fallback guard), and at PDFSource.swift:6 and PDFSource.swift:205
(current tree; the fallback guard was line 107 and the font guard line 183 in the commit). The
UIKit branch is unchanged: PDFSource.swift:207 still selects UIFont for iOS, and the image loader's
fallback returns nil off macOS (ImageLoader.swift:127-129). The matching test guard follows at
ImageLoaderTests.swift:12 and ImageLoaderTests.swift:178 (line 114 in the commit), and the
Package.swift:26 comment now names
`os(macOS)`. LegacyCLI.swift:14 adds a header comment only; no code line in it changes.

The new guard greps `canImport(AppKit)` across Sources, Tests and Package.swift and fails closed:
only grep's "no match" (1) passes, and a match (0) or any other exit stops the run
(check-no-canimport-appkit.sh:11-15). In the current tree the guard is extracted from
check-ios-core.sh and called at check-ios-core.sh:21, before any Xcode step, and it also runs on
every pull request from ci.yml:236-237 in the ubuntu `checks` job, where no Xcode is needed. The
same grep on the current tree finds nothing in Sources, Tests or Package.swift (rc 1); only
comments in scripts/ and CHANGELOG.md:170 mention the token.

So the guard does fail on a regression, and it does so before merge. The iOS build itself moved off
pull requests to post-merge, daily and manual runs (ios-core.yml:4-19, CHE-182), so the grep is now
the only PR-time protection against an AppKit guard regression. The design is coherent for macOS
and iOS: macOS keeps the AppKit paths, iOS keeps the UIKit path, and the guard stops the wrong token
from returning.

## Correctness risks

1. **The Catalyst behavior change is correct but untested (low).** On Mac Catalyst `canImport(AppKit)`
   is true but `os(macOS)` is false, so PDFSource.swift:6 now takes the UIKit branch and
   ImageLoader.swift:118 returns nil at ImageLoader.swift:127-129. That is the intended fix for
   both: on Catalyst AppKit is importable but not usable (check-no-canimport-appkit.sh:2), so the
   old guard compiled NSImage and NSFont code that Catalyst cannot use, and no working SVG
   fallback is lost. Catalyst now matches iOS, which has no fallback either (the doc comment above
   ImageLoader.swift:118). Nothing builds Catalyst today: Package.swift:46 declares only `.macOS(.v13)` and
   `.iOS(.v17)`, and ios-core.yml:36-46 builds the iOS scheme only, so the change the PR exists to
   make is not exercised by CI.

2. **The grep matches comments, not just guards (low).** check-no-canimport-appkit.sh:11 scans for
   the literal string, so a comment that mentions `canImport(AppKit)` trips it. The commit had to
   rewrite Package.swift:26 for that reason; a new source comment such as "never canImport(AppKit)"
   would fail CI with a message (check-no-canimport-appkit.sh:14) that reads as if a guard came
   back.

3. **A bare `import AppKit` in a shared source file is not caught at PR time (medium).** The guard
   only looks for `canImport(AppKit)`. An unguarded `import AppKit` in CheapshotCore would pass it.
   Sources/CheapshotCLI/Runner.swift:2 has a bare `import AppKit`, which is correct because the CLI
   targets are macOS only (Package.swift:43-44), but the grep cannot tell a macOS-only target from
   CheapshotCore. The iOS build catches that mistake only after merge (ios-core.yml:4-19).

4. **The guard's scope is the literal token (low).** `#if canImport( AppKit )` with spaces would
   slip past check-no-canimport-appkit.sh:11, and so would a compiled file outside Sources or Tests.
   Neither exists today.

## Test gaps

1. **No Catalyst build or test.** The PR's stated purpose is Catalyst correctness, but the only
   build matrix is macOS and iOS (Package.swift:46; ios-core.yml:36-46). The `os(macOS)` guard at
   ImageLoader.swift:118 and PDFSource.swift:6 is never compiled for Catalyst, so the UIKit branch
   at PDFSource.swift:207 is not proven there.

2. **The self-test never runs the real grep on a real offender.** Every guard case drives a fake
   grep exit code (test-check-ios-core.sh:35-43, 131-138); the real-grep path is only asserted to
   pass. A case that plants a temporary file containing `canImport(AppKit)` and points the guard at
   it would prove the real match path fails.

3. **grep exit 127 is handled but not tested.** The fail-closed `*)` branch covers a missing grep
   (check-no-canimport-appkit.sh:15), but the cases cover only 0, 2 and 1
   (test-check-ios-core.sh:132-137). A `FAKE_GREP_RC=127` case would pin it.

4. **No check for an unguarded `import AppKit` in CheapshotCore.** The grep at
   check-no-canimport-appkit.sh:11 does not look at bare imports, and Sources/CheapshotCLI/Runner.swift:2
   shows bare imports are normal in macOS-only targets, so only the iOS build can catch one.

## Follow-ups

1. Widen the PR-time guard so it also flags `import AppKit` inside CheapshotCore, either by scanning
   Sources/CheapshotCore for that import and checking it sits in an `os(macOS)` block, or by running
   the iOS build on pull requests that change Sources. The current split leaves a bare import to be
   caught after merge (ios-core.yml:4-19).

2. Make the grep tolerant of whitespace and comments: match the prefix `canImport(AppKit` and skip
   comment-only lines, or keep the literal match but say in the message that a comment mention also
   trips it (check-no-canimport-appkit.sh:11-15).

3. Add self-test cases for grep exit 127 and for a real offending file, so the fail-closed branches
   and the real match path are proven rather than inferred (test-check-ios-core.sh:131-138).

4. Decide whether Catalyst matters. If it does, add a Catalyst build to the iOS workflow; if it does
   not, say in the doc comment above ImageLoader.swift:118 that Catalyst, like iOS, has no SVG
   fallback.

5. The LegacyCLI.swift:14 comment is unrelated to the guard change but harmless; it pairs with the
   planned deletion of that file and PipelineParityTests after v0.7.0.

## Verdict

sound with follow-ups

The guard conversion is correct for macOS and iOS, no `canImport(AppKit)` remains in Sources, Tests
or Package.swift, and the new grep fails closed on a regression before merge. The follow-ups are a
narrow guard that misses a bare `import AppKit` in shared sources, a comment false positive, an
untested Catalyst path, and two missing self-test branches.
