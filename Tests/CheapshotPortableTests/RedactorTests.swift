import XCTest
@testable import CheapshotPortable

final class RedactorTests: XCTestCase {
    func testBuiltinRedactsEmail() {
        let (text, report) = Redactor().redact("mail ryan@example.com now")
        XCTAssertEqual(text, "mail [EMAIL] now")
        XCTAssertEqual(report.counts["EMAIL"], 1)
        XCTAssertEqual(report.total, 1)
    }

    func testCardRuleUsesLuhnValidator() {
        XCTAssertEqual(Redactor().redact("card 4111 1111 1111 1111").text, "card [CARD]")
        XCTAssertEqual(Redactor().redact("card 4111-1111-1111-1112").text, "card 4111-1111-1111-1112")
    }

    func testCustomRulesRunFirst() {
        let custom = Rule(name: "TICKET", pattern: #"\bINT-\d{6}\b"#)
        let r = Redactor(customRules: [custom])
        XCTAssertEqual(r.rules.first?.name, "TICKET")
        XCTAssertEqual(r.rules.count, Rule.builtin.count + 1)
        XCTAssertEqual(r.redact("see INT-123456 and ryan@example.com").text, "see [TICKET] and [EMAIL]")
    }

    /// CHE-607 (review of CHE-523, a regression of #209): a session value that holds an account
    /// cue (`sid=acct:x <number>`) went whole to SECRET, which hid the cue from BANK_ACCT, so the
    /// number after it showed where main masked it. BANK_ACCT now reads that text too, but only
    /// just after a SECRET hit, so a cue elsewhere never relabels another rule's hit.
    func testAccountNumberAfterACueInsideASessionValueIsMasked() {
        let m = GoldenTests.joinMarker
        let digits = GoldenTests.assemble("1234" + m + "5678")
        let r = Redactor().redact("sid=acct:x " + digits)
        XCTAssertEqual(r.text, "sid=[SECRET] [BANK_ACCT]")
        XCTAssertEqual(r.report.counts, ["SECRET": 1, "BANK_ACCT": 1])
        XCTAssertEqual(Redactor().redact("session=acct:x " + digits).text, "session=[SECRET] [BANK_ACCT]")
        // A number with no cue in or before it stays.
        XCTAssertEqual(Redactor().redact("sid=x " + digits).text, "sid=x " + digits)
        // Fable review: a session hit elsewhere in the text does not relabel a card after an
        // account cue as BANK_ACCT, on the next line or far along the same one.
        let v = GoldenTests.assemble("s3cret" + m + "value99")
        let card = GoldenTests.assemble("411111" + m + "1111111111")
        let alone = Redactor().redact("acct " + card).text
        XCTAssertEqual(Redactor().redact("sid=\(v)\nacct " + card).text, "sid=[SECRET]\n" + alone)
        XCTAssertEqual(Redactor().redact("sid=\(v) and later, after a while, acct " + card).text,
                       "sid=[SECRET] and later, after a while, " + alone)
        // Neon review, N1-2: close by on the same line, a number another rule masks keeps that
        // rule's label, whether the cue sits outside the session value or inside it.
        XCTAssertEqual(Redactor().redact("sid=\(v) acct " + card).text, "sid=[SECRET] " + alone)
        let inside = Redactor().redact("sid=acct:x " + card)
        XCTAssertEqual(inside.text, "sid=[SECRET] [CARD]")
        XCTAssertEqual(inside.report.counts, ["SECRET": 1, "CARD": 1])
        // N1-5: the reach counts characters, as BANK_ACCT's lookbehind does, not UTF-16 units.
        let wide = String(repeating: "\u{1F600}", count: 10)
        XCTAssertEqual(Redactor().redact("sid=acct:x \(wide) " + digits).text, "sid=[SECRET] \(wide) [BANK_ACCT]")
    }

    /// CHE-626 item 1: the CHE-607 cue read covered only the session-key rule, so an account
    /// cue inside any other secret value (`token=acct:x <number>`, `password=`, `api_key: `,
    /// `Set-Cookie: a=`, `Authorization: `, `--token `) went with that value and the number
    /// after it showed. Those four SECRET rules now let BANK_ACCT read the text first too.
    func testAccountCueInsideOtherSecretValuesIsMasked() {
        let m = GoldenTests.joinMarker
        let digits = GoldenTests.assemble("1234" + m + "5678")
        let card = GoldenTests.assemble("411111" + m + "1111111111")
        for lead in ["token=", "password=", "api_key: ", "Set-Cookie: a=", "Authorization: ", "--token "] {
            let r = Redactor().redact(lead + "acct:x " + digits)
            XCTAssertEqual(r.text, lead + "[SECRET] [BANK_ACCT]", lead)
            XCTAssertEqual(r.report.counts, ["SECRET": 1, "BANK_ACCT": 1], lead)
            // Over-mask pins: a card keeps its own label; a cue more than 20 characters back,
            // or on the line before, relabels nothing and leaves a bare number as it was.
            let c = Redactor().redact(lead + "acct:x " + card)
            XCTAssertEqual(c.text, lead + "[SECRET] [CARD]", lead)
            XCTAssertEqual(c.report.counts, ["SECRET": 1, "CARD": 1], lead)
            XCTAssertEqual(Redactor().redact(lead + "acct:x and later, after a while, " + digits).text,
                           lead + "[SECRET] and later, after a while, " + digits, lead)
            XCTAssertEqual(Redactor().redact(lead + "acct:x\n" + digits).text, lead + "[SECRET]\n" + digits, lead)
        }
    }

    /// CHE-625 items 1 and 2: ICU's `\b` looks through a format character (soft hyphen, zero
    /// width space, ZWNJ, ZWJ, word joiner, BOM), so a key with one between it and a letter
    /// (`key <AWS><U+200B>X end`) never ended at a word edge and showed in full. Every rule
    /// whose pattern holds `\b` also reads a copy with those characters as spaces; a hit there
    /// fills only a hole, as a cue hit does, so no other rule's token is relabelled.
    func testKeyBesideAFormatCharacterIsMasked() {
        let m = GoldenTests.joinMarker
        let key = GoldenTests.assemble("AKIAIOSF" + m + "ODNN7EXAMPLE")
        let hex = GoldenTests.assemble("9f8e7d6c5b" + m + "4a3f2e1d0c")
        for f in ["\u{00AD}", "\u{200B}", "\u{200C}", "\u{200D}", "\u{2060}", "\u{FEFF}"] {
            let name = String(format: "U+%04X", f.unicodeScalars.first!.value)
            // ZWNJ and ZWJ extend the Character before them (UAX #29 GB9), so the mask, widened to
            // Character edges, takes one right after the key with the key's last letter.
            let kept = f == "\u{200C}" || f == "\u{200D}" ? "" : f
            for (src, want) in [("key " + key + f + "X end", "key [AWS_KEY]" + kept + "X end"),
                                ("X" + f + key + " end", "X" + f + "[AWS_KEY] end"),
                                ("key " + key + f + " end", "key [AWS_KEY]" + kept + " end"),
                                ("X" + f + key + f + "X", "X" + f + "[AWS_KEY]" + kept + "X")] {
                let r = Redactor().redact(src)
                XCTAssertEqual(r.text, want, name)
                XCTAssertEqual(r.report.counts, ["AWS_KEY": 1], name)
            }
            // A value another rule already takes whole keeps its one token and label.
            let t = Redactor().redact("token=" + hex + f + hex)
            XCTAssertEqual(t.text, "token=[SECRET]", name)
            XCTAssertEqual(t.report.counts, ["SECRET": 1], name)
        }
        // Over-mask pins: words, Persian with ZWNJ, an emoji ZWJ sequence and digits stay.
        for text in ["zero\u{200B}width", "\u{0645}\u{06CC}\u{200C}\u{062E}\u{0648}\u{0627}\u{0647}\u{0645}",
                     "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}", "12\u{200B}34", "co\u{00AD}operate"] {
            let r = Redactor().redact(text)
            XCTAssertEqual(r.text, text)
            XCTAssertEqual(r.report.counts, [:])
        }
    }

    /// Neon review of the CHE-624 branch, N1-5: ICU's `\b` looks through every format character
    /// (general category Cf), not only the six CHE-625 listed: bidi marks, embeddings and
    /// isolates, the Arabic letter mark and the invisible operators glued a key to the letter
    /// after it the same way.
    func testKeyBesideAnyFormatCharacterIsMasked() {
        let m = GoldenTests.joinMarker
        let key = GoldenTests.assemble("AKIAIOSF" + m + "ODNN7EXAMPLE")
        for f in ["\u{200E}", "\u{200F}", "\u{061C}", "\u{202A}", "\u{202E}", "\u{2066}", "\u{2069}", "\u{2064}"] {
            let name = String(format: "U+%04X", f.unicodeScalars.first!.value)
            for (src, want) in [("key " + key + f + "X end", "key [AWS_KEY]" + f + "X end"),
                                ("X" + f + key + " end", "X" + f + "[AWS_KEY] end"),
                                ("X" + f + key + f + "X", "X" + f + "[AWS_KEY]" + f + "X")] {
                let r = Redactor().redact(src)
                XCTAssertEqual(r.text, want, name)
                XCTAssertEqual(r.report.counts, ["AWS_KEY": 1], name)
            }
        }
        // Over-mask pins: Hebrew with a right-to-left mark, digits, and an isolated word stay.
        for text in ["\u{05E9}\u{05DC}\u{05D5}\u{05DD}\u{200F} world", "12\u{200E}34", "\u{2066}word\u{2069}"] {
            let r = Redactor().redact(text)
            XCTAssertEqual(r.text, text)
            XCTAssertEqual(r.report.counts, [:])
        }
    }

    /// Fable review of the CHE-624 branch, F-1: the spaced reading went per UTF-16 unit, so a
    /// format character outside the BMP (tags, U+110BD, U+13430, U+1BCA0) was never spaced, and
    /// the combining marks ICU's `\b` also looks through (U+FE0F, U+034F, U+0301) were not
    /// covered at all, so `key <AWS><U+E0041>X end` printed the key. A mask snaps to whole
    /// characters, so a mark that joins the key's last character goes with the mask.
    func testKeyBesideANonBMPFormatOrCombiningCharacterIsMasked() {
        let m = GoldenTests.joinMarker
        let key = GoldenTests.assemble("AKIAIOSF" + m + "ODNN7EXAMPLE")
        // The expected text: `part` replaced by `[label]`, widened to whole characters.
        func snapped(_ s: String, _ part: String, _ label: String) -> String {
            let units = Array(s.utf16), p = Array(part.utf16)
            var at = 0
            while !units[at..<min(units.count, at + p.count)].elementsEqual(p) { at += 1 }
            var bounds: [Int] = [0], o = 0
            for ch in s { o += ch.utf16.count; bounds.append(o) }
            let lo = bounds.last(where: { $0 <= at })!, hi = bounds.first(where: { $0 >= at + p.count })!
            return String(decoding: units[..<lo], as: UTF16.self) + "[\(label)]"
                + String(decoding: units[hi...], as: UTF16.self)
        }
        let wordEdge = try! NSRegularExpression(pattern: #"\bAKIA[A-Z0-9]{16}\b"#)
        for f in ["\u{E0041}", "\u{E0001}", "\u{110BD}", "\u{13430}", "\u{1BCA0}", "\u{FE0F}", "\u{034F}", "\u{0301}"] {
            let name = String(format: "U+%04X", f.unicodeScalars.first!.value)
            // ICU's `\b` looks through each of them: the key glued to X past one is no word.
            let glued = key + f + "X"
            XCTAssertNil(wordEdge.firstMatch(in: glued, range: NSRange(glued.startIndex..., in: glued)), name)
            for src in ["key " + key + f + "X end", "X" + f + key + " end", "X" + f + key + f + "X",
                        "ssn 123-45-6789" + f + "5"] {
                let r = Redactor().redact(src)
                let label = src.hasPrefix("ssn") ? "SSN" : "AWS_KEY"
                XCTAssertEqual(r.text, snapped(src, label == "SSN" ? "123-45-6789" : key, label), name)
                XCTAssertEqual(r.report.counts, [label: 1], name)
            }
            let acct = Redactor().redact("account" + f + ": 12345678")
            XCTAssertEqual(acct.text, "account" + f + ": [BANK_ACCT]", name)
            XCTAssertEqual(acct.report.counts, ["BANK_ACCT": 1], name)
        }
        // Over-mask pins: accents (composed and combining), an emoji with U+FE0F, a tag flag,
        // Devanagari and Thai marks, a grapheme joiner inside a word.
        for text in ["caf\u{E9} and cafe\u{0301} and re\u{0301}sume\u{0301} 2024", "\u{2764}\u{FE0F} ok 1234",
                     "\u{1F3F4}\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F} flag",
                     "\u{0928}\u{092E}\u{0938}\u{094D}\u{0924}\u{0947} \u{0926}\u{0941}\u{0928}\u{093F}\u{092F}\u{093E}",
                     "\u{0E17}\u{0E35}\u{0E48}\u{0E19}\u{0E35}\u{0E48}", "Ha\u{034F}llo 12\u{0301}34"] {
            let r = Redactor().redact(text)
            XCTAssertEqual(r.text, text)
            XCTAssertEqual(r.report.counts, [:])
        }
    }

    /// Neon review of the CHE-624 branch, N1-4: the format-spaced reading ran only a rule's
    /// plain pattern, never its late hits, so with a format character before `Bearer` the
    /// padded tail (CHE-605) was not read and showed after the mask.
    func testPaddedTailAfterAFormatCharacterIsMasked() {
        let m = GoldenTests.joinMarker
        let hex = GoldenTests.assemble("9f8e7d6c5b" + m + "4a3f2e1d0c")
        let token = GoldenTests.assemble("abcdefgh" + m + "ijklmnop")
        let b64 = Data("user:password".utf8).base64EncodedString()
        for f in ["\u{200B}", "\u{200E}", "\u{00AD}"] {
            let name = String(format: "U+%04X", f.unicodeScalars.first!.value)
            for (src, want, label) in [("X" + f + "Bearer " + token + "==" + hex, "X" + f + "[BEARER]", "BEARER"),
                                       ("X" + f + "Bearer " + token + "=/" + hex + " end", "X" + f + "[BEARER] end", "BEARER"),
                                       ("X" + f + "Basic " + b64 + hex, "X" + f + "[BASIC_AUTH]", "BASIC_AUTH")] {
                let r = Redactor().redact(src)
                XCTAssertEqual(r.text, want, name)
                XCTAssertEqual(r.report.counts, [label: 1], name)
            }
            // Over-mask pin: a full stop after the padding stays text.
            XCTAssertEqual(Redactor().redact("X" + f + "Bearer " + token + "==.").text, "X" + f + "[BEARER].", name)
        }
    }

    /// Neon review of the CHE-624 branch, N1-6: the `-p` password rules (sshpass, registry
    /// logins, mysql) took an account cue inside their value, as the rules CHE-626 item 1 gave
    /// cue reads to did, and the number after it showed.
    func testAccountCueInsidePasswordFlagValuesIsMasked() {
        let m = GoldenTests.joinMarker
        let digits = GoldenTests.assemble("1234" + m + "5678")
        let card = GoldenTests.assemble("411111" + m + "1111111111")
        // mysql takes only `-p<value>`, so its value opens with a letter before the cue
        // (`-pacct` would hide the cue word from BANK_ACCT's own word edge).
        for (lead, value) in [("docker login -p ", "acct:x "), ("sshpass -p ", "acct:x "),
                              ("helm registry login -u me -p ", "acct:x "), ("mysql -p", "x-acct:x ")] {
            let r = Redactor().redact(lead + value + digits)
            XCTAssertEqual(r.text, lead + "[SECRET] [BANK_ACCT]", lead)
            XCTAssertEqual(r.report.counts, ["SECRET": 1, "BANK_ACCT": 1], lead)
            // Over-mask pins: a card keeps its label; a cue far back or on the line before
            // leaves a bare number as it was.
            let c = Redactor().redact(lead + value + card)
            XCTAssertEqual(c.text, lead + "[SECRET] [CARD]", lead)
            XCTAssertEqual(c.report.counts, ["SECRET": 1, "CARD": 1], lead)
            XCTAssertEqual(Redactor().redact(lead + value + "and later, after a while, " + digits).text,
                           lead + "[SECRET] and later, after a while, " + digits, lead)
            XCTAssertEqual(Redactor().redact(lead + value.dropLast() + "\n" + digits).text, lead + "[SECRET]\n" + digits, lead)
        }
        // The Cookie header already takes the whole value with the number (no change needed).
        let k = Redactor().redact("Cookie: a=acct:x " + digits)
        XCTAssertEqual(k.text, "Cookie: a=[SECRET]")
        XCTAssertEqual(k.report.counts, ["SECRET": 1])
    }

    /// Neon review of the CHE-624 branch, N1-7: a second key placeholder in a Bearer token's
    /// padded tail (`Bearer xy-<key>==<key>==<tail>`) stopped the tail at its `[`, so the rest
    /// showed. The tail now reads across placeholders when token units with a letter or digit
    /// follow, and the swallowed placeholder's count goes back: one token, one count.
    func testBearerTailWithASecondInnerKeyIsMasked() {
        let m = GoldenTests.joinMarker
        let pat = GoldenTests.assemble("gh" + m + "p_aB3dE6gH9jK2mN5pQ8sT" + m + "1vW4yZ7bC0eF3hI6k")
        let hex = GoldenTests.assemble("9f8e7d6c5b" + m + "4a3f2e1d0c")
        for (lead, end) in [("", ""), ("send ", " now")] {
            for tail in ["==" + pat + "==" + hex, "==abc-" + pat + "-secret", "=/" + pat + "-" + hex, "==" + pat + "." + hex] {
                let r = Redactor().redact(lead + "Bearer xy-" + pat + tail + end)
                XCTAssertEqual(r.text, lead + "[BEARER]" + end, tail)
                XCTAssertEqual(r.report.counts, ["BEARER": 1], tail)
            }
        }
        // Over-mask pins: a placeholder with no token unit after it keeps its label and count.
        for tail in ["==" + pat + ".", "==" + pat + " now", "==" + pat + "=="] {
            let r = Redactor().redact("Bearer xy-" + pat + tail)
            XCTAssertEqual(r.text, "[BEARER][GITHUB_PAT]" + String(tail.dropFirst(2 + pat.count)), tail)
            XCTAssertEqual(r.report.counts, ["BEARER": 1, "GITHUB_PAT": 1], tail)
        }
    }

    /// Fable review of the CHE-624 branch, F-3: the key-alone tail (`Bearer [GITHUB_PAT]==<tail>`)
    /// fired on any bracketed word, so typed text (`Bearer [TOKEN]=abc`) became
    /// `Bearer [TOKEN][BEARER]`. It fires only when a rule in this run placed that placeholder.
    func testTypedPlaceholderBeforeBearerPaddingStaysText() {
        // Pre-push review of cada361c, item 2: glue between the bracketed word and the padding.
        for text in ["Bearer [TOKEN]=abc", "Authorization: Bearer [REDACTED]=abc", "Bearer [FOO]=1",
                     "Bearer [TODO]-=abc", "Bearer [TODO].=abc", "Bearer [GITHUB_PAT]==abc"] {
            let r = Redactor().redact(text)
            XCTAssertEqual(r.text, text)
            XCTAssertEqual(r.report.counts, [:], text)
        }
        // A whole token right after a typed bracketed word is still one BEARER.
        let n = Redactor().redact("[NOTE]Bearer xy-" + GoldenTests.assemble("gh" + GoldenTests.joinMarker + "p_aB3dE6gH9jK2mN5pQ8sT1vW4yZ7bC0eF3hI6k") + "==abc")
        XCTAssertEqual(n.text, "[NOTE][BEARER]")
        XCTAssertEqual(n.report.counts, ["BEARER": 1])
        // A placed key before the padding still has its tail masked.
        let m = GoldenTests.joinMarker
        let pat = GoldenTests.assemble("gh" + m + "p_aB3dE6gH9jK2mN5pQ8sT" + m + "1vW4yZ7bC0eF3hI6k")
        let r = Redactor().redact("Bearer " + pat + "==abc")
        XCTAssertEqual(r.text, "Bearer [GITHUB_PAT][BEARER]")
        XCTAssertEqual(r.report.counts, ["GITHUB_PAT": 1, "BEARER": 1])
        // Bot review of #229: a typed bracketed word inside the tail ends it, so it stays text.
        for (tail, want) in [("==[TODO]abc", "Bearer [GITHUB_PAT]==[TODO]abc"),
                             ("==xy[TODO]abc", "Bearer [GITHUB_PAT][BEARER][TODO]abc")] {
            let t = Redactor().redact("Bearer " + pat + tail)
            XCTAssertEqual(t.text, want, tail)
            XCTAssertEqual(t.report.counts, tail.hasPrefix("==xy") ? ["GITHUB_PAT": 1, "BEARER": 1] : ["GITHUB_PAT": 1], tail)
        }
        let w = Redactor().redact("Bearer xy-" + pat + "==ab[TODO]cd")
        XCTAssertEqual(w.text, "[BEARER][TODO]cd")
        XCTAssertEqual(w.report.counts, ["BEARER": 1])
    }

    /// CHE-245: a session cookie's name as a plain key, with no Cookie header, is a SECRET key.
    /// The value is low-entropy on purpose, so TOKEN cannot be the rule that catches it.
    func testSessionKeysWithNoCookieHeader() {
        let v = GoldenTests.assemble("s3cret" + GoldenTests.joinMarker + "value99")
        func redact(_ s: String) -> String { Redactor().redact(s).text }
        XCTAssertEqual(redact(#"{"session":""# + v + #""}"#), #"{"session":"[SECRET]"}"#)
        XCTAssertEqual(redact(#"{"sid": ""# + v + #""}"#), #"{"sid": "[SECRET]"}"#)
        XCTAssertEqual(redact("session=\(v)"), "session=[SECRET]")
        XCTAssertEqual(redact("sid=\(v)&page=2"), "sid=[SECRET]&page=2")
        XCTAssertEqual(redact("PHPSESSID=\(v)"), "PHPSESSID=[SECRET]")
        XCTAssertEqual(redact("connect.sid: \(v)"), "connect.sid: [SECRET]")
        XCTAssertEqual(redact("user_session: \(v)"), "user_session: [SECRET]")
        // Wi-Fi names and counts stay.
        for line in ["ssid: MyHomeWifi5G", "ESSID:\"MyHomeWifi5G\"", "bssid: aa:bb:cc:dd:ee:ff",
                     "wifi_ssid: MyHomeWifi5G", "session_count: 12", "sessions: 4", "session: 3",
                     "sid: 42"] {
            XCTAssertEqual(redact(line), line)
        }
        // A count suffix stops the key even before a secret-shaped value (Neon review).
        XCTAssertEqual(redact("session_count: \(v)"), "session_count: \(v)")
        // A camelCase key ending in "Session" is one (bot review).
        XCTAssertEqual(redact("userSession: \(v)"), "userSession: [SECRET]")
        XCTAssertEqual(redact(#"{"appSession": ""# + v + #""}"#), #"{"appSession": "[SECRET]"}"#)
        XCTAssertEqual(redact("currentSession=\(v)"), "currentSession=[SECRET]")
        // Known gaps, as on main: a numeric sid, and Google's `SSID` cookie name read as Wi-Fi.
        for line in ["sid=8472910382", "SSID=\(v)"] { XCTAssertEqual(redact(line), line) }
        // A word that ends in "session" is not the key.
        XCTAssertEqual(redact("possession: \(v)"), "possession: \(v)")
        XCTAssertEqual(redact("obsession: \(v)"), "obsession: \(v)")
        // ...in capitals too, where only a lowercase letter before `S` starts a camelCase part.
        XCTAssertEqual(redact("POSSESSION: \(v)"), "POSSESSION: \(v)")
        XCTAssertEqual(redact("OBSESSION: \(v)"), "OBSESSION: \(v)")
        XCTAssertEqual(redact("USER_SESSION: \(v)"), "USER_SESSION: [SECRET]")
        // A Cookie header reads as before: the key rule runs after it.
        // Known gap, as on main: a quoted value that opens with a space is left to the Cookie
        // rule, so outside a Cookie header it shows (Neon review).
        let gapped = #"{"session": " "# + v + #""}"#
        XCTAssertEqual(redact(gapped), gapped)
        let cookie = Redactor().redact("Cookie: sid=\(v) \(v)x; theme=dark")
        XCTAssertEqual(cookie.text, "Cookie: sid=[SECRET]; theme=dark")
        XCTAssertEqual(cookie.report.counts, ["SECRET": 1])
    }

    func testEmptyRulesIsIdentity() {
        XCTAssertEqual(Redactor(rules: []).redact("ryan@example.com").text, "ryan@example.com")
    }

    // Card 1862723135569134862: fractional scale suffixes are not email domains either.
    func testEmailSkipsFractionalScaleSuffix() {
        let name = "CleanShot 2026-09-12 at 10.22.33@2.5x.png"
        XCTAssertEqual(Redactor().redact(name).text, name)
        XCTAssertEqual(Redactor().redact("icon@1.5x.png and ryan@example.com").text, "icon@1.5x.png and [EMAIL]")
    }

    // The scale-suffix exclusion is anchored to image extensions: a domain that merely starts
    // with digits and an x, such as 2.5x.io, is still an address and must be redacted.
    func testEmailScaleSuffixExclusionIsAnchoredToImageExtensions() {
        XCTAssertEqual(Redactor().redact("me@2.5x.io").text, "[EMAIL]")
        XCTAssertEqual(Redactor().redact("me@2x.io").text, "[EMAIL]")
        XCTAssertEqual(Redactor().redact("icon@2.5x.png").text, "icon@2.5x.png")
        XCTAssertEqual(Redactor().redact("icon@2x.png").text, "icon@2x.png")
    }

    // Card 1862921219007841881: Vision reads dots as spaces or middle dots on tailnet addresses.
    func testIPv4WithSpacesOrMiddleDotsIsRedacted() {
        let (text, report) = Redactor().redact("peer 100 102 55 50 and 100·64·0·1 and 192.168.1.10")
        XCTAssertEqual(text, "peer [IPV4] and [IPV4] and [IPV4]")
        XCTAssertEqual(report.counts["IPV4"], 3)
        XCTAssertEqual(Redactor().redact("300 102 55 50").text, "300 102 55 50")
        XCTAssertEqual(Redactor().redact("v 1 2 3 4").text, "v 1 2 3 4")
    }

    // Card 1862718065041474800: a rule that does not compile is reported, never dropped in silence.
    func testCompileFailuresAreReported() throws {
        let bad = Rule(name: "BAD", pattern: "(")
        let good = Rule(name: "GOOD", pattern: "x")
        let r = Redactor(rules: [good, bad])
        XCTAssertEqual(r.compileFailures.map(\.name), ["BAD"])
        XCTAssertEqual(r.redact("x").text, "[GOOD]")
        XCTAssertThrowsError(try Redactor(validating: [good, bad])) { error in
            XCTAssertTrue("\(error)".contains("BAD"), "error should name the rule: \(error)")
        }
        XCTAssertNoThrow(try Redactor(validating: [good]))
        XCTAssertTrue(Redactor().compileFailures.isEmpty)
    }

    // Task board, Fleet card #319: sk-ant- keys were labelled OPENAI_KEY.
    func testAnthropicKeyGetsItsOwnLabel() {
        let (text, report) = Redactor().redact("a sk-ant-api03-Zz9Yy8Xx7Ww6Vv5Uu4Tt3Ss2Rr1Qq0Pp o sk-proj-Abc123Def456Ghi789Jkl012")
        XCTAssertEqual(text, "a [ANTHROPIC_KEY] o [OPENAI_KEY]")
        XCTAssertEqual(report.counts["ANTHROPIC_KEY"], 1)
        XCTAssertEqual(report.counts["OPENAI_KEY"], 1)
    }

    // URL_CREDS must run before EMAIL, or "pass@host.com" becomes an address and the user
    // name survives in front of it.
    func testURLCredentialsBeatEmail() {
        XCTAssertEqual(Redactor().redact("redis://default:Pa55w0rd@cache.example.com:6379").text,
                       "redis://[URL_CREDS]@cache.example.com:6379")
        XCTAssertEqual(Redactor().redact("https://example.com:8443/status").text, "https://example.com:8443/status")
    }

    // A keyword value that a specific rule already replaced keeps the specific label.
    func testSecretAssignmentDefersToSpecificRules() {
        XCTAssertEqual(Redactor().redact("GITHUB_TOKEN=ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789").text,
                       "GITHUB_TOKEN=[GITHUB_PAT]")
        XCTAssertEqual(Redactor().redact("AWS_ACCESS_KEY_ID=AKIAIOSFODNN7EXAMPLE").text, "AWS_ACCESS_KEY_ID=[AWS_KEY]")
    }

    /// CHE-475 (review of CHE-411): a token that starts with a known shape (`ghp_<36>`) and
    /// runs on is one Bearer token, so its tail goes with it; BEARER alone stopped at the
    /// placeholder's `[`. A placeholder with nothing glued to it keeps the specific label.
    func testBearerTokenTailAfterASpecificRuleIsMasked() {
        let pat = "ghp_" + String(repeating: "a", count: 36)
        XCTAssertEqual(Redactor().redact("Authorization: Bearer \(pat)-tail").text, "Authorization: [BEARER]")
        XCTAssertEqual(Redactor().redact("Authorization: Bearer \(pat).x/y+z==").text, "Authorization: [BEARER]")
        XCTAssertEqual(Redactor().redact("Authorization: Bearer \(pat)").text, "Authorization: Bearer [GITHUB_PAT]")
        XCTAssertEqual(Redactor().redact("Authorization: Bearer \(pat), next").text, "Authorization: Bearer [GITHUB_PAT], next")
        // The swallowed placeholder is not counted twice: one token in the text, one count.
        XCTAssertEqual(Redactor().redact("Authorization: Bearer \(pat)-tail").report.counts, ["BEARER": 1])
        // A sentence-ending period is not a tail, and a lowercase or prose bracket is no placeholder.
        XCTAssertEqual(Redactor().redact("I sent Bearer \(pat).").text, "I sent Bearer [GITHUB_PAT].")
        XCTAssertEqual(Redactor().redact("tokens are sent as Bearer [RFC6750].").text, "tokens are sent as Bearer [RFC6750].")
        XCTAssertEqual(Redactor().redact("the bearer [token]x. Next").text, "the bearer [token]x. Next")
        // PR #203 review: a placeholder in the middle of the token, or two of them.
        XCTAssertEqual(Redactor().redact("send Bearer abcdefghijklmnop-\(pat)-tailSECRET99 now").text, "send [BEARER] now")
        XCTAssertEqual(Redactor().redact("send Bearer xy-\(pat)-tailSECRET99 now").text, "send [BEARER] now")
        XCTAssertEqual(Redactor().redact("send Bearer \(pat)-\(pat)-tailSECRET99 now").text, "send [BEARER] now")
        XCTAssertEqual(Redactor().redact("send Bearer \(pat)-\(pat)-tailSECRET99 now").report.counts, ["BEARER": 1])
        // A typed `[GITHUB_PAT]` in a tail must not cancel the count of a real hit still in the text.
        let typed = Redactor().redact("Authorization: Bearer [GITHUB_PAT]-tailSECRET99 and \(pat)")
        XCTAssertEqual(typed.text, "Authorization: [BEARER] and [GITHUB_PAT]")
        XCTAssertEqual(typed.report.counts["GITHUB_PAT"], 1)
        // PR #203 second review: a stray `[` before the typed placeholder must not hide it.
        let stray = Redactor().redact("see [x Bearer [GITHUB_PAT]-tailSECRET99 and \(pat)")
        XCTAssertEqual(stray.text, "see [x [BEARER] and [GITHUB_PAT]")
        XCTAssertEqual(stray.report.counts["GITHUB_PAT"], 1)
        // PR #203 local review: ICU's `\b` skips combining marks and does not count `²` or `①`
        // as word characters, and `[A-Za-z]` read case-insensitively takes `ſ` and `K`.
        for lead in ["x\u{00B2}", "\u{2460}", "a \u{0301}", ":\u{20DD}"] {
            let out = Redactor().redact(lead + "Bearer [GITHUB_PAT]-tailSECRET99").text
            XCTAssertFalse(out.contains("tailSECRET99"), "after \(lead.unicodeScalars.map { $0.value }): \(out)")
        }
        for tail in ["-tail\u{017F}ecret99", "-\u{017F}ECRET99", "-\u{212A}EY99"] {
            XCTAssertEqual(Redactor().redact("Bearer [GITHUB_PAT]" + tail).text, "[BEARER]")
        }
        XCTAssertEqual(Redactor().redact("xBearer [GITHUB_PAT]-tail").text, "xBearer [GITHUB_PAT]-tail")
    }

    /// CHE-605 (review of CHE-554, a regression of #143): token characters glued on after the `=`
    /// padding are part of the Bearer token. BEARER stopped at the padding and the tail, too short
    /// for TOKEN or refused by it as a path, was left in the clear. A full stop after the padding
    /// is still text.
    func testBearerTailAfterPaddingIsMasked() {
        let m = GoldenTests.joinMarker
        let tail = GoldenTests.assemble("Xy9AbCdEfG" + m + "hIjKlMnOpQrStUvWx")
        let short = GoldenTests.assemble("Xy9AbCdEfG" + m + "hIjKlMnOp")
        let hex = GoldenTests.assemble("9f8e7d6c5b" + m + "4a3f2e1d0c")
        let head = GoldenTests.assemble("Bearer abcdefgh" + m + "ijklmnop")
        for glue in ["=", "==", "=/", "=.", "=-", "=_", "=+"] {
            for lead in ["", "send ", "Authorization: "] {
                let r = Redactor().redact(lead + head + glue + tail)
                XCTAssertEqual(r.text, lead + "[BEARER]", lead + glue)
                // CHE-623: after `Authorization: ` too, one mask counts once.
                XCTAssertEqual(r.report.counts, ["BEARER": 1], lead + glue)
            }
        }
        XCTAssertEqual(Redactor().redact(head + "=" + short).text, "[BEARER]")
        XCTAssertEqual(Redactor().redact(GoldenTests.assemble("Bearer a1b2c3d4" + m + "e5f6a7b8") + "==" + hex).text, "[BEARER]")
        // Fable review: a cue word glued to the padding still cues its own rule, as on main.
        let digits = GoldenTests.assemble("1234" + m + "5678")
        let pw = GoldenTests.assemble("hunter2" + m + "xQ9zz")
        let acct = Redactor().redact("send " + head + "=acct " + digits)
        XCTAssertEqual(acct.text, "send [BEARER] [BANK_ACCT]")
        XCTAssertEqual(acct.report.counts, ["BEARER": 1, "BANK_ACCT": 1])
        XCTAssertFalse(Redactor().redact(head + "==password: " + pw).text.contains(pw))
        XCTAssertFalse(Redactor().redact(head + "=.api_key: " + pw).text.contains(pw))
        // Fable review: a very long tail must not switch the rule off for the whole text (ICU's
        // stack); the Bearer tokens before and after it are still masked.
        let long = Redactor().redact("first " + head + " ok\n" + head + "==" + String(repeating: "ab", count: 175_000)
                                     + " end\nlast " + head + " ok").text
        XCTAssertEqual(long, "first [BEARER] ok\n[BEARER] end\nlast [BEARER] ok")
        // The padding alone, a full stop after it, and a comma after it stay as before.
        XCTAssertEqual(Redactor().redact("send " + head + "== now").text, "send [BEARER] now")
        XCTAssertEqual(Redactor().redact("I sent " + head + "==.").text, "I sent [BEARER].")
        XCTAssertEqual(Redactor().redact("I sent " + head + "==..").text, "I sent [BEARER]..")
        XCTAssertEqual(Redactor().redact(head + "==, next").text, "[BEARER], next")
    }

    /// CHE-623 (follow-up of #228): after `Authorization: `, the header rule (SECRET) took the
    /// plain BEARER hit's `[BEARER]` with the tail glued to it, and the late Bearer hit then took
    /// that `[SECRET]` back, taking back SECRET's count but not the `[BEARER]` SECRET had
    /// swallowed: one mask, BEARER 2. A late hit now takes back every token it swallows, and the
    /// tokens those had swallowed, as it already did for the tokens themselves.
    func testPaddedBearerAfterAuthorizationCountsOnce() {
        let m = GoldenTests.joinMarker
        let tail = GoldenTests.assemble("Xy9AbCdEfG" + m + "hIjKlMnOpQrStUvWx")
        let head = GoldenTests.assemble("Bearer abcdefgh" + m + "ijklmnop")
        for lead in ["Authorization: ", "authorization=", "Authorization: \"", "  Authorization:\t"] {
            for (glue, end) in [("==", ""), ("=/", " ok"), ("=", ", next")] {
                let r = Redactor().redact(lead + head + glue + tail + end)
                XCTAssertEqual(r.text, lead + "[BEARER]" + end, lead + glue)
                XCTAssertEqual(r.report.counts, ["BEARER": 1], lead + glue)
            }
        }
        // Two lines: each counts once, and an unrelated SECRET keeps its own count.
        let two = Redactor().redact("Authorization: " + head + "==" + tail + "\npassword=hunter2xQ9zz\nAuthorization: "
                                    + head + "=/" + tail)
        XCTAssertEqual(two.text, "Authorization: [BEARER]\npassword=[SECRET]\nAuthorization: [BEARER]")
        XCTAssertEqual(two.report.counts, ["BEARER": 2, "SECRET": 1])
        // Unchanged: no tail (BEARER 1), and a non-Bearer header value (SECRET 1).
        XCTAssertEqual(Redactor().redact("Authorization: " + head + "==").report.counts, ["BEARER": 1])
        let token = Redactor().redact("Authorization: token " + tail)
        XCTAssertEqual(token.text, "Authorization: token [SECRET]")
        XCTAssertEqual(token.report.counts, ["SECRET": 1])
    }

    /// CHE-624 (Neon N1-3 on #228) and CHE-626 item 4: a Bearer token with another rule's key
    /// inside it (`Bearer xy-ghp_<36>==<tail>`) reads `Bearer xy-[GITHUB_PAT]==<tail>` by the
    /// time BEARER runs. The placeholder rule (CHE-475) stopped after the padding, and neither
    /// the plain BEARER rule nor its padded tail can cross the `[`, so the tail showed.
    func testBearerTailAfterPaddingWithAnInnerKeyIsMasked() {
        let m = GoldenTests.joinMarker
        let pat = GoldenTests.assemble("gh" + m + "p_aB3dE6gH9jK2mN5pQ8sT" + m + "1vW4yZ7bC0eF3hI6k")
        let hex = GoldenTests.assemble("9f8e7d6c5b" + m + "4a3f2e1d0c")
        let long = GoldenTests.assemble("Xy9AbCdEfG" + m + "hIjKlMnOpQrStUvWx")
        let digits = GoldenTests.assemble("1234" + m + "5678")
        for token in ["xy-" + pat, pat + "-zz"] {
            for glue in ["=", "==", "=/", "=.", "=.="] {
                for tail in [hex, long] {
                    for (lead, end) in [("", ""), ("send ", " now")] {
                        let r = Redactor().redact(lead + "Bearer " + token + glue + tail + end)
                        XCTAssertEqual(r.text, lead + "[BEARER]" + end, token.prefix(3) + glue)
                        XCTAssertEqual(r.report.counts, ["BEARER": 1], token.prefix(3) + glue)
                    }
                }
            }
            // After `Authorization: ` the header rule takes the line, as for the plain tail, and
            // the one mask counts once (CHE-623).
            let auth = Redactor().redact("Authorization: Bearer " + token + "==" + hex)
            XCTAssertEqual(auth.text, "Authorization: [BEARER]")
            XCTAssertEqual(auth.report.counts, ["BEARER": 1], String(token.prefix(3)))
            // Over-mask pins: no tail after the padding, so the text stays as before.
            XCTAssertEqual(Redactor().redact("I sent Bearer " + token + "==.").text, "I sent [BEARER].")
            XCTAssertEqual(Redactor().redact("I sent Bearer " + token + "==..").text, "I sent [BEARER]..")
            XCTAssertEqual(Redactor().redact("send Bearer " + token + "== now").text, "send [BEARER] now")
            XCTAssertEqual(Redactor().redact("Bearer " + token + "==, next").text, "[BEARER], next")
            // A cue glued to the padding still cues its own rule.
            let acct = Redactor().redact("send Bearer " + token + "=acct " + digits)
            XCTAssertEqual(acct.text, "send [BEARER] [BANK_ACCT]")
            XCTAssertEqual(acct.report.counts, ["BEARER": 1, "BANK_ACCT": 1])
        }
        // The key alone before the padding (`Bearer [GITHUB_PAT]==<tail>`): the key keeps its
        // label, as with no tail, and the padding with the tail is one more token, so the text
        // and the counts agree with no count taken back.
        for glue in ["=", "==", "=/", "=.", "-=="] {
            for tail in [hex, long] {
                let r = Redactor().redact("send Bearer " + pat + glue + tail + " now")
                // TOKEN takes a long tail with the `-` before it, and the late hit takes TOKEN's.
                let kept = glue.hasPrefix("-") && tail == hex ? "-" : ""
                XCTAssertEqual(r.text, "send Bearer [GITHUB_PAT]" + kept + "[BEARER] now", glue)
                XCTAssertEqual(r.report.counts, ["GITHUB_PAT": 1, "BEARER": 1], glue)
            }
        }
        for benign in ["==.", "== now", "==, next", "==-"] {
            XCTAssertEqual(Redactor().redact("Bearer " + pat + benign).text, "Bearer [GITHUB_PAT]" + benign)
        }
        // A 350,000-character tail is one forward walk, and the Bearer tokens around it are
        // still masked.
        let head = GoldenTests.assemble("Bearer abcdefgh" + m + "ijklmnop")
        let start = Date()
        let out = Redactor().redact("first " + head + " ok\nBearer xy-" + pat + "=="
                                    + String(repeating: "ab", count: 175_000) + " end\nlast " + head + " ok").text
        XCTAssertEqual(out, "first [BEARER] ok\n[BEARER] end\nlast [BEARER] ok")
        XCTAssertLessThan(Date().timeIntervalSince(start), 20.0)
    }

    /// CHE-626 item 3: token characters glued on after a Basic credential's padding
    /// (`Basic <b64>===<tail>`, `Basic <b64>=/<tail>`, or the tail right after the value's own
    /// padding) showed: BASIC_AUTH ends at `={0,2}` and had no late hit, unlike BEARER (CHE-605).
    func testBasicTailAfterPaddingIsMasked() {
        let m = GoldenTests.joinMarker
        let hex = GoldenTests.assemble("9f8e7d6c5b" + m + "4a3f2e1d0c")
        let long = GoldenTests.assemble("Xy9AbCdEfG" + m + "hIjKlMnOpQrStUvWx")
        // `user:` plus 11, 12 and 13 characters: two, one and no `=` of the value's own.
        let creds = ["hunter2" + m + "xQ9z", "hunter2" + m + "xQ9zz", "hunter2" + m + "xQ9zzy"].map {
            Data(("user:" + GoldenTests.assemble($0)).utf8).base64EncodedString()
        }
        XCTAssertEqual(creds.map { $0.filter { $0 == "=" }.count }, [2, 1, 0])
        for b64 in creds {
            for glue in ["", "=", "==", "===", "=/", "=.", "/"] {
                let value = b64 + glue
                // The tail starts right after an `=` (or `=.`, `=/`): a value with no `=` is
                // left to TOKEN, as before.
                guard value.contains("=") else { continue }
                for tail in [hex, long] {
                    for (lead, end) in [("", ""), ("send ", " now")] {
                        let r = Redactor().redact(lead + "Basic " + value + tail + end)
                        XCTAssertEqual(r.text, lead + "[BASIC_AUTH]" + end, b64.suffix(2) + glue)
                        XCTAssertEqual(r.report.counts, ["BASIC_AUTH": 1], b64.suffix(2) + glue)
                    }
                }
            }
            // Over-mask pins: the padding alone, a full stop after it, a comma after it.
            let padded = b64.contains("=") ? b64 : b64 + "="
            XCTAssertEqual(Redactor().redact("I sent Basic " + padded + ".").text, "I sent [BASIC_AUTH].")
            // BASIC_AUTH takes two `=`; the rest of the padding and the full stop stay, nothing else
            // (Fable review of the CHE-624 branch, F-8: this checked only the full stop).
            XCTAssertEqual(Redactor().redact("I sent Basic " + padded + "==.").text,
                           "I sent [BASIC_AUTH]" + String(repeating: "=", count: padded.filter { $0 == "=" }.count) + ".")
            XCTAssertEqual(Redactor().redact("send Basic " + padded + " now").text, "send [BASIC_AUTH] now")
            XCTAssertEqual(Redactor().redact("Basic " + padded + ", next").text, "[BASIC_AUTH], next")
        }
        // Prose: the validator still refuses a word that does not decode to `user:password`.
        XCTAssertEqual(Redactor().redact("Basic training==fun").text, "Basic training==fun")
        XCTAssertEqual(Redactor().redact("Basic training==fun").report.counts, [:])
        // A 350,000-character body and a 350,000-character tail: plain greedy single-class loops,
        // so the Basic credentials after them are still masked.
        let creds1 = creds[1]
        let start = Date()
        let body = Redactor().redact("Basic " + String(repeating: "ab", count: 175_000) + "==x end\nlast Basic " + creds1 + " ok").text
        XCTAssertEqual(body, "Basic " + String(repeating: "ab", count: 175_000) + "==x end\nlast [BASIC_AUTH] ok")
        let tail = Redactor().redact("first Basic " + creds1 + " ok\nBasic " + creds1 + "=" + String(repeating: "ab", count: 175_000)
                                     + " end\nlast Basic " + creds1 + " ok").text
        XCTAssertEqual(tail, "first [BASIC_AUTH] ok\n[BASIC_AUTH] end\nlast [BASIC_AUTH] ok")
        XCTAssertLessThan(Date().timeIntervalSince(start), 20.0)
    }

    // Hex is a secret only with a keyword: a bare digest stays readable for code screenshots.
    func testHexSecretNeedsKeyword() {
        let hex = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        XCTAssertEqual(Redactor().redact("sha256 \(hex)").text, "sha256 \(hex)")
        XCTAssertEqual(Redactor().redact("signing_key=\(hex)").text, "signing_key=[SECRET]")
    }

    // No new builtin may cross a newline (see "No rule spans a line" in the redaction docs).
    func testNewRulesStayOnOneLine() {
        let r = Redactor()
        XCTAssertEqual(r.redact("password=\nhunter22").text, "password=\nhunter22")
        XCTAssertEqual(r.redact("+44 7911\n123456").text, "+44 7911\n123456")
        XCTAssertEqual(r.redact("Basic\nYWxhZGRpbjpvcGVuc2VzYW1l").text, "Basic\nYWxhZGRpbjpvcGVuc2VzYW1l")
    }

    // Every builtin rule name is a plain token, since it lands verbatim inside [NAME].
    // 0.6.0 pre-push review: a dotted passphrase still redacts, a spaced address right after a
    // 0 column is still tried from its own first octet, and a quoted Cookie value is covered.
    func testReleaseReviewRedactionGaps() {
        XCTAssertEqual(Redactor().redact("password: correct.horse.battery").text, "password: [SECRET]")
        XCTAssertEqual(Redactor().redact("0 192 168 1 20").text, "0 [IPV4]")
        XCTAssertEqual(Redactor().redact("00 192 168 1 20").text, "00 [IPV4]")
        // Release review: keys with one digit or none are still keys; CSS classes are not.
        XCTAssertEqual(Redactor().redact("Your key sk-live-phwfvcajkbjyn3mgwsiu").text, "Your key [OPENAI_KEY]")
        XCTAssertEqual(Redactor().redact("key sk-abcdefghijklmnopqrstuvwx").text, "key [OPENAI_KEY]")
        XCTAssertEqual(Redactor().redact(".sk-cube-grid-container-wrapper { }").text, ".sk-cube-grid-container-wrapper { }")
        XCTAssertEqual(Redactor().redact("pass: data.center.rocks").text, "pass: [SECRET]")
        // CS-05 gap 3: a sentence period after an unquoted value goes inside [SECRET], on purpose.
        XCTAssertEqual(Redactor().redact("password=hunter22.").text, "password=[SECRET]")
        XCTAssertEqual(Redactor().redact("password: hunter22. Next").text, "password: [SECRET] Next")
        XCTAssertEqual(Redactor().redact("viewBox=\"0 0 24 24\"").text, "viewBox=\"0 0 24 24\"")
        XCTAssertEqual(
            Redactor().redact("\"cookie\": \"sid=347301ef56e64dc3cd6089065c3146e8; theme=dark\"").text,
            "\"cookie\": \"sid=[SECRET]; theme=dark\"")
    }

    func testBuiltinNamesArePlainTokens() {
        for rule in Rule.builtin {
            XCTAssertTrue(rule.name.allSatisfy { $0.isUppercase || $0.isNumber || $0 == "_" }, rule.name)
        }
    }

    // Review finding 3: retryShorter takes the longest valid prefix at a separator; a rule
    // without it still drops the whole hit.
    func testRetryShorterKeepsLongestValidPrefix() {
        let even: @Sendable (String) -> Bool = { $0.filter(\.isNumber).count % 2 == 0 }
        let retry = Rule(name: "N", pattern: #"\d+(?: \d+)*"#, options: [], validator: even, retryShorter: true)
        let plain = Rule(name: "N", pattern: #"\d+(?: \d+)*"#, options: [], validator: even)
        XCTAssertEqual(Redactor(rules: [retry]).redact("12 34 5").text, "[N] 5")
        XCTAssertEqual(Redactor(rules: [plain]).redact("12 34 5").text, "12 34 5")
    }

    // Review findings 1 and 5 at the redactor level, on one JSON line as the API returns it.
    func testUsageCountsSurviveOnOneLine() {
        let line = #"{"input_tokens": 123456, "cache_creation_input_tokens": 2048000, "max_tokens": 100000}"#
        XCTAssertEqual(Redactor().redact(line).text, line)
    }

    // Every builtin must stay linear on long input: no catastrophic backtracking. Each shape
    // targets one rule's repeats (TOKEN, SECRET, URL_CREDS, IBAN, PHONE, EMAIL).
    func testBuiltinsFinishFastOnHundredThousandCharacterLines() {
        let n = 100_000
        let shapes: [String] = [
            String(repeating: "a", count: n),
            String(repeating: "A", count: n),
            String(repeating: "aB3", count: n / 3),
            "password=" + String(repeating: "x", count: n),
            "password=\"" + String(repeating: "a,", count: n / 2),
            "token_count: " + String(repeating: "1", count: n),
            "postgres://u:" + String(repeating: "a@b", count: n / 3),
            "postgres://u:" + String(repeating: "a", count: n),
            "BE68" + String(repeating: " 1234", count: n / 5),
            "+44" + String(repeating: " 1", count: n / 2),
            String(repeating: "a.", count: n / 2) + "@",
            String(repeating: "1 ", count: n / 2),
            // Post-merge review F3: these four were quadratic (10 to 16 s at 100,000 characters).
            String(repeating: "eyJaaaaaaaa-", count: n / 12),
            String(repeating: "://a:b", count: n / 6),
            String(repeating: "x://a:bb,", count: n / 9),
            String(repeating: "://a:b@_", count: n / 8),
            String(repeating: "pass_", count: n / 5),
            // Shapes for the 0.6.0 flag, header and cookie rules.
            String(repeating: "--password x ", count: n / 13),
            String(repeating: "sshpass -a ", count: n / 11),
            String(repeating: "mysql -u r ", count: n / 11),
            String(repeating: "curl -u a:b ", count: n / 12),
            String(repeating: "Authorization: ", count: n / 15),
            "Cookie: " + String(repeating: "a=b; ", count: n / 5),
            // CS-05 gap 1: empty Cookie values keep the chain going.
            "Cookie: " + String(repeating: "a=; ", count: n / 4),
            "Cookie: " + String(repeating: "a=\"\"; ", count: n / 6),
            // CHE-132: the Cookie scanner. Segments with no `=`, empty segments, many cues, a
            // refused value full of nested cues (unquoted and quoted), values with spaces,
            // unclosed quotes, and accepted values with a tail.
            "Cookie: " + String(repeating: "flag; ", count: n / 6),
            "Cookie: " + String(repeating: ";", count: n),
            String(repeating: "Cookie: ", count: n / 8),
            "Cookie: a=" + String(repeating: "://Cookie:b=", count: n / 12),
            "Cookie: a=" + String(repeating: "x y ", count: n / 4),
            "Cookie: " + String(repeating: "a=\"b", count: n / 4),
            "Cookie: a=\"" + String(repeating: "://Cookie:b=\"", count: n / 13),
            "Cookie: " + String(repeating: "a=x1y2z3 w; ", count: n / 12),
            // CHE-132 review: cues with no space between them, each read as a name from every
            // later cue (quadratic before the name-end table).
            String(repeating: "Cookie:", count: n / 7),
            String(repeating: "'Cookie':'", count: n / 10),
            "Cookie: a=" + String(repeating: "://Cookie:", count: n / 10),
            // CHE-175: rule 10b's second reading, run when an accepted head keeps a cue. One
            // quoted head full of cues, one unquoted, and heads whose closing quote opens the
            // next nested pair, again and again.
            "Cookie: a=\"x1" + String(repeating: "-Cookie:=x1", count: n / 11) + "\"",
            "Cookie: a=x1" + String(repeating: "-Cookie:=x1", count: n / 11),
            "Cookie: sid=\" " + String(repeating: "x1y2z3 Cookie:=\" ", count: n / 17),
            "Cookie: sid=" + String(repeating: "x1y2z3?Cookie: a=1; b=\"", count: n / 23),
            // CS-05 gap 5: the key-context OPENAI_KEY rule's lookbehind.
            String(repeating: "key sk-", count: n / 7),
            String(repeating: "api_key: 'sk-a ", count: n / 15),
            "token " + "sk-" + String(repeating: "ab-", count: n / 3),
            "password" + String(repeating: "\t", count: n),
            String(repeating: "password\t \t", count: n / 11),
            // NOV-161: values scanned again after an empty field. Chains of keys, keys with
            // prefixes, an overlapping value, and a long numeric tail after a password key.
            String(repeating: "secrets: password: ", count: n / 19),
            String(repeating: "token: ", count: n / 7),
            String(repeating: "a_password:\t", count: n / 12),
            String(repeating: "pass: pass ", count: n / 11),
            "password: " + String(repeating: "token:", count: n / 6),
            "secrets:" + String(repeating: " ", count: 40) + "password: " + String(repeating: "1", count: n),
            String(repeating: "secrets:  MyPassword: ", count: n / 22),
            // NOV-161: URL_CREDS has no length cap now. One valid long password, many starts
            // with no host, hosts that are too long, bracket hosts that never close, many '@',
            // and the JSON shape that leaked (two credential URLs per object).
            "postgres://u:" + String(repeating: "a", count: n) + "@h",
            String(repeating: "://u:@", count: n / 6),
            String(repeating: "x://u:p@h,", count: n / 10),
            String(repeating: "://u:p@" + String(repeating: "a", count: 260), count: n / 267),
            "://u:" + String(repeating: "@[" + String(repeating: ":", count: 70), count: n / 72),
            "://u:" + String(repeating: "@a", count: n / 2),
            String(repeating: #"{"a":"postgres://u:pw@h1","b":"mysql://u:pw@h2"},"#, count: n / 50),
            String(repeating: "://a:b\"", count: n / 7),
            // Fable review of 801ab86: values scanned again (refused nesting, keys inside long or
            // quoted values, alternating quotes), real and fake closers, escaped quotes, long
            // usernames with no length cap.
            "token: " + String(repeating: "process.env.token=", count: n / 18),
            String(repeating: "token=process.env.", count: n / 18),
            String(repeating: "password: " + String(repeating: "a1", count: 70) + "token: x1y2z3w4 ", count: n / 170),
            String(repeating: #"password: "prod, token": "#, count: n / 26),
            "password: '" + String(repeating: "\"token: '", count: n / 10),
            String(repeating: "pass: pass:x", count: n / 12),
            String(repeating: "(pg://u:p@ss)w", count: n / 14),
            String(repeating: #""pg://u:p@ss\"w","#, count: n / 18),
            String(repeating: "(a://b:c@d)\"e://f:g@h\"<i://j:k@l>`m://n:o@p`'q://r:s@t'", count: n / 55),
            String(repeating: "('\"<`x://u:", count: n / 11),
            "pg://" + String(repeating: "u", count: n),
            String(repeating: "x://" + String(repeating: "u", count: 200), count: n / 204),
            String(repeating: "(x://u:1", count: n / 8),
            // CS-05 gap 4: fence lines (builtins never take the fence-free second reading, so
            // these must cost what the same text without fences costs). Many fence lines, many
            // hits between them, one huge fence line, backtick runs that are not fences, and a
            // heavy shape inside a fence.
            String(repeating: "```\n", count: n / 4),
            String(repeating: "a@b.io\n```\n", count: n / 11),
            String(repeating: "~", count: n),
            String(repeating: "```a`\n", count: n / 6),
            "```\n" + String(repeating: "token: ", count: n / 7) + "\n```",
            // CHE-625: format characters turn on the spaced second reading for every `\b` rule.
            String(repeating: "\u{200B}", count: n),
            String(repeating: "a\u{00AD}", count: n / 2),
        ]
        let redactor = Redactor()
        var slowest = (0.0, "")
        // Liveness: a regex that gives up on a shape is fast and redacts nothing after it, so
        // every shape is followed by a password line that must still be redacted.
        let marker = "Zq9kQ2" + "mW7p"
        // A runaway regex takes seconds to minutes (the F3 shapes took 10 to 16 s), so the limits
        // below still catch one while leaving room for slow CI runners. The iOS Simulator is
        // several times slower than macOS (PR #22: 1.36 s and 2.25 s for two shapes against a
        // 1.0 s limit). macOS runners are noisy too: this test failed on
        // macos-latest at 1.06 s, 1.15 s and 1.007 s against the old 1.0 s limit, so macOS and
        // devices get 2.0 s.
        // Windows Foundation's regex is 4 to 8 times slower on these lines (PR #23's windows-core
        // runs: 3.7 s to 8.2 s across 9 shapes, then 11.01 s on 9986031), so Windows gets 20 s.
        // The iOS Simulator gets no wall-clock limit (CHE-129): on 2026-11-28 it ran 6 to 11 s on
        // shapes macOS finishes in well under its cap, on three unrelated PRs, so a 3.0 s limit
        // there failed on runner noise, not on backtracking. The liveness checks below still run
        // on the Simulator; the macOS and Windows caps are what catch a runaway regex.
        // Linux runs the same swift-corelibs Foundation regex as Windows, so it gets Windows' cap.
        #if targetEnvironment(simulator)
        let limit: Double? = nil
        #elseif os(Windows) || os(Linux)
        let limit: Double? = 20.0
        #else
        let limit: Double? = 2.0
        #endif
        for shape in shapes {
            let start = Date()
            let out = redactor.redact(shape + "\npassword=" + marker).text
            let elapsed = Date().timeIntervalSince(start)
            if let limit {
                XCTAssertLessThan(elapsed, limit, "\(shape.prefix(16))... took \(elapsed)s (limit \(limit)s)")
            }
            XCTAssertTrue(out.hasSuffix("\npassword=[SECRET]"), "\(shape.prefix(16))... stopped redacting")
            if elapsed > slowest.0 { slowest = (elapsed, String(shape.prefix(24))) }
        }
        print("slowest 100k shape: \(slowest.1.debugDescription) \(String(format: "%.3f", slowest.0))s")
        // CS-05 gap 5: the key-context OPENAI_KEY rule must still fire after its own 100k shapes
        // (the password line above is caught by SECRET, which runs first).
        let wordKey = "sk-my-super-" + "secret-litellm-key"
        for shape in [String(repeating: "key sk-", count: n / 7), "token " + "sk-" + String(repeating: "ab-", count: n / 3)] {
            XCTAssertTrue(redactor.redact(shape + "\nYour key " + wordKey).text.hasSuffix("\nYour key [OPENAI_KEY]"),
                          "\(shape.prefix(16))... stopped the key-context rule")
        }
    }
    // CS-05 gap 4: a two-line custom rule still matches when a code-fence line sits between its
    // two lines, as `Layout.text` puts one after a fenced line. Fences of every shape, a
    // surrogate pair before the hit (UTF-16 offsets), and a rule that targets fences itself.
    func testCustomRuleSeesPastCodeFences() throws {
        let hex = "b1946ac924" + "92d2347f2a"
        let json = try JSONSerialization.data(withJSONObject: [
            ["name": "MYCREDS", "pattern": #"creds-begin\n[0-9a-f]{20}"#],
            ["name": "CODEBLOCK", "pattern": #"(?s)~~~~.*?~~~~"#],
            ["name": "FOOPW", "pattern": #"foo\npassword"#],
            ["name": "AFTER", "pattern": #"(?<=after-marker\n)[0-9a-f]{20}"#],
        ])
        let r = Redactor(customRules: try RuleFile.parse(json))
        func line(_ n: Int, _ text: String, fenced: Bool) -> RenderedLine {
            RenderedLine(n: n, text: text, bbox: .zero, confidence: 1, fenced: fenced)
        }
        let laidOut = r.redact(Layout.text([line(1, "creds-begin", fenced: true), line(2, hex, fenced: false)]))
        XCTAssertEqual(laidOut.text, "```\n[MYCREDS]\n```\n[MYCREDS]", "each covered line keeps its place; the fence stays")
        XCTAssertEqual(laidOut.report.counts["MYCREDS"], 1)
        XCTAssertEqual(r.redact("```swift\n\u{1F511} creds-begin\n```\n\(hex) tail").text, "```swift\n\u{1F511} [MYCREDS]\n```\n[MYCREDS] tail")
        XCTAssertEqual(r.redact("creds-begin\r\n  ~~~\r\n```\n\(hex)").text, "creds-begin\r\n  ~~~\r\n```\n\(hex)",
                       "a CR before the newline is not part of the rule, so it does not match either way")
        XCTAssertEqual(r.redact("creds-begin\n  ~~~ text\r\n```\n\(hex)").text, "[MYCREDS]\n  ~~~ text\r\n```\n[MYCREDS]")
        // Not fences: four spaces of indent, two backticks, a backtick after the run.
        for notFence in ["    ```", "``", "```a`b"] {
            XCTAssertEqual(r.redact("creds-begin\n\(notFence)\n\(hex)").text, "creds-begin\n\(notFence)\n\(hex)")
        }
        // A rule that matches the fences themselves still does, counted once.
        let block = r.redact("a\n~~~~\npassword-less text\n~~~~\nb")
        XCTAssertEqual(block.text, "a\n[CODEBLOCK]\nb")
        XCTAssertEqual(block.report.counts["CODEBLOCK"], 1)
        // A hit inside a fenced block, which both readings see, is replaced and counted once.
        let hexRule = Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: [
            ["name": "HEX", "pattern": "[0-9a-f]{20}"],
        ])))
        let inside = hexRule.redact("```\n\(hex)\n```")
        XCTAssertEqual(inside.text, "```\n[HEX]\n```")
        XCTAssertEqual(inside.report.counts["HEX"], 1)
        // The fence-free reading runs after the builtins, so a custom rule that crosses a fence
        // to eat a builtin's cue (`password`) cannot bring the builtin's value back.
        let cue = r.redact("foo\n```\npassword: hunter2abc9").text
        XCTAssertFalse(cue.contains("hunter2abc9"), cue.debugDescription)
        XCTAssertEqual(cue, "[FOOPW]\n```\n[FOOPW]: [SECRET]")
        // A rule that only looks across the fence (a lookbehind) is caught too, and the fence
        // line stays because the hit does not cover it.
        XCTAssertEqual(r.redact("```\nafter-marker\n```\n\(hex)").text, "```\nafter-marker\n```\n[AFTER]")
    }

    // The fence-free reading for a custom rule stays linear on fence-heavy input: many fence
    // lines, each crossed by a hit.
    func testCustomRuleAcrossManyFencesIsFast() throws {
        let r = Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: [
            ["name": "PAIR", "pattern": #"k\nv"#],
        ])))
        let n = 100_000
        let text = String(repeating: "k\n```\nv\n", count: n / 8)
        let start = Date()
        let out = r.redact(text)
        let elapsed = Date().timeIntervalSince(start)
        // The Simulator keeps a wall-clock cap here, unlike the 100k test above (CHE-129 dropped
        // its cap because that test ran 6 to 11 s there, over the 3.0 s limit, on runner noise).
        // This test is one custom rule over 12,500 fence groups, and it measured 0.415 s, 0.542 s
        // and 0.568 s on the Simulator in ios-core runs 47586940656, 47585519971 and 47687205363
        // (2026-12-06), so 3.0 s is about five times the slowest run and still catches a quadratic
        // fence-free reading. Windows and Linux get 20 s (Foundation's regex is 4 to 8 times slower there);
        // macOS gets 2.0 s, the same as the 100k test's macOS cap.
        #if os(Windows) || os(Linux)
        let limit = 20.0
        #elseif targetEnvironment(simulator)
        let limit = 3.0
        #else
        let limit = 2.0
        #endif
        XCTAssertLessThan(elapsed, limit, "took \(elapsed)s")
        XCTAssertEqual(out.report.counts["PAIR"], n / 8)
        XCTAssertFalse(out.text.contains("k\n"))
    }

    // The fence-free second reading must not change what the builtins do: every golden case
    // with a fence line before, between and after each of its lines redacts to its expected
    // output once the fence lines are taken back out.
    func testBuiltinsRedactTheSameAcrossFences() throws {
        let root = try XCTUnwrap(Bundle.module.url(forResource: "Golden", withExtension: nil))
        let names = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("cases").path)
            .filter { $0.hasSuffix(".txt") }.sorted()
        XCTAssertFalse(names.isEmpty)
        let redactor = Redactor()
        func chomp(_ s: String) -> String { s.hasSuffix("\n") ? String(s.dropLast()) : s }
        for name in names {
            let input = chomp(GoldenTests.assemble(try String(contentsOf: root.appendingPathComponent("cases/\(name)"), encoding: .utf8)))
            let expected = chomp(try String(contentsOf: root.appendingPathComponent("expected/\(name)"), encoding: .utf8))
            let fenced = (["```"] + input.components(separatedBy: "\n").flatMap { [$0, "```"] }).joined(separator: "\n")
            let result = redactor.redact(fenced)
            let out = result.text.components(separatedBy: "\n").filter { $0 != "```" }
            XCTAssertEqual(out.joined(separator: "\n"), expected, "golden case \(name) inside fences")
            XCTAssertEqual(result.report, redactor.redact(input).report, "golden case \(name) counts inside fences")
        }
    }

    // CS-05 gap 4, review fix: a custom rule reads the same text across a fence as without one.
    // Its first-line cue here is also a builtin's (PRIVATE_KEY), and the builtins run after the
    // custom rules, so a reading that waited for them saw `[PRIVATE_KEY]` and left the key body.
    // Secret-shaped strings are joined at runtime (GoldenTests.joinMarker), as elsewhere.
    func testCustomRuleBeatsBuiltinThatTakesItsCueAcrossAFence() throws {
        let m = GoldenTests.joinMarker
        let header = GoldenTests.assemble("-----BEGIN RSA PRIVATE" + m + " KEY-----")
        let body = GoldenTests.assemble("MIIEowIBAAKCAQ" + m + "EAxyz123456")
        let r = Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: [
            ["name": "KEYBODY", "pattern": #"-----BEGIN [A-Z ]*PRIVATE KEY-----\n[A-Za-z0-9+/=]{20,}"#],
        ])))
        let plain = r.redact(header + "\n" + body)
        XCTAssertEqual(plain.text, "[KEYBODY]", "control: without a fence the custom rule wins")
        for fence in ["```", "~~~ text", "```\n```"] {
            let fenced = r.redact(header + "\n" + fence + "\n" + body)
            XCTAssertFalse(fenced.text.contains(body), "key body leaked past \(fence.debugDescription): \(fenced.text.debugDescription)")
            // Same counts as without the fence: the PRIVATE_KEY token the builtin placed is
            // folded into KEYBODY's, and its count goes with it. The lines stay where they were.
            XCTAssertEqual(fenced.text, "[KEYBODY]\n" + fence + "\n[KEYBODY]")
            XCTAssertEqual(fenced.report, plain.report)
        }
        // Through the layout that puts the fence there: a fenced header line, then the body.
        func line(_ n: Int, _ text: String, fenced: Bool) -> RenderedLine {
            RenderedLine(n: n, text: text, bbox: .zero, confidence: 1, fenced: fenced)
        }
        let laidOut = r.redact(Layout.text([line(1, header, fenced: true), line(2, body, fenced: false)])).text
        XCTAssertFalse(laidOut.contains(body), laidOut.debugDescription)
    }

    // CS-05 gap 4, second review fix: a rule whose second part also matches a fence line
    // (`\S+`, `.+`, `.*`) takes the fence as its next line in the plain pass. The fence-free
    // reading comes from the same text as the plain hits, before they are replaced, so it still
    // reaches the body after the fence.
    func testCustomRuleWhoseNextLineMatchesAFenceStillReachesPastIt() throws {
        let m = GoldenTests.joinMarker
        let header = GoldenTests.assemble("-----BEGIN RSA PRIVATE" + m + " KEY-----")
        let body = GoldenTests.assemble("MIIEowIBAAKCAQ" + m + "EAxyz123456")
        for pattern in [#"\S+"#, ".+", ".*"] {
            let r = Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: [
                ["name": "KEYBODY", "pattern": #"-----BEGIN [A-Z ]*PRIVATE KEY-----\n"# + pattern],
            ])))
            let plain = r.redact(header + "\n" + body)
            XCTAssertEqual(plain.text, "[KEYBODY]", "control for \(pattern): without a fence the rule takes the body")
            for fence in ["```", "```swift", "~~~"] {
                let fenced = r.redact(header + "\n" + fence + "\n" + body)
                XCTAssertFalse(fenced.text.contains(body),
                               "\(pattern) past \(fence.debugDescription): \(fenced.text.debugDescription)")
                // The plain pass already ate the header's newline with the fence (the rule's
                // own match, as without a fence); the body's line keeps its own token.
                XCTAssertEqual(fenced.text, "[KEYBODY]\n[KEYBODY]", "\(pattern) past \(fence.debugDescription)")
                XCTAssertEqual(fenced.report, plain.report, "\(pattern) past \(fence.debugDescription)")
            }
        }
    }

    // CS-05 gap 4, review fix: the same with EMAIL eating the cue of a custom rule, and the
    // guard for the other direction: the early reading's hits are replaced last, so a custom
    // rule crossing a fence never takes a builtin's cue (`password`) away before that builtin
    // has read it.
    func testCustomRuleBeatsEmailCueAcrossAFenceAndKeepsBuiltinCues() throws {
        let m = GoldenTests.joinMarker
        let password = GoldenTests.assemble("Hunter2" + m + "Hunter2!!")
        let value = GoldenTests.assemble("hunter2" + m + "abc9")
        let r = Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: [
            ["name": "CORPPW", "pattern": #"[\w.]+@corp\.com\n\S{12,}"#],
            ["name": "FOOPW", "pattern": #"foo\npassword"#],
            ["name": "WIDE", "pattern": #"login\n[\w.]+@corp\.com"#],
        ])))
        XCTAssertEqual(r.redact("alice@corp.com\n" + password).text, "[CORPPW]", "control: no fence")
        let fenced = r.redact("alice@corp.com\n```\n" + password)
        XCTAssertFalse(fenced.text.contains(password), fenced.text.debugDescription)
        XCTAssertEqual(fenced.text, "[CORPPW]\n```\n[CORPPW]")
        XCTAssertEqual(fenced.report.counts, ["CORPPW": 1])
        // FOOPW guard: the builtin SECRET still reads `password: ...` and replaces the value.
        let cue = r.redact("foo\n```\npassword: " + value)
        XCTAssertFalse(cue.text.contains(value), cue.text.debugDescription)
        XCTAssertEqual(cue.text, "[FOOPW]\n```\n[FOOPW]: [SECRET]")
        XCTAssertEqual(cue.report.counts, ["FOOPW": 1, "SECRET": 1])
        // Two early hits that overlap (WIDE and CORPPW share the address) become one token, and
        // neither the address nor the password is left.
        let both = r.redact("login\n```\nalice@corp.com\n~~~\n" + password + " tail").text
        XCTAssertFalse(both.contains(password) || both.contains("alice"), both.debugDescription)
        XCTAssertEqual(both, "[WIDE]\n```\n[WIDE]\n~~~\n[WIDE] tail")
    }

    // CS-05 gap 4, third review fix: a fence-crossing replacement keeps the line count, so
    // `Pipeline.redactLines` and `Masker.flag` can still split the redacted page back into its
    // OCR lines. One `[NAME]` for the whole span made both fall back to reading each line on its
    // own, and that lost every hit that needs a neighbouring line (here AFTER), even from a rule
    // that never crosses a fence. Each hit is still counted once, not once per line.
    func testFenceCrossingReplacementKeepsTheLineCount() throws {
        let m = GoldenTests.joinMarker
        let hex = GoldenTests.assemble("b1946ac924" + m + "92d2347f2a")
        let other = GoldenTests.assemble("0123456789" + m + "abcdef0123")
        let header = GoldenTests.assemble("-----BEGIN RSA PRIVATE" + m + " KEY-----")
        let body = GoldenTests.assemble("MIIEowIBAAKCAQ" + m + "EAxyz123456")
        let r = Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: [
            ["name": "MYCREDS", "pattern": #"creds-begin\n[0-9a-f]{20}"#],
            ["name": "AFTER", "pattern": #"(?<=after-marker\n)[0-9a-f]{20}"#],
            ["name": "KEYBODY", "pattern": #"-----BEGIN [A-Z ]*PRIVATE KEY-----\n[A-Za-z0-9+/=]{20,}"#],
        ])))
        func newlines(_ s: String) -> Int { s.utf16.filter { $0 == 0x0A }.count }
        let cases: [(String, [String: Int])] = [
            // Late reading (MYCREDS), next to a rule that needs the line above (AFTER).
            (["creds-begin", "```", hex, "after-marker", other].joined(separator: "\n"), ["MYCREDS": 1, "AFTER": 1]),
            // Several fence lines in a row, one with an info string.
            (["x creds-begin", "```swift", "~~~", "```", hex + " y"].joined(separator: "\n"), ["MYCREDS": 1]),
            // Early reading (KEYBODY, whose header PRIVATE_KEY replaces first).
            ([header, "```", body, "tail"].joined(separator: "\n"), ["KEYBODY": 1]),
        ]
        for (input, counts) in cases {
            let out = r.redact(input)
            XCTAssertEqual(newlines(out.text), newlines(input), out.text.debugDescription)
            XCTAssertEqual(out.report.counts, counts, out.text.debugDescription)
            for secret in [hex, other, body] { XCTAssertFalse(out.text.contains(secret), out.text.debugDescription) }
        }
        XCTAssertEqual(r.redact(cases[0].0).text, "[MYCREDS]\n```\n[MYCREDS]\nafter-marker\n[AFTER]")
        // A covered line that only looks like a fence at its first or last line is not kept.
        XCTAssertEqual(Redactor.lineKeepingToken("```\nx", name: "N"), "[N]\n[N]")
        XCTAssertEqual(Redactor.lineKeepingToken("a\n```\n\nb", name: "N"), "[N]\n```\n\n[N]")
    }

    // CS-05 gap 4, Fable review: the line-keeping replacement splits lines on the UTF-16
    // newline, as the fence-free reading does. Swift reads "\r\n" as one Character, so a split
    // on the Character "\n" (a) turned an all-CRLF fence crossing into one token and (b) kept
    // `~~~\r\nSECRET\r\n~~~` whole as one "fence line", secret in the clear while counted.
    func testLineKeepingSplitsOnRealLinesWithCRLF() throws {
        let m = GoldenTests.joinMarker
        let hex = GoldenTests.assemble("b1946ac924" + m + "92d2347f2a")
        let secret = GoldenTests.assemble("Zq7Wx" + m + "Vb9Np")
        func newlines(_ s: String) -> Int { s.utf16.filter { $0 == 0x0A }.count }
        let r = Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: [
            ["name": "MYCREDS", "pattern": #"creds-begin\r?\n[0-9a-f]{20}"#],
            ["name": "MIXED", "pattern": #"begin\n\w+\r\nend"#],
        ])))
        // (a) All CRLF: three lines stay three, the fence stays, each "\r" stays with its line.
        let crlf = "creds-begin\r\n```\r\n" + hex
        let a = r.redact(crlf)
        XCTAssertEqual(a.text, "[MYCREDS]\r\n```\r\n[MYCREDS]")
        XCTAssertEqual(newlines(a.text), newlines(crlf))
        XCTAssertEqual(a.report.counts, ["MYCREDS": 1])
        // (b) Mixed endings: only the real fence lines are kept; the secret's line is replaced.
        let mixed = "begin\n~~~\r\n" + secret + "\r\n~~~\nend"
        let b = r.redact(mixed)
        XCTAssertFalse(b.text.contains(secret), b.text.debugDescription)
        XCTAssertEqual(b.text, "[MIXED]\n~~~\r\n[MIXED]\r\n~~~\n[MIXED]")
        XCTAssertEqual(newlines(b.text), newlines(mixed))
        XCTAssertEqual(b.report.counts, ["MIXED": 1])
        // Directly: a line of only "\r" stays, and a CRLF fence inside is kept with its "\r".
        XCTAssertEqual(Redactor.lineKeepingToken("a\r\n\r\n```\r\nb", name: "N"), "[N]\r\n\r\n```\r\n[N]")
        XCTAssertEqual(Redactor.lineKeepingToken("a\r\nb", name: "N"), "[N]\r\n[N]")
    }

    // CS-05 gap 4, Fable review: a text that ends in a run of fence lines reads, without them,
    // exactly as one that ends in a single fence line, with no newline left at the end. A rule
    // anchored at the end of the text (`\z`) then reads past one trailing fence or several.
    func testTrailingFenceRunLeavesNoStrayNewline() throws {
        XCTAssertEqual(Redactor.FenceFreeView("a\n```")?.text, "a")
        XCTAssertEqual(Redactor.FenceFreeView("a\n```\n```")?.text, "a")
        XCTAssertEqual(Redactor.FenceFreeView("a\n```\n~~~\n```")?.text, "a")
        XCTAssertEqual(Redactor.FenceFreeView("```\n```")?.text, "")
        XCTAssertEqual(Redactor.FenceFreeView("a\n```\nb\n```\n```")?.text, "a\nb")
        let hex = "b1946ac924" + "92d2347f2a"
        let r = Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: [
            ["name": "ENDHEX", "pattern": #"[0-9a-f]{20}\z"#],
        ])))
        for tail in ["\n```", "\n```\n```", "\n```\n~~~\n```"] {
            let out = r.redact(hex + tail)
            XCTAssertEqual(out.text, "[ENDHEX]" + tail, "past \(tail.debugDescription)")
            XCTAssertEqual(out.report.counts, ["ENDHEX": 1])
        }
    }

    // MARK: CHE-243, hits that start or end inside a Character

    /// Swift: true when `i` is on a Character boundary of `s`. The same check swift-corelibs
    /// Foundation's `Range(_:in:)` makes (Linux, Windows), so it holds on every platform; Darwin's
    /// `Range(_:in:)` also accepts a Unicode-scalar boundary, so it cannot be the check here.
    private static func onCharacterBoundary(_ i: String.Index, _ s: String) -> Bool {
        String.Index(i, within: s) != nil
    }

    /// CHE-243: a span that starts or ends inside a Character (`"` + U+0301, `=` + U+0301, CRLF,
    /// an emoji ZWJ sequence, a flag, a surrogate pair) widens to the Character boundaries
    /// around it: the start moves left, the end moves right, so it holds the original span and
    /// converts with `Range(_:in:)` on every platform. A span already on boundaries stays.
    func testCharacterAlignedWidensToCharacterBoundaries() throws {
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"   // one Character, 8 UTF-16 units
        let flags = "\u{1F1FA}\u{1F1F8}\u{1F1EB}\u{1F1F7}"             // two Characters, 4 units each
        let cases: [(text: String, span: NSRange, want: NSRange)] = [
            ("sid=\"\u{301}abc", NSRange(location: 5, length: 4), NSRange(location: 4, length: 5)),  // starts on the mark
            ("sid=\u{301}abc", NSRange(location: 4, length: 4), NSRange(location: 3, length: 5)),    // `=` + mark
            ("abce\u{301}x", NSRange(location: 0, length: 4), NSRange(location: 0, length: 5)),      // ends before a mark
            ("a\r\nb", NSRange(location: 2, length: 2), NSRange(location: 1, length: 3)),            // starts on CRLF's LF
            ("a\r\nb", NSRange(location: 0, length: 2), NSRange(location: 0, length: 3)),            // ends on CRLF's CR
            ("x" + family + "y", NSRange(location: 3, length: 1), NSRange(location: 1, length: 8)),  // the first ZWJ
            ("x" + family + "y", NSRange(location: 1, length: 2), NSRange(location: 1, length: 8)),  // one person
            (flags, NSRange(location: 2, length: 4), NSRange(location: 0, length: 8)),               // across two flags
            (flags, NSRange(location: 4, length: 2), NSRange(location: 4, length: 4)),               // half a flag
            ("\u{1F511}x", NSRange(location: 1, length: 2), NSRange(location: 0, length: 3)),        // half a pair
            ("e\u{301}", NSRange(location: 1, length: 0), NSRange(location: 0, length: 2)),          // empty, inside
            ("abc def", NSRange(location: 4, length: 3), NSRange(location: 4, length: 3)),           // already aligned
            ("abc", NSRange(location: 0, length: 3), NSRange(location: 0, length: 3)),
        ]
        for c in cases {
            let r = try XCTUnwrap(Redactor.characterAligned(c.span, in: c.text), "\(c.text.debugDescription) \(c.span)")
            let got = NSRange(r, in: c.text)
            XCTAssertEqual(got, c.want, "\(c.text.debugDescription) \(c.span)")
            XCTAssertTrue(got.location <= c.span.location && NSMaxRange(got) >= NSMaxRange(c.span),
                          "\(c.text.debugDescription): \(got) does not hold \(c.span)")
            XCTAssertTrue(Self.onCharacterBoundary(r.lowerBound, c.text) && Self.onCharacterBoundary(r.upperBound, c.text),
                          "\(c.text.debugDescription): \(got) is not on Character boundaries")
            XCTAssertNotNil(Range(got, in: c.text))
        }
        // Out of bounds or NSNotFound: nil, never a range clamped to something else.
        XCTAssertNil(Redactor.characterAligned(NSRange(location: 2, length: 2), in: "abc"))
        XCTAssertNil(Redactor.characterAligned(NSRange(location: NSNotFound, length: 0), in: "abc"))
    }

    /// CHE-243: a Cookie value right after `=` or `"` that starts with a combining mark. The
    /// scanner's range starts on the mark, inside the `=` or `"` Character; corelibs Foundation's
    /// `Range(_:in:)` refused it, so on Windows and Linux the late hit (and the regex pass's own
    /// hit for `sid="...`) was dropped and the value shown. The hit now widens to take the `=` or
    /// `"` with it, on every platform: the cost is that one Character.
    func testCookieValueThatStartsWithACombiningMarkIsRedacted() {
        let v = GoldenTests.assemble("a1b2c3" + GoldenTests.joinMarker + "d4e5f6a7b8")
        let cases: [(String, String)] = [
            ("Cookie: a=b, sid=\u{301}\(v),x", "Cookie: a=b, sid[SECRET]"),              // late hit only
            ("Cookie: a=b, sid=\"\u{301}\(v),x\"", "Cookie: a=b, sid=[SECRET]\""),       // late hit only
            ("curl -b 'sid=\u{301}\(v)'", "curl -b 'sid[SECRET]'"),                      // late hit only
            ("document.cookie = \"sid=\u{301}\(v)\"", "document.cookie = \"sid[SECRET]\""),
            ("Cookie: sid=\"\u{301}\(v)\"", "Cookie: sid=[SECRET]\""),                   // the regex pass too
        ]
        for (input, want) in cases {
            // The premise: the scanner's own range starts inside a Character.
            let raw = CookieChain.scannerRanges(in: input)
            XCTAssertTrue(raw.contains { Range($0, in: input).map { !Self.onCharacterBoundary($0.lowerBound, input) } ?? true },
                          "premise: \(input.debugDescription) gives no range inside a Character: \(raw)")
            let out = Redactor().redact(input)
            XCTAssertFalse(out.text.contains(v), "\(input.debugDescription) shows its value: \(out.text.debugDescription)")
            XCTAssertEqual(out.text, want, input.debugDescription)
            XCTAssertEqual(out.report.counts, ["SECRET": 1], input.debugDescription)
        }
    }

    /// CHE-243, the regex path: a match that ends before a combining mark (`[a-z]+` stops at
    /// U+0301) widens to take the mark, so the value is never dropped where Foundation will not
    /// convert the match. The validator still reads the match as the regex found it, so widening
    /// never costs a hit: here it accepts ASCII only, and the widened `é` would fail it.
    func testRegexHitEndingInsideACharacterWidensAndKeepsItsValidator() {
        let ascii = Rule(name: "WORD", pattern: "[a-z]{5,}", options: [], validator: { $0.unicodeScalars.allSatisfy(\.isASCII) })
        let r = Redactor(rules: [ascii])
        XCTAssertEqual(r.redact("x abcde\u{301} y").text, "x [WORD] y")
        XCTAssertEqual(r.redact("x abcde y").text, "x [WORD] y")
        // A capture-group rule that rescans its values: the same, from the rescanning scan.
        let kv = Rule(name: "KV", pattern: #"k=([a-z]{5,})"#, options: [], validator: { $0.unicodeScalars.allSatisfy(\.isASCII) },
                      replacesCaptureGroup: true, rescansValues: true)
        XCTAssertEqual(Redactor(rules: [kv]).redact("k=abcde\u{301} k=fghij").text, "k=[KV] k=[KV]")
        // A capture-group rule without the rescan.
        let kv1 = Rule(name: "KV", pattern: #"k=([a-z]{5,})"#, options: [], replacesCaptureGroup: true)
        XCTAssertEqual(Redactor(rules: [kv1]).redact("k=abcde\u{301}!").text, "k=[KV]!")
    }

    /// CHE-243, the matcher path (`Rule.matcher`, as URL_CREDS uses): two spans inside one
    /// Character widen to the same span and become one token, never two overlapping replaces.
    func testMatcherSpansInsideOneCharacterBecomeOneToken() {
        let rule = Rule(name: "M", pattern: "(matcher)", matcher: { s in
            let at = (s as NSString).range(of: "e\u{301}", options: .literal)
            return at.location == NSNotFound ? [] : [NSRange(location: at.location, length: 1),
                                                      NSRange(location: at.location + 1, length: 1)]
        })
        let out = Redactor(rules: [rule]).redact("cafe\u{301} ok")
        XCTAssertEqual(out.text, "caf[M] ok")
        XCTAssertEqual(out.report.counts, ["M": 1])
        // One span on the mark alone: the base letter goes with it.
        let mark = Rule(name: "M", pattern: "(matcher)", matcher: { s in
            let at = (s as NSString).range(of: "\u{301}", options: .literal)
            return at.location == NSNotFound ? [] : [at]
        })
        XCTAssertEqual(Redactor(rules: [mark]).redact("cafe\u{301} ok").text, "caf[M] ok")
    }

    /// CHE-329: a custom `Rule.matcher` may hand back spans out of order. Joining assumed sorted
    /// spans, so an earlier span that came second was folded into the later one and lost: its
    /// text was shown. Every span is replaced, and unsorted spans that overlap still join.
    func testMatcherSpansOutOfOrderAreAllReplaced() {
        let apart = Rule(name: "M", pattern: "(matcher)", matcher: { _ in
            [NSRange(location: 10, length: 3), NSRange(location: 0, length: 3)]
        })
        let out = Redactor(rules: [apart]).redact("abc def g xyz end")
        XCTAssertEqual(out.text, "[M] def g [M] end")
        XCTAssertEqual(out.report.counts, ["M": 2])
        let overlapping = Rule(name: "M", pattern: "(matcher)", matcher: { _ in
            [NSRange(location: 4, length: 4), NSRange(location: 0, length: 6)]
        })
        let joined = Redactor(rules: [overlapping]).redact("abcdefgh ij")
        XCTAssertEqual(joined.text, "[M] ij")
        XCTAssertEqual(joined.report.counts, ["M": 1])
        // A validator that refuses one span drops only that one.
        let picky = Rule(name: "M", pattern: "(matcher)", validator: { $0 != "def" }, matcher: { _ in
            [NSRange(location: 8, length: 3), NSRange(location: 4, length: 3), NSRange(location: 0, length: 3)]
        })
        XCTAssertEqual(Redactor(rules: [picky]).redact("abc def ghi").text, "[M] def [M]")
        // An empty span that shares its start with a longer one joins it in either order (Neon review).
        let t = "abcdef"
        let i = t.index(t.startIndex, offsetBy: 1), j = t.index(t.startIndex, offsetBy: 4)
        XCTAssertEqual(Redactor.joiningOverlaps([i..<i, i..<j]), [i..<j])
        XCTAssertEqual(Redactor.joiningOverlaps([i..<j, i..<i]), [i..<j])
    }

    /// CHE-329: the CHE-243 widening cases above are pinned on the helper; these run them through
    /// a rule, so the redactor's own path (regex and matcher) takes the whole Character too.
    func testRuleHitsInsideACharacterWidenThroughTheRedactor() {
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"
        func one(_ pattern: String, _ text: String) -> String {
            Redactor(rules: [Rule(name: "R", pattern: pattern, options: [])]).redact(text).text
        }
        // A hit that ends on the CR of a CRLF takes the LF too, so the lines join.
        XCTAssertEqual(one("tok\r", "a tok\r\nb"), "a [R]b")
        // A hit that starts on the LF takes the CR.
        XCTAssertEqual(one("\nb", "a\r\nb c"), "a[R] c")
        // One person of a ZWJ family takes the whole family.
        XCTAssertEqual(one("\u{1F468}", "x" + family + "y"), "x[R]y")
        // The ZWJ alone takes the whole family.
        XCTAssertEqual(one("\u{200D}", "x" + family + "y"), "x[R]y")
        // Half a flag takes that flag, not its neighbour.
        XCTAssertEqual(one("\u{1F1EB}", "\u{1F1FA}\u{1F1F8}\u{1F1EB}\u{1F1F7}"), "\u{1F1FA}\u{1F1F8}[R]")
        // Half a surrogate pair, which only a matcher can hand back, takes the pair.
        let half = Rule(name: "R", pattern: "(matcher)", matcher: { s in
            let at = (s as NSString).range(of: "\u{1F511}", options: .literal)
            return at.location == NSNotFound ? [] : [NSRange(location: at.location + 1, length: 1)]
        })
        let out = Redactor(rules: [half]).redact("key \u{1F511} here")
        XCTAssertEqual(out.text, "key [R] here")
        XCTAssertEqual(out.report.counts, ["R": 1])
    }

    /// CHE-329: `retryShorter` with a match that starts inside a Character (on a combining mark
    /// after its base letter). The shorter prefix is measured from the hit as found, then
    /// widened, so the base letter goes and the dropped tail stays.
    func testRetryShorterWithAMatchStartingInsideACharacter() {
        let even: @Sendable (String) -> Bool = { $0.filter(\.isNumber).count % 2 == 0 }
        let retry = Rule(name: "N", pattern: "\u{301}\\d+(?: \\d+)*", options: [], validator: even, retryShorter: true)
        let out = Redactor(rules: [retry]).redact("x e\u{301}12 34 5")
        XCTAssertEqual(out.text, "x [N] 5")
        XCTAssertEqual(out.report.counts, ["N": 1])
        // No valid prefix: nothing goes, the Character included.
        let none = "x e\u{301}123 y"
        XCTAssertEqual(Redactor(rules: [retry]).redact(none).text, none)
    }

    /// CHE-243 review: a Character has no length limit (a letter can carry any number of
    /// combining marks). Widening walked it one UTF-16 unit at a time, with a boundary check that
    /// rescans the cluster each step, so one hit before 16,000 marks took 15.9 s on Linux. Each
    /// edge now moves in one step; this input must stay far under a second.
    func testWideningAcrossAVeryLongCharacterIsFast() {
        let rule = Rule(name: "T", pattern: "(tok[0-9]+)")
        let text = "x tok123" + String(repeating: "\u{301}", count: 16_000) + " y"
        let started = Date()
        let out = Redactor(rules: [rule]).redact(text)
        let took = Date().timeIntervalSince(started)
        XCTAssertEqual(out.text, "x [T] y")
        XCTAssertLessThan(took, 2, "widening one hit across a 16,000-mark Character took \(took) s")
    }

    /// CHE-250 review: a very long b64token run after `Bearer` overflowed ICU's stack in the
    /// counted `{16,}` loop, the match failed in silence, and every later Bearer token leaked.
    /// Here in the portable suite, not CheapshotCoreTests, so the Linux and Windows lanes pin it
    /// too: the overflow is in ICU, not macOS (CHE-250 second review).
    func testLongBearerRunDoesNotStopLaterBearer() {
        let m = "AbCdEfGhIjKl" + "MnOp/QrStUv+WxYz0123=="
        for n in [400_000, 2_000_000] {
            // A long token run, and (Fable re-review) a long `=` run after a token: an unbounded
            // `=*` kept one frame per `=` and failed the same way.
            for head in ["Authorization: Bearer " + String(repeating: "aB3/x+9Z", count: n / 8),
                         "Authorization: Bearer abcdefghijklmnop" + String(repeating: "=", count: n),
                         // PR #203: the placeholder-absorbing BEARER rule reads the same runs.
                         "Authorization: Bearer [GITHUB_PAT]-" + String(repeating: "aB3/x+9Z", count: n / 8),
                         "Authorization: Bearer " + String(repeating: "aB3/x+9Z", count: n / 8) + "[GITHUB_PAT]x"] {
                let out = Redactor().redact(head + "\nAuthorization: Bearer " + m).text
                XCTAssertTrue(out.hasSuffix("\nAuthorization: [BEARER]"), "at \(n): \(out.suffix(60))")
            }
            // PR #203 second review: many glued placeholders overflowed the regex's group loop,
            // the match failed in silence, and a later CHE-475 token leaked.
            for head in ["Authorization: Bearer [A]" + String(repeating: "-[A]", count: n / 4) + "x",
                         "Authorization: Bearer x" + String(repeating: "[A]", count: n / 3)] {
                let out = Redactor().redact(head + "\nsend Bearer [GITHUB_PAT]-tailSECRET99 now").text
                XCTAssertTrue(out.hasSuffix("\nsend [BEARER] now"), "at \(n): \(out.suffix(60))")
            }
        }
    }
}
