# Advisory review: PR #119, four IP redaction gaps (CHE-244)

Reviewed commit: `d45b3f164b9db17f4f5e508fd3dd9cd380c54d48`, "Close four IP redaction gaps (CHE-244) (#119)", 2026-12-02. Scope: advisory only. This is not a pre-push-review and it ships nothing. It reads the commit and the tree at `2f0e9d3`, an origin/main commit from after the merge. Every file:line citation below is pinned to `d45b3f1`: `git diff d45b3f1 2f0e9d3` is empty for `Sources/CheapshotPortable/Redaction/Rule.swift`, `Sources/CheapshotPortable/Redaction/Validators.swift`, `Tests/CheapshotPortableTests/IPAddressTests.swift` and the golden case 67, so the line numbers hold at both commits, but not at this review branch's base `81e0e645` or later, where `Redaction/` has changed and the same code sits at other lines (open them with `git show d45b3f1:<path>`); `CHANGELOG.md:13` is the same bullet at both. Every concrete input quoted under the risks was run through `cheapshot --text` built from `2f0e9d3`, and the output is quoted as printed. No source or test file was changed.

## Summary

PR #119 closes four ways an IP address could reach the model in the clear.

1. The `version`/`ver` shield is removed from the dotted-quad rule, so `Server version: 10.0.0.1` redacts. A new IPV4 rule takes a run of five or more dotted parts right after either word whole (`Sources/CheapshotPortable/Redaction/Rule.swift:366-367`), which is needed because the old shield had moved the quad one part to the right and left part of a five-part run hidden.
2. A new IPV4 rule takes a dotted run of six or more parts whole when it holds a quad (`Rule.swift:361-362`), so an SNMP OID indexed by an address no longer has its tail split across two quads.
3. A new IPV6 candidate runs before the plain one and takes an address that OCR read with a space beside a colon (`Rule.swift:140-146`, `Rule.swift:351-352`). Its validator searches inner spans of one match so a port or a time beside the address cannot push the joined form past eight groups and leave the address in the clear (`Sources/CheapshotPortable/Redaction/Validators.swift:126-175`).
4. `Validators.ipv6` loosens the two-group guard: a digit plus a group of three or more characters in any case (`fe80::1C2b`), or no digit with two long groups in one case (`dead::beef`), while `1::2`, `a::b`, `abc::de`, `Face::Add` and `fe::1` stay (`Validators.swift:99-110`).

The commit also edits the golden case and expected files (`Tests/CheapshotPortableTests/Golden/cases/67-ip-addresses.txt:17-19`, `Tests/CheapshotPortableTests/Golden/expected/67-ip-addresses.txt:7`), the site's redaction table (`site/src/content/docs/redaction.md:55-56`) and `CHANGELOG.md:13`, and adds tests at `Tests/CheapshotPortableTests/IPAddressTests.swift:24-39, 51-65, 171-206`.

Every path widens what is hidden, as far as this read can tell. Both validator edits accept a strict superset of what they accepted before (`Validators.swift:102-109` versus the digit-and-long-group requirement it replaces, and `Validators.swift:181-193` is a new validator only reached by new rules). Removing the quad rule's negative lookbehind can only add start positions (`Rule.swift:375`), and an earlier match cannot suppress a later one unless it covers it, which for a four-part quad can only happen when a whole-run rule now hides more. The only rule after them is the spaced-dot IPV4 rule (`Rule.swift:384-385`), the last in the list, which reads digits separated by spaces or middle dots, not dotted or colon runs, so a whole-run replacement does not take text it would have read. The one golden expectation that changed hides more (`expected/67-ip-addresses.txt:7`), not less. I found no input where a shape main redacted is shown now.

## Correctness risks

1. **A spaced IPv6 after a label that ends in a hex digit and a colon still shows its head.** The spaced candidate's left edge refuses a start after `[0-9A-Fa-f:][ ]?:[ ]?` unless a label letter outside a-f sits within 15 hex characters before the colon (`Rule.swift:142`). A label with a separator or more than four hex-only characters fails both branches: the plain rule cannot cross the space (`Rule.swift:126-127`), so only the tail is redacted. Measured: `eth0.100: 2001:db8: 85a3::1` prints `eth0.100: 2001:db8: [IPV6]`, and `02:24:18.123: fe80 :: 1` prints unchanged, because the `3: ` before `fe80` refuses the start and the token before the colon has no letter outside a-f. `eth0: 2001:db8: 85a3::1` (a label with a letter) prints `eth0: [IPV6]`, as designed. The same shapes leak on main, which has no spaced rule, so this is a remaining gap rather than a regression. `CHANGELOG.md:13` does not list it among the shapes still open.

2. **Two spaces or a tab beside a colon leave the head visible.** The spaced pattern allows at most one space on each side of a colon (`Rule.swift:143`), and the validator requires a space in the match and parses only after stripping spaces (`Validators.swift:127-129`). Measured: `2001:db8:  85a3::1` and `2001:db8:\t85a3::1` print `2001:db8:  [IPV6]` and `2001:db8:\t[IPV6]`: the run stops at the second space or the tab and the plain rule cannot cross it. `CHANGELOG.md:13` scopes the fix to "one space beside a colon", so this is inside the stated scope, not a wording error, but it is not listed as still open either.

3. **A spaced run longer than sixteen tokens leaves the whole address visible.** The pattern takes at most sixteen group tokens (`Rule.swift:143`) and refuses to end before another ` : group` (`Rule.swift:145`), so on a run of seventeen spaced groups no end is allowed and the candidate fails from its first token; every later token sits after a hex digit and a colon, so the left edge refuses it too (`Rule.swift:142`), and the plain rule cannot cross the spaces. Measured: `aa : bb : cc : dd : ee : ff : 11 : 22 : 33 : 2001 : db8 : 85a3 : 0 : 0 : 8a2e : 370 : 7334` prints unchanged, the full address included; the thirteen-token `10 : 42 : 17 : 99 : 2001 : db8 : 85a3 : 0 : 0 : 8a2e : 370 : 7334 : 443` prints `[IPV6]`. Main leaks the same line, and `CHANGELOG.md:13` documents the limit ("a longer spaced run ... still leaves the address, or its head, in the clear, as on main"), but no test pins it.

4. **The whole-match replacement hides neighbours, not just the address.** When any inner span parses, the whole match goes (`Validators.swift:118-124`, `Validators.swift:171`), up to sixteen tokens. `10:42:17 : 2001:db8:0:1: 85a3::1` hides the time with the address (pinned at `IPAddressTests.swift:198`). This is the change's largest false-positive surface; it is accepted and documented, and it never hides less than main.

5. **An eight-token spaced run of small numbers now redacts.** Measured: `1 : 2 : 3 : 4 : 5 : 6 : 7 : 8` prints `[IPV6]`. It joins to eight groups, and `Validators.ipv6` accepts eight groups (`Validators.swift:92-94`), so the whole run becomes one token. The unspaced form was already redacted on main, so this is consistent, but the spaced form is new and the suite pins only the nine-token case that stays (`IPAddressTests.swift:203`).

6. **The version rule hides any five-or-more-part run after `ver`/`version` that holds a quad, address or not.** `version 1.2.3.4.5` prints `version [IPV4]`, where main left `version 1.[IPV4]` (`Rule.swift:366-367`). Accepted cost, documented.

7. **The six-part rule hides the whole run, head and tail included.** `999.1.2.3.4.5` prints `[IPV4]`, where main left `999.[IPV4].5`; the validator accepts any run of four octets anywhere in the run (`Validators.swift:181-193`). Accepted cost, documented.

8. **The two-group loosening reads hex-only namespaces and OCR-cased forms as addresses.** `dead::beef`, `abc::def` and `fe80::1C2b` now redact (`Validators.swift:102-109`). Documented at `CHANGELOG.md:13`; `Face::Add`, `Dead::Beef` and `abc::de` stay, and `IPAddressTests.swift:229-231` pins the validator cases.

9. **Per-match cost is new and untimed.** The spaced candidate also matches unspaced runs, because every space is optional (`Rule.swift:143`), so `Validators.spacedIPv6` runs on more matches than the visible test inputs suggest, allocating an array and three prefix arrays per call and scanning up to about sixteen spans (`Validators.swift:139-172`). The commit's 200,000-line fuzz and 2,682,470-line differential (`CHANGELOG.md:13`) are the only evidence it stays linear; no timing test pins it.

## Test gaps

1. No test for two spaces or a tab beside a colon; `IPAddressTests.swift:185-206` covers only one space, and the golden case at `cases/67-ip-addresses.txt:18` uses one space.
2. No test for a spaced address after a label that ends in a hex digit and a colon with a separator or a long label, such as `eth0.100:` or `02:24:18.123:` (`IPAddressTests.swift:185-206`).
3. No test for the sixteen-token boundary: neither a sixteen-token run that redacts nor a seventeen-token run that leaves its address visible (risk 3; `Rule.swift:143, 145`). The only long-run guard is the nine-token list at `IPAddressTests.swift:203`.
4. No test that an eight-token spaced run of small numbers redacts (`IPAddressTests.swift:203` pins only nine tokens staying).
5. No test for the version rule with a tab or two spaces (`[ \t]{0,2}` at `Rule.swift:366`); `IPAddressTests.swift:28-35` and `cases/67-ip-addresses.txt:17` use one space.
6. No test for a six-or-more-part run in which every part is over 255 and no quad exists (`12345.12345.12345.12345.12345.12345`); the only no-quad case is the six-part run at `IPAddressTests.swift:63`.
7. The version rule's refusal path (`Rule.swift:366-367`) is pinned only by a six-part run (`ver 999.999.999.999.999.999`, `IPAddressTests.swift:63`), which the six-part rule also refuses; a five-part run after `version` with no quad, which only the version rule sees, is not pinned.
8. No test for a spaced address followed by a sentence period, or for `%en0` or `/64` on a spaced address other than `IPAddressTests.swift:189`.
9. No test encodes the "0 lines hide less" claim at `CHANGELOG.md:13`. It was measured by hand against main, so a later rule change could break it with every test still green; a frozen-baseline differential test is the durable form.

## Follow-ups

1. Widen the spaced rule's left edge so a start after a colon and a space is allowed when the token before the colon is not a hex run, for example by also accepting a start after whitespace when the preceding token ends in a non-hex character or is longer than four characters (`Rule.swift:142`). This closes risk 1.
2. Allow `[ \t]{0,2}` beside a colon in the spaced pattern and accept a tab in the validator (`Rule.swift:143`, `Validators.swift:129`). This closes risk 2.
3. Add the missing tests above, especially the label, multi-space and sixteen-token shapes.
4. Add the two undocumented spaced gaps to the "Still open" list in `CHANGELOG.md:13`: two spaces or a tab beside a colon, and a label before the colon with no letter outside a-f (`eth0.100:`, a timestamp).
5. Decide whether the whole-match replacement (risk 4) should shrink to the address plus the one neighbour group it must keep, rather than up to sixteen tokens; if not, keep the cost documented.
6. Add the frozen-baseline differential test from gap 9, so "hide less" stays a checked property rather than a measurement in the changelog.

## Verdict

sound with follow-ups.

The change only widens what is hidden in every path this read could check, no shape main redacted is shown now, the one golden expectation that moved hides more. The remaining leaks are narrow and leak on main too: a spaced address after a hex-only label, two spaces or a tab, and a spaced run over sixteen groups. The last is documented; the first two are not, and none of them is tested.
