import XCTest
@testable import CheapshotPortable

/// CHE-132 item 1: the Cookie header is read by ``CookieChain``, a linear scanner, instead of a
/// `\G`-chained regex that stopped at the first malformed segment. Every platform runs these
/// (no `#if`, no expected failures): this file is part of the Windows redaction gate.
///
/// Every fake secret is committed as two halves joined with `GoldenTests.joinMarker` and
/// assembled at runtime, so no whole secret-shaped string sits in the file. `sid` and `session`
/// are SECRET keys since CHE-245, but that rule runs after the Cookie rules, so it never changes
/// what the Cookie rule reads. A pin that the Cookie rule leaves a pair alone uses `uid`, which
/// no rule reads as a key.
final class CookieChainTests: XCTestCase {
    private static let m = GoldenTests.joinMarker
    private static func assemble(_ raw: String) -> String { GoldenTests.assemble(raw) }

    /// Swift: 24 lowercase hex characters.
    private let S = assemble("7f3a9c21d04e" + m + "b85a6f31c2d9")
    /// Swift: a second 24-character lowercase hex value.
    private let S2 = assemble("0123456789ab" + m + "cdef01234567")
    /// Swift: 24 mixed-case characters.
    private let M = assemble("Zq7Wx9Kp3Lm5" + m + "Nb8Vc2Xy4Rt6")
    /// Swift: a Luhn-valid card number with one space in it.
    private let card = assemble("411111" + m + " 1111111111")

    private func redact(_ s: String) -> String { Redactor().redact(s).text }

    func testChainContinuesPastASegmentWithNoEquals() {
        XCTAssertEqual(redact("Cookie: flag; sid=\(S)"), "Cookie: flag; sid=[SECRET]")
        XCTAssertEqual(redact("Cookie: a=b; flag; sid=\(S)"), "Cookie: a=b; flag; sid=[SECRET]")
        XCTAssertEqual(redact("Cookie: HttpOnly; Secure; sid=\(S)"), "Cookie: HttpOnly; Secure; sid=[SECRET]")
    }

    func testChainContinuesPastEmptySegments() {
        XCTAssertEqual(redact("Cookie: a=b;; sid=\(S)"), "Cookie: a=b;; sid=[SECRET]")
        XCTAssertEqual(redact("Cookie: ;; sid=\(S)"), "Cookie: ;; sid=[SECRET]")
        XCTAssertEqual(redact("Cookie: a=b; ; ;sid=\(S)"), "Cookie: a=b; ; ;sid=[SECRET]")
        XCTAssertEqual(redact("Cookie: a=b; =orphan; sid=\(S)"), "Cookie: a=b; =orphan; sid=[SECRET]")
    }

    func testChainContinuesPastAJSONOrQuotedValue() {
        // A JSON value is masked whole since CHE-146 item 4b (rule 15); the chain still reads past it.
        XCTAssertEqual(redact(#"Cookie: prefs={"theme":"dark","n":1}; sid="# + S), #"Cookie: prefs=[SECRET]; sid=[SECRET]"#)
        XCTAssertEqual(redact(#"Cookie: prefs={"a":"x;y"}; sid="# + S), #"Cookie: prefs=[SECRET]; sid=[SECRET]"#)
        XCTAssertEqual(redact(#"Cookie: a="unclosed; sid="# + S), #"Cookie: a="unclosed; sid=[SECRET]"#)
        XCTAssertEqual(redact(#"Cookie: a="x"y; sid="# + S), #"Cookie: a="x"y; sid=[SECRET]"#)
        XCTAssertEqual(redact(#"Cookie: a=b" ; sid="# + S), #"Cookie: a=b" ; sid=[SECRET]"#)
        // A value whose opening quote never closes (OCR often drops the closing one) is judged
        // without that quote, the rest read as an unquoted value.
        XCTAssertEqual(redact(#"Cookie: sid=""# + S + "; theme=dark"), #"Cookie: sid="[SECRET]; theme=dark"#)
        XCTAssertEqual(redact(#"Cookie: a=b; sid=""# + S), #"Cookie: a=b; sid="[SECRET]"#)
        // But not the header's own closing quote: the chain ends there, as before.
        let afterHeader = #"curl -H "Cookie: sid=" ; note="# + S
        XCTAssertEqual(redact(afterHeader), afterHeader)
        // A header in quotes whose value's own quote never closes: the value is still judged.
        XCTAssertEqual(redact(#"curl -H "Cookie: sid=""# + S), #"curl -H "Cookie: sid="[SECRET]"#)
        XCTAssertEqual(redact(#"'Cookie: sid=""# + S + #"' ; note="# + S), #"'Cookie: sid="[SECRET] ; note=[SECRET]"#)
    }

    func testChainContinuesPastAValueWithSpaces() {
        XCTAssertEqual(redact("Cookie: note=hello world; sid=\(S)"), "Cookie: note=hello world; sid=[SECRET]")
    }

    /// CHE-146 items 5 and 6: an opening quote that never closes, with a space after it, and a
    /// doubled opening quote. Both leaked on main: the unclosed-quote skip judged the head empty
    /// (at the space, or inside the empty pair) and read on, leaving the value after it.
    func testValueAfterASpaceOrADoubledQuote() {
        // Item 5: `Cookie: sid=" <value>`. The quote and the space stay; only the value goes.
        XCTAssertEqual(redact(#"Cookie: sid=" "# + S), #"Cookie: sid=" [SECRET]"#)
        XCTAssertEqual(redact(#"Cookie: a=1; sid=" "# + S + "; b=2"),
                       #"Cookie: a=1; sid=" [SECRET]; b=2"#)
        // Item 6: `Cookie: sid=""<value>`. Both quotes stay; only the value goes.
        XCTAssertEqual(redact(#"Cookie: sid="""# + S), #"Cookie: sid=""[SECRET]"#)
        XCTAssertEqual(redact(#"Cookie: a=1; sid="""# + S + "; b=2"),
                       #"Cookie: a=1; sid=""[SECRET]; b=2"#)
        // Item 5 with OCR's other spaces (NBSP, ideographic space, a space then NBSP): the
        // whitespace stays, the value goes. Found by the PR #72 bot review.
        for gap in ["\u{00A0}", "\u{3000}", " \u{00A0}", "\t"] {
            XCTAssertEqual(redact("Cookie: sid=\"" + gap + S), "Cookie: sid=\"" + gap + "[SECRET]")
        }
        // Items 5 and 6 together: a doubled quote then a space, or a tripled quote.
        XCTAssertEqual(redact(#"Cookie: sid="" "# + S), #"Cookie: sid="" [SECRET]"#)
        XCTAssertEqual(redact(#"Cookie: a=1; sid="" "# + S + "; b=2"),
                       #"Cookie: a=1; sid="" [SECRET]; b=2"#)
        XCTAssertEqual(redact("Cookie: sid=\"\"\"" + S), "Cookie: sid=\"\"\"[SECRET]")
        XCTAssertEqual(redact("Cookie: sid=\"\"\u{00A0}" + S), "Cookie: sid=\"\"\u{00A0}[SECRET]")
        // A pair holding only inline WS, then the value (second bot review on PR #72).
        XCTAssertEqual(redact("Cookie: sid=\" \"" + S), "Cookie: sid=\" \"[SECRET]")
        XCTAssertEqual(redact("Cookie: a=1; sid=\"\u{00A0}\" " + S + "; b=2"),
                       "Cookie: a=1; sid=\"\u{00A0}\" [SECRET]; b=2")
        XCTAssertEqual(redact(#"Cookie: sid=" "; b=2"#), #"Cookie: sid=" "; b=2"#)
        // A properly closed empty value and a properly quoted value keep today's output exactly.
        XCTAssertEqual(redact(#"Cookie: sid=""; b=2"#), #"Cookie: sid=""; b=2"#)
        XCTAssertEqual(redact(#"Cookie: sid=""  ; b=2"#), #"Cookie: sid=""  ; b=2"#)
        XCTAssertEqual(redact(#"Cookie: sid=""# + S + #""; b=2"#), #"Cookie: sid="[SECRET]"; b=2"#)
        // False positives: a quote pair in plain prose, and a short word after a dangling quote.
        for line in [#"he said "" then"#, #"a = " b"#, #"Cookie: a="" then"#, #"Cookie: a=" b"#] {
            XCTAssertEqual(redact(line), line)
        }
        // Never less than main: main read on from the empty head with rule 8, so a later pair
        // after a `'` or `"` header close was still redacted. The new head must not end the chain
        // before it (item 5's skipped space, then item 6's doubled quote with both quote kinds).
        let apostrophe = "'Cookie: sid=\" " + S2 + "' then; b=" + S + "'"
        XCTAssertEqual(redact(apostrophe), "'Cookie: sid=\" [SECRET] then; b=[SECRET]")
        let doubleQuoted = "\"Cookie\": \"sid=\"\"" + S2 + "\" ; b=" + S + "\""
        XCTAssertEqual(redact(doubleQuoted), "\"Cookie\": \"sid=\"\"[SECRET]\" ; b=[SECRET]\"")
        let doubledApostrophe = "'Cookie: sid=\"\"" + S2 + "' then; b=" + S + "'"
        XCTAssertEqual(redact(doubledApostrophe), "'Cookie: sid=\"\"[SECRET] then; b=[SECRET]")
        // Never less than main: main's rule 8 stopped at the next cue start and read that cue's
        // chain. A new head the validator accepts must stop there too, not swallow the cue and
        // its later pair (an empty name, so the regex pass does not catch it either). Found by a
        // differential fuzz of this scanner against main's during review.
        for opening in ["Cookie: sid=\"\"", "Cookie: sid=\" "] {
            let line = opening + S + "?Cookie: =" + S2
            XCTAssertEqual(redact(line), opening + "[SECRET]Cookie: =[SECRET]")
        }
        // The nested pair's value quoted after a `"` that closes: rule 6d ended the swallowing
        // head's chain there, so only the cue's own chain reads it. (With item 5's opening the
        // later `"` closes the first quote instead, a quoted head main reads the same way.)
        let quoted = "Cookie: sid=\"\"" + S + "?Cookie:=\" " + S2 + "\""
        let later = (quoted as NSString).range(of: S2)
        XCTAssertTrue(CookieChain.chainRanges(in: quoted).contains { NSIntersectionRange($0, later) == later },
                      "the scanner must still read the nested cue's pair: \(quoted.debugDescription)")
        // CHE-175 N1-2 spec, verbatim from the card.
        // Rule 6f with a new head: a space inside the value before the header's own closing quote.
        // The tail stops at that quote, and the chain still reads the later pair (main's rule 8 did).
        let tailToClose = "\"Cookie\": \"sid=\"\"" + S2 + " tail\" ; b=" + S + "\""
        XCTAssertEqual(redact(tailToClose), "\"Cookie\": \"sid=\"\"[SECRET]\" ; b=[SECRET]\"")
        // Rule 6f's tail stops at the next cue start, so that cue's chain still reads its pair.
        for opening in ["Cookie: sid=\"\"", "Cookie: sid=\" "] {
            XCTAssertEqual(redact(opening + S + " Cookie: =" + S2), opening + "[SECRET] Cookie: =[SECRET]")
        }
        let nestedQuoted = "Cookie: sid=\"\"" + S + " Cookie:=\" " + S2 + "\""
        XCTAssertFalse(redact(nestedQuoted).contains(S2), redact(nestedQuoted).debugDescription)
        // CHE-175 N1-1, left as main does it (Ryan's call): an empty `"`-quoted header followed by
        // a quoted argument over-masks that argument. Pinned so a later change cannot quietly
        // undo it (that would redact less than main on this shape).
        XCTAssertEqual(redact(#"curl -H "Cookie: sid=" "a1b2c3d4e5f6g7h8""#), #"curl -H "Cookie: sid=" "[SECRET]""#)
    }

    /// CHE-175: a cue inside an accepted quoted head. Rule 10 keeps that cue inside the head (the
    /// regex did the same), and the head's closing quote is the nested pair's opening quote, so
    /// the nested cue's own value came after the head and was never judged: `S2` leaked on main
    /// (ce8487d) and before #72 (0e0935b). Every value must go; the first reading's output stays.
    func testNestedCueInsideAnAcceptedHeadReadsItsOwnValue() {
        // The card's line, exactly: the first head as main redacts it, then the nested value.
        XCTAssertEqual(redact(#"Cookie: sid=" "# + S + #" Cookie:=" "# + S2 + #"""#),
                       #"Cookie: sid="[SECRET]"[SECRET]""#)
        // OCR's other gaps (none, NBSP, tab), the nested cue with and without a space before `=`
        // and in lower case, after an earlier pair, in a `"`-quoted JSON header and in a
        // `'`-quoted curl header.
        for gap in [" ", "\u{00A0}", "\t", ""] {
            for nested in ["Cookie:=", "Cookie: =", "cookie:="] {
                for opening in ["Cookie: sid=\"", "Cookie: a=1; sid=\"", "\"Cookie\": \"sid=\"", "-H 'Cookie: sid=\""] {
                    let line = opening + gap + S + " " + nested + "\"" + gap + S2 + "\""
                    let out = redact(line)
                    XCTAssertFalse(out.contains(S2), "nested value leaked: \(line.debugDescription) -> \(out.debugDescription)")
                    XCTAssertFalse(out.contains(S), "first value leaked: \(line.debugDescription) -> \(out.debugDescription)")
                }
            }
        }
        // The `sid=""` opening (rule 6f's new head already stops at the cue; kept as a guard).
        for opening in ["Cookie: sid=\"\"", "Cookie: sid=\"\" "] {
            XCTAssertEqual(redact(opening + S + " Cookie:=\" " + S2 + "\""), opening + "[SECRET] Cookie:=\"[SECRET]\"")
        }
        // The nested cue's own chain: its later pair after a `;`, and a value whose quote never closes.
        XCTAssertEqual(redact(#"Cookie: sid=" "# + S + #" Cookie: a=1; b=" "# + S2 + #"""#),
                       #"Cookie: sid="[SECRET]"[SECRET]""#)
        XCTAssertFalse(redact(#"Cookie: sid=" "# + S + #" Cookie:=" "# + S2 + " tail").contains(S2))
        // An accepted unquoted head that stops at the nested pair's opening quote, the same leak.
        XCTAssertEqual(redact(#"Cookie: sid="# + S + #"?Cookie:=" "# + S2 + #"""#),
                       #"Cookie: sid=[SECRET]"[SECRET]""#)
        // Never less than main: a later pair main read after the quoted head is still redacted.
        XCTAssertEqual(redact(#"Cookie: sid=" "# + S + #" Cookie:=" "# + S2 + #""; b="# + S),
                       #"Cookie: sid="[SECRET]"[SECRET]"; b=[SECRET]"#)
    }

    func testAcceptedValueTakesTheRestOfItsSegment() {
        // The card number is redacted whole, labelled SECRET: the Cookie rule runs before CARD.
        XCTAssertEqual(redact("Cookie: a=b; card=\(card)"), "Cookie: a=b; card=[SECRET]")
        XCTAssertEqual(redact("Cookie: sid=\(S) \(S2); theme=dark"), "Cookie: sid=[SECRET]; theme=dark")
        XCTAssertEqual(redact("Cookie: sid=\(S) https://example.com/after"), "Cookie: sid=[SECRET]")
        XCTAssertEqual(redact("Cookie: a=b; sid=\(S) (from cache)"), "Cookie: a=b; sid=[SECRET]")
        // The old regex judged `S` alone here; a design that judged the whole run would see
        // `://` and keep it. `S` must be gone.
        XCTAssertEqual(redact("Cookie: sid=\(S)\"x://y"), "Cookie: sid=[SECRET]")
        // Never less than main through the whole redactor: the scanner's hits go in after every
        // other rule, so a tail or a newly read value never takes away a later rule's cue word.
        // Taken first, `account` (or `a/c`) went into the tail and BANK_ACCT left the number.
        let account = Self.assemble("123456" + Self.m + "78901")
        XCTAssertEqual(redact("Cookie: sid=\(S) account; \(account)"), "Cookie: sid=[SECRET]; [BANK_ACCT]")
        XCTAssertEqual(redact("Cookie: a=b; sid=\(S) acct; \(account)"), "Cookie: a=b; sid=[SECRET]; [BANK_ACCT]")
        XCTAssertEqual(redact("Cookie: flag; a=a/c-xy; \(account)"), "Cookie: flag; a=[SECRET]; [BANK_ACCT]")
    }

    func testNestedCookieStartBeginsAChain() {
        XCTAssertEqual(redact("Cookie: a=b; next=https://x/?Cookie:sid=\(S)"),
                       "Cookie: a=b; next=https://x/?Cookie:sid=[SECRET]")
        XCTAssertEqual(redact("Cookie: next=\"https://x/?Cookie:sid=\(S)\"; b=c"),
                       "Cookie: next=\"https://x/?Cookie:sid=[SECRET]\"; b=c")
        // Guards, the same as the old regex: an accepted value keeps a nested cue inside it, a
        // name followed by `=` wins over a cue inside it, and a cue after a word with no `=` reads on.
        XCTAssertEqual(redact("Cookie: a=b; next=Zq7Wx9?Cookie:sid=\(S)"), "Cookie: a=b; next=[SECRET]")
        XCTAssertEqual(redact("Cookie: x-Cookie:=\(S)"), "Cookie: x-Cookie:=[SECRET]")
        // A nested Cookie: with an empty name inside a refused value after an unclosed quote is redacted.
        XCTAssertEqual(redact("Cookie: a=\"x://y/Cookie:=\(S)"), "Cookie: a=\"x://y/Cookie:=[SECRET]")
        XCTAssertEqual(redact("Cookie: foo-Cookie: sid=\(S)"), "Cookie: foo-Cookie: sid=[SECRET]")
        // Rule 12, the floor. The URL value is reached only past `flag;`, a pair the old regex
        // never read, so the regex matched at the nested cue and took the whole head; rule 10
        // alone cut it at `-Cookie:` and kept all of it (found by a 400,000-string fuzz run).
        let nested = "ab12" + "-Cookie:" + "12345678"
        XCTAssertEqual(redact("Cookie: flag; next=https://x/?Cookie:sid=\(nested)"),
                       "Cookie: flag; next=https://x/?Cookie:sid=[SECRET]")
        XCTAssertEqual(redact("Cookie: flag; next=\"https://x/?Cookie:sid=\(nested) more\""),
                       "Cookie: flag; next=\"https://x/?Cookie:sid=[SECRET] more\"")
        let fuzzCase = "Cookie: ',_ ;=Cookie:://=cookie:\u{0B}x"
        XCTAssertEqual(CookieChain.ranges(in: fuzzCase), [NSRange(location: 25, length: 7)])
        // The floor is what covers it: rules 1 to 11 alone find nothing on that line.
        XCTAssertEqual(CookieChain.chainRanges(in: fuzzCase), [])
    }

    func testQuotedHeadersEndAtTheirOwnQuote() {
        // Guards, the same as the old regex.
        XCTAssertEqual(redact("curl -H \"Cookie: sid=\(S)\" https://example.com/a; FOO=barbaz123 cmd"),
                       "curl -H \"Cookie: sid=[SECRET]\" https://example.com/a; FOO=barbaz123 cmd")
        // The closing quote goes inside the token, as it always has.
        XCTAssertEqual(redact("curl -H 'Cookie: sid=\(S)' https://example.com/a"),
                       "curl -H 'Cookie: sid=[SECRET] https://example.com/a")
        XCTAssertEqual(redact(#"{"Cookie": "a=b; sid="# + S + #"", "url": "https://x/?q=1;v=2"}"#),
                       #"{"Cookie": "a=b; sid=[SECRET]", "url": "https://x/?q=1;v=2"}"#)
        XCTAssertEqual(redact("{'Cookie': 'a=b; sid=\(S)', 'User-Agent': 'Mozilla/5.0 (X11; Linux x86_64)'}"),
                       "{'Cookie': 'a=b; sid=[SECRET] 'User-Agent': 'Mozilla/5.0 (X11; Linux x86_64)'}")
        let closedDouble = #""Cookie": "a=b"; other="# + S
        XCTAssertEqual(redact(closedDouble), closedDouble)
        XCTAssertEqual(redact("'Cookie': 'a=b'; other=\(S)"), "'Cookie': 'a=b'; other=[SECRET]")
        // New: an accepted value with a tail stops at the header's own closing quote.
        XCTAssertEqual(redact(#""Cookie": "sid="# + S + " " + S2 + #"", "x": "y""#),
                       #""Cookie": "sid=[SECRET]", "x": "y""#)
        XCTAssertEqual(redact("curl -H 'Cookie: sid=\(S) \(S2)' https://example.com/a"),
                       "curl -H 'Cookie: sid=[SECRET]' https://example.com/a")
        XCTAssertEqual(redact(#""Cookie": "a=\"x\"; sid="# + S + #"""#), #""Cookie": "a=\"x\"; sid=[SECRET]""#)
    }

    func testProseWithSemicolonsIsLeftAlone() {
        for line in ["Cookie: the header is a list of pairs; each pair is name=value; see RFC 6265",
                     "Cookie: enabled; this is fine; x=1; mode=dark",
                     "Cookie: session expired; please log in again",
                     "Cookie policy: we use them; see the docs",
                     "Cookies: none; thanks",
                     "Cookie: theme=dark; lang=en"] {
            XCTAssertEqual(redact(line), line)
        }
        XCTAssertEqual(redact("Set-Cookie: sid=\(S); Path=/; note=abcdef123456"),
                       "Set-Cookie: sid=[SECRET]; Path=/; note=abcdef123456")
        // The cost of D8, pinned: words after an accepted value on a bare header go with it.
        XCTAssertEqual(redact("Cookie: a=b; retry=abc123def456 after the timeout"), "Cookie: a=b; retry=[SECRET]")
    }

    func testChainNeverCrossesALine() {
        XCTAssertEqual(redact("Cookie: a=b;\nuid=\(S)"), "Cookie: a=b;\nuid=\(S)")
        XCTAssertEqual(redact("Cookie: a=b;\r\nuid=\(S)"), "Cookie: a=b;\r\nuid=\(S)")
        XCTAssertEqual(redact("Cookie: sid=\(S) trailing\nnext line x=1"), "Cookie: sid=[SECRET]\nnext line x=1")
    }

    /// Swift: what the old chained regex redacted, the oracle for the superset property: the
    /// first capture group that took part, kept when `Validators.secretValue` accepts it.
    private static func oracle(_ re: NSRegularExpression, _ s: String) -> [NSRange] {
        var out: [NSRange] = []
        for m in re.matches(in: s, range: NSRange(location: 0, length: (s as NSString).length)) {
            var group: NSRange?
            for i in 1..<m.numberOfRanges where m.range(at: i).location != NSNotFound { group = m.range(at: i); break }
            guard let g = group, let r = Range(g, in: s), Validators.secretValue(String(s[r])) else { continue }
            out.append(g)
        }
        return out
    }

    /// Swift: sorted, disjoint, non-empty, no LF or CR, and each one a valid `String` range once
    /// the redactor widens it to Character boundaries (`Redactor.characterAligned`, CHE-243).
    /// A raw range may start or end inside a Character (a value that starts with a combining
    /// mark after its `"`); corelibs Foundation (Linux, Windows) will not convert that as it
    /// stands, and the redactor never asks it to, so the check is on the widened range, on
    /// every platform. Internal, not private: CookieChainDifferentialTests checks the live
    /// output with it too.
    static func shapeProblem(_ got: [NSRange], in s: String) -> String? {
        let u = Array(s.utf16)
        var prev = 0
        for r in got {
            if r.length <= 0 { return "empty range \(r)" }
            if r.location < prev { return "unsorted or overlapping at \(r)" }
            guard let w = Redactor.characterAligned(r, in: s) else { return "range \(r) is outside the text" }
            let wide = NSRange(w, in: s)
            if Range(wide, in: s) == nil { return "range \(r) does not convert, even widened to \(wide)" }
            if u[wide.location..<NSMaxRange(wide)].contains(where: { $0 == 0x0A || $0 == 0x0D }) {
                return "range \(r), widened to \(wide), holds a line break"
            }
            prev = NSMaxRange(r)
        }
        return nil
    }

    /// The superset property for rules 1 to 11 with 10b (`chainRanges`: no floor and no rule 13;
    /// `ranges` adds the oracle's own values, so it would pass with the scanner deleted): every value the old
    /// regex redacted lies inside one scanner range, on seeded adversarial fragments. Then exact
    /// equality on well-formed headers. At this seed the scanner alone passes; rule 12 covers the
    /// rare case it misses (pinned in testNestedCookieStartBeginsAChain). A failure is a scanner
    /// bug or a hole in the rules: report it, never loosen this test.
    func testScannerCoversTheChainedRegex() throws {
        let re = try NSRegularExpression(pattern: CookieChain.referencePattern, options: [.caseInsensitive])
        var state: UInt64 = 0xC00C1E
        func next(_ n: Int) -> Int {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Int(state % UInt64(n))
        }
        // Two values the validator accepts, and enough short ones it refuses.
        let long1 = Self.assemble("a1b2c3" + Self.m + "d4e5f6a7b8")
        let long2 = Self.assemble("Zq7Wx9" + Self.m + "Kp3Lm5")
        let frags = ["Cookie: ", "cookie:", "Cookie:", "Set-Cookie: ", "\"Cookie\": \"", "'Cookie': '", "-H 'Cookie: ",
                     "Coo\u{212A}ie: ", "x-Cookie:", "-H \"Cookie: ", "`Cookie: ", "\"Cookie\": ", "\",", "',", "')", "`",
                     "; ", ";", "=", "=", "\"", "'", " ", "\t", ",", "{", "}", ")", "://", "\n", "\r\n",
                     "\u{A0}", "\u{2028}", "\u{0B}", "\u{85}", "`",
                     "a", "b", "sid", "flag", "dark", "x1", long1, long2, "https://x/?", "\u{17F}et-", "é", "_", "9", "\u{1F511}"]
        var oldValues = 0
        for i in 0..<20_000 {
            var s = ""
            for _ in 0..<(2 + next(14)) { s += frags[next(frags.count)] }
            let want = Self.oracle(re, s), got = CookieChain.chainRanges(in: s)
            oldValues += want.count
            if let problem = Self.shapeProblem(got, in: s) {
                XCTFail("case \(i): \(problem): \(s.debugDescription)"); return
            }
            for w in want where !got.contains(where: { $0.location <= w.location && NSMaxRange($0) >= NSMaxRange(w) }) {
                XCTFail("case \(i): old value \(w) not covered by \(got): \(s.debugDescription)"); return
            }
        }
        // No vacuous pass: the fragments must give the oracle values to cover.
        XCTAssertGreaterThan(oldValues, 100, "the oracle found too few values to test anything")
        // Well-formed headers, bare and "-quoted: the scanner finds exactly what the regex found.
        let names = ["sid", "session", "theme", "a", "_gh_sess", "csrftoken"]
        let bareValues = [long1, long2, "dark", "", "\"\"", "\"" + long1 + "\"", "en", "x1y2z3"]
        let quotedValues = [long1, long2, "dark", "", "en"]
        var exactValues = 0
        for i in 0..<5_000 {
            var s = ["Cookie: ", "cookie: ", "\"Cookie\": \"", "Cookie:"][next(4)]
            let quotedHeader = s.hasSuffix("\"")
            let k = 1 + next(6)
            for j in 0..<k {
                s += names[next(names.count)] + "="
                s += quotedHeader ? quotedValues[next(quotedValues.count)] : bareValues[next(bareValues.count)]
                if j < k - 1 { s += ["; ", ";", " ; "][next(3)] }
            }
            if quotedHeader { s += "\"" }
            let want = Self.oracle(re, s), got = CookieChain.chainRanges(in: s)
            exactValues += want.count
            if got != want { XCTFail("well-formed case \(i): got \(got), want \(want): \(s.debugDescription)"); return }
        }
        XCTAssertGreaterThan(exactValues, 1_000, "the oracle found too few well-formed values to test anything")
        print("cookie superset: \(oldValues) old values covered in 20000 strings; \(exactValues) equal in 5000 headers")
    }

    func testLongValuesAreJudgedOnTheirFirst4096() {
        // The old regex stopped at 4096 characters and left the rest in the clear.
        XCTAssertEqual(redact("Cookie: sid=" + String(repeating: "x1", count: 2500)), "Cookie: sid=[SECRET]")
        // A `://` past the cap does not veto the value.
        XCTAssertEqual(redact("Cookie: sid=" + String(repeating: "x1", count: 2100) + "://tail"), "Cookie: sid=[SECRET]")
        XCTAssertEqual(CookieChain.ranges(in: "Cookie: a=b; sid=" + S), [NSRange(location: 17, length: 24)])
        XCTAssertEqual(CookieChain.ranges(in: "no header here"), [])
    }

    /// Never less than the regex alone, through the whole redactor: a small in-repo differential.
    /// The same builtins with every `lateMatcher` stripped redact exactly as before the scanner
    /// (the Cookie rule's own pass is the regex). On seeded lines that mix Cookie headers with
    /// other rules' cue words and values, the full output must be the stripped output with some
    /// stretches turned into tokens: its literal text, in order, must match the stripped output
    /// around tokens, so nothing the stripped run hid shows. Inputs hold no `[` or `]`, so a
    /// literal piece can never line up with a token of the stripped output.
    func testLateHitsNeverShowWhatTheRegexPassHid() throws {
        let stripped = Rule.builtin.map {
            Rule(name: $0.name, pattern: $0.pattern, options: $0.options, validator: $0.validator,
                 retryShorter: $0.retryShorter, replacesCaptureGroup: $0.replacesCaptureGroup,
                 matcher: $0.matcher, rescansValues: $0.rescansValues)
        }
        XCTAssertTrue(Rule.builtin.contains { $0.lateMatcher != nil }, "no builtin has late hits: nothing to compare")
        let full = Redactor(), plain = Redactor(rules: stripped)
        let token = try NSRegularExpression(pattern: #"\[[A-Z0-9_]+\]"#)
        let m = Self.m
        let values = [S, S2, M, card, Self.assemble("123456" + m + "78901"), Self.assemble("bob@" + m + "example.org"),
                      Self.assemble("AKIA" + m + "IOSFODNN7EXAMPLE"), Self.assemble("123-45-" + m + "6789"), "dark", ""]
        // The first eight are each followed by a value now and then: starts and malformed segments.
        let frags = ["Cookie: ", "\"Cookie\": \"", "'Cookie': '", "?Cookie:", "flag; sid=", "HttpOnly; a=",
                     "note=hello world; sid=", "prefs={\"a\":1}; sid=", "-H 'Cookie: ", "Set-Cookie: ",
                     "account", "acct", "a/c", "routing", "token", "password", "flag", "note", "sid", "after the timeout",
                     "; ", ";", " ", "=", "=", ", ", "\"", "'", "://", "{", "}", ":", "-", "\u{A0}"] + values
        var state: UInt64 = 0xD1FF
        func next(_ n: Int) -> Int {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Int(state % UInt64(n))
        }
        var widened = 0
        for i in 0..<600 {
            var s = "Cookie: "
            for _ in 0..<(2 + next(12)) {
                s += next(3) == 0 ? frags[next(8)] + values[next(values.count)] : frags[next(frags.count)]
            }
            let a = plain.redact(s).text, b = full.redact(s).text
            if a == b { continue }
            widened += 1
            // b's literal pieces, joined by "one or more characters" where b has a token.
            let ns = b as NSString
            var pattern = "^", last = 0
            for t in token.matches(in: b, range: NSRange(location: 0, length: ns.length)) {
                pattern += NSRegularExpression.escapedPattern(for: ns.substring(with: NSRange(location: last, length: t.range.location - last))) + "(.+?)"
                last = NSMaxRange(t.range)
            }
            pattern += NSRegularExpression.escapedPattern(for: ns.substring(from: last)) + "$"
            let re = try NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators])
            if re.firstMatch(in: a, range: NSRange(location: 0, length: (a as NSString).length)) == nil {
                XCTFail("case \(i): the full output shows text the regex pass hid\n in:    \(s.debugDescription)\n plain: \(a.debugDescription)\n full:  \(b.debugDescription)")
                return
            }
        }
        print("cookie late hits: \(widened) of 600 lines widened"); XCTAssertGreaterThan(widened, 30, "too few lines where the late hits changed anything")
    }

    // MARK: Rule 13, loose pairs (CHE-146 items 1 to 4a, CHE-151)
    //
    // Each input below leaked on ce8487d: the chain (rules 1 to 11) only reads a pair right after
    // a cue or a `;`, with no space around `=`, so a `,` separator, a space beside `=`, a name
    // OCR split in two, or a dropped `;` left the value in the clear.

    /// CHE-146 item 1: pairs separated by `,` (with or without a space). Only `S` goes.
    func testCommaSeparatedPairs() {
        XCTAssertEqual(redact("Cookie: a=b, sid=\(S)"), "Cookie: a=b, sid=[SECRET]")
        XCTAssertEqual(redact("Cookie: theme=dark, sid=\(S)"), "Cookie: theme=dark, sid=[SECRET]")
        XCTAssertEqual(redact(#""Cookie": "a=b, sid="# + S + #"""#), #""Cookie": "a=b, sid=[SECRET]""#)
        XCTAssertEqual(redact("'Cookie': 'a=b, sid=\(S)'"), "'Cookie': 'a=b, sid=[SECRET]'")
        XCTAssertEqual(redact("Cookie: a=b,sid=\(S),next=https://x/y"), "Cookie: a=b,sid=[SECRET],next=https://x/y")
    }

    /// CHE-146 item 2 and CHE-151: inline whitespace beside `=` (space, tab, NBSP, ideographic
    /// space). The whitespace stays; only the value goes.
    func testSpacesAroundEquals() {
        XCTAssertEqual(redact("Cookie: sid = \(S)"), "Cookie: sid = [SECRET]")
        XCTAssertEqual(redact("Cookie: sid =\(S)"), "Cookie: sid =[SECRET]")
        XCTAssertEqual(redact("Cookie: a=b; sid = \(S); c=d"), "Cookie: a=b; sid = [SECRET]; c=d")
        XCTAssertEqual(redact("Cookie: sid= \(S)"), "Cookie: sid= [SECRET]")
        XCTAssertEqual(redact("Cookie: a=b; sid= \(S); t=\(S2)"), "Cookie: a=b; sid= [SECRET]; t=[SECRET]")
        for gap in [" ", "\t", "\u{00A0}", "\u{3000}"] {
            XCTAssertEqual(redact("Cookie: sid=" + gap + S), "Cookie: sid=" + gap + "[SECRET]", gap.debugDescription)
            XCTAssertEqual(redact("Cookie: sid" + gap + "=" + gap + S), "Cookie: sid" + gap + "=" + gap + "[SECRET]",
                           gap.debugDescription)
            XCTAssertEqual(redact("Cookie: a=b; sid" + gap + "=" + S + "; c=d"),
                           "Cookie: a=b; sid" + gap + "=[SECRET]; c=d", gap.debugDescription)
        }
    }

    /// CHE-146 item 3 (a name OCR split in two by one space) and item 4a (a `;` OCR dropped
    /// between two pairs). Here the pair must be tight: no space beside `=`.
    func testSplitNameAndDroppedSemicolon() {
        XCTAssertEqual(redact("Cookie: s id=\(S)"), "Cookie: s id=[SECRET]")
        XCTAssertEqual(redact("Cookie: a=b; s id=\(S)"), "Cookie: a=b; s id=[SECRET]")
        XCTAssertEqual(redact("Cookie: session id=\(S)"), "Cookie: session id=[SECRET]")
        XCTAssertEqual(redact("Cookie: _gh_ sess=\(S)"), "Cookie: _gh_ sess=[SECRET]")
        XCTAssertEqual(redact("Cookie: a=b sid=\(S)"), "Cookie: a=b sid=[SECRET]")
        XCTAssertEqual(redact("Cookie: theme=dark sid=\(S) lang=en"), "Cookie: theme=dark sid=[SECRET] lang=en")
    }

    /// Item 4a after a quoted value (bot review): the value's closing `"` is stepped over, so a
    /// pair after it with its `;` dropped is read too. Main and the first rule 13 left these.
    func testDroppedSemicolonAfterAQuotedValue() {
        XCTAssertEqual(redact("Cookie: sid=\"abc\" tok=\(S)"), "Cookie: sid=\"abc\" tok=[SECRET]")
        XCTAssertEqual(redact("Cookie: a=b; x=\"y\" sid=\(S)"), "Cookie: a=b; x=\"y\" sid=[SECRET]")
        XCTAssertEqual(redact("Cookie: sid=\"\(S2)\" tok=\(S)"), "Cookie: sid=\"[SECRET]\" tok=[SECRET]")
        XCTAssertEqual(redact("Cookie: sid=\"abc\"\u{00A0}tok=\(S)"), "Cookie: sid=\"abc\"\u{00A0}tok=[SECRET]")
        XCTAssertEqual(redact("headers['Cookie'] = 'a=\"b\" sid=\(S)'"), "headers['Cookie'] = 'a=\"b\" sid=[SECRET]'")
        // The unquoted twin, already redacted.
        XCTAssertEqual(redact("Cookie: a=b sid=\(S)"), "Cookie: a=b sid=[SECRET]")
        // Prose after a quoted value stays: a word with no `=`, or a refused value.
        for line in [#"Cookie: x="y" then"#, #"Cookie: x="y" then we stop"#, #"Cookie: lang="en" and theme=dark"#,
                     #"Cookie: a="b"c d=e"#] {
            XCTAssertEqual(redact(line), line)
        }
    }

    /// CHE-149: two dropped closing quotes on one line. The first quoted head runs to the second
    /// pair's opening quote (`alpha beta; b=`), so that quote looked like its closing one and the
    /// second pair's value after it was never judged: `delta` leaked on main (d45b3f1). The values
    /// are low-entropy words with a digit, so only the Cookie rule can catch them.
    func testTwoDroppedClosingQuotesOnOneLine() {
        let a = Self.assemble("alpha9" + Self.m + "pass"), b = Self.assemble("beta9" + Self.m + "pass")
        let g = Self.assemble("gamma9" + Self.m + "pass"), d = Self.assemble("delta9" + Self.m + "pass")
        let e = Self.assemble("epsilon9" + Self.m + "pass")
        XCTAssertEqual(redact("Cookie: uid=\"\(a) \(b); t=\"\(g) \(d); c=\(e)"),
                       "Cookie: uid=\"[SECRET]\"[SECRET]; c=[SECRET]")
        // The second value's own closing quote is there; and no space inside the first value.
        XCTAssertEqual(redact("Cookie: uid=\"\(a) \(b); t=\"\(g) \(d)\""), "Cookie: uid=\"[SECRET]\"[SECRET]\"")
        XCTAssertEqual(redact("Cookie: uid=\"\(a)\(b); t=\"\(g) \(d)"), "Cookie: uid=\"[SECRET]\"[SECRET]")
        // Inline WS after the quote stays; the value stops at the next cue, which reads its own pair.
        XCTAssertEqual(redact("Cookie: uid=\"\(a) \(b); t=\" \(g) \(d); c=1"), "Cookie: uid=\"[SECRET]\" [SECRET]; c=1")
        XCTAssertEqual(redact("Cookie: uid=\"\(a) \(b); t=\"\(g) \(d) Cookie: z=\(e)"),
                       "Cookie: uid=\"[SECRET]\"[SECRET] Cookie: z=[SECRET]")
        // A refused value after the quote stays, and so does a quoted head that is not `; name=`.
        XCTAssertEqual(redact("Cookie: uid=\"\(a) \(b); t=\"hello world"), "Cookie: uid=\"[SECRET]\"hello world")
        XCTAssertEqual(redact("Cookie: uid=\"\(a) \(b)\" then words"), "Cookie: uid=\"[SECRET]\" then words")
        // Under a single-quoted curl header the tail stops at the header's own closing quote.
        XCTAssertEqual(redact("curl -H 'Cookie: uid=\"\(a) \(b); t=\"\(g) \(d)' https://example.com/x"),
                       "curl -H 'Cookie: uid=\"[SECRET]\"[SECRET]' https://example.com/x")
        XCTAssertEqual(redact("curl -H 'Cookie: uid=\"\(a) \(b); t=\"\(g) \(d)' -X POST api.example.com/login"),
                       "curl -H 'Cookie: uid=\"[SECRET]\"[SECRET]' -X POST api.example.com/login")
        // A first value the validator refuses (short, empty, words) still lets the second be judged
        // (Neon review); a refused second value still stays.
        XCTAssertEqual(redact("Cookie: a=\"1; t=\"\(g) \(d)"), "Cookie: a=\"1; t=\"[SECRET]")
        XCTAssertEqual(redact("Cookie: a=\"; t=\"\(g) \(d)"), "Cookie: a=\"; t=\"[SECRET]")
        XCTAssertEqual(redact("Cookie: msg=\"hello world; t=\"\(g) \(d)"), "Cookie: msg=\"[SECRET]\"[SECRET]")
        XCTAssertEqual(redact("Cookie: a=\"1; t=\"\(g) \(d)\""), "Cookie: a=\"1; t=\"[SECRET]\"")
        XCTAssertEqual(redact("Cookie: a=\"1; t=\"hello world"), "Cookie: a=\"1; t=\"hello world")
        // A doubled opening quote on the second pair (CHE-146 item 6's `sid="" <v>`; Neon review).
        XCTAssertEqual(redact("Cookie: uid=\"\(a) \(b); t=\"\" \(g) \(d)"), "Cookie: uid=\"[SECRET]\"\" [SECRET]")
        XCTAssertEqual(redact("Cookie: uid=\"\(a) \(b); t=\"\"\(g) \(d)"), "Cookie: uid=\"[SECRET]\"\"[SECRET]")
        XCTAssertEqual(redact("Cookie: uid=\"\(a) \(b); t=\"\"; c=1"), "Cookie: uid=\"[SECRET]\"\"; c=1")
        // Each word of the tail is judged alone, so a URL later on the line does not drop the hit
        // (bot review), and neither does a short or placeholder first word (second bot review).
        XCTAssertEqual(redact("Cookie: uid=\"\(a) \(b); t=\"\(g) \(d) via https://example.com"), "Cookie: uid=\"[SECRET]\"[SECRET]")
        let k = Self.assemble("7Lmz2" + Self.m + "Kp4")
        XCTAssertEqual(redact("Cookie: uid=\"\(a) \(b); t=\"Xq9 \(k)"), "Cookie: uid=\"[SECRET]\"[SECRET]")
        XCTAssertEqual(redact("Cookie: uid=\"\(a) \(b); t=\"secret \(d)"), "Cookie: uid=\"[SECRET]\"[SECRET]")
        XCTAssertEqual(redact("Cookie: a=\"1; t=\"Xq9 \(k); c=1"), "Cookie: a=\"1; t=\"[SECRET]; c=1")
        // OCR slips rule 13 already takes: WS around `=`, and `,` for `;` (bot review).
        XCTAssertEqual(redact("Cookie: uid=\"\(a) \(b); t= \"\(g) \(d)"), "Cookie: uid=\"[SECRET]\"[SECRET]")
        XCTAssertEqual(redact("Cookie: uid=\"\(a) \(b); t =\"\(g) \(d)"), "Cookie: uid=\"[SECRET]\"[SECRET]")
        XCTAssertEqual(redact("Cookie: uid=\"\(a) \(b), t=\"\(g) \(d)"), "Cookie: uid=\"[SECRET]\"[SECRET]")
        // Prose stays, as `Cookie: t="see RFC ...` does with one dropped quote (Fable review).
        XCTAssertEqual(redact("Cookie: a=\"1; t=\"see RFC 6265 section 4.1"), "Cookie: a=\"1; t=\"see RFC 6265 section 4.1")
        XCTAssertEqual(redact("Cookie: a=\"1; t=\"\" see RFC 6265 section 4.1"), "Cookie: a=\"1; t=\"\" see RFC 6265 section 4.1")
    }

    /// A `,` inside a value in an assignment cue's region (bot review): rule 13 stops the value at
    /// the comma, so the whole run is judged too, as rules 1 to 11 judge a `Cookie:` head.
    func testCommaInsideAnAssignedValue() {
        XCTAssertEqual(redact(#"document.cookie = "sid=abc,"# + S + #"""#), #"document.cookie = "sid=[SECRET]""#)
        XCTAssertEqual(redact("headers['Cookie'] = 'a=b; sid=abc,\(S)'"), "headers['Cookie'] = 'a=b; sid=[SECRET]'")
        XCTAssertEqual(redact(#"document.cookie = "sid=abc,tok="# + S + #"; path=/""#),
                       #"document.cookie = "sid=[SECRET]; path=/""#)
        // The `Cookie:` header twin, already redacted by the chain.
        XCTAssertEqual(redact("Cookie: sid=abc,\(S)"), "Cookie: sid=[SECRET]")
        // Short runs stay, and a refused piece before an accepted pair keeps its own hit.
        for line in [#"document.cookie = "a=b,c=d""#, #"document.cookie = "a=b, c=d""#] {
            XCTAssertEqual(redact(line), line)
        }
        XCTAssertEqual(redact(#"document.cookie = "next=https://x,sid="# + S + #"""#),
                       #"document.cookie = "next=https://x,sid=[SECRET]""#)
        // A refused outer run does not stop a later pair's own run (second bot review): the
        // URL run is refused whole, `abc,<v>` is judged to the same end and accepted.
        XCTAssertEqual(redact(#"document.cookie = "next=https://x,sid=abc,"# + S + #"""#),
                       #"document.cookie = "next=https://x,sid=[SECRET]""#)
        XCTAssertEqual(redact(#"document.cookie = "next=https://x,a=https://y,sid=abc,"# + S + #"""#),
                       #"document.cookie = "next=https://x,a=https://y,sid=[SECRET]""#)
        XCTAssertEqual(redact(#"document.cookie = "next=https://x, sid=abc,"# + S + #"""#),
                       #"document.cookie = "next=https://x, sid=[SECRET]""#)
        // The price, the same as the `Cookie:` header's on main: a comma run is judged whole.
        XCTAssertEqual(redact(#"document.cookie = "theme=dark,lang=en""#), #"document.cookie = "theme=[SECRET]""#)
        XCTAssertEqual(redact("Cookie: theme=dark,lang=en"), "Cookie: theme=[SECRET]")
    }

    /// 13g's cap (coordinator review of the second bot review): at most `innerPairCap` inner
    /// pairs of one refused comma run are judged to the run's end. Past it a pair is judged at
    /// its own comma only, as on 9f00428, so its own accepted value still goes; the long-run gap
    /// it leaves is pinned so a change to it is a decision.
    func testInnerRunCapKeepsPerCommaJudgment() {
        let k = CookieChain.innerPairCap
        let refusedPairs = { (count: Int) in String(repeating: "a=https://y,", count: count) }
        // The secret pair as the K-th inner pair: inside the cap, judged to the run's end.
        let inside = #"document.cookie = "next=https://x,"# + refusedPairs(k - 1) + "sid=abc," + S + #"""#
        XCTAssertEqual(redact(inside), #"document.cookie = "next=https://x,"# + refusedPairs(k - 1) + #"sid=[SECRET]""#)
        // Past the cap, a value accepted at its own comma still goes (9f00428's judgment).
        let ownComma = #"document.cookie = "next=https://x,"# + refusedPairs(k) + "sid=" + S + #",x=y""#
        XCTAssertEqual(redact(ownComma), #"document.cookie = "next=https://x,"# + refusedPairs(k) + #"sid=[SECRET],x=y""#)
        // Past the cap, with nothing after the secret: 13h's last cut is the run's end, so
        // `abc,<v>` is judged to it once (CHE-180 review). 9f00428 and main left it.
        let past = #"document.cookie = "next=https://x,"# + refusedPairs(k) + "sid=abc," + S + #"""#
        XCTAssertEqual(redact(past), #"document.cookie = "next=https://x,"# + refusedPairs(k) + #"sid=[SECRET]""#)
    }

    /// CHE-180 review: a pair whose piece is the last stop of a refused run, past the cap, is
    /// judged up to the run's end, in a header and in an assignment.
    func testPastCapLastPairJudgedToRunEnd() {
        let pairs = String(repeating: "a=https://y,", count: CookieChain.innerPairCap)
        for (input, kept) in [
            ("Cookie: a=b, next=https://x," + pairs + "sid=abc," + S, "Cookie: a=b, next=https://x," + pairs + "sid="),
            ("Cookie: next=https://x," + pairs + "sid=abc," + S, "Cookie: next=https://x," + pairs + "sid="),
            (#"document.cookie = "next=https://x,"# + pairs + "sid=abc," + S + #"""#, #"document.cookie = "next=https://x,"# + pairs + "sid="),
        ] {
            let out = redact(input)
            XCTAssertFalse(out.contains(S), input)
            XCTAssertTrue(out.hasPrefix(kept + "[SECRET]"), out)
        }
    }

    /// CHE-146 item 4c: a Cookie header assigned in code. The cue is `cookie`, `=` and a quote
    /// (`'`, `"` or a backtick); the pairs inside that quote are read as loose pairs.
    func testCookieAssignedInCode() {
        XCTAssertEqual(redact("headers['Cookie'] = 'sid=\(S)'"), "headers['Cookie'] = 'sid=[SECRET]'")
        XCTAssertEqual(redact(#"headers["Cookie"] = "a=b; sid="# + S + #"""#), #"headers["Cookie"] = "a=b; sid=[SECRET]""#)
        XCTAssertEqual(redact("headers.Cookie = 'sid=\(S)'"), "headers.Cookie = 'sid=[SECRET]'")
        XCTAssertEqual(redact("req.headers.cookie = `sid=\(S)`"), "req.headers.cookie = `sid=[SECRET]`")
        XCTAssertEqual(redact(#"document.cookie = "sid="# + S + #"; path=/""#), #"document.cookie = "sid=[SECRET]; path=/""#)
        XCTAssertEqual(redact(#"Cookie = "sid="# + S + #"""#), #"Cookie = "sid=[SECRET]""#)
    }

    /// An assignment cue inside a `Cookie:` header's region (a pair whose name ends in `cookie`,
    /// with a quoted value) must not cut that region: the name and `=` would land in one region
    /// and the value in the next, and rule 13 would read neither. Rule 13 without assignment
    /// cues redacted these; the first version with them lost them (pre-push review).
    func testAssignmentCueInsideAHeaderKeepsItsRegion() {
        XCTAssertEqual(redact("Cookie: a=b, x-cookie=\"\(S)\""), "Cookie: a=b, x-cookie=\"[SECRET]\"")
        XCTAssertEqual(redact("Cookie: sid = x; my.cookie = \"\(S)\""), "Cookie: sid = x; my.cookie = \"[SECRET]\"")
        XCTAssertEqual(redact("Cookie: a=b x-cookie=\"\(S)\""), "Cookie: a=b x-cookie=\"[SECRET]\"")
        // Outside every header region the assignment cues still start their own region: on the
        // next line, and after a header that its own closing quote already ended.
        XCTAssertEqual(redact("Cookie: a=b\nheaders['Cookie'] = 'sid=\(S)'"), "Cookie: a=b\nheaders['Cookie'] = 'sid=[SECRET]'")
        XCTAssertEqual(redact(#""Cookie": "a=b"; document.cookie = "sid="# + S + #"; path=/""#),
                       #""Cookie": "a=b"; document.cookie = "sid=[SECRET]; path=/""#)
        XCTAssertEqual(redact(#"document.cookie = "sid="# + S + #"; path=/""#), #"document.cookie = "sid=[SECRET]; path=/""#)
    }

    /// Prose and code that look a little like loose pairs stay as they are (green on main too),
    /// and three lines main already redacts keep main's output byte for byte.
    func testLoosePairsLeaveProseAlone() {
        for line in ["Cookie: the header is a list of pairs, each pair is name=value, see RFC 6265",
                     "Cookie: a = b",
                     "Cookie: where n = 123456 and m = 7",
                     "Cookie: session expired at t=1700000000",
                     #"cookie = "enabled""#,
                     #"if (cookie == "abc=def123456") {"#,
                     #"const cookieName = "uid=abcdef123456""#,
                     #"set_cookie = "uid=abcdef123456""#] {
            XCTAssertEqual(redact(line), line)
        }
        // Already fine on main: the chain takes the comma run whole, or the encoded JSON whole.
        XCTAssertEqual(redact("Cookie: a=b,sid=\(S)"), "Cookie: a=[SECRET]")
        XCTAssertEqual(redact("Cookie: sid=\(S), theme=dark"), "Cookie: sid=[SECRET]")
        XCTAssertEqual(redact("Cookie: session=%7B%22id%22%3A%22\(S)%22%7D"), "Cookie: session=[SECRET]")
    }

    /// The price of rule 13, pinned so a change to it is a decision: values after a `,` or after
    /// one bare word are judged now. The `;` twins of the first two already redact on main.
    func testLoosePairCostsArePinned() {
        XCTAssertEqual(redact("Cookie: disabled, timeout=30000ms"), "Cookie: disabled, timeout=[SECRET]")
        XCTAssertEqual(redact("Cookie: a=b, Domain=example.com"), "Cookie: a=b, Domain=[SECRET]")
        XCTAssertEqual(redact("Cookie: the id=1234567890 was rejected"), "Cookie: the id=[SECRET] was rejected")
        // The twins main already redacts.
        XCTAssertEqual(redact("Cookie: disabled; timeout=30000ms"), "Cookie: disabled; timeout=[SECRET]")
        XCTAssertEqual(redact("Cookie: a=b; Domain=example.com"), "Cookie: a=b; Domain=[SECRET]")
    }

    /// Rule 13 is linear: four times the input takes about four times as long, where a quadratic
    /// pass would take about sixteen. The bound of 8 sits between the two, so one slow run on a
    /// busy machine does not fail the gate. Each size is timed five times and the fastest kept.
    func testLoosePassIsLinear() {
        func fastest(_ s: String) -> Double {
            var best = Double.infinity
            for _ in 0..<5 {
                let t0 = Date()
                _ = CookieChain.scannerRanges(in: s)
                best = min(best, Date().timeIntervalSince(t0))
            }
            return best
        }
        func ratio(_ unit: String, prefix: String) -> Double {
            let reps = { (units: Int) in prefix + String(repeating: unit, count: units / unit.utf16.count) }
            let small = fastest(reps(100_000)), large = fastest(reps(400_000))
            return large / max(small, 1e-6)
        }
        let spaced = ratio("a = b, ", prefix: "Cookie: ")
        let assigned = ratio("cookie = \"", prefix: "")
        XCTAssertLessThan(spaced, 8, "`a = b, ` after one cue: 400k/100k time ratio \(spaced)")
        XCTAssertLessThan(assigned, 8, "`cookie = \"` repeated: 400k/100k time ratio \(assigned)")
        // Rule 14's cues and 13f's second reading (CHE-176 to CHE-178).
        for (unit, prefix) in [("-b '", "curl "), ("-b a=", "curl "), ("'Cookie', '", ""), ("a=' ", "Cookie: "),
                               (", a=' ' ", "Cookie: "), (" \\\n", "curl "), ("\r", "curl "), (" \r", "curl \\"), (" -sSLb'", "curl"),
                               (" -", "curl"), ("=' a,", "Cookie: s")] {
            let r = ratio(unit, prefix: prefix)
            XCTAssertLessThan(r, 8, "\(unit.debugDescription) repeated: 400k/100k time ratio \(r)")
        }
        // 13g in header regions and 13h's cut (CHE-180, CHE-181).
        for (unit, prefix) in [(", sid=abc,x", "Cookie: a=b"), ("a=https://y,", "Cookie: a=b, n="), ("x,", "Cookie: a=b, s=1,"),
                               ("abc,x,r=https://z,", "Cookie: a=b, s="), (",a=/x/y", "document.cookie = \"s=1"),
                               ("a=/x/y,zz,", "Cookie: a=b, "), ("a=/x/y,a=/x/y,a=/x/y,a=/x/y,a=/x/y,a=/x/y, ", "Cookie: a=b, "),
                               ("sid=abc,de,ret=https://z ", "Cookie: a=b, "), ("a=/x/y,zz,", "document.cookie = \""),
                               ("x=,", "document.cookie = \"s=1,")] {
            let r = ratio(unit, prefix: prefix)
            XCTAssertLessThan(r, 8, "\(unit.debugDescription) repeated: 400k/100k time ratio \(r)")
        }
        // 13h with many empty pairs before a long comma stretch and one later pair, past 13g's
        // cap (pre-push review): each `x=` must not walk the commas again.
        for prefix in ["document.cookie = \"s=/a/b," + String(repeating: "a=https://y,", count: 4),
                       "Cookie: a=b, s=/a/b," + String(repeating: "a=https://y,", count: 4)] {
            func shape(_ units: Int) -> String {
                prefix + String(repeating: "x=,", count: units / 12) + String(repeating: ",", count: units / 2) + "r=1"
            }
            let r = fastest(shape(400_000)) / max(fastest(shape(100_000)), 1e-6)
            XCTAssertLessThan(r, 8, "`x=,` then commas then a pair: 400k/100k time ratio \(r)")
        }
    }

    // MARK: Cookie sources the scanner missed (CHE-176, CHE-177, CHE-178)
    //
    // Each input below leaked on ce8487d and on main 85b3121 (after #80): no `Cookie:` cue for a
    // curl flag or a call argument, and no reading of a value after a single quote and a space.

    /// CHE-176: curl's `-b` and `--cookie` flags. Chrome's "Copy as cURL" writes
    /// `-b '<pairs>'` on its own continuation line, `$'...'` when the text needs escapes.
    /// CHE-199's attached cue never cuts another cue's region: differential fuzz case 49834,
    /// where `-bsid=` inside the call argument's value cut it and lost main's hit.
    func testAttachedCurlCueKeepsMainReading() {
        for s in ["CURL \":\"ret=https://z-cookie=\"30000ms -sSLb (\"Cookie\", \"note='' -bsid=",
                  "curl -sSLb (\"Cookie\", \"note='' -bsid="] {
            let main = CookieChainMainAF48CE4.scannerRanges(in: s), live = CookieChain.scannerRanges(in: s)
            XCTAssertFalse(main.isEmpty, s)
            for w in main {
                XCTAssertTrue(live.contains { $0.location <= w.location && NSMaxRange($0) >= NSMaxRange(w) }, "\(s): \(w) not in \(live)")
            }
        }
    }

    func testCurlCookieFlags() {
        XCTAssertEqual(redact("curl -b 'sid=\(S)'"), "curl -b 'sid=[SECRET]'")
        XCTAssertEqual(redact("curl --cookie \"sid=\(S)\""), "curl --cookie \"sid=[SECRET]\"")
        XCTAssertEqual(redact("  -b 'a=b; sid=\(S); t=\(S2)' \\"), "  -b 'a=b; sid=[SECRET]; t=[SECRET]' \\")
        XCTAssertEqual(redact("curl -b $'sid=\(S)'"), "curl -b $'sid=[SECRET]'")
        XCTAssertEqual(redact("curl -b \"theme=dark, sid = \(S)\" https://example.com"),
                       "curl -b \"theme=dark, sid = [SECRET]\" https://example.com")
        let chrome = "curl 'https://example.com/api' \\\n  -H 'accept: */*' \\\n  -b 'theme=dark; sid=\(S)' \\\n  -H 'user-agent: x'"
        XCTAssertEqual(redact(chrome), "curl 'https://example.com/api' \\\n  -H 'accept: */*' \\\n  -b 'theme=dark; sid=[SECRET]' \\\n  -H 'user-agent: x'")
        // Unquoted, the value is one shell word. A bare `-b` needs `curl` earlier in the same
        // command (the line, or lines joined by a trailing `\`); `--cookie` does not.
        XCTAssertEqual(redact("curl -b sid=\(S) https://example.com"), "curl -b sid=[SECRET] https://example.com")
        XCTAssertEqual(redact("curl --cookie sid=\(S)"), "curl --cookie sid=[SECRET]")
        XCTAssertEqual(redact("--cookie sid=\(S);t=\(S2) -o out"), "--cookie sid=[SECRET];t=[SECRET] -o out")
        XCTAssertEqual(redact("curl https://example.com \\\n  -b sid=\(S)"), "curl https://example.com \\\n  -b sid=[SECRET]")
        XCTAssertEqual(redact("curl https://example.com \\\r\n  -b sid=\(S)"), "curl https://example.com \\\r\n  -b sid=[SECRET]")
        // No chain reads these regions, so a value with commas is judged whole there too, as in
        // an assignment cue's region (13g).
        XCTAssertEqual(redact("curl -b 'sid=abc,\(S)'"), "curl -b 'sid=[SECRET]'")
        XCTAssertEqual(redact("xhr.setRequestHeader('Cookie', 'sid=abc,\(S)')"), "xhr.setRequestHeader('Cookie', 'sid=[SECRET]')")
        // `--cookie=<pairs>`, and cmd's `^"` quoting ("Copy as cURL (cmd)").
        XCTAssertEqual(redact("curl --cookie=sid=\(S)"), "curl --cookie=sid=[SECRET]")
        XCTAssertEqual(redact("curl -b ^\"sid=\(S)^\""), "curl -b ^\"sid=[SECRET]\"")
        // With `curl` in the command the argument is read whatever its first pair looks like
        // (bot review on #81): a bracketed, colon or slash name first, or a leading space.
        XCTAssertEqual(redact("curl -b \"cart[1]=x; sid=\(S)\""), "curl -b \"cart[1]=x; sid=[SECRET]\"")
        XCTAssertEqual(redact("curl -b 'a:b=1; sid=\(S)'"), "curl -b 'a:b=1; sid=[SECRET]'")
        XCTAssertEqual(redact("curl -b 'a/b=1; sid=\(S)'"), "curl -b 'a/b=1; sid=[SECRET]'")
        XCTAssertEqual(redact("curl -b ' sid=\(S)'"), "curl -b ' sid=[SECRET]'")
        // Clustered and attached short flags, and an upper-case `CURL`.
        XCTAssertEqual(redact("curl -sb 'sid=\(S)'"), "curl -sb 'sid=[SECRET]'")
        XCTAssertEqual(redact("curl -sSLb 'sid=\(S)' https://example.com"), "curl -sSLb 'sid=[SECRET]' https://example.com")
        XCTAssertEqual(redact("curl -b'sid=\(S)'"), "curl -b'sid=[SECRET]'")
        XCTAssertEqual(redact("CURL -b sid=\(S)"), "CURL -b sid=[SECRET]")
        // CHE-199: an unquoted value attached to the flag, alone or after a cluster.
        XCTAssertEqual(redact("curl -bsid=\(S) https://example.com"), "curl -bsid=[SECRET] https://example.com")
        XCTAssertEqual(redact("curl -sSLbsid=\(S)"), "curl -sSLbsid=[SECRET]")
        XCTAssertEqual(redact("curl -bsid=\(S);t=\(S2)"), "curl -bsid=[SECRET];t=[SECRET]")
        XCTAssertEqual(redact("curl -b_ga=\(S)"), "curl -b_ga=[SECRET]")
        // A name that ends in `b`: the value still starts after the first `b` (pre-push review).
        XCTAssertEqual(redact("curl -bweb=\(S)"), "curl -bweb=[SECRET]")
        XCTAssertEqual(redact("curl -bb=\(S)"), "curl -bb=[SECRET]")
        XCTAssertEqual(redact("curl -sSLbsub=\(S)"), "curl -sSLbsub=[SECRET]")
        XCTAssertEqual(redact("curl https://example.com \\\n  -bsid=\(S)"), "curl https://example.com \\\n  -bsid=[SECRET]")
        // curl's no-value short flags that are not letters (`-4`, `-6`, `-#`, `-0` to `-3`, `-:`)
        // may come before the `b` too, and a cookie name may start with `-` (Neon review).
        XCTAssertEqual(redact("curl -s4bsid=\(S) https://example.com"), "curl -s4bsid=[SECRET] https://example.com")
        XCTAssertEqual(redact("curl -sSL6bsid=\(S)"), "curl -sSL6bsid=[SECRET]")
        XCTAssertEqual(redact("curl -s#bsid=\(S)"), "curl -s#bsid=[SECRET]")
        XCTAssertEqual(redact("curl -4bsid=\(S)"), "curl -4bsid=[SECRET]")
        XCTAssertEqual(redact("curl -4b 'sid=\(S)'"), "curl -4b 'sid=[SECRET]'")
        XCTAssertEqual(redact("curl -b-sid=\(S) https://example.com"), "curl -b-sid=[SECRET] https://example.com")
        XCTAssertEqual(redact("curl -:bsid=\(S)"), "curl -:bsid=[SECRET]")
        XCTAssertEqual(redact("curl -0bsid=\(S)"), "curl -0bsid=[SECRET]")
        XCTAssertEqual(redact("curl -3bsid=\(S)"), "curl -3bsid=[SECRET]")
        XCTAssertEqual(redact("curl -bsid=\"\(S)\""), "curl -bsid=\"[SECRET]\"")
        // A quoted or escaped `;` or `|` does not end curl's command, and a new `curl` after a
        // separator starts its own (Fable review).
        XCTAssertEqual(redact("curl -H 'X-A: 1; b|c' -bsid=\(S)"), "curl -H 'X-A: 1; b|c' -bsid=[SECRET]")
        XCTAssertEqual(redact("curl -H \"X-A: 1 && 2\" -bsid=\(S)"), "curl -H \"X-A: 1 && 2\" -bsid=[SECRET]")
        XCTAssertEqual(redact("curl -d a\\;b -bsid=\(S)"), "curl -d a\\;b -bsid=[SECRET]")
        XCTAssertEqual(redact("cd /tmp; curl -bsid=\(S)"), "cd /tmp; curl -bsid=[SECRET]")
        XCTAssertEqual(redact("curl -sO https://example.com/x && curl -bsid=\(S)"), "curl -sO https://example.com/x && curl -bsid=[SECRET]")
        // Quoting the gate does not model keeps the reading on, so a doubt masks (second review):
        // `$'...'` with `\'`, PowerShell's backtick before `"`, and `$( )` or backtick substitutions.
        for line in ["curl -d $'it\\'s; x' -bsid=\(S)", "curl -H $'X-Note: O\\'Brien; ok' -bsid=\(S)",
                     "curl.exe -H \"X-A: a`\"b; c\" -bsid=\(S)", "curl -H X-T:$(date;echo) -bsid=\(S)",
                     "curl -H \"X-T: `date;echo`\" -bsid=\(S)", "curl -H X-T:`date;echo` -bsid=\(S)",
                     "curl -u admin:$(cat pw | base64) -bsid=\(S)",
                     "curl -H \"X: $(jq -r \".a | tostring\" f)\" -bsid=\(S)",
                     "curl <(echo a; echo b) -bsid=\(S)",
                     "curl -H \"X-Date: `date`\" -A \"Mozilla/5.0 (X11; Linux x86_64)\" -bsid=\(S)",
                     "curl -d \"a=`id`\" -d \"a=1;b=2\" -bsid=\(S)",
                     "curl -d \\$'a\\'b' ; x' -bsid=\(S)"] {
            let out = redact(line)
            XCTAssertFalse(out.contains(S), line)
            XCTAssertTrue(out.hasSuffix("-bsid=[SECRET]"), out)
        }
        // A flag inside another flag's quoted value does not cut that value (pre-push review).
        XCTAssertEqual(redact("curl --cookie 'note=a -b x; sid=\(S)'"), "curl --cookie 'note=a -b x; sid=[SECRET]'")
        // ...and a later flag is still read when the first value's end is misjudged (second review).
        XCTAssertFalse(redact("curl -b \"a=1\"&& curl --cookie \"sid=\(S)\"").contains(S))
        XCTAssertFalse(redact("curl -b 'a=1'\"$X\" --cookie 'sid=\(S)'").contains(S))
        XCTAssertFalse(redact("curl -b 'theme=dark --cookie \"sid=\(S)\"").contains(S))
        XCTAssertFalse(redact("curl -b \"theme=dark\\\" --cookie sid=\(S)").contains(S))
        XCTAssertFalse(redact("xhr.setRequestHeader('Cookie', 'a=1'+x); curl -b 'sid=\(S)'").contains(S))
        XCTAssertFalse(redact("curl -b 'note -b sid=\(S)'").contains(S))
        // A pair #80 already read as a loose pair keeps #80's wider hit (the quote with it).
        XCTAssertEqual(redact("Cookie: a=b -b 'sid=\(S)'"), "Cookie: a=b -b 'sid=[SECRET]")
    }

    /// CHE-402: attached `-b` values the CHE-199 reading missed (#170 review). Each line hands curl
    /// a cookie: a name that starts with `^`, `[` or `:`, an escaped space, a quoted flag word, a
    /// `\` line continuation after the flag, and quoting the gate did not model.
    func testAttachedCurlCookieEdges() {
        XCTAssertEqual(redact("curl -b^sid=\(S)"), "curl -b^sid=[SECRET]")
        XCTAssertEqual(redact("curl -b[sid=\(S) https://example.com"), "curl -b[sid=[SECRET] https://example.com")
        XCTAssertEqual(redact("curl -b:sid=\(S)"), "curl -b:sid=[SECRET]")
        XCTAssertFalse(redact("curl -b`sid=\(S)").contains(S))
        // An escaped space does not end the shell word, so the next pair is curl's too.
        let escaped = redact("curl -bsid=\(S)\\;\\ t=\(S2)")
        XCTAssertFalse(escaped.contains(S), escaped)
        XCTAssertFalse(escaped.contains(S2), escaped)
        // The whole flag word quoted.
        XCTAssertEqual(redact("curl \"-bsid=\(S); t=\(S2)\""), "curl \"-bsid=[SECRET]; t=[SECRET]\"")
        XCTAssertEqual(redact("curl '-bsid=\(S)' https://example.com"), "curl '-bsid=[SECRET]' https://example.com")
        // A pipe glued to the value stays in it, as on main: a cut there showed values main
        // masks (#196 reviews), so `|jq` over-masks until CHE-482 redoes the pipe stop.
        XCTAssertEqual(redact("curl -bsid=\(S)|jq ."), "curl -bsid=[SECRET] .")
        XCTAssertEqual(redact("curl -bsid=\(S)|tee out.txt"), "curl -bsid=[SECRET] out.txt")
        // `\` and a line break between the flag and its value join the lines.
        XCTAssertEqual(redact("curl -b\\\nsid=\(S)"), "curl -b\\\nsid=[SECRET]")
        XCTAssertEqual(redact("curl -b\\\r\n  sid=\(S)"), "curl -b\\\r\n  sid=[SECRET]")
        XCTAssertEqual(redact("curl -b \\\n  sid=\(S)"), "curl -b \\\n  sid=[SECRET]")
        XCTAssertEqual(redact("curl -b \\\n  'sid=\(S)'"), "curl -b \\\n  'sid=[SECRET]'")
        XCTAssertEqual(redact("curl -b\\\n  \"sid=\(S)\""), "curl -b\\\n  \"sid=[SECRET]\"")
        XCTAssertEqual(redact("curl -sSLb\\\nsid=\(S)|jq ."), "curl -sSLb\\\nsid=[SECRET] .")
        XCTAssertEqual(redact("curl -b \\\n  sid=\(S)|jq ."), "curl -b \\\n  sid=[SECRET] .")
        // A PowerShell `"C:\tmp\"` ends at its `"` there, so the `\` before it is a doubt; a
        // backtick before `;`, `|` or `&` outside quotes is PowerShell's escape.
        for line in ["curl.exe -o \"C:\\tmp\\\" -H \"a; b\" -bsid=\(S)",
                     "curl.exe -H \"X: C:\\tmp\\\" -d \"a|b\" -bsid=\(S)",
                     "curl.exe -d a`;b`;c -bsid=\(S)",
                     "curl.exe -d a`|b -bsid=\(S)",
                     // A quoted value across a line break with no `\` keeps its quote open.
                     "curl -d \"a\nb; c\" -bsid=\(S)",
                     "curl -d 'a\nb; c' -bsid=\(S)"] {
            let out = redact(line)
            XCTAssertFalse(out.contains(S), line)
            XCTAssertTrue(out.hasSuffix("-bsid=[SECRET]"), out)
        }
        // Still no curl, or a new command: the attached reading stays off.
        for line in ["git checkout -b^x=\(S)", "git checkout -b[x=\(S)", "git log \"-bx=\(S)\"",
                     "git checkout -b\\\nrel=\(S)", "echo \"a\n\ngit checkout -bx=\(S)",
                     "curl -d \"a\"\ngit checkout -bx=\(S)"] {
            XCTAssertEqual(redact(line), line)
        }
        // A stray quote on a line with no curl (prose) ends with its line, so curl's quoted
        // separators on the next line stay quoted (Fable review).
        for line in ["Here's the failing request:\ncurl -H 'Accept: text/html;q=0.9' -bsid=\(S) https://example.com",
                     "# don't forget the cookie\ncurl -d 'a|b' -bsid=\(S) https://example.com"] {
            XCTAssertFalse(redact(line).contains(S), line)
        }
        // A `|` escaped for PowerShell or cmd, or any other `|`, may be part of the value: it
        // stays in the region, as on main (Fable review).
        for line in ["curl.exe -bremember=1`|\(S2)", "curl -bremember=1^|\(S2)",
                     "curl.exe -bsid=\(S)`|\(S2)", "curl -bsid=abc|\(S2)"] {
            let out = redact(line)
            XCTAssertFalse(out.contains(S2), out)
        }
        XCTAssertEqual(redact("curl -bsid=\(S)| jq ."), "curl -bsid=[SECRET] jq .")
    }

    /// CHE-402: a quote that opens inside a bare `-b` word runs to its close, as the shell reads
    /// it (#170 review): `-buid="<v>; t=<v2>"` gives curl both pairs. CHE-245 makes `sid` a SECRET
    /// key too, so that rule masks the whole quoted value as one span; this pin probes the Cookie
    /// rule with `uid`, which no rule reads as a key, as the other pins above do.
    func testQuoteOpenedInsideABareCookieWord() {
        XCTAssertEqual(redact("curl -buid=\"\(S); t=\(S2)\""), "curl -buid=\"[SECRET]; t=[SECRET]\"")
        XCTAssertEqual(redact("curl -b uid=\"\(S); t=\(S2)\""), "curl -b uid=\"[SECRET]; t=[SECRET]\"")
        // A `'` is a value unit, so it goes with the value, as `Cookie: sid='<v>` does on main.
        XCTAssertEqual(redact("curl -buid='\(S); t=\(S2)'"), "curl -buid=[SECRET]; t=[SECRET]")
        XCTAssertEqual(redact("curl --cookie uid='\(S); t=\(S2)' https://example.com"),
                       "curl --cookie uid=[SECRET]; t=[SECRET] https://example.com")
        XCTAssertEqual(redact("curl -buid=\"\(S); t=\(S2)\" https://example.com"),
                       "curl -buid=\"[SECRET]; t=[SECRET]\" https://example.com")
        // An unclosed quote still ends at the line break.
        XCTAssertEqual(redact("curl -buid=\"\(S); t=\(S2)\nnext line"), "curl -buid=\"[SECRET]; t=[SECRET]\nnext line")
    }

    /// CHE-402: a later flag that such a quote swallows is still read as main read it, where
    /// the bare word ended at the first space. Else a `'Cookie',` cue (14b) after it cuts the
    /// later flag's region short: differential fuzz, case 53080.
    func testFlagInsideAQuotedBareWordKeepsMainsReading() {
        XCTAssertEqual(redact("curl --cookie=a'b --cookie 'sid=\(S)'Cookie',\n 'x'"),
                       "curl --cookie=a'b --cookie 'sid=[SECRET]',\n 'x'")
        XCTAssertEqual(redact("--cookie=a'= --cookie 'en sid=\(S)'Cookie',\n '\""),
                       "--cookie=a'= [SECRET] 'en sid=[SECRET]',\n '\"")
    }

    // MARK: CHE-482 over-masks of the attached reading (#170 review)
    //
    // Each line below masked more than the cookie on 20e85d7f. The text now left visible is
    // outside the value curl gets; the must-mask lines pin where a doubt keeps the old reading.

    /// A glued `&&` after an attached value is the shell's, as a glued `|` is.
    func testGluedAndAndEndsTheAttachedWord() {
        XCTAssertEqual(redact("curl -bsid=\(S)&& echo hi"), "curl -bsid=[SECRET]&& echo hi")
        // Glued on both sides, the word after `&&` may be part of the value: it masks, as on
        // main (#196 review, Ryan's pick A).
        XCTAssertEqual(redact("curl -bsid=\(S)&&echo hi"), "curl -bsid=[SECRET] hi")
        XCTAssertEqual(redact("curl -sSLbsid=\(S)&&jq ."), "curl -sSLbsid=[SECRET] .")
        XCTAssertEqual(redact("curl -sSLbsid=\(S)&& jq ."), "curl -sSLbsid=[SECRET]&& jq .")
        // An escaped `&&`, or one with no command word after it, may be part of the value.
        for line in ["curl -bsid=abc&&\(S2)", "curl -bsid=\(S)^&&\(S2)", "curl.exe -bsid=\(S)`&&\(S2)",
                     "curl -bsid=abc&&>\(S2)"] {
            XCTAssertFalse(redact(line).contains(S2), line)
        }
    }

    /// A single `&` that runs the command in the background ends the attached word and curl's
    /// simple command; one inside a word (a URL's query) is a doubt and changes nothing.
    func testSingleAmpersandEndsTheAttachedReading() {
        XCTAssertEqual(redact("curl -bsid=\(S)& echo hi"), "curl -bsid=[SECRET]& echo hi")
        XCTAssertEqual(redact("curl -bsid=\(S)&"), "curl -bsid=[SECRET]&")
        for line in ["curl https://example.com & git checkout -bx=\(S)",
                     "curl -sO https://example.com/x &\ngit checkout -bx=\(S)",
                     "curl -O https://example.com/a & go test -bench=\(S)",
                     "curl -s https://example.com/a &git checkout -bx=\(S)"] {
            XCTAssertEqual(redact(line), line)
        }
        for line in ["curl -bsid=abc&tok=\(S2)", "curl https://example.com/?a=1&b=2 -bsid=\(S2)",
                     "curl https://example.com 2>&1 -bsid=\(S2)", "curl -bsid=\(S2)&>log",
                     "curl https://example.com &>log -bsid=\(S2)", "curl -bsid=abc>&\(S2)",
                     "curl x & \"$client\" -buid=\(S2)", "curl x & env \"$client\" -buid=\(S2)",
                     // A launcher runs a later argument as the program (pre-push review).
                     "curl -s https://example.com & nohup \"$CURL\" -bsid=\(S2)",
                     "curl x | nohup \"$C\" -4b 'sid=\(S2)'", "curl x && time \"$C\" -bsid=\(S2)",
                     "curl x & timeout 5 \"$C\" -bsid=\(S2)", "curl x && nice \"$C\" -4b uid=\(S2)",
                     // Any case, shells, remote and Windows launchers, and a flag after a stray `&` (Neon review).
                     "curl -s https://example.com & NOHUP \"$CURL\" -bsid=\(S2)",
                     "curl -s https://example.com & bash -c \"$CURL -bsid=\(S2)\"",
                     "curl -s https://example.com & ssh host \"$CURL -bsid=\(S2)\"",
                     "curl -s https://example.com & cmd /c \"%CURL% -bsid=\(S2)\"",
                     "curl https://example.com/?a=1 & -s -bsid=\(S2)",
                     // Any word not known to be a plain command may launch curl (bot review on #338).
                     "curl -s https://a & gtimeout 5 \"$C\" -bsid=\(S2)", "curl -s https://a & wsl $C -bsid=\(S2)",
                     "curl -s https://a & iex \"$c -bsid=\(S2)\"", "bash -c \"curl -s https://a | retry $C -bsid=\(S2)\"",
                     "curl x & foo \"$C\" -bsid=\(S2)",
                     // A JSON or log escape right after `curl` is not a Windows directory.
                     "{\"cmd\": \"curl\\n  -bsid=\(S2)\"}", "{\"cmd\": \"curl\\t-s -bsid=\(S2)\"}",
                     "{\"cmd\": \"curl\\t-s -4b 'sid=\(S2)'\"}",
                     "curl x && cu\\rl -4b uid=\(S2)", "curl x|tail -4b uid=\(S2)",
                     // A quote since `curl` may have the wrong parity (a stray `'`): the `&` may be quoted.
                     "curl -d a') -H 'e & tool -sbsid=\(S2)", "curl -d a') -H 'e & tool -s4bsid=\(S2)",
                     // A later `curl` in the doubtful stretch keeps the doubt (pre-push review).
                     "it's: curl -d 'see curl & retry' -bsid=\(S2)",
                     "curl -d a') -H 'e curl & tool -sbsid=\(S2)", "curl -d a') -H 'e curl & tool -s4bsid=\(S2)"] {
            XCTAssertFalse(redact(line).contains(S2), line)
        }
    }

    /// A `curl` that starts inside a quote (`bash -c "curl ..."`) ends at that quote's own `|`,
    /// `&&` or background `&`: the inner shell splits there. Not at `;`, where cmd (reading `'` as
    /// text) does not split. A quote that opened after `curl` (a header value) keeps its
    /// separators, and so does any quote with other quoting anywhere inside it.
    func testSeparatorInsideAWrapperQuoteEndsTheInnerCurl() {
        for line in ["bash -c \"curl -sO https://example.com/x && git checkout -bx=\(S)\"",
                     "ssh host \"curl -s https://example.com | git checkout -bx=\(S)\"",
                     "bash -c \"curl -s https://example.com & git checkout -bx=\(S)\"",
                     "bash -c \"curl -s https://example.com && go test\" -bench=\(S)"] {
            XCTAssertEqual(redact(line), line)
        }
        for line in ["bash -c \"curl -bsid=\(S2)\"", "bash -c \"cd /tmp && curl -bsid=\(S2)\"",
                     "curl -H \"X-Note: curl && more\" -bsid=\(S2)",
                     "curl -H 'X: curl; b' -bsid=\(S2)",
                     "5\" screen: curl -H 'X: a && b' -bsid=\(S2)",
                     "it's: curl -d a\\;b -bsid=\(S2)",
                     "echo \"curl $(x; y) -bsid=\(S2)\"",
                     "bash -c 'curl -d \"a; b\" -bsid=\(S2)'",
                     // cmd reads `'` as text and does not split at `;`: all of it is curl's there.
                     "sh -c 'curl -sO https://example.com/x; git checkout -bx=\(S2)'",
                     // A `'` before the inner `curl` may still be open as the inner shell reads it.
                     "bash -c \"echo 'x; curl -s https://example.com; tool -s4bsid=\(S2)\"",
                     "echo \"see curl\" -bsid=\(S2)",
                     // A quote opened after `;` is still in curl's command as cmd reads it.
                     "curl -d a;b -H \"X: curl | more\" -bsid=\(S2)",
                     "curl -d a;b -H \"X: curl && more\" -s4bsid=\(S2)",
                     // `>|` (bash's clobber redirect) is no pipe.
                     "bash -c \"curl -s https://example.com >| out.txt -bsid=\(S2)\"",
                     "ssh host \"curl -s https://example.com >| f -s4bsid=\(S2)\""] {
            XCTAssertFalse(redact(line).contains(S2), line)
        }
    }

    /// `curl` as a directory in a path (`~/src/curl/build/tool`) is not the command, so the
    /// attached reading stays off. The binary itself (`/usr/bin/curl`, `curl.exe`) still counts,
    /// and so does main's bare `-b` reading.
    func testCurlAsADirectoryIsNotTheCommand() {
        for line in ["~/src/curl/build/tool -bx=\(S)", "./curl/bin/run -bx=\(S)",
                     "C:\\src\\curl\\tool.exe -bx=\(S)", "cd ~/src/curl/ ; make -bx=\(S)",
                     "ls curl/ -bx=\(S)"] {
            XCTAssertEqual(redact(line), line)
        }
        for line in ["/usr/bin/curl -bsid=\(S2)", "C:\\curl\\bin\\curl.exe -bsid=\(S2)",
                     "~/src/curl/curl -bsid=\(S2)", "curl\\\n -bsid=\(S2)",
                     "~/src/curl/build/tool -b sid=\(S2)",
                     // cmd reads `2>&1curl` as a redirect, then `curl`.
                     "echo 2>&1curl ~/src/curl/ -bx=\(S2)", "~/src/curl/x 2>&1CURL -bsid=\(S2)"] {
            XCTAssertFalse(redact(line).contains(S2), line)
        }
    }

    /// curl's digit and symbol flags (`-4`, `-#`) count in a `-b` cluster only inside curl's own
    /// simple command as cmd reads it: `;` does not end it, and a quote opened or closed since
    /// `curl` keeps it past `|` and `&&`. Letter clusters keep main's reading.
    func testDigitClusterNeedsCurlsSimpleCommand() {
        for line in ["curl -s https://example.com && tool -s4b k=\(S)",
                     "curl -s https://example.com | tool -#b 'k=\(S)'"] {
            XCTAssertEqual(redact(line), line)
        }
        for line in ["curl -4b 'sid=\(S2)'", "curl -s#b sid=\(S2)", "curl -s https://example.com; git -sb 'k=\(S2)'",
                     // cmd does not split at `;`, so `-4b` may still be curl's there.
                     "curl -s https://example.com; sort -4b 'k=\(S2)'",
                     // A folder after a real `curl` (cmd: `;` joins them) keeps the reading.
                     "curl -s https://example.com; C:\\curl\\ -bx=\(S2)",
                     "curl -d 'a; b' -4b 'sid=\(S2)'",
                     // `>|` (bash's clobber redirect) and cmd's escaped `^|`, `^&&` end nothing.
                     "curl -s https://example.com >| out.txt -4b sid=\(S2)",
                     "curl -d a^|b -4b sid=\(S2)", "curl -d a^|b -s#b \"sid=\(S2)\"",
                     "curl -d a^&&b -4b sid=\(S2)"] {
            XCTAssertFalse(redact(line).contains(S2), line)
        }
    }

    /// After `|` or `&&`, a word that is neither a known plain command nor a listed launcher
    /// may still run curl from a later argument (`gtimeout 5 "$C" -4b ...`). Its own flags before
    /// its first other argument stay its own; from that argument on, the digit cluster reads as
    /// on deea99e (Astra review on #338).
    func testUnknownLauncherKeepsTheDigitCluster() {
        for line in ["curl x | gtimeout 5 \"$C\" -4b 'uid=\(S2)' https://example.org",
                     "curl x && gtimeout 5 \"$C\" -4b 'uid=\(S2)' https://example.org",
                     "curl x | retry \"$C\" -s#b uid=\(S2)", "curl x && wsl $C -4b uid=\(S2)",
                     "curl x | tool -s; other -4b uid=\(S2)",
                     // The program as a flag's value (pre-push review).
                     "curl x | retry --cmd=$C -4b 'uid=\(S2)'", "curl x && retry -c$C -4b uid=\(S2)",
                     "curl x | retry --exec=\"$C\" -s#b uid=\(S2)"] {
            XCTAssertFalse(redact(line).contains(S2), line)
        }
        for line in ["curl -s https://example.com && tool -s4b k=\(S)",
                     "curl -s https://example.com | tool -#b 'k=\(S)'"] {
            XCTAssertEqual(redact(line), line)
        }
    }

    /// A known plain command narrows only its own command: the next `&`, `|` or `&&` that is not
    /// followed by another plain command gives back the reading deea99e keeps there, outside a
    /// quote and inside a wrapper quote (Astra review on #338).
    func testPlainCommandNarrowsOnlyItsOwnCommand() {
        for line in ["curl x & echo ready & \"$C\" -buid=\(S2) https://example.org",
                     "curl x & echo ready & gtimeout 5 \"$C\" -buid=\(S2)",
                     "curl x & echo 'ready' & \"$C\" -buid=\(S2)",
                     "curl x | tail -1 | \"$C\" -4b 'uid=\(S2)'",
                     "bash -c \"curl x & echo ready & $C -buid=\(S2)\"",
                     "bash -c \"curl x && echo ready && $C -4b uid=\(S2)\""] {
            XCTAssertFalse(redact(line).contains(S2), line)
        }
        for line in ["curl x & echo ready & git checkout -bx=\(S)",
                     "curl x | tail -1 | jq -4b k=\(S)",
                     "bash -c \"curl x & echo ready & git checkout -bx=\(S)\""] {
            XCTAssertEqual(redact(line), line)
        }
    }

    /// CHE-402: the wider bare-word region never drops a later quoted cookie flag from `kept`
    /// (pre-push review): a `'` or `"` in the first word must not swallow `--cookie '...'`.
    func testQuoteInABareWordKeepsALaterQuotedFlag() {
        for line in ["curl -b a=it's --cookie 'x=1 -b y=2; sid=\(S)'",
                     "curl -b a=x\" --cookie 'x=1 -b y=2; sid=\(S)'"] {
            let out = redact(line)
            XCTAssertFalse(out.contains(S), out.debugDescription)
        }
    }

    /// CHE-402: the CHE-149 tail after a second pair whose `=` has a no-break or wide space by
    /// it, or whose name is empty (#169 review).
    func testTwoDroppedClosingQuotesWithOddSpacing() {
        let a = Self.assemble("alpha9" + Self.m + "pass"), b = Self.assemble("beta9" + Self.m + "pass")
        let g = Self.assemble("gamma9" + Self.m + "pass"), d = Self.assemble("delta9" + Self.m + "pass")
        for gap in ["\u{00A0}", "\u{3000}"] {
            for pair in ["; t" + gap + "=\"", "; t=" + gap + "\"", "; t" + gap + "=" + gap + "\""] {
                let out = redact("Cookie: uid=\"\(a) \(b)" + pair + "\(g) \(d)")
                XCTAssertFalse(out.contains(d), out.debugDescription)
                XCTAssertFalse(out.contains(g), out.debugDescription)
            }
        }
        let empty = redact("Cookie: uid=\"\(a) \(b); =\"\(g) \(d)")
        XCTAssertFalse(empty.contains(d), empty)
        XCTAssertFalse(empty.contains(g), empty)
        // A `"`-quoted curl header whose own closing quote comes after the second pair: already
        // masked, pinned here.
        for line in ["curl -H \"Cookie: uid=\"\(a) \(b); t=\" \(g) \(d)",
                     "curl -H \"Cookie: uid=\"\(a) \(b); t=\" -d \"\(g) \(d)\"",
                     "curl -H \"Cookie: uid=\"\(a) \(b); t=\"\" \(g) \(d)\"",
                     "curl -H \"Cookie: uid=\"\(a) \(b); t=\(g) \(d); c=1\""] {
            let out = redact(line)
            XCTAssertFalse(out.contains(d), out)
            XCTAssertFalse(out.contains(g), out)
        }
        // Prose with an empty name still stays.
        XCTAssertEqual(redact("Cookie: a=\"1; =\"see RFC 6265 section 4.1"), "Cookie: a=\"1; =\"see RFC 6265 section 4.1")
    }

    /// CHE-472 (review of CHE-404): a `$`-led name attached to `-b` is read like the spaced
    /// `-b $sid=<v>`. `$'...'` and `$"..."` stay with the quoted reading, and a bare shell
    /// variable with no `=` (`-b$COOKIES`) is not a pair.
    func testAttachedDollarNamedCurlCookie() {
        XCTAssertEqual(redact("curl -b$sid=\(S) https://example.com"), "curl -b$sid=[SECRET] https://example.com")
        XCTAssertEqual(redact("curl -sSLb$sid=\(S);t=\(S2)"), "curl -sSLb$sid=[SECRET];t=[SECRET]")
        XCTAssertEqual(redact("curl -b $sid=\(S)"), "curl -b $sid=[SECRET]")
        XCTAssertEqual(redact("curl -b$'sid=\(S)'"), "curl -b$'sid=[SECRET]'")
        XCTAssertEqual(redact("curl -b$COOKIES https://example.com"), "curl -b$COOKIES https://example.com")
        XCTAssertEqual(redact("curl -b${JAR} https://example.com"), "curl -b${JAR} https://example.com")
    }

    /// CHE-473 (review of CHE-405): a value that opens with an escaped quote, as a header
    /// pasted from a string literal writes it, is read up to its `\"`, `;` or WS.
    func testEscapedQuoteValuesAreRead() {
        XCTAssertEqual(redact("Cookie: uid=\\\"\(S); t=\\\"\(S2)\\\""), "Cookie: uid=\\\"[SECRET]; t=\\\"[SECRET]\\\"")
        XCTAssertEqual(redact("curl -H \"Cookie: uid=\\\"\(S); t=\\\"\(S2)\\\"\" https://example.com"),
                       "curl -H \"Cookie: uid=\\\"[SECRET]; t=\\\"[SECRET]\\\"\" https://example.com")
        // Short plain values stay, as everywhere else.
        XCTAssertEqual(redact("Cookie: theme=\\\"dark\\\"; lang=\\\"en\\\""), "Cookie: theme=\\\"dark\\\"; lang=\\\"en\\\"")
    }

    /// CHE-177: the header name and value as two quoted call arguments.
    func testCookieAsACallArgument() {
        XCTAssertEqual(redact("xhr.setRequestHeader('Cookie', 'sid=\(S)')"), "xhr.setRequestHeader('Cookie', 'sid=[SECRET]')")
        XCTAssertEqual(redact(#"xhr.setRequestHeader("Cookie", "a=b; sid="# + S + #"")"#),
                       #"xhr.setRequestHeader("Cookie", "a=b; sid=[SECRET]")"#)
        XCTAssertEqual(redact("headers.set('cookie', `sid=\(S)`)"), "headers.set('cookie', `sid=[SECRET]`)")
        XCTAssertEqual(redact(#"req.Header.Set("Cookie", "sid="# + S + "; t=" + S2 + #"")"#),
                       #"req.Header.Set("Cookie", "sid=[SECRET]; t=[SECRET]")"#)
        XCTAssertEqual(redact(#"conn.setRequestProperty("Cookie","sid="# + S + #"");"#),
                       #"conn.setRequestProperty("Cookie","sid=[SECRET]");"#)
        XCTAssertEqual(redact(#"headers = [("Cookie", "sid="# + S + #"")]"#), #"headers = [("Cookie", "sid=[SECRET]")]"#)
        // The value on the next line, as a formatter wraps a long call.
        XCTAssertEqual(redact("headers.append('Cookie',\n    'sid=\(S)')"), "headers.append('Cookie',\n    'sid=[SECRET]')")
    }

    /// CHE-178: a single quote, then inline whitespace, then the value: the twin of CHE-146
    /// item 5 (`sid=" <v>`). The quote and the gap stay; only the value goes.
    func testSingleQuoteThenGapBeforeAValue() {
        for gap in [" ", "\t", "\u{00A0}", "\u{3000}"] {
            XCTAssertEqual(redact("Cookie: sid='" + gap + S), "Cookie: sid='" + gap + "[SECRET]", gap.debugDescription)
        }
        XCTAssertEqual(redact("Cookie: sid=' \(S)'"), "Cookie: sid=' [SECRET]'")
        XCTAssertEqual(redact("Cookie: sid=' '\(S)"), "Cookie: sid=' '[SECRET]")
        XCTAssertEqual(redact("Cookie: a=b; sid=' \(S); c=d"), "Cookie: a=b; sid=' [SECRET]; c=d")
        XCTAssertEqual(redact("Cookie: a=b, sid=' \(S)"), "Cookie: a=b, sid=' [SECRET]")
        XCTAssertEqual(redact(#""Cookie": "sid=' "# + S + #"""#), #""Cookie": "sid=' [SECRET]""#)
        XCTAssertEqual(redact("Cookie: sid='' \(S)"), "Cookie: sid='' [SECRET]")
        // A comma run after the gap is judged whole, as rule 4 judges `sid=" abc,<v>`.
        XCTAssertEqual(redact("Cookie: sid=' abc,\(S)"), "Cookie: sid=' [SECRET]")
        XCTAssertEqual(redact("Cookie: sid=' abc,\(S)'"), "Cookie: sid=' [SECRET]'")
        XCTAssertEqual(redact("xhr.setRequestHeader('Cookie', \"sid=' \(S)')\")"), "xhr.setRequestHeader('Cookie', \"sid=' [SECRET]')\")")
        // CHE-245's session-key rule leaves these Cookie values as the Cookie rule wrote them, with
        // one count, and never pairs a dropped quote with the next pair's quote (Neon review).
        let gapped = Redactor().redact("Cookie: sid=' \(S)'")
        XCTAssertEqual(gapped.report.counts, ["SECRET": 1])
        let dropped = "Cookie: sid=' \(S); theme='dark'"
        XCTAssertEqual(redact(dropped),
                       redact(dropped.replacingOccurrences(of: "sid=", with: "uid=")).replacingOccurrences(of: "uid=", with: "sid="))
        // Already redacted before: the quote goes with the value there, as on main.
        XCTAssertEqual(redact("Cookie: sid='\(S)"), "Cookie: sid=[SECRET]")
        XCTAssertEqual(redact("Cookie: sid=''\(S)"), "Cookie: sid=[SECRET]")
    }

    /// CHE-606 (review of CHE-553): a pair with an empty name and inline WS after its `=` hid its
    /// value from every reading, since rule 13 needed 1 to 256 name units and rules 1 to 11 read
    /// no WS after an empty name. Rule 13 now takes an empty name at a hard boundary (13c).
    func testEmptyNameWithAGapAfterEqualsIsRedacted() {
        XCTAssertEqual(redact("Cookie:= \(S)"), "Cookie:= [SECRET]")
        XCTAssertEqual(redact("Cookie: = \(S)"), "Cookie: = [SECRET]")
        XCTAssertEqual(redact("Cookie: =\t\(S)"), "Cookie: =\t[SECRET]")
        XCTAssertEqual(redact("Cookie: a=1; = \(S)"), "Cookie: a=1; = [SECRET]")
        XCTAssertEqual(redact("Cookie:= \" \(S)\""), "Cookie:= \" [SECRET]\"")
        XCTAssertEqual(redact("Cookie: a=1; = \" \(S)\""), "Cookie: a=1; = \" [SECRET]\"")
        // A second header inside the first one's quoted value reads its own empty-name pair.
        XCTAssertFalse(redact("Cookie: sid=\" \(S2) Cookie:= \" \(S)\"").contains(S))
        // Already masked before, and a plain empty-name value, stay as they were.
        XCTAssertEqual(redact("Cookie: =\(S)"), "Cookie: =[SECRET]")
        XCTAssertEqual(redact("Cookie: = dark"), "Cookie: = dark")
        XCTAssertEqual(redact("Cookie: a=b; =orphan; sid=\(S)"), "Cookie: a=b; =orphan; sid=[SECRET]")
    }

    /// CHE-626 item 2: the same empty-name pair right after another pair's value and a space
    /// (`Cookie: a=1 = <v>`) still showed: rule 13 took an empty name only at a hard boundary,
    /// and after `1` the pass was at a soft one, where it then fell to resync. It now takes an
    /// empty name after a value too, with inline WS after its `=` (13c, 13e).
    func testEmptyNameAfterAValueIsRedacted() {
        let v = S + S2
        func check(_ src: String, _ want: String, _ counts: [String: Int], line: UInt = #line) {
            let r = Redactor().redact(src)
            XCTAssertEqual(r.text, want, line: line)
            XCTAssertEqual(r.report.counts, counts, line: line)
        }
        check("Cookie: a=1 = \(v)", "Cookie: a=1 = [SECRET]", ["SECRET": 1])
        check("Cookie: a=1 =\(v)", "Cookie: a=1 =[SECRET]", ["SECRET": 1])
        check("Cookie: a=1 =\t\(v)", "Cookie: a=1 =\t[SECRET]", ["SECRET": 1])
        check("Cookie: a = 1 = \(v)", "Cookie: a = 1 = [SECRET]", ["SECRET": 1])
        check("Cookie: a=1; b=2 = \(v)", "Cookie: a=1; b=2 = [SECRET]", ["SECRET": 1])
        check("Cookie: a=1 = \(v); theme=dark", "Cookie: a=1 = [SECRET]; theme=dark", ["SECRET": 1])
        check("document.cookie = \"a=1 = \(v)\"", "document.cookie = \"a=1 = [SECRET]\"", ["SECRET": 1])
        // Over-mask pins: short plain values after an empty name stay, as at a hard boundary.
        check("Cookie: a=1 = 2; theme=dark = light", "Cookie: a=1 = 2; theme=dark = light", [:])
        check("Cookie: lang=en = default value here", "Cookie: lang=en = default value here", [:])
    }

    /// Neon review of the CHE-624 branch, N1-8: an empty name right after a value with a quote
    /// and a gap before its value (`a=1 = " <v>"`) read an empty value, and the second reading
    /// (CHE-178) ran only at a hard boundary, so the value showed. It runs for an empty name
    /// after a value too, as CHE-626 let rule 13 read that pair.
    func testEmptyNameAfterAValueWithAQuotedGapIsRedacted() {
        let v = S + S2
        func check(_ src: String, _ want: String, _ counts: [String: Int], line: UInt = #line) {
            let r = Redactor().redact(src)
            XCTAssertEqual(r.text, want, line: line)
            XCTAssertEqual(r.report.counts, counts, line: line)
        }
        check("Cookie: a=1 = \" \(v)\"", "Cookie: a=1 = \" [SECRET]\"", ["SECRET": 1])
        check("Cookie: a=1 = ' \(v)'", "Cookie: a=1 = ' [SECRET]'", ["SECRET": 1])
        check("Cookie: a=1 =\" \(v)\"; theme=dark", "Cookie: a=1 =\" [SECRET]\"; theme=dark", ["SECRET": 1])
        // Over-mask pins: a short plain value after the gap stays.
        check("Cookie: a=1 = \" dark\"", "Cookie: a=1 = \" dark\"", [:])
        check("Cookie: a=1 = ' light'; theme=dark", "Cookie: a=1 = ' light'; theme=dark", [:])
    }

    /// Text that only looks like those sources stays as it is (green before the fix too).
    func testMissedSourcesLeaveOtherTextAlone() {
        for line in ["git checkout -b feature-x",
                     "git checkout -b feat=\(S)",          // a bare `-b` with no curl: not a cookie
                     "git checkout -b feature/uid=\(S)",
                     "git checkout -sb 'feat=\(S)'",       // a cluster ending in b needs curl too
                     "git log -b'x=\(S)'",
                     "git checkout -buid=\(S)",           // attached, but no curl (CHE-199)
                     "curl -obuid=\(S)",                  // `-o` takes `buid=...` as its file name
                     "curl -ob_ga=\(S)",                  // ...and `b_ga=...` too (pre-push review)
                     "curl -4ob_ga=\(S)",                 // a digit flag first changes nothing (Neon review)
                     "curl -5buid=\(S)",                  // `-5` is not a curl flag
                     // curl's value-taking flags each own the rest of the word (Fable review).
                     "curl -sAbuid=\(S)", "curl -szbuid=\(S)", "curl -sTbuid=\(S)", "curl -ubuid=\(S)",
                     // Another command after `&&`, `|` or `;` is not curl's (Fable review).
                     "curl -LO https://example.com/f.json && go test -bench=BenchmarkDecodeJSON -benchmem",
                     "curl -s https://example.com/s.tf -o main.tf && terraform init -backend-config=bucket=tf-state-prod",
                     "curl -sL https://example.com/install.sh | bash -s -- -branch=release-1.2.3",
                     "curl -sO https://example.com/x; git checkout -buid=\(S)",
                     "curl -bcookies.txt https://example.com",
                     // A Markdown line ending in inline code is not a PowerShell continuation.
                     "Install it with `curl`\ngit checkout -b rel=2024.11.29",
                     "curl -b cookies.txt https://example.com",
                     "curl -b ./jar.txt -c ./jar.txt https://example.com",
                     "curl -b \"$JAR\" https://example.com",
                     "wget -b https://x.test/?page=\(S)",
                     "gawk -b '{n=\(S)}'",
                     "sed -b 's/x=\(S)/y/'",
                     "ansible all -b -e 'ver=\(S)'",
                     "sort -b -k2 data.txt",
                     "x-b 'uid=\(S)'",
                     "a-b 'uid=\(S)'",
                     "curl -o out -b",
                     "curl --cookie-jar jar=\(S)",
                     "xhr.setRequestHeader('Cookie', token)",
                     "xhr.setRequestHeader('Cookie', 'enabled')",
                     "xhr.setRequestHeader('Cookie', 'theme=dark')",
                     "set('Cookies', 'uid=\(S)')",
                     "set('myCookie', 'uid=\(S)')",
                     "set('Cookie-Policy', 'v=\(S)')",
                     "set('my cookie', 'v=\(S)')",
                     "Cookie: note=' hello",
                     "Cookie: a=' b",
                     "Cookie: note=' hello world'"] {
            XCTAssertEqual(redact(line), line)
        }
        // CHE-245: the same clusters with a word ending in `sid` are masked by the session-key
        // rule, not the Cookie rule. Pinned so the over-mask is a decision.
        for line in ["curl -5bsid=\(S)", "curl -ubsid=\(S)"] {
            XCTAssertEqual(redact(line), String(line.prefix(while: { $0 != "=" })) + "=[SECRET]")
        }
        // A known limit, as for its `"` twin (testChainContinuesPastAJSONOrQuotedValue): in a
        // header quoted with `'`, that `'` after `=` closes the header, so the value after it is
        // outside every region.
        let closed = "curl -H 'Cookie: uid=' \(S)'"
        XCTAssertEqual(redact(closed), closed)
        // The price of the `-b` guard, pinned so a change to it is a decision: `grep -b` with a
        // quoted pair is read as curl's flag.
        XCTAssertEqual(redact("grep -b 'sid=\(S)' app.log"), "grep -b 'sid=[SECRET]' app.log")
    }

    // MARK: Comma runs (CHE-180, CHE-181)
    //
    // Each input below leaked on ce8487d and on main 85b3121 (after #80).

    /// CHE-180: after a `Cookie:` header a pair whose value runs on past a `,` (`sid=abc,<v>`)
    /// was judged only up to that `,` unless it sat right after the cue or a `;`, where the chain
    /// reads it whole. Now rule 13 judges the whole run there too, as 13g does for assignments.
    func testCookieHeaderCommaRuns() {
        XCTAssertEqual(redact("Cookie: a=b, sid=abc,\(S)"), "Cookie: a=b, sid=[SECRET]")
        XCTAssertEqual(redact("Cookie: next=https://x, sid=abc,\(S)"), "Cookie: next=https://x, sid=[SECRET]")
        XCTAssertEqual(redact("Cookie: next=https://x,sid=abc,\(S)"), "Cookie: next=https://x,sid=[SECRET]")
        XCTAssertEqual(redact("Cookie: a=b; c=d, sid=abc,\(S)"), "Cookie: a=b; c=d, sid=[SECRET]")
        XCTAssertEqual(redact(#""Cookie": "a=b, sid=abc,"# + S + #"""#), #""Cookie": "a=b, sid=[SECRET]""#)
        XCTAssertEqual(redact("Cookie: a=b sid=abc,\(S)"), "Cookie: a=b sid=[SECRET]")
    }

    /// CHE-181: the verdict refuses any value holding `://`, so a URL later in the run refused
    /// the whole run. The run is also judged up to the `,` before the first piece holding a URL.
    func testCommaRunIsJudgedUpToAURL() {
        XCTAssertEqual(redact(#"document.cookie = "sid=abc,"# + S + #",ret=https://z""#),
                       #"document.cookie = "sid=[SECRET],ret=https://z""#)
        XCTAssertEqual(redact(#"document.cookie = "next=https://x,sid=abc,"# + S + #",ret=https://z""#),
                       #"document.cookie = "next=https://x,sid=[SECRET],ret=https://z""#)
        XCTAssertEqual(redact("Cookie: sid=abc,\(S),ret=https://z"), "Cookie: sid=[SECRET],ret=https://z")
        XCTAssertEqual(redact("Cookie: a=b, sid=abc,\(S),ret=https://z"), "Cookie: a=b, sid=[SECRET],ret=https://z")
        XCTAssertEqual(redact("Cookie: next=https://x,sid=abc,\(S),ret=https://z"),
                       "Cookie: next=https://x,sid=[SECRET],ret=https://z")
        XCTAssertEqual(redact(#""Cookie": "a=b, sid=abc,"# + S + #",ret=https://z""#), #""Cookie": "a=b, sid=[SECRET],ret=https://z""#)
        // Base64 padding is not a pair, so it does not end the prefix.
        XCTAssertEqual(redact(#"document.cookie = "sid=abc,"# + S + #"==,ret=https://z""#),
                       #"document.cookie = "sid=[SECRET],ret=https://z""#)
        // A later pair still judges its own run; a path refusal is cut the same way.
        XCTAssertEqual(redact(#"document.cookie = "sid=abc,"# + S + #",ret=https://z,tok=def,"# + S2 + #"""#),
                       #"document.cookie = "sid=[SECRET],ret=https://z,tok=[SECRET]""#)
        XCTAssertEqual(redact(#"document.cookie = "sid=/x9Kq2abc,"# + S + #",path=/""#), #"document.cookie = "sid=[SECRET],path=/""#)
        // Past 13g's cap of inner pairs (4 refused ones before `sid`), 13h still reads `sid`.
        let pastCap = "Cookie: a=b, next=https://x," + String(repeating: "a=https://y,", count: 4) + "sid=abc,\(S),ret=https://z"
        XCTAssertEqual(redact(pastCap), "Cookie: a=b, next=https://x," + String(repeating: "a=https://y,", count: 4) + "sid=[SECRET],ret=https://z")
    }

    /// Text these must leave alone (green before the fix too), and what main already did.
    func testCommaRunsLeaveOtherTextAlone() {
        for line in ["Cookie: a=b, next=https://x,https://y",
                     "Cookie: a=b, ret=https://z,lang=en",
                     #"document.cookie = "ret=https://z,lang=en""#,
                     "Cookie: a=b, n=1,2",
                     // A list's trailing comma is not part of the value on a header.
                     "Cookie: a=b, theme=light, lang=en",
                     "Cookie: a=b, secure=false, x=1",
                     "Cookie: a=b, sid=<your-token>, x=1",
                     "Cookie: a=b, theme=light,,x=1,ret=https://z",
                     "Cookie: where n = 1,234 and m = 7",
                     "Cookie: a=b, theme=dark,lang=en,next=https://x"] {
            XCTAssertEqual(redact(line), line)
        }
        // Already redacted on main: the chain judges a run whole right after the cue.
        XCTAssertEqual(redact("Cookie: sid=abc,\(S)"), "Cookie: sid=[SECRET]")
        // The price, pinned so a change to it is a decision: a run of words after a `,` is judged
        // whole now, as main already judges it right after the cue.
        XCTAssertEqual(redact("Cookie: a=b, theme=dark,light"), "Cookie: a=b, theme=[SECRET]")
        XCTAssertEqual(redact("Cookie: theme=dark,light"), "Cookie: theme=[SECRET]")
        XCTAssertEqual(redact("Cookie: a=b, tags=red,blue"), "Cookie: a=b, tags=[SECRET]")
        XCTAssertEqual(redact(#"document.cookie = "theme=dark,light,next=https://x""#),
                       #"document.cookie = "theme=[SECRET],next=https://x""#)
        // A known gap, as on main: a URL inside the run before the secret piece.
        XCTAssertEqual(redact("Cookie: sid=abc,https://z,\(S)"), "Cookie: sid=abc,https://z,\(S)")
        // A known gap, as on main: an empty pair (`x=,`) whose run 13h cuts where it cut the pair
        // before it is not judged again, which keeps 13h linear (CHE-180 review).
        XCTAssertEqual(redact(#"document.cookie = "p=/a/b,x=,"# + S + #",ret=https://z""#),
                       #"document.cookie = "p=/a/b,x=,"# + S + #",ret=https://z""#)
    }

    // MARK: Rule 15, JSON values (CHE-146 item 4b)
    //
    // Each leak row below left the secret in the clear on main af48ce4: the verdict refuses a
    // value holding `{`, `"` or `:`, so a JSON value inside a Cookie pair was never judged.

    /// Swift: the leak rows. A value that opens with `{` or `[` is masked whole.
    func testJSONValueInACookieIsMaskedWhole() {
        XCTAssertEqual(redact(#"Cookie: prefs={"sid":""# + S + #""}"#), "Cookie: prefs=[SECRET]")
        XCTAssertEqual(redact(#"Cookie: prefs={"session":""# + S + #""}"#), "Cookie: prefs=[SECRET]")
        XCTAssertEqual(redact(#"Cookie: theme=dark; prefs={"sid":""# + S + #""}"#), "Cookie: theme=dark; prefs=[SECRET]")
        XCTAssertEqual(redact(#"Cookie: prefs={"sid":""# + S + #"","t":1}"#), "Cookie: prefs=[SECRET]")
        XCTAssertEqual(redact(#"Cookie: prefs={"x":""# + S + #""}"#), "Cookie: prefs=[SECRET]")
        XCTAssertEqual(redact(#"Cookie: a=1, prefs={"sid":""# + S + #""}"#), "Cookie: a=1, prefs=[SECRET]")
        // Spaces inside the JSON, and spaces around `=` (rule 13d's shape).
        XCTAssertEqual(redact(#"Cookie: prefs={"sid": ""# + S + #"", "t": 1}; theme=dark"#), "Cookie: prefs=[SECRET]; theme=dark")
        XCTAssertEqual(redact(#"Cookie: prefs = {"sid":""# + S + #""}"#), "Cookie: prefs = [SECRET]")
        // The accepted cost, pinned so a change to it is a decision: harmless JSON is masked too.
        XCTAssertEqual(redact(#"Cookie: prefs={"theme":"dark","lang":"en"}"#), "Cookie: prefs=[SECRET]")
    }

    /// Swift: rows main already redacted stay redacted, and in a multi-pair cookie only the
    /// JSON pair widens.
    func testJSONValueKeepsWhatWasAlreadyRedacted() {
        XCTAssertEqual(redact("Cookie: sid=\(S)"), "Cookie: sid=[SECRET]")
        XCTAssertEqual(redact("Cookie: prefs=%7B%22sid%22%3A%22\(S)%22%7D"), "Cookie: prefs=[SECRET]")
        let b64 = Data((#"{"sid":""# + S + #""}"#).utf8).base64EncodedString()
        XCTAssertEqual(redact("Cookie: data=\(b64)"), "Cookie: data=[SECRET]")
        XCTAssertEqual(redact(#"Cookie: a=1; prefs={"theme":"dark"}; b=2; sid="# + S),
                       "Cookie: a=1; prefs=[SECRET]; b=2; sid=[SECRET]")
        XCTAssertEqual(redact(#"Cookie: theme=dark; prefs=["a"]; lang=en"#), "Cookie: theme=dark; prefs=[SECRET]; lang=en")
    }

    /// Swift: where a JSON value ends. At its matching close bracket, reading strings and their
    /// escapes, so a `"`, `;`, `}` or `]` inside a string does not end it.
    func testJSONValueEndsAtItsMatchingBracket() {
        XCTAssertEqual(redact(#"Cookie: prefs={"u":{"sid":""# + S + #""},"t":[1,[2]]}; theme=dark"#),
                       "Cookie: prefs=[SECRET]; theme=dark")
        XCTAssertEqual(redact(#"Cookie: prefs={"a":"x;\"y}]","sid":""# + S + #""}; theme=dark"#),
                       "Cookie: prefs=[SECRET]; theme=dark")
        XCTAssertEqual(redact(#"Cookie: ids=[""# + S + #"",""# + S2 + #""]; theme=dark"#), "Cookie: ids=[SECRET]; theme=dark")
        // A quoted pair value (`prefs="{...}"`): the quotes stay.
        XCTAssertEqual(redact(#"Cookie: prefs="{\"sid\":\""# + S + #"\"}"; theme=dark"#), #"Cookie: prefs="[SECRET]"; theme=dark"#)
        // A header in quotes whose JSON holds the same quote: the header's own quote closes only
        // outside the JSON value.
        XCTAssertEqual(redact(#"curl -H "Cookie: prefs={"sid":""# + S + #""}" https://example.com/a"#),
                       #"curl -H "Cookie: prefs=[SECRET]" https://example.com/a"#)
        XCTAssertEqual(redact(#"curl -H 'Cookie: theme=dark; prefs={"sid":""# + S + #""}' https://example.com/a"#),
                       #"curl -H 'Cookie: theme=dark; prefs=[SECRET]' https://example.com/a"#)
        // JSON written inside a string literal, its quotes escaped (`\"`).
        XCTAssertEqual(redact(#"document.cookie = "prefs={\"sid\":\""# + S + #"\"}";"#), #"document.cookie = "prefs=[SECRET]";"#)
        // Swift: in the literal, `\\\"` is JSON's escaped quote `\"`: a quote inside the string,
        // whatever follows it, so a later key's secret is still inside the value (review of
        // CHE-146 item 4b: a run of 3 used to end the value when WS, `;` or a closer followed).
        for follow in [" b", "; b", ", b", ") b", "] b", "} b", ""] {
            XCTAssertEqual(redact(#"document.cookie = "prefs={\"q\":\"a\\\""# + follow + #"\",\"sid\":\""# + S + #"\"}";"#),
                           #"document.cookie = "prefs=[SECRET]";"#, follow.debugDescription)
        }
        // A run of 7 is JSON's `\\\"`: an escaped backslash, then the same escaped quote.
        XCTAssertEqual(redact(#"document.cookie = "prefs={\"q\":\"a\\\\\\\" b\",\"sid\":\""# + S + #"\"}";"#),
                       #"document.cookie = "prefs=[SECRET]";"#)
        // A run of 5 is JSON's escaped backslash `\\` and then the string's closing quote: the
        // value goes on to its `}`.
        XCTAssertEqual(redact(#"document.cookie = "prefs={\"q\":\"a\\\\\",\"sid\":\""# + S + #"\"}; path=/";"#),
                       #"document.cookie = "prefs=[SECRET]; path=/";"#)
        XCTAssertEqual(redact(#"{"Cookie": "prefs={\"sid\":\""# + S + #"\"}", "Accept": "*/*"}"#),
                       #"{"Cookie": "prefs=[SECRET]", "Accept": "*/*"}"#)
        XCTAssertEqual(redact(#"curl -b 'prefs={"sid":""# + S + #""}' https://example.com/a"#),
                       #"curl -b 'prefs=[SECRET]' https://example.com/a"#)
    }

    /// Swift: an unbalanced value fails closed. A `{` that never closes runs to the next `;`
    /// outside a string, or to the end of the cookie run; a string that never closes runs to the
    /// line end. Length has no cap: a value past 4096 code points is masked whole.
    func testUnbalancedOrLongJSONValues() {
        XCTAssertEqual(redact(#"Cookie: prefs={"sid":""# + S + #""; theme=dark"#), "Cookie: prefs=[SECRET]; theme=dark")
        XCTAssertEqual(redact(#"Cookie: prefs={"sid":""# + S + #"""#), "Cookie: prefs=[SECRET]")
        XCTAssertEqual(redact(#"Cookie: prefs={"sid":""# + S + "; theme=dark"), "Cookie: prefs=[SECRET]")
        XCTAssertEqual(redact(#"Cookie: prefs={"sid":""# + S + "\nnext line"), "Cookie: prefs=[SECRET]\nnext line")
        let pad = String(repeating: "x", count: 5000)
        XCTAssertEqual(redact(#"Cookie: prefs={"pad":""# + pad + #"","sid":""# + S + #""}; theme=dark"#),
                       "Cookie: prefs=[SECRET]; theme=dark")
        // Brackets with nothing in them, and text that is not a pair, stay.
        for line in ["Cookie: prefs={}; ids=[]; x=[{}]",
                     "Cookie: the list [a, b] is empty",
                     "Cookie: n == [1]"] {
            XCTAssertEqual(redact(line), line)
        }
        for s in [#"Cookie: prefs={"a":"x\"#, #"curl -H "Cookie: p={"a":"x"#, "Cookie: p=[\r\nq=1", #"document.cookie = "p={\\\"a"#] {
            XCTAssertNil(Self.shapeProblem(CookieChain.scannerRanges(in: s), in: s), s.debugDescription)
        }
    }

    /// Swift: a value that goes on after its close bracket (PR #135 review). The close ends the
    /// value only when a value end follows it (``endsValue``: `;`, the header's closing quote or
    /// the line end, after optional spaces, or a `,` before a pair); otherwise the value runs on
    /// as an unbalanced one does.
    func testJSONValueTailAfterTheCloseIsMasked() {
        XCTAssertEqual(redact(#"Cookie: p={"a":1}."# + S), "Cookie: p=[SECRET]")
        XCTAssertEqual(redact("Cookie: p=[1]\(S); t=1"), "Cookie: p=[SECRET]; t=1")
        XCTAssertEqual(redact(#"Cookie: p={"a":"]"}"# + S), "Cookie: p=[SECRET]")
        XCTAssertEqual(redact(#"Cookie: prefs={"a":1}{"sid":""# + S + #""}"#), "Cookie: prefs=[SECRET]")
        XCTAssertEqual(redact(#"document.cookie = "p={\"a\":1}"# + S + #"; path=/""#), #"document.cookie = "p=[SECRET]; path=/""#)
        XCTAssertEqual(redact(#"curl -H 'Cookie: p={"a":1}"# + S + #"' https://example.com/a"#),
                       #"curl -H 'Cookie: p=[SECRET]' https://example.com/a"#)
        // A value end after the close still ends it there.
        XCTAssertEqual(redact(#"Cookie: p={"a":1}, sid="# + S), "Cookie: p=[SECRET], sid=[SECRET]")
        XCTAssertEqual(redact(#"Cookie: p="{"a":1}"; t=1"#), #"Cookie: p="[SECRET]"; t=1"#)
    }

    /// Swift: after the close, a space ends the value only before `;`, the header's closing
    /// quote or the line end, and a `,` only before those or a `name=` pair (PR #135 second
    /// review); otherwise the value runs on as an unbalanced one does.
    func testJSONValueCommaOrSpaceBeforeMoreJSONIsMasked() {
        for line in [#"Cookie: p={"a":1},{"sid":""# + S + #""}"#,
                     #"Cookie: p={"a":1}, {"sid":""# + S + #""}"#,
                     #"Cookie: p={"a":1} {"sid":""# + S + #""}"#,
                     #"Cookie: p=[1],[""# + S + #""]"#,
                     "Cookie: p={\"a\":1},sid:\(S)"] {
            XCTAssertEqual(redact(line), "Cookie: p=[SECRET]", line.debugDescription)
        }
        XCTAssertEqual(redact(#"Cookie: p={"a":1},{"sid":""# + S + #""}; t=1"#), "Cookie: p=[SECRET]; t=1")
        XCTAssertEqual(redact(#"curl -H 'Cookie: p={"a":1} {"sid":""# + S + #""}' https://example.com/a"#),
                       #"curl -H 'Cookie: p=[SECRET]' https://example.com/a"#)
        XCTAssertEqual(redact(#"curl -b p={"a":1},{"sid":""# + S + #""} https://example.com/a"#),
                       "curl -b p=[SECRET] https://example.com/a")
        // A pair after a bare space runs on too: the chain would not read it.
        XCTAssertEqual(redact(#"Cookie: p={"a":1} sid="# + S), "Cookie: p=[SECRET]")
        // `;`, the closing quote or the line end after a space or `,`, and a pair after a `,`,
        // still end it.
        XCTAssertEqual(redact(#"Cookie: p={"a":1},sid = "# + S), "Cookie: p=[SECRET],sid = [SECRET]")
        XCTAssertEqual(redact(#"Cookie: p={"a":1} ; t=1"#), "Cookie: p=[SECRET] ; t=1")
        XCTAssertEqual(redact(#"curl -H 'Cookie: p={"a":1} ' https://example.com/a"#),
                       #"curl -H 'Cookie: p=[SECRET] ' https://example.com/a"#)
        XCTAssertEqual(redact("Cookie: p={\"a\":1}, \nnext line"), "Cookie: p=[SECRET], \nnext line")
        // A name holding a bracket is not a pair: `{x=` runs on.
        XCTAssertEqual(redact(#"Cookie: p={"a":1},{x="# + S + "}"), "Cookie: p=[SECRET]")
        // curl's unquoted `-b` word still ends at the first space after the close.
        XCTAssertEqual(redact(#"curl -b p={"a":1} https://example.com/a"#), "curl -b p=[SECRET] https://example.com/a")
    }

    /// Swift: curl's unquoted `-b` value is one shell word, but a space inside the JSON does not
    /// end it (PR #135 review). Balanced, it ends after the close; unbalanced, at the line end.
    func testJSONValueInABareCurlFlagCrossesSpaces() {
        XCTAssertEqual(redact(#"curl -b p={"sid": ""# + S + #""} https://example.com/a"#),
                       "curl -b p=[SECRET] https://example.com/a")
        XCTAssertEqual(redact(#"curl -b p={"sid": ""# + S + #"" https://example.com/a"#), "curl -b p=[SECRET]")
    }

    /// Swift: express's cookie-parser writes a JSON cookie as `j:` and the JSON (PR #135 review).
    func testJSONValueAfterTheExpressPrefix() {
        XCTAssertEqual(redact(#"Cookie: prefs=j:{"sid":""# + S + #""}; t=1"#), "Cookie: prefs=[SECRET]; t=1")
        XCTAssertEqual(redact(#"Cookie: prefs=j:[""# + S + #""]"#), "Cookie: prefs=[SECRET]")
        XCTAssertEqual(redact("Cookie: prefs=j:{}; t=1"), "Cookie: prefs=j:{}; t=1")
    }

    /// CHE-474 (review of CHE-408): 15f, a third reading. A JSON value in single quotes, one
    /// with a space after its opening `"` or after `j:`, and a pair glued to a quoted value
    /// (`a="b"p={...}`) are masked; the other readings did not see them.
    func testJSONValueLooseOpenings() {
        let json = #"{"sid":""# + S + #""}"#
        XCTAssertEqual(redact("Cookie: prefs='\(json)'; t=1"), "Cookie: prefs='[SECRET]'; t=1")
        XCTAssertEqual(redact("Cookie: prefs=\" \(json)\"; t=1"), "Cookie: prefs=\" [SECRET]\"; t=1")
        XCTAssertEqual(redact("Cookie: a=\"b\"p=\(json); t=1"), "Cookie: a=\"b\"p=[SECRET]; t=1")
        XCTAssertEqual(redact("Cookie: prefs=j: \(json); t=1"), "Cookie: prefs=[SECRET]; t=1")
        // Nothing to mask: brackets only, or no bracket after the opening.
        XCTAssertEqual(redact("Cookie: prefs='{}'; t=1"), "Cookie: prefs='{}'; t=1")
        XCTAssertEqual(redact("Cookie: prefs=' x'; t=1"), "Cookie: prefs=' x'; t=1")
    }

    /// Swift: a cue inside a JSON string does not take over the region (PR #135 review, N1-1):
    /// a value that runs past later cues leaves the outer cue reading to its own region end.
    func testJSONCueInsideAStringKeepsTheOuterRegion() {
        XCTAssertEqual(redact(#"Cookie: a={"hdr":"Cookie: "}; b="foo"; c={"sid":""# + S + #""}"#),
                       #"Cookie: a=[SECRET]; b="foo"; c=[SECRET]"#)
    }

    /// Swift: a close bracket that does not match its opener (`]` for `{`) never ends the value;
    /// it fails closed (PR #135 review, N1-2).
    func testJSONMismatchedBracketFailsClosed() {
        XCTAssertEqual(redact(#"Cookie: prefs={"a":1],"sid":""# + S + #""}"#), "Cookie: prefs=[SECRET]")
        XCTAssertEqual(redact(#"Cookie: prefs=[1},""# + S + #""]; t=1"#), "Cookie: prefs=[SECRET]; t=1")
    }

    /// Swift: a pair value that opens with an escaped quote before its JSON (PR #135 review,
    /// N1-3), as a quoted cookie value written inside a string literal.
    func testJSONValueAfterAnEscapedQuote() {
        // The JSON's own quotes are escaped twice here (`\\\"`), which 15b reads as quotes inside
        // one string, so the value runs to the line end: an over-mask, pinned.
        XCTAssertEqual(redact(#"document.cookie = "prefs=\"{\\\"sid\\\":\\\""# + S + #"\\\"}\"""#),
                       #"document.cookie = "prefs=\"[SECRET]"#)
        XCTAssertEqual(redact(#"{"Cookie": "prefs=\"{\\\"sid\\\":\\\""# + S + #"\\\"}\""}"#),
                       #"{"Cookie": "prefs=\"[SECRET]"#)
        // Escaped once, the value ends at its close bracket and the escaped quote stays.
        XCTAssertEqual(redact(#"curl -H 'Cookie: prefs=\"{"sid":""# + S + #""}\"; t=1' https://example.com/a"#),
                       #"curl -H 'Cookie: prefs=\"[SECRET]\"; t=1' https://example.com/a"#)
    }

    /// Swift: inside an escaped JSON string, a bare `"` ends the value only when the cue or the
    /// pair opened with `"` (PR #135 review, N1-4); under a `'` header it is text in the string.
    func testJSONEscapedStringIgnoresAStrayQuote() {
        XCTAssertEqual(redact(#"curl -H 'Cookie: prefs={\"a\":\"x" y\",\"sid\":\""# + S + #"\"}' https://example.com/a"#),
                       #"curl -H 'Cookie: prefs=[SECRET]' https://example.com/a"#)
    }

    /// Swift: rule 15 is linear, measured as testLoosePassIsLinear measures rule 13.
    func testJSONValuePassIsLinear() {
        func fastest(_ s: String) -> Double {
            var best = Double.infinity
            for _ in 0..<5 {
                let t0 = Date()
                _ = CookieChain.scannerRanges(in: s)
                best = min(best, Date().timeIntervalSince(t0))
            }
            return best
        }
        for (unit, prefix) in [("a={", "Cookie: "), ("a=[\"", "Cookie: "), ("Cookie: a={", ""), ("{\"a\":", "Cookie: p="),
                               ("\\\"", "Cookie: p={"), ("\\\\\\\"", "document.cookie = \"p={\\\""), ("a={}; ", "Cookie: "),
                               ("-b 'a={", "curl "), (" a ", "Cookie: "),
                               // PR #135 review: a tail after the close, a mismatched close, the
                               // `j:` prefix, a bare curl value across spaces, and swallowed cues.
                               ("a={}x ", "Cookie: "), ("a={]", "Cookie: "), ("a=j:{", "Cookie: "),
                               ("{\"a\": ", "curl -b p="), ("a={\"Cookie: \"} ", "Cookie: ")] {
            let reps = { (units: Int) in prefix + String(repeating: unit, count: units / unit.utf16.count) }
            let r = fastest(reps(400_000)) / max(fastest(reps(100_000)), 1e-6)
            XCTAssertLessThan(r, 8, "\(unit.debugDescription) repeated: 400k/100k time ratio \(r)")
        }
    }
}
