# Review of PR #56: deny a failed read with no temp file when CHEAPSHOT_RULES is set (CHE-134)

Advisory review of squash commit `38022c27`, merged. Nothing in this document ships code; no
source or test file was changed. Read the commit with `git log -p -1 38022c27`, the current tree
at `ee45fc9c` (origin/main has since moved to cb45f325; current-tree line numbers here are at
ee45fc9c), the tests the commit added (plugin/tests/test-hook.sh, block 14b) and the
advisory review it files.

**Scope.** One change to the Claude Code Read hook, one test block, one CHANGELOG line. The
questions: with and without `CHEAPSHOT_RULES` set, can a failed read still be allowed, and can a
failed read leave a temp file?

**TLDR:** The fix is sound: when mktemp fails (errf = /dev/null) and `CHEAPSHOT_RULES` is
non-empty, every failed-read call site now denies instead of passing the pixels. The accepted
cost, that any failed PDF read in that corner is denied (not just rules errors), is real but
small; the tests pin it for unreadable output, and only its non-zero-exit form is unpinned. The
post-PR timeout slice (an ask that can send the file raw) is a user-confirmed ask that does not
depend on the temp file.

## Summary

PR #56 (squash `38022c27`, "hook: deny a failed read with no temp file when CHEAPSHOT_RULES is
set (CHE-134)") closes a fail-open gap in the Read hook. Before the fix, when the hook could not
make a temp file for the binary's stderr (TMPDIR unwritable, `mktemp` fails, `errf=/dev/null`,
plugin/hooks/cheapshot-read.sh:100 at the commit), `failed()` could not run the rules-file grep
(it greps `$errf`, and `$errf` is /dev/null), so a PDF with a broken named rules file fell through
to the fail-open branch and was passed as pixels, skipping the built-in redaction. The hook's
`cs_read` had already handled the no-temp-file retry path (commit
plugin/hooks/cheapshot-read.sh:326-337): with no temp file it captures stderr in a variable for the
retry check, then discards it, which is exactly why the deny was needed.

The fix adds one `elif` to `failed()`, placed after the image deny branches and after the strict
branch, before the fail-open else (commit plugin/hooks/cheapshot-read.sh:136-143; current tree
plugin/hooks/cheapshot-read.sh:452-459):

```sh
elif [ "$errf" = /dev/null ] && [ -n "${CHEAPSHOT_RULES:-}" ]; then
  deny "cheapshot could not check its redaction rules, so $path was not read. Tell the user; do not retry another way." \
       "cheapshot: $1 The hook could not make a temp file in $tmp ..."
```

Because the branch precedes the fail-open else, it catches every failed-read call site: the page-count probe (current tree line 711, `failed "could not probe the page count (exit $pc)."`), the main read (current tree line 738) and the unreadable-output call site (current tree line 741). Images and strict-mode PDFs deny earlier (they never reach this branch), so the branch's practical effect is default-mode PDFs, which is the case the CHANGELOG names (line 18 at the commit: "a failed read is now denied in every mode, PDFs included"). The comment inside the new branch (lines 137-140 at the commit, 453-456 in the current tree) explains the strictness: a broken rules file is only possible when `CHEAPSHOT_RULES` names a file, because the binary reads the default rules.json leniently.

The tests in block 14b (commit plugin/tests/test-hook.sh:665-704; current tree
plugin/tests/test-hook.sh:808-848) cover the fix and its controls: four `fail_closed`
checks (probe, with-pages, old-binary retry, unreadable output; the first three with the rules-error message, the unreadable-output one with none),
two more `denied` checks that pin that the deny also fires for an image and for a strict PDF, and
four controls that pin every boundary (no `CHEAPSHOT_RULES`, temp file present, good run,
unset-vs-empty). Each `fail_closed` check also pins that the user message names how to fix it and
that the model's reason names no fix or bypass (the `fail_closed` helper), and nine of the ten
cases pin `$TMPDIR=/nonexistent/...` to force the mktemp failure.

The accepted side effect is named in the CHANGELOG (line 18 at the commit): in the no-temp-file
corner a PDF that fails for a non-rules reason is also denied. The CHANGELOG entry (current
tree line 141) keeps the same wording, so the record still matches the code.

## Correctness risks

1. **The post-fix timeout path can still send a failed PDF raw with no temp file and `CHEAPSHOT_RULES` set (post-PR).** Added after PR #56 by CHE-144 (current tree), `out_of_time` is reached on the budget-expired or binary-timeout path (current tree lines 709-710 for the probe and line 737 for the main read), and for a PDF in default mode it asks the user "Send it anyway?" with no redaction, rather than denying (current tree line 343, inside out_of_time at line 319). With no temp file and `CHEAPSHOT_RULES` set, the binary's rules status is unseen in that case too: a timeout means no rules file error was observed, and the ask can still send the file to the model with no redaction. The ask is the same with or without a temp file, so it is not a CHE-134 fail-open. It is a user-visible, user-chosen path (the ask states plainly that the file goes raw, and strict mode denies every timeout), not a silent pass, so PR #56's invariant ("a failed read is denied") does not currently cover the timeout corner. It is a follow-up, not a bug in this PR.

2. **The accepted side effect is broad, and only one form of it is pinned.** With no temp file and `CHEAPSHOT_RULES` set, a PDF that fails for ANY reason is denied, including a transient OCR failure. The dead-branch reasoning is sound (a broken rules file cannot be ruled out, and the pixels would skip the built-in redaction), but the deny (commit plugin/hooks/cheapshot-read.sh:141-143, current tree lines 457-459) gives the user the TMPDIR/rules-file advice and no allow advice; an OCR crash on a big PDF now blocks the Read instead of passing the file with a hint and recording a pass-through. The CHANGELOG names the cost (commit CHANGELOG.md:18, current tree CHANGELOG.md:141), and the unreadable-output case (commit plugin/tests/test-hook.sh:703-704) pins it for a non-rules failure; only the non-zero-exit form is untested (Test gap 1).

3. **No stale cleanup for `cheapshot-err.*` files, and the EXIT trap only catches the normal exit.** At the commit, `errf=$(mktemp ...)` at line 100 and the trap at line 101 remove the file on any exit the shell can observe; in the current tree the same pattern holds at lines 357-358. However, the trap cannot fire on SIGKILL or a hard crash, and the stale-cleanup `find` (current tree line 140) only removes `cheapshot-read.*` directories older than two minutes. A hook killed between `mktemp` and exit leaves `cheapshot-err.XXXXXX` behind, and nothing cleans it up later. This is an unchanged risk, but worth noting in the same section as the temp-file focus.

4. **The no-temp-file retry path discards the binary's stderr after the retry check.** In `cs_read` with no temp file (commit
plugin/hooks/cheapshot-read.sh:326-337; current tree lines 654-656), the binary's stderr is captured in
`cs_err` and discarded after the exact-match retry check (`unknown option --all-rules` /
`--via` / `--session`; at 38022c27 only `unknown option --all-rules` was matched, and `--via` and
`--session` are current-tree additions). That is what makes the CHE-134 deny necessary, and it is correct, but it also
means the deny reason (`$1`, the call-site message) never quotes the binary's own line. The deny still
says "run cheapshot $qpath in a terminal to see the error", so the user is sent to the right place,
but the hook's stderr can never help the user distinguish a rules-file failure from an OCR failure
in that corner. By design, not by oversight.

5. **The deny reason interpolates `$tmp`, `$path` and `$cpath`, and the allow-section temp file is not handled with the same care.** The CHE-134 deny message (commit plugin/hooks/cheapshot-read.sh:142-143, current tree line 459) names the unwritable `$tmp` directory, which is correct and leaks nothing. In the current tree the allow section runs before the read and creates `keep=$(mktemp "$tmp/cheapshot-allow.XXXXXX")` (current tree line 554). With no writable TMPDIR that mktemp fails silently, `$keep` is empty, the re-append of unmatched allow lines fails with a shell error on stderr, and `mv "$keep" "$allow"` fails, leaving the allow file untouched (fail-safe) and printing noisy stderr that is not idempotent. Not a new risk, and not a crash path, but it is untidy in exactly the corner PR #56 targets.

## Test gaps

1. **Only the non-zero-exit form of the accepted side effect is unpinned.** In block 14b (commit plugin/tests/test-hook.sh:665-704; current tree lines 808-848) the probe, with-pages and old-binary cases force the deny with the rules-error message (`$rules_err`), and the unreadable-output case (commit plugin/tests/test-hook.sh:703-704; current tree lines 846-847) already denies a non-rules failure with no temp file and `CHEAPSHOT_RULES` set, so a narrowing to rules-error-only would turn it red. What no case covers is a non-zero exit with a non-rules stderr line (for example `FAKE_EXIT=1`, the shape the temp-file control uses at current tree line 830) with `TMPDIR=$notmp`; a test like that control expecting a deny would pin the exit form too.

2. **No test pins the hook's exit code on the CHE-134 deny paths.** The fail-open control at commit line 698 checks `code=0`, but the four deny cases read the output and check the decision, never the exit status. `failed()` always `exit 0`s (commit plugin/hooks/cheapshot-read.sh:148, current tree line 464), so this is structurally safe, but a future refactor that exits nonzero on deny (or on an earlier return) would pass the suite and change how Claude Code treats the hook.

3. **No test asserts that no temp file is left behind.** The commit's trap (plugin/hooks/cheapshot-read.sh:101 at the commit) is the only cleanup mechanism, and no block-14b test counts `cheapshot-err.*` files in the case's TMPDIR after a failed run. A test asserting `ls "$TMPDIR"/cheapshot-err.*` finds nothing (or at least that `mktemp` cleans up on the `/dev/null` path) would pin the trap's contract, which is the half of the focus this file is about. Note the tests simulate the mktemp failure by pointing `TMPDIR` at a nonexistent directory, which works on both macOS and Linux, but no case simulates a read-only directory; the behavioral difference (mktemp fails either way) is covered, so this is worth a note, not a change.

4. **The probe path never sees the old-binary retry in 14b.** The old-binary retry test uses `1-2` pages (commit lines 677-681, current tree lines 820-821), which bypasses the probe entirely. The probe (commit line 348, current tree line 705) calls `cs_read` exactly the same way and reaches the same `failed()` branch, so the behaviour is structurally identical, but a case with no pages and `FAKE_OLD=1` (broken rules, no temp file) would pin that the deny fires on the probe path with the retry, not just the read path.

## Follow-ups

1. Route (or explicitly document) the timeout slice: a timed-out PDF with no temp file and `CHEAPSHOT_RULES` set is still sent by the user through the ask path (current tree lines 709-710, 737), with no redaction and the rules file unseen. Either extend the fail-closed policy to the timeout corner for PDFs with `CHEAPSHOT_RULES` set, or record the known slice in the CHANGELOG and this file so the next reader does not have to re-derive it.
2. Add the four pinning tests from Test gaps 1-4: the non-zero-exit form of the accepted side effect (non-rules exit, no temp file, deny), exit code 0 on the deny paths, no leftover `cheapshot-err.*` in the case TMPDIR, and the probe-path old-binary retry case.
3. Extend the stale-cleanup `find` (current tree line 140) to `cheapshot-err.*` (and possibly `cheapshot-allow.*`), so a hook killed by SIGKILL leaves at most one file, not an unbounded accumulation over minutes of history.
4. In the no-temp-file corner, avoid the allow-section mktemp failing silently (current tree line 554): either skip the allow section when `$errf` is /dev/null (no temp file means no safe `mv` or copy) or handle the empty `$keep` the same way the already-in-place code does, so the corner PR #56 targets does not print cosmetic shell errors from the unrelated allow path.
5. Keep the 14b tests' `TMPDIR` simulation as `/nonexistent/...`, but if the fake-binary fake ever grows a permission path that suits a read-only directory, add it; the current test does not exercise that failure code path.

## Verdict

sound with follow-ups

The fix is the right shape and it is correct in the corner it targets: with an unwritable TMPDIR and `CHEAPSHOT_RULES` set, every failed-read call site (probe, main read, unreadable output) denies before the fail-open else can pass the Read, in default mode (and in strict mode and for images, which deny earlier). The controls pin the boundary (no `CHEAPSHOT_RULES`, temp file present, unreadable-output, unset-vs-empty `CHEAPSHOT_RULES`), the CHANGELOG entry names the accepted side effect accurately, and no source file was changed by the review.

The remaining risks are all recorded, none of which is a silent redaction bypass: the accepted side effect is pinned only for unreadable output, the timeout path still offers a user-confirmed raw send, and there is no cleanup assertion for the temp file itself. A narrow follow-up that adds the four pinning tests and decides whether the timeout corner should also fail closed would settle these cheaply; nothing in the merged commit needs to change to close the CHE-134 gap as named.
