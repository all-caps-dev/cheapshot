# Advisory review: PR #209, session and sid keys outside a Cookie header (CHE-245), and matcher span sorting (CHE-329)

Reviewed commit: `170ab690d2d6cc2b39517da6fccc7452990ba134`, "redact: session and sid keys outside a Cookie header (CHE-245); sort matcher spans (CHE-329) (#209)", 2026-12-05.
Scope: advisory only. This is not a pre-push-review and it ships nothing. It reads the squash commit `170ab690` with `git diff 170ab690~1 170ab690` and the current tree at origin/main `6f0ac742`. The line numbers below hold at the current tree; `Redactor.swift`, `RedactorTests.swift` and `CookieChainTests.swift` are unchanged from `170ab690`, and `Rule.swift` gained the CHE-131 prose rule after the cited session rule, so the cited source lines are unmoved. `CHANGELOG.md` and the site doc shifted with later entries; their cited lines are the current tree's. I ran `swift build` (passed) and `swift test --filter 'RedactorTests|CookieChainTests'` (93 tests, 0 failures, 2026-12-06T07:02Z); the Golden and Mask classes were run in a separate filtered job (see the closing note). The focus is the one this review was asked for: can the change mask or redact less than before, fail open, or leave a case the new tests do not pin.

## Summary

PR #209 adds a second `SECRET` assignment rule for a session cookie's name used as a plain key with no Cookie header (`Sources/CheapshotPortable/Redaction/Rule.swift:345-356`). It takes a key that is or ends in `session` or `sid` before `=`, `=>`, `:` or `:=` and masks the value when `Validators.secretValue` accepts it, after both Cookie rules so Cookie headers read as before. The key grammar is `sessionKeywords` (`Rule.swift:102-103`), which spares the Wi-Fi names `ssid`, `bssid`, `essid` and `wifi_ssid` with a bounded lookbehind, refuses a lowercase-glued `session` word (`possession`, `obsession`) but accepts a camelCase `Session` part (`userSession`, `appSession`) through a case-sensitive inline flag, and refuses a value that opens with a whitespace scalar through `startsWithGap` (`Rule.swift:107-109`, used at `Rule.swift:355`). It reuses `assignment` with a `keywords` parameter (`Rule.swift:140-141`), so the main SECRET rule (`Rule.swift:300-301`) is unchanged.

The second change sorts spans by start before `joiningOverlaps` joins them (`Sources/CheapshotPortable/Redaction/Redactor.swift:596-611`, sort at `Redactor.swift:601-603`). Before this, an unsorted matcher span that came after a later span was folded into the later span and lost (`Redactor.swift:604-609`), so its text was shown. The tie-break puts the longer span first so an empty span at the same start joins it in either input order.

Both focus questions come out well. The new rule only adds a replacement after the Cookie rules, so it cannot reduce what main masks; the sort merges into the union of its input spans, so it cannot leave an input span's characters uncovered. I found no reduction path and no fail-open path. The remaining issues are over-masks that the CHANGELOG and site doc already name (`CHANGELOG.md:44`, `site/src/content/docs/redaction.md:66-81`), plus a few documented or structural cases the new tests do not pin.

## Correctness risks

1. **Reduction direction: none found, and it is structural for both changes.** The session rule is appended after the Cookie and Set-Cookie rules (`Rule.swift:337-356`) and only replaces a captured value with `[SECRET]`; every rule after it (`Rule.swift:379` onward) reads the masked text, so a value it takes is hidden either way. The Cookie rule's late scanner is computed at the Cookie rule's own iteration, before the session rule runs (`Redactor.swift:103-114`), so it reads the pre-mask text; when the session rule later masks text a pending late hit covers, `FenceTrack.shift` grows the pending hit to the token's edge (`Redactor.swift:223-231`) and `FenceTrack.apply` takes the token's count back and re-counts once (`Redactor.swift:238-288`). The sort change replaces an unsorted input with its start-ordered form and merges overlapping spans into their union (`Redactor.swift:596-611`), so every UTF-16 unit an input span covered stays covered by an output span. A differential "at least main" test exists for the Cookie scanner (`Tests/CheapshotPortableTests/CookieChainTests.swift:308-358`); no such test exists for the new rule (test gap 7), but the argument above is structural rather than empirical.

2. **Over-mask only: the Wi-Fi guard is narrow and many `sid`-suffixed identifiers are masked.** The `sid` branch refuses only `sid` right after `s`, `bs` or `es` at a word start (`Rule.swift:102-103`), so a key glued to a word ending in `sid` is masked: `networkSSID`, `wifiSsid`, `TWILIO_ACCOUNT_SID`, `callSid`, `clsid`, `businessid`, `rsid` and `fsid` are named at `CHANGELOG.md:44` and `site/src/content/docs/redaction.md:72-74`. That is more redaction, which rule 4 allows; the tests pin the Wi-Fi names on their own and after `_` (`Tests/CheapshotPortableTests/RedactorTests.swift:38-40`) and the over-mask on two glued curl clusters (`CookieChainTests.swift:1046-1049`), but not the named glued keys.

3. **A value that carries an already-masked token inside it is masked whole, not let through.** `secretValue` lets a value through only when the whole value is a placeholder (`Sources/CheapshotPortable/Redaction/Validators.swift:237-250`, `Validators.swift:315-340`), so a value such as `token=[SECRET]` is not a full placeholder and is accepted. With the main SECRET rule running first (`Rule.swift:300-301`), `session: token=<v>` becomes `session: token=[SECRET]` and then the session rule masks `token=[SECRET]` as one `[SECRET]`, losing the `token=` text. This is an over-mask, not a leak, but it is a behaviour change that `CHANGELOG.md:44` does not name and no test pins (test gap 5). The doc's "lets through values another rule already replaced" (`site/src/content/docs/redaction.md:79-81`) covers only the whole-value case.

4. **A quoted session value that opens with a space still shows outside a Cookie header.** `startsWithGap` refuses the value when its first scalar is a whitespace (`Rule.swift:107-109`), so `"session": " <v>"` is left to the Cookie rule, which keeps its OCR-gap reading, and outside a Cookie header the value shows. This is `CHANGELOG.md:44` and `site/src/content/docs/redaction.md:75-76`, and it is as on main, so it is not a reduction. The tests pin it at `Tests/CheapshotPortableTests/RedactorTests.swift:60-62`.

5. **The `session`/`sid` false negatives are as on main and documented.** A lowercase-glued `session` word (`usersession`, `mysession`) is not a key because the first branch refuses a preceding lowercase letter (`Rule.swift:102-103`) and the camelCase branch needs a capital `S`; a numeric value is refused by `numericOnlyAfterPassword` inside `assignment` (`Rule.swift:144-145`), so `sid=8472910382` stays; and Google's `SSID` cookie name reads as the Wi-Fi key. These are `CHANGELOG.md:44` and `site/src/content/docs/redaction.md:75-77`; the numeric and `SSID` cases are pinned at `RedactorTests.swift:49-50`, but `usersession`/`mysession` are not (test gap 6).

6. **The sort's tie-break changes the count for an empty span that shares a start with a longer span.** The longer-first tie-break (`Redactor.swift:601-603`) merges an empty span at the same start into the longer span, so one `[NAME]` is placed instead of two; the test pins both input orders on `joiningOverlaps` itself (`Tests/CheapshotPortableTests/RedactorTests.swift:777-781`), not through a rule. This lowers a count, not the covered text, so it is not a reduction. No built-in matcher is known to return an empty span, so the effect is limited to a custom matcher.

## Test gaps

1. **The short `_`, `-`, `.` suffix branch after `sid` is named but not pinned.** `CHANGELOG.md:44` says `session_cookie` and `connect.sid.sig` are taken, and the suffix is built by `(?:[_\-.][\w\-.]{0,20}+)?` at `Rule.swift:141`. The tests pin `connect.sid: <v>` (`RedactorTests.swift:35`) and `user_session: <v>` (`RedactorTests.swift:36`) but not `connect.sid.sig` or `session_cookie`, so a change to the suffix or the `sid` guard could silently drop them.

2. **A single-quoted JSON key is not pinned.** The tests pin only the double-quoted forms `{"session":"<v>"}` and `{"sid": "<v>"}` (`RedactorTests.swift:30-31`). The pattern's `["']?` before the separator (`Rule.swift:142`) and the `'...'` value branch (`Rule.swift:150`) should take `'session': '<v>'`, but no test asserts it.

3. **The `=>` and `:=` separators are not pinned for the session rule.** The tests pin `=` and `:` (`RedactorTests.swift:30-36`), while the rule passes `(?:=>?|:=?)` (`Rule.swift:354`), so `sid=>...` and `sid:=...` are untested.

4. **An uppercase `SID` on its own is not pinned as masked.** `SSID` is pinned as staying (`RedactorTests.swift:50`), but the bare `SID=<v>` form is not in the mask list (`RedactorTests.swift:30-36`); the `sid` branch is case-insensitive (`Rule.swift:102-103`), so it should mask, but a future guard change could break it without a failing test.

5. **The `session: token=[SECRET]` double-mask is unpinned.** Risk 3's case is absent from `RedactorTests.swift:27-65`; the doc at `site/src/content/docs/redaction.md:79-81` describes only the whole-placeholder pass-through, so the behaviour is neither pinned nor documented.

6. **The glued lowercase `session` false negative is unpinned.** `possession` and `obsession` are pinned (`RedactorTests.swift:51-58`), and `USER_SESSION`/`POSSESSION` are pinned, but `usersession`/`mysession` (a lowercase word ending in `session`, no separator) are not, although the same `Rule.swift:102-103` branch refuses them.

7. **No differential "at least main" test for the new rule.** The Cookie scanner has `testScannerCoversTheChainedRegex` (`CookieChainTests.swift:308-358`, oracle at `CookieChainTests.swift:265-306`) and `testLateHitsNeverShowWhatTheRegexPassHid` (`CookieChainTests.swift:377`). The session rule's only "not less than main" evidence is the structural argument in risk 1; a small frozen-copy or seed differential over session-key shapes would turn that into a test.

8. **The sort tests do not cover unsorted touching spans or duplicate spans.** `testMatcherSpansOutOfOrderAreAllReplaced` (`RedactorTests.swift:759-783`) covers disjoint unsorted, overlapping unsorted, a validator refusal and the empty-span tie, but not two unsorted spans that only touch (which the doc says stay apart, `Redactor.swift:592-595`) or the same span twice.

## Follow-ups

1. **Pin the named suffix and separator forms.** Add `connect.sid.sig`, `session_cookie`, `sid=>...`, `sid:=...`, `SID=<v>` and `'session': '<v>'` to `RedactorTests.swift:27-65`. They are cheap and they turn the CHANGELOG's claims (`CHANGELOG.md:44`) into pinned behaviour.

2. **Decide on the `session: token=[SECRET]` over-mask.** Either pin the current whole-value mask or let a value that is a placeholder plus a key prefix through, by widening the reference check at `Validators.swift:237-250`. The current behaviour hides more, so leaving it is safe under rule 4, but it should be a decision with a test.

3. **Add a differential "at least main" guard for the session rule.** A frozen copy of main's builtin list, or a seed differential over `session`/`sid` shapes, would back the structural claim in risk 1 the way `CookieChainTests.swift:308-358` backs the Cookie scanner.

4. **Consider narrowing the glued-key over-masks if they matter.** `networkSSID`, `callSid`, `TWILIO_ACCOUNT_SID` and the rest are named costs at `CHANGELOG.md:44`; a test list would at least make them a decision, and a narrower `sid` guard (for example, refusing only after `s`, `bs`, `es` plus `SSID`/`Ssid`/`ssid` spellings) would reduce the false positives without losing a session key.

5. **Leave the sort's empty-span count change as is.** It is pinned (`RedactorTests.swift:759-783`) and only lowers a count for an empty span; no built-in matcher reaches it.

## Verdict

sound with follow-ups.

The new session rule and the span sort cannot mask less than main: the rule only adds a replacement after the Cookie rules, and the sort merges into the union of its input spans. The odd shapes that still show are the documented gaps (`CHANGELOG.md:44`), and the extra masking is the documented cost. The follow-ups are tests for the named suffix, separator and case forms, a differential guard for the new rule, and a decision on the `session: token=[SECRET]` over-mask. No fix is required for the change to ship as it did.

Note: the Golden and Mask filtered run was started separately (`swift test --filter 'GoldenTests|GoldenRulesTests|Mask'`) and is reported by that job; this review's source and test citations do not depend on it.
