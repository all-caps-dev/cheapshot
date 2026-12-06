# Advisory review: PR #208, by-session labels and FlatPDFCheck comment (CHE-359, CHE-360)

Reviewed commit: `2536b94fe904f2e93aeb6d0fc93986a93291f430`, "Ledger: hide U+2028/U+2029 in by-session labels (CHE-359); FlatPDFCheck comment wording (CHE-360) (#208)", merged 2026-12-05. Advisory only: it ships nothing and changes no source or test file. Scope: reviewed commit `2536b94f`, checked against current tree origin/main `6f0ac742`. This is a static read; no build or test was run for it. Citations use current-tree line numbers. The commit's `Ledger.swift` lines sit 150 lower (displayLabel at `Sources/CheapshotPortable/Ledger/Ledger.swift:342` in `2536b94f` against `:492` at HEAD) because two later commits, `7b9b9807` and `923f4ae4`, added lines above it. Other files also moved since the commit: `Tests/CheapshotPortableTests/LedgerTests.swift` by 107 (the new test is at `:196` in `2536b94f`), `Sources/CheapshotCLI/Runner.swift` by 16, `Tests/CheapshotCLITests/RunnerTests.swift` by 20 and `CHANGELOG.md` by 15. `mcp/src/server.ts`, `Sources/CheapshotPortable/PDF/FlatPDFCheck.swift` and `Tests/CheapshotPortableTests/FlatPDFCheckTests.swift` are unchanged since the commit, so their line numbers match both.

TLDR: The change is display-only and strictly widens what the terminal table hides, so it cannot mask or redact less than main, and it has no fail-open path. The new test pins the replacement and the verbatim stored id. The follow-ups are comment drift in the MCP server, an unsanitized mode column that predates this change, and a few unpinned adjacent cases. Sound with follow-ups.

## Summary

What the commit does:

- `displayLabel` now maps Unicode general categories Zl and Zp to `?`, on top of C0, DEL, C1 and Cf (`Sources/CheapshotPortable/Ledger/Ledger.swift:492-498`). Zl is exactly U+2028 and Zp is exactly U+2029, so the change adds those two scalars and nothing else.
- The doc comment is updated and points at `quoteSessionId` in the MCP server (`Sources/CheapshotPortable/Ledger/Ledger.swift:486-491`).
- A new test asserts the unit mapping, the table text, that no U+2028/U+2029 scalar remains in the table, and that both the stored line and the summary's `session` field stay verbatim (`Tests/CheapshotPortableTests/LedgerTests.swift:300-314`).
- The CHANGELOG entry states display only and the verbatim JSON field (`CHANGELOG.md:105`).
- The FlatPDFCheck hunk is comment-only (`Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:122-124`), with matching test-side wording (`Tests/CheapshotPortableTests/FlatPDFCheckTests.swift:350-353`).

The commit message says a later revision dropped a "same-set" claim because the MCP list differs at DEL. That matches the tree: the binary hides U+007F (`Sources/CheapshotPortable/Ledger/Ledger.swift:495`), while `quoteSessionId`'s regex covers only C1, U+2028/U+2029 and Cf (`mcp/src/server.ts:152`), and `JSON.stringify` leaves DEL raw. The narrowed claim in the Ledger comment is therefore accurate; the older MCP comment at `mcp/src/server.ts:148` was not updated (risk 4).

**Can it mask or redact less than before?** No. The new predicate is the old one plus two OR terms (`Sources/CheapshotPortable/Ledger/Ledger.swift:495-497`), so every scalar the old code hid is still hidden and two more are. The width uses `String.count` on the masked labels (`Sources/CheapshotPortable/Ledger/Ledger.swift:502-503`), so the table stays aligned with itself either way. The masked label usually has the same Character count as the raw id, because U+2028 and U+2029 are each their own grapheme cluster; the exception is a separator followed by a combining mark or ZWJ, where `?` absorbs the mark and the label is one Character shorter (`"a\u{2028}\u{0301}".count` is 3, `"a?\u{0301}".count` is 2). That changes the masked width only, not the alignment.

**Does it fail open?** No. `displayLabel` is a pure map with no throwing path (`Sources/CheapshotPortable/Ledger/Ledger.swift:492-498`), and `summaryTextBySession` cannot fail (`:501-518`). The raw id still reaches machines verbatim through the stored line (`:304-312`) and the JSON `session` field (`Sources/CheapshotCLI/Runner.swift:310`).

**Is the line-terminator set complete now?** For the table, yes. The hidden set covers LF, VT, FF and CR (`u.value < 0x20`), NEL (`0x7F...0x9F`), LS and PS (`Sources/CheapshotPortable/Ledger/Ledger.swift:495-497`), plus the U+001C to U+001E separators, which are C0. That matches the terminators Python's `str.splitlines`, Swift's `CharacterSet.newlines` and the usual JavaScript split on CR, LF, U+2028 and U+2029 use, so a reader splitting the table sees one row per session.

**Is the FlatPDFCheck comment true?** Yes. `contentViolation` refuses `.badString` and passes a `.string` token (`Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:125-133`), and the tokenizer returns `.string` only when every byte before `>` is a hex digit or white space (`:278-285`). A `%` or the letters of `BI` cannot survive inside such a token, so the comment's claim holds. The decoded bytes are still name-scanned (`:433-446`), so a forbidden name spelled in hex is still caught; the comment does not claim otherwise.

## Correctness risks

1. **Two ids can render identically after masking (low, display only).** `displayLabel` maps every hidden scalar to the same `?` (`Sources/CheapshotPortable/Ledger/Ledger.swift:492-498`), so `a\u{2028}b` and `a?b` both print `a?b` while they remain separate groups and rows (`:446`, `:461`, `:502`). A reader can see two identical labels with different totals. The stored line and JSON stay distinct (`Sources/CheapshotCLI/Runner.swift:310`), so nothing is lost, and control characters already had this property (`Tests/CheapshotPortableTests/LedgerTests.swift:289-298`). It is a display ambiguity, not a masking regression.

2. **The JSON `session` value still carries the raw separators (low, by design).** The CHANGELOG says the JSON field stays verbatim (`CHANGELOG.md:105`) and `Sources/CheapshotCLI/Runner.swift:310` maps `m.session` straight through to `JSONSerialization` (`Sources/CheapshotCLI/Output.swift:160`), which as far as this review read does not escape U+2028 or U+2029 (not run in the review). If so, a consumer that splits the JSON text on Unicode line ends can see a split inside the string value, unlike the terminal table. Keeping the decoded value verbatim, rather than `?`-masked, is deliberate so the id round-trips; the raw separators on the wire are only `JSONSerialization`'s default, and escaping them as `\u2028` and `\u2029`, as the MCP server's `quoteSessionId` does (`mcp/src/server.ts:151-154`), would keep the round-trip too. Worth stating so nobody reads "display only" as "every output is safe".

3. **The by-mode table still passes Zl/Zp through (low, pre-existing, out of scope).** `summaryTextByMode` prints `m.mode` with no `displayLabel` call (`Sources/CheapshotPortable/Ledger/Ledger.swift:469-484`), so a ledger line whose mode contains U+2028 (hand edit or another writer) splits a by-mode row the same way the session table used to. Mode is not caller-chosen today, and review-PR-1.md:38 already filed it; this commit does not change it.

4. **Comment drift in the MCP server (nit).** `mcp/src/server.ts:148` still says "The binary's own table drops C1 and Cf the same way" and does not mention Zl/Zp. The binary replaces those scalars with `?`, not drops them, and now hides Zl/Zp too (`Sources/CheapshotPortable/Ledger/Ledger.swift:492-498`). The Ledger-side comment was corrected in this commit (`:489-490`); the MCP-side one was not. No behavior is affected.

5. **"the same way" reads as "to `?`" (nit).** `Sources/CheapshotPortable/Ledger/Ledger.swift:489-490` says `quoteSessionId` "escapes Zl/Zp the same way", but that function escapes them to the six-character text escapes `\u2028` and `\u2029`, not to `?` (`mcp/src/server.ts:152-153`). The intended meaning is "also handles them"; "escapes Zl/Zp too" would be exact.

## Test gaps

1. **No test pins that grouping and sorting use the raw id, not the masked label.** The new test uses one id (`Tests/CheapshotPortableTests/LedgerTests.swift:303-314`), so it cannot show that `a\u{2028}b` and `a?b` stay two rows. Grouping keys on the raw id (`Sources/CheapshotPortable/Ledger/Ledger.swift:446`) and sorting compares raw labels (`:461`), which is correct, but no test asserts it. A case with both ids would pin risk 1 and prove the mask is display-only for grouping.

2. **No test drives a separator id through the CLI JSON output.** `Tests/CheapshotCLITests/RunnerTests.swift:947-971` uses `sess-a`; the verbatim `sessions[].session` for a separator id is covered only at the library level (`Tests/CheapshotPortableTests/LedgerTests.swift:309`). The serialization path is `Sources/CheapshotCLI/Runner.swift:306-316`, and no test asserts that a U+2028 survives it.

3. **No test covers a separator at the edge of an id or an id made only of separators.** The new test places both separators mid-id (`Tests/CheapshotPortableTests/LedgerTests.swift:304`, `:306`), which does not pin the width and padding path (`Sources/CheapshotPortable/Ledger/Ledger.swift:503-504`) when the label shrinks to `?` or starts with it. Low value, cheap to add.

4. **The content-stream hex-string pass is unpinned.** The new test comment says a well-formed hex string such as `<41>` passes in a content stream (`Tests/CheapshotPortableTests/FlatPDFCheckTests.swift:352-353`), but the only "well-formed hex passes" assertion is in a dictionary, not a plain stream body (`:337-339`). `contentViolation` is the code path the comment describes (`Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:125-133`), and no test puts a hex string in an unfiltered stream.

5. **A forbidden name spelled in hex inside a plain stream has no stream-position test (very low).** The name scan decodes hex strings (`Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:433-446`), and the existing test places them in a dictionary (`Tests/CheapshotPortableTests/FlatPDFCheckTests.swift:397-404`). But `check` runs `scanNames` over the whole file's bytes, skipping only image data (`Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:105-106`), so a stream body goes through the same scan as a dictionary and the existing test already exercises that code path. A stream-position case would add little. This is adjacent to the comment change and not a regression.

## Follow-ups

1. **Correct the MCP server comment.** Change `mcp/src/server.ts:148` to say the binary replaces C1 and Cf with `?`, and note that it now also hides U+2028/U+2029, or drop the set claim and point at `Ledger.displayLabel`. This closes risk 4 and the older note at review-PR-157.md:74.
2. **Add the collision test** from Test gap 1, and the CLI JSON separator test from Test gap 2, so the display-only property is pinned end to end.
3. **Sanitize the mode column** with the same helper (`Sources/CheapshotPortable/Ledger/Ledger.swift:478`), which also settles review-PR-1.md:38. It is out of this PR's scope; file it separately.
4. **Add the plain-stream hex-string test** from Test gap 4 (Test gap 5 can ride along cheaply), so the FlatPDFCheck comment's claim is backed by a test (`Sources/CheapshotPortable/PDF/FlatPDFCheck.swift:125-133`).
5. **Reword the Ledger comment** (`Sources/CheapshotPortable/Ledger/Ledger.swift:489-490`) from "the same way" to "escapes Zl/Zp too", per risk 5.
6. **No source change is required for this PR.** Everything above is a comment fix, a test addition or a separate card.

## Verdict

sound with follow-ups

The change cannot mask or redact less than main: it adds two OR terms to an existing predicate, and Zl/Zp is exactly U+2028 and U+2029 (`Sources/CheapshotPortable/Ledger/Ledger.swift:495-497`). It has no fail-open path, keeps the stored line and the JSON id verbatim, and the new test pins the replacement and the verbatim fields (`Tests/CheapshotPortableTests/LedgerTests.swift:300-314`). The FlatPDFCheck half is comment-only and accurate. The follow-ups are comment drift in the MCP server, an unsanitized mode column that predates this change, and unpinned adjacent cases; none is a live defect.
