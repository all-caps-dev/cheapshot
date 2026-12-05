# Advisory review: PR #170, an unquoted cookie attached to curl -b (CHE-199)

Reviewed commit: `e6b98f94dd367aa723bebd992955df45c16ff342`, "redact: read an unquoted cookie attached to curl -b (CHE-199) (#170)", 2026-12-04.
Scope: advisory only. This is not a pre-push-review and it ships nothing. It reads the squash commit `e6b98f94`, its parent `f1c78e07`, and the current tree at that commit. The line numbers below hold at `e6b98f94`. This review's branch is based on origin/main `566127e3`; its two later commits (CHE-250, a Bearer token rule, and a CI split) leave every cited source and test file unchanged, and the CHANGELOG entry cited as `CHANGELOG.md:27` is line 28 there. The builder reports one filtered run on this tree: `swift build` passed and `swift test --filter CookieChainTests` executed 48 tests with 0 failures at 2026-12-04T15:30Z (not rerun in the morning review; the file has 48 test methods). The differential suite (60,000 strings per test) was not run. In the morning review every concrete input below was run through `cheapshot --text <file>` built from `e6b98f94` (the squash commit, without the two later commits on origin/main `566127e3`) (24-character lowercase hex values, as the repo's tests use); "measured" marks those results.

## Summary

PR #170 teaches rule 14a to read a cookie value written right after `-b` with no space and no quote, the CHE-199 leak. The change adds an `attached` parameter to `sourceCues` (`Sources/CheapshotPortable/Redaction/CookieChain.swift:782`), so the caller can run the rule twice: once with main's cue list, once with the CHE-199 additions, and union both (`CookieChain.swift:444-454`). The new pass adds curl's no-value short flags that are not letters (`-0` to `-4`, `-6`, `-#`, `-:`; `CookieChain.swift:791`) to a short-flag word, finds the word's first lowercase `b` unless one of curl's value-taking short flags comes first (`CookieChain.swift:788`, `840-847`), and opens a one-word region after it (`CookieChain.swift:940-943`). It also tracks the shell quoting on the line and clears `curlInSimple` at an unquoted `|`, `&&` or `;` (`CookieChain.swift:881-911`), so a later command's `-b` is not read as curl's.

The tests add the attached forms (`Tests/CheapshotPortableTests/CookieChainTests.swift:758-801`), the shapes that must stay (`CookieChainTests.swift:858-870`), and a case that the new cue never cuts main's hit (`CookieChainTests.swift:713-722`). The differential seeds gain `-bsid=`, `-sSLbsid=`, ` && ` and ` | ` (`Tests/CheapshotPortableTests/CookieChainDifferentialTests.swift:181-182`).

Both focus questions come out well. An unquoted attached value is read for the shapes the commit names, and most odd-quoting cases that still show are the ones the CHANGELOG already names (`CHANGELOG.md:27`; `-b\sid=<v>`, `-b=sid=<v>`, `-b"sid"=<v>` and the tail of `-bsid="<v>; t=<v2>"` all measured as shown). One attached shape leaks that the CHANGELOG does not name: a `$` at the start of the name, `curl -b$sid=<v>` (risk 3, measured). The new pass cannot mask less than main: `sourceCues(attached: false)` is main's function with the same output (see risk 1), and the caller unions the two passes, so every range main produced is still produced. I found no regression path.

## Correctness risks

1. **Reduction direction: none found, and it is structural.** `sourceCues(attached: false)` reproduces main's cue list exactly: `isCurlFlagUnit` degenerates to `isASCIILetter` when `attached` is false (`CookieChain.swift:793`), `opensWithPair`'s `dash` defaults to false so its guard is main's (`CookieChain.swift:805-807`), and the added quoting state at `CookieChain.swift:886-911` is read only by the CHE-199 append, which is gated by `attached` (`CookieChain.swift:940-943`). `looseAndSourceRanges` then unions the false pass and the true pass, and each pass unions its own `all` and `kept` readings (`CookieChain.swift:444-454`). Union only adds, so the live rule 14 cannot lose a range main's rule 14 produced. This is the answer to "can the new read mask less than before": no, for rule 14's own ranges, and rules 13 and 15 are untouched.

2. **The attached region ends at the first whitespace, so a quoted attached value with a space after the first pair shows its tail.** The cue is appended with `bareWord: true` (`CookieChain.swift:943`), and `regionEnd` stops a bare word at the first `isWS` unit (`CookieChain.swift:1015-1019`). So `curl -bsid="<v>; t=<v2>"` masks only up to the space and `<v2>` shows (measured: `curl -bsid="[SECRET]; t=<v2>"`; the same for `curl -bsid='<v> <v2>'`). This is named as a known gap in `CHANGELOG.md:27` and is the same class as the spaced `-b sid="<v>; t=<v2>"` reading, so it is a documented limit rather than a defect. It is not pinned by a test; the only attached quoted test is the no-space form (`CookieChainTests.swift:779`).

3. **A `$` right after the `b` suppresses the attached read, and the fallback only handles `$'`.** The attached guard excludes `$` at the first unit after `b` (`CookieChain.swift:941`), on the assumption that the earlier branch read it as `$'...'`. That branch fires when the short-flag word ends in `b` (`CookieChain.swift:926`), which is true for `-b$'...'` but not for `-bsid=$'...'`; the latter is caught by the attached cue anyway because `$` is after the name, not after the `b` (measured: `curl -bsid=[SECRET]`). The gap is a literal `$` at the start of the name: the word is `-b`, the earlier branch reaches the `$` but only appends a cue for `$'` (`CookieChain.swift:828-831`), and the attached branch is excluded at `CookieChain.swift:941`. `opensWithPair` would also reject a `$` name (`CookieChain.swift:810`). Measured: `curl -b$sid=<v>` and `curl -b$sid=<v> https://example.com` print unchanged, while the spaced `curl -b $sid=<v>` prints `curl -b $sid=[SECRET]`, because the spaced bare reading is unguarded (`CookieChain.swift:928`, `832-834`). `curl -b$Version=<v>` happens to be masked, but by the generic `TOKEN` rule, not by rule 14. In a shell `$sid` usually expands, so the leak is to pasted or logged text; it is not documented in `CHANGELOG.md:27`.

4. **The separator doubt mode keeps the reading on to the line end, so a later command's `-bsid=` can be masked.** `inSubst` is set by a substitution and is not cleared until a line break (`CookieChain.swift:881-911`); `inBackticks` likewise suppresses the separator check (`CookieChain.swift:908-910`). So `curl -H "$(date)" ; -bsid=<v>` masks the second command's `-bsid` (measured), while `curl -H x ; -bsid=<v>` leaves it, as designed (measured). That is an over-mask, which rule 4 allows, and the CHANGELOG says a doubt masks (`CHANGELOG.md:27`). Not a defect.

5. **The earlier branch does not consult curl's value-taking flags, so a cluster ending in `b` after one is read as `-b`.** `CookieChain.swift:926` tests only `u[k - 1] == letterB`; `curlValueFlags` is checked only by the attached scan (`CookieChain.swift:840-847`). With the new digit and symbol units (`CookieChain.swift:791-793`), `curl -m6b 'sid=<v>'` now masks the following quoted pair, although `-m` owns `6b` (measured: `curl -m6b 'sid=[SECRET]'`). This is the same over-mask main already had for letters (`-mAb`, measured masked too), widened to the new units. Over-mask only; no leak.

6. **A single `&` does not end the simple command.** The separator check is `|`, `;` or `&&` (`CookieChain.swift:908-910`), so `curl -bsid=<v> & go test -bench=<v>` still reads the next command's `-b` (measured: `go test -bench=[SECRET]`). Over-mask only; `CHANGELOG.md:27` names `|`, `&&` and `;` as the separators but does not say a single `&` keeps the reading on.

7. **The differential oracle does not include the immediate parent.** The newest frozen copy is main at `af48ce4` (after #112), which is two `CookieChain.swift` commits (#135 and #169) behind this commit's parent, `f1c78e07` (after #169); see `CookieChainDifferentialTests.swift:82-88` and `Tests/CheapshotPortableTests/Frozen/CookieChainMainAF48CE4.swift:1-5`. The fuzz therefore proves the live code still hides everything `af48ce4` hid, not everything `f1c78e07` hid. The parent parity rests on the structural argument in risk 1, not on the oracle. This is a test-design gap rather than a defect in the change.

## Test gaps

1. **The quoted attached value with a space is untested.** `CookieChainTests.swift:779` covers `curl -bsid="<v>"` but not `curl -bsid="<v>; t=<v2>"`, the documented tail gap (`CHANGELOG.md:27`, `CookieChain.swift:1015-1019`).

2. **The escape-in-name gap is untested.** `curl -b\sid=<v>` (measured: printed unchanged) and `-b\` with the pair on the next line are named in `CHANGELOG.md:27` but absent from the must-stay list (`CookieChainTests.swift:858-870`) and from the new cases (`CookieChainTests.swift:758-801`).

3. **The `-b=sid=<v>` gap is untested.** `CHANGELOG.md:27` says a value that starts with `=` is not read (measured: printed unchanged); the must-stay list (`CookieChainTests.swift:858-870`) has no such case, so a future widening could change it silently.

4. **The glued `&&` over-mask is untested.** `CHANGELOG.md:27` says `curl -bsid=<v>&& echo hi` masks the `&&` with the value (measured: `curl -bsid=[SECRET] echo hi`), but the `&&` cases at `CookieChainTests.swift:783` and `:786` are a quoted header and a spaced separator, and `:805` is the spaced `-b "a=1"&&` form, not a glued attached value tail.

5. **The value-taking-flag over-mask is untested.** `CookieChainTests.swift:774` covers `-4b 'sid=<v>'`, but not `-m6b 'sid=<v>'`, the case in risk 5 (`CookieChain.swift:926`).

6. **The differential seeds miss two shapes.** `CookieChainDifferentialTests.swift:181-182` adds `-bsid=`, `-sSLbsid=`, ` && ` and ` | `, but no quoted attached value with a space (`-bsid="..."`) and no escape in the name (`-b\sid=`).

7. **The main-parity test is narrow.** `CookieChainTests.swift:713-722` checks two strings against `CookieChainMainAF48CE4` only, not against the parent, and the differential oracle's newest copy is the same `af48ce4` (`CookieChainDifferentialTests.swift:82-88`). A parent-parity test, or advancing the frozen copy to `f1c78e07`, would guard the two-list union directly.

8. **A single `&` is untested.** Every separator case uses `;`, `|` or `&&` (`CookieChainTests.swift:782-786`, `858-870`); `curl ... & ... -bsid=` has no test, so the over-mask in risk 6 is unpinned.

## Follow-ups

1. **Add the tests above**, starting with the documented gaps (the quoted attached value with a space, `-b\sid=`, `-b=sid=`, the glued `&&`) and the undocumented `-b$sid=<v>` leak (risk 3), then the over-mask cases (`-m6b`, a single `&`). They are cheap and they turn the CHANGELOG's known-gaps paragraph into pinned behavior.

2. **Advance the frozen oracle to `f1c78e07` or add a parent-parity test.** The current oracle at `af48ce4` predates #135 and #169, so the differential suite does not prove the live rule 14 keeps everything the immediate parent's rule 14 produced. A frozen copy of the parent's `sourceCues`, compared on seeded input, would make the union's "only adds" claim a test instead of an argument.

3. **Close the quoted-attached gap if it matters.** When the attached value holds a quote, read it as a quoted region the way the spaced `-b '...'` form does, so `-bsid="<v>; t=<v2>"` masks the tail. That widens the region, which rule 4 allows. Add a test either way.

4. **Narrow the `$` exclusion to `$'`, or document the literal-`$` case.** `CookieChain.swift:941` excludes any `$` after the `b`; allowing a `$` that does not open `$'` would let `-b$sid=<v>` reach `opensWithPair`, though that function also rejects `$` in the name (`CookieChain.swift:810`), so both need a decision. The spaced form already masks it (risk 3), so reading the attached form the same way only adds.

5. **Leave the `-m6b` over-mask alone unless it is measured as a problem.** Narrowing the earlier branch to skip a value-taking flag would stop masking `-mAb 'sid=<v>'`, which main already masks, so the change would have to prove the pair is still read elsewhere.

6. **Decide whether a single `&` should clear `curlInSimple`.** Adding it would stop the over-mask in risk 6, but it also means `curl -b sid=1 & foo -bsid=<v>` stops reading `-bsid`, which is correct for a backgrounded curl. The current omission is safe because it only over-masks.

## Verdict

sound with follow-ups.

The attached read does what the commit says, the two-pass union means rule 14 cannot mask less than main, and the odd-quoting leaks that remain are the ones `CHANGELOG.md:27` already names. The follow-ups are tests for those documented gaps, a parent-parity guard for the union, and two small decisions (the quoted attached value and the literal `$`). Beyond the stated limits, the one unquoted attached shape that still shows is a name starting with `$` (`curl -b$sid=<v>`, measured), which the spaced form already masks.
