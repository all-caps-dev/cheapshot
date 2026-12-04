# Review: PR #21, hook fails closed on images when OCR fails

Advisory review of merged commit 7a4ad226 (PR #21, NOV-160). Nothing ships from it. No source or test file was changed. All citations are file:line at 7a4ad226 unless marked otherwise; "current tree" means origin/main 566127e3. Revised in the morning Claude review: the hook-timeout risk (6), test gap 9, follow-up 9 and the current-tree notes are the reviewer's, and the only measurement is the reviewer's run of the e6b98f94 binary on a Mac where Vision hangs.

## Summary

The commit makes the Read hook deny an image Read in every mode when the OCR run fails: missing jq, missing binary, a non-zero exit, empty, truncated or non-JSON output, or a `results` value that is not an array (`plugin/hooks/cheapshot-read.sh:36-54`, `156-176`, `286-294`). It reads `ocr_status` and `retried` and passes an empty image as pixels only when the binary reports `"empty"` with `retried` false, text `""`, and `screenshot_like` false or absent (`plugin/hooks/cheapshot-read.sh:298-333`). It resolves a relative path against `.cwd` for the binary run, the existence checks, the printed commands and the allowlist, and sends a dash path after `--` (`plugin/hooks/cheapshot-read.sh:56-62`, `141-154`, `269-290`). PDFs keep the old fail-open default (`plugin/hooks/cheapshot-read.sh:270-283`, `326-333`). The hook test file grows to cover the new branches (`plugin/tests/test-hook.sh`).

Focus answer: yes, one. An OCR run that hangs or runs long lets the raw image through in every mode, strict included (risk 6). At 7a4ad226 the binary has no time limit on a Vision read, and `plugin/hooks/hooks.json:10` gives the hook 120 s with no `onFailure` setting; Claude Code cancels a PreToolUse command hook at its timeout and then runs the tool call anyway ([Claude Code hooks reference, "Timeouts"](https://code.claude.com/docs/en/hooks#timeouts)). The hook never gets to deny. CHE-144 (#68) and CHE-201 (#109) closed this later on main. Among the failures the binary does report, none lets the image through. A screenshot that is empty after the retry, an unknown or malformed status, and a legacy binary's empty read are all denied in both modes (`plugin/hooks/cheapshot-read.sh:334-352`; tests `plugin/tests/test-hook.sh:337-348`, `349-360`, `388-402`). The other fail-open is not a reported failure: when the binary classifies an image as not screenshot-like, it reports `"empty"` with `retried` false and `screenshot_like` false or absent, and the hook treats that as a textless photo and passes the pixels (`plugin/hooks/cheapshot-read.sh:302-304`, `321`, `330-333`). That classification can be wrong for an image that does hold text, so pixels reach the model with no redaction. The limit is documented (`plugin/hooks/cheapshot-read.sh:22-24`; `site/src/content/docs/claude-code.md:74-77`).

## Correctness risks

### 1. The blank photo pass is a fail-open, and the binary's classifier can be wrong

For an image the binary marks not screenshot-like, an empty read is reported as `ocr_status` `"empty"`, `retried` false, `screenshot_like` false or absent, and the hook passes the pixels (`plugin/hooks/cheapshot-read.sh:302-304`, `321`, `330-333`). The binary never retries such an image (`Sources/CheapshotCore/OCR/OCR.swift:113-118`, `130-136`), so a cold-start OCR miss on a photo, a JPEG scan, a screenshot with a busy background, or any image under 200 px on a side is indistinguishable from a textless photo.

The small-image case is the sharpest. `isScreenshotLike` returns false for any image under 200 px on a side (`Sources/CheapshotCore/OCR/OCR.swift:133-136`), and `Tests/CheapshotCoreTests/OCRRetryTests.swift:119-125` asserts a 199x800 image is never screenshot-like, yet a 199 px crop of a dialog can hold text. The hook header names photos and JPEG scans only (`plugin/hooks/cheapshot-read.sh:22-24`), and the docs call a small image textless (`site/src/content/docs/claude-code.md:62`), so the small-crop case is called out nowhere.

Current tree: later work narrowed this. CHE-34 (#91) retries an empty read that ran cold on any image, whatever the classifier says (`Sources/CheapshotCore/OCR/OCR.swift:317` at 566127e3). Every read now runs the fast probe, a first pass that leaves the probe's text unread counts as thin and is retried (`OCR.swift:309`, `:269` at 566127e3), and the hook refuses the blank pass when `thin` is true (`plugin/hooks/cheapshot-read.sh:817` at 566127e3). What is left is a warm empty read of a non-screenshot-like image on which the fast probe also finds nothing (read, not measured: Vision does not run on the reviewer's Mac).

### 2. An absent `screenshot_like` is treated as a photo

The blank branch accepts a result with no `screenshot_like` key (`plugin/hooks/cheapshot-read.sh:302-304`, `321`), and `plugin/tests/test-hook.sh:413-415` asserts that such a result passes. v0.6.0 always emits the field (`Sources/CheapshotCLI/Runner.swift:518-524`), so the lenient branch only matters for a dev or future binary. For such a binary every empty read is treated as a photo, a fail-open on an ambiguous signal. Requiring the key, or denying when it is absent, would fail closed without changing v0.6.0.

### 3. A thin pass that is not retried is sent without a warning

When a cold pass drops lines but the retry gate does not fire (the image is not screenshot-like, or the fast probe returns fewer than 5 lines), the binary keeps the short pass and reports `ocr_status` `ok`, `retried` false (`Sources/CheapshotCore/OCR/OCR.swift:113-118`; `Tests/CheapshotCoreTests/OCRRetryTests.swift:59-62`). The hook sends the text with no flag, because the flag only fires for retried, blank_retried, unknown, or an empty `ocr` value (`plugin/hooks/cheapshot-read.sh:355-364`). The model can act on incomplete text with no warning. This is a fidelity risk, not a pixel leak. The current tree covers it: the binary's `thin` field came with CHE-227 (#107), and the hook flags it like `retried` since CHE-248 (#156) (`plugin/hooks/cheapshot-read.sh:872` at 566127e3). At 7a4ad226 it is open.

### 4. The missing-file pass has a check-then-use window

A missing image is let through when the binary says `no such file` and the file exists neither at `$path` nor at `$rpath` (`plugin/hooks/cheapshot-read.sh:104-113`). The existence check and the Read are separate, so a file created in between passes unredacted. The window is small and is documented (`plugin/hooks/cheapshot-read.sh:110-111`).

### 5. The docs call a small image textless, which is not always true

The docs list a small image among the cases where there is nothing to redact (`site/src/content/docs/claude-code.md:62`), while the known-limit paragraph names only a photo or a JPEG scan (`site/src/content/docs/claude-code.md:74-77`). `CHANGELOG.md:9` repeats the small-image claim. A small crop with text that OCR misses passes as pixels, so the docs overstate the guarantee.

The current tree keeps both passages word for word (`site/src/content/docs/claude-code.md:63-64`, `:95-98` at 566127e3). Since CHE-34 the known-limit paragraph is also stale the other way: a photo or scan whose text Vision drops on a cold start is now retried (risk 1, current tree), so the docs now overstate that leak.

### 6. A hook that times out lets the raw image through, in every mode

At 7a4ad226 the binary puts no time limit on a Vision read: `Sources/CheapshotCore/OCR/OCR.swift:98-109` runs the accurate pass and, when they can change the answer, the fast probe and a second accurate pass, each with no deadline, and its own comment puts a cold pass at 25 to 41 s (`OCR.swift:71-72`). The hook waits on the binary with no deadline either (`plugin/hooks/cheapshot-read.sh:272`, `287-290`), and a PDF runs a probe and then the full read of up to 20 pages. `plugin/hooks/hooks.json:10` sets a 120 s timeout and no `onFailure`. Claude Code cancels a PreToolUse command hook at its timeout, discards its output and runs the tool call through the normal permission flow ([hooks reference, "Timeouts"](https://code.claude.com/docs/en/hooks#timeouts)). So a Vision read that hangs, or a slow cold start plus a retry or a slow scanned PDF that passes 120 s, sends the raw file to the model, even with `CHEAPSHOT_STRICT=1`. The deny branches the commit adds never run.

This is the focus question's answer, and the commit's own claim ("denies an image Read in every mode when OCR fails") does not hold for it. It was real: CHE-144 (#68) names this exact fail-open in its commit message and added a hook-side budget with an "ask" answer. CHE-201 (#109) then gave the binary a 25 s read budget (`OCR.swift:47` at 566127e3) and cut the hook's budget to 30 s (`plugin/hooks/cheapshot-read.sh:57` at 566127e3). Measured on the current tree, on a Mac where Vision never answers: the e6b98f94 binary stops a read of a plain 150x150 or 800x600 PNG after about 25 s and exits 1 with "the read used up its 25 s budget", which the hook denies. One gap remains on main: `plugin/hooks/hooks.json` at 566127e3 still has no `"onFailure": "block"`, so a hook that crashes (a non-zero exit) or is killed still lets the Read run.

## Test gaps

### 1. No hook test treats a small image as text-bearing

The passing fixture is a photo (`plugin/tests/test-hook.sh:326-330`), and the small-image classifier is tested only at the binary (`Tests/CheapshotCoreTests/OCRRetryTests.swift:119-125`), so the hook consequence of a small crop with missed text is asserted nowhere.

### 2. The allowlist match through `.cwd` is untested

The allowlist branch that matches a relative path against `$rpath` (`plugin/hooks/cheapshot-read.sh:196-197`) is tested only through `$PWD` (`plugin/tests/test-hook.sh:481-485`). The `.cwd` tests cover the missing-file deny, the binary argv and the printed mask command (`plugin/tests/test-hook.sh:495-514`), not an allow entry matched through `.cwd`.

### 3. No strict-mode test for a missing image

The missing-file pass is gated on `strict != 1` (`plugin/hooks/cheapshot-read.sh:104`) and falls through to the strict deny (`plugin/hooks/cheapshot-read.sh:126-128`). `plugin/tests/test-hook.sh:493-494` covers default mode, and `plugin/tests/test-hook.sh:543` covers a strict binary failure with no stderr, which takes a different branch.

### 4. No strict-mode test for a missing binary on a PDF

`plugin/hooks/cheapshot-read.sh:165-169` denies a PDF Read in strict mode when the binary is missing. `plugin/tests/test-hook.sh:550` covers a missing binary on an image, and `plugin/tests/test-hook.sh:548` covers the PDF page cap.

### 5. The no-jq image regex is tested for three extensions only

The raw-JSON image pattern (`plugin/hooks/cheapshot-read.sh:47`) is tested only for `.png`, `.PNG` and `.JPEG` (`plugin/tests/test-hook.sh:557`, `563`, `568`, `580`). The parsed-path extension loop covers every type (`plugin/tests/test-hook.sh:78-84`), but the raw-JSON path does not, so a typo for webp, gif, heic, heif, tif, tiff or bmp would go unnoticed.

### 6. No test for a non-object result beside a text-bearing result

The `ocr` jq filter errors on a non-object result, `ocr` becomes empty, and with text present the hook flags (`plugin/hooks/cheapshot-read.sh:315-324`, `360-363`). `plugin/tests/test-hook.sh:399-401` covers wrong field types, not a non-object result beside one that carries text.

### 7. No test for a `.cwd` with a trailing slash

`plugin/hooks/cheapshot-read.sh:62` builds `${cwd}/$path`, which doubles the slash when `.cwd` ends in `/`. The binary standardizes the path it stores (`Sources/CheapshotCLI/Runner.swift:300`), so an allow entry would not match `alt="$rpath"` (`plugin/hooks/cheapshot-read.sh:196-197`). No test covers that.

### 8. No test for a dangling symlink

For a dangling symlink, `-e` is false and `-L` is true (`plugin/hooks/cheapshot-read.sh:104-105`), so the missing-file pass is skipped and the image is denied. Fail-closed, untested.

### 9. No test for a binary run that outlasts the hook timeout

Nothing in `plugin/tests/test-hook.sh` at 7a4ad226 drives a fake binary that sleeps past the 120 s in `plugin/hooks/hooks.json:10`, and the hook has no deadline of its own to test (`plugin/hooks/cheapshot-read.sh:272`, `287-290`), so risk 6 had no test. The current tree pins the hook budget against the binary's (`plugin/hooks/cheapshot-read.sh:52-57` at 566127e3 names VisionGateTests); no test covers a hook that crashes, which `hooks.json` still lets through.

## Follow-ups

1. Decide what is left of the small-image case in the binary, not the hook. CHE-34 (#91) already retries a cold empty read on any image, and the thin check runs on every read (risk 1, current tree). What remains is a warm empty read on which the fast probe also finds nothing; the options are a retry of every empty read under 200 px, a lower size gate, or a distinct status for an unverified empty (`Sources/CheapshotCore/OCR/OCR.swift:133-136`; `Tests/CheapshotCoreTests/OCRRetryTests.swift:119-125`; `OCR.swift:316-321`, `:340-343` at 566127e3).
2. Require `screenshot_like` to be present for the blank pass, or deny when it is absent (`plugin/hooks/cheapshot-read.sh:302-304`; `plugin/tests/test-hook.sh:413-415`). v0.6.0 always emits it (`Sources/CheapshotCLI/Runner.swift:518-524`). Still open: the current tree accepts an absent key (`plugin/hooks/cheapshot-read.sh:817` at 566127e3).
3. Correct the docs: add a small crop to the known limit, or narrow the safe-case list (`site/src/content/docs/claude-code.md:62`, `:74-77`; `CHANGELOG.md:9`). Both passages are unchanged on main (`site/src/content/docs/claude-code.md:63-64`, `:95-98` at 566127e3), and the known limit there should also say that a cold empty read is now retried on any image (CHE-34).
4. Normalize `.cwd` before building `rpath`, by stripping a trailing slash or standardizing it the way `cheapshot allow` does (`Sources/CheapshotCLI/Runner.swift:300`), so the allowlist match at `plugin/hooks/cheapshot-read.sh:196-197` works when `.cwd` ends in `/`. The same construction is at `plugin/hooks/cheapshot-read.sh:115` at 566127e3. A miss denies, so this is availability, not a leak.
5. Give the missing-file pass its own ledger reason. `plugin/hooks/cheapshot-read.sh:112` records it as `error`, which inflates the error count in `cheapshot --ledger` for a file that was never read. Unchanged on main (`plugin/hooks/cheapshot-read.sh:419` at 566127e3).
6. Done on main: close the unflagged thin read. At 7a4ad226 there is no field for a partial pass that did not retry (`Sources/CheapshotCore/OCR/OCR.swift:113-118`; `plugin/hooks/cheapshot-read.sh:355-364`). The binary's `thin` field (CHE-227, #107) and the hook flag for it (CHE-248, #156) are that fix.
7. Optional: the `--` backstop is redundant because `rpath` is always absolute (`plugin/hooks/cheapshot-read.sh:62`, `147-148`). Dropping it would let a dash path work on pre-0.6.0 binaries instead of denying. Keeping it costs availability, never a leak.
8. No action needed for the missing-file race (`plugin/hooks/cheapshot-read.sh:104-113`); it is documented and the window is tiny.
9. Make a hook failure deny, not pass. CHE-144 (#68) and CHE-201 (#109) closed the timeout case in risk 6 with budgets, but `plugin/hooks/hooks.json` at 566127e3 still sets only `"timeout": 120` on the Read hook, so a hook that crashes or is killed lets the raw file through. Adding `"onFailure": "block"` to that entry makes Claude Code block the call instead ([hooks reference, "Timeouts"](https://code.claude.com/docs/en/hooks#timeouts); needs Claude Code v2.1.295 or later). Check that plugin hooks honour the key and how older Claude Code versions treat it before relying on it.

## Verdict

needs a fix

As merged, the commit does not meet its own claim for one OCR failure: a Vision read that hangs or runs past the 120 s hook timeout lets the raw image through in every mode, strict included, because Claude Code runs the Read when a PreToolUse hook times out (risk 6). That fix has since landed on main (CHE-144, #68; CHE-201, #109), and the remaining hardening is follow-up 9. Every failure the binary does report is denied: every empty result that is not a plain photo, every unknown or malformed status, and every legacy empty read is denied in both modes, and the model's reason names no fix or bypass. The other fail-open is the documented photo and small-image classification, where the hook cannot tell a textless photo from a failed read on an image the binary did not retry; later binary work narrowed it, and the docs still overstate the small-image case. The remaining uncovered branches are availability and fidelity gaps, not leaks. No source change is made by this review.
