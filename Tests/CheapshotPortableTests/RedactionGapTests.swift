// Apple platforms only: XCTExpectFailure is Apple XCTest only (swift-corelibs-xctest, used on
// Windows and Linux, has none). These
// are expected-failure gap markers, not part of the gated redaction count (PR #23 moved them here
// with GoldenTests, whose joinMarker they use).
#if canImport(Darwin)
import XCTest
@testable import CheapshotPortable

/// CS-05: tests for the redaction gaps the v0.6.0 reviews found. Where a gap is still open, its
/// assertion is wrapped in `XCTExpectFailure(strict: true)` where it fails today, so
/// the suite is green now and the test turns red, on purpose, once the gap is fixed (the
/// wrapper then reports that no expected failure occurred and the wrap is removed).
///
/// Each red gap also has a plain control assertion outside the wrapper: the same secret in a
/// nearby input the redactor does catch. That pins the expected failure to the gap itself, not
/// to a fixture the rule would refuse anyway.
///
/// Every fake secret below is committed as parts joined with `GoldenTests.joinMarker` and
/// assembled at runtime, so no whole secret-shaped string sits in the file.
final class RedactionGapTests: XCTestCase {
    private static let m = GoldenTests.joinMarker
    private static func assemble(_ raw: String) -> String { GoldenTests.assemble(raw) }

    // Gap 1, fixed: an empty first pair used to stop the Cookie chain. The first-pair branch
    // needed at least one value character after `foo=`, so nothing matched on the line, and the
    // `;`-chained branch (\G, the end of the previous match) never started: the sid value was
    // left in the clear. A cookie value may now be empty; golden case 63 covers it on every
    // platform.
    func testCookieHeaderWithEmptyFirstPairRedactsSid() {
        let sid = Self.assemble("7f3a9c21d04e" + Self.m + "b85a6f31c2d9")
        // Control: with a non-empty first pair the chain reaches sid.
        XCTAssertEqual(Redactor().redact("Cookie: foo=bar; sid=\(sid)").text, "Cookie: foo=bar; sid=[SECRET]")
        let out = Redactor().redact("Cookie: foo=; sid=\(sid)").text
        XCTAssertFalse(out.contains(sid), "the sid value should not survive: \(out.debugDescription)")
        XCTAssertEqual(out, "Cookie: foo=; sid=[SECRET]")
    }

    // Gap 1 side effect, widened by PR #32: now that the chain carries on past an empty first
    // pair, a later cookie value the rule refuses (here a URL) is consumed as one pair and
    // swallows a nested `Cookie:` start, so the sid after it is left in the clear. main
    // redacted it (`sid=[SECRET]`) because the chain never started. Expected failure until the
    // linear matcher follow-up replaces the chained regex.
    func testCookieChainPastEmptyPairDoesNotSwallowNestedCookieStart() {
        let sid = Self.assemble("7f3a9c21d04e" + Self.m + "b85a6f31c2d9")
        // Control: the nested `Cookie:` start alone redacts the sid.
        XCTAssertFalse(Redactor().redact("next=https://x/?Cookie:sid=\(sid)").text.contains(sid))
        XCTExpectFailure("CS-05 gap 1 follow-up: a refused cookie value swallows a nested Cookie: start", strict: true) {
            let out = Redactor().redact("Cookie: a=; next=https://x/?Cookie:sid=\(sid)").text
            XCTAssertFalse(out.contains(sid), "the sid value should not survive: \(out.debugDescription)")
        }
    }

    // Gap 1 side effect, widened by PR #32: the Cookie rule runs before CARD, and with the
    // chain now reaching `card=` it takes the value up to the space, leaving
    // `card=[SECRET] 1111111111`: ten digits of the card number survive. main gave
    // `card=[CARD]`. Expected failure until the linear matcher follow-up.
    func testCookieChainPastEmptyPairDoesNotSplitCardNumber() {
        let card = Self.assemble("411111" + Self.m + " 1111111111")
        let tail = Self.assemble("11111" + Self.m + "11111")
        // Control: outside the Cookie chain the whole number is caught by CARD.
        XCTAssertFalse(Redactor().redact("card=\(card)").text.contains(tail))
        XCTExpectFailure("CS-05 gap 1 follow-up: the Cookie chain splits a card number before CARD runs", strict: true) {
            let out = Redactor().redact("Cookie: a=; card=\(card)").text
            XCTAssertFalse(out.contains(tail), "no part of the card number should survive: \(out.debugDescription)")
        }
    }

    // Gap 2: a key reached through a `this.` / `self.` / `config.` prefix. The keyword match
    // starts at `apiKey` and reads forward, so the prefix is transparent. This case already
    // passes today, so it stays a plain regression test over all three prefixes, on both
    // paths: a full-length key (OPENAI_KEY) and a short one OPENAI_KEY's 20-character floor
    // skips, which only the SECRET keyword assignment can catch.
    // Not covered here (the card names the key prefix): a VALUE that starts with one of these
    // prefixes, such as `password = "this.is.my.passw0rd"`, is still kept by the
    // `codeReferencePrefixes` veto in Validators.secretValue (a known gap noted there).
    func testKeyAssignedThroughObjectPrefixIsRedacted() {
        let longKey = Self.assemble("sk-proj-Ab3dEf6Hh9" + Self.m + "Kk2Ll5Oo8Pp1")
        let shortKey = Self.assemble("sk-Ab3d" + Self.m + "Ef6Hh9")
        for prefix in ["this", "self", "config"] {
            XCTAssertEqual(Redactor().redact("\(prefix).apiKey = \"\(longKey)\"").text,
                           "\(prefix).apiKey = \"[OPENAI_KEY]\"")
            XCTAssertEqual(Redactor().redact("\(prefix).apiKey = \"\(shortKey)\"").text,
                           "\(prefix).apiKey = \"[SECRET]\"")
        }
    }

    // Gap 3, closed as intended behaviour (product decision, 2026-11-28): the
    // unquoted value class in the SECRET assignment contains ".", so `TOKEN=Kk...5.` redacts as
    // `TOKEN=[SECRET]` and the sentence loses its period. That stays: a password can end in ".",
    // and handing the character back would show it. A miss is worse than lost punctuation.
    func testTokenValueTakesSentencePeriodInside() {
        let value = Self.assemble("Kk3Mm9" + Self.m + "Qq2Ww5")
        XCTAssertEqual(Redactor().redact("TOKEN=\(value) ok").text, "TOKEN=[SECRET] ok")
        XCTAssertEqual(Redactor().redact("TOKEN=\(value).").text, "TOKEN=[SECRET]")
        XCTAssertEqual(Redactor().redact("password: \(value). Next").text, "password: [SECRET] Next")
    }

    // Gap 3b, CHE-20's own wording, still open: a value named in prose with no separator after
    // the keyword ("the token is abc...", no `=`, `:` or lone tab) is not redacted, with or
    // without the period. SECRET needs a separator after the keyword, and the TOKEN catch-all
    // needs 20 or more characters with both cases. The period plays no part: each form has its
    // own strict wrapper, so a fix for one form alone turns that one red. Behaviour is unchanged
    // until a fix is picked. Confirmed red 2026-11-28.
    func testTokenNamedInProseWithoutSeparatorIsRedacted() {
        let value = Self.assemble("abc123" + Self.m + "xyz")
        // Control: the same value after a separator is caught, with and without the period.
        XCTAssertEqual(Redactor().redact("token: \(value).").text, "token: [SECRET]")
        XCTAssertEqual(Redactor().redact("token: \(value)").text, "token: [SECRET]")
        for s in ["the token is \(value).", "the token is \(value)"] {
            XCTExpectFailure("CS-05 gap 3b: a token named in prose with no separator is kept", strict: true) {
                let out = Redactor().redact(s).text
                XCTAssertFalse(out.contains(value), "the value should not survive: \(out.debugDescription)")
            }
        }
    }

    // Gap 4, fixed: the text field path. Runner builds `Redactor(customRules: RuleFile.load(...))` and
    // redacts `Layout.text(rendered)`, which puts a ``` fence line between a fenced line and the
    // unfenced line after it, so a custom rule whose pattern spans those two lines no longer
    // matches and its secret survives every rule (a bare lowercase hex run is invisible to the
    // built-ins). The rule is parsed from rules-file JSON so it is exactly what a user's
    // --rules file produces. The redactor now also reads the text with its fence lines taken
    // out and keeps the hits from both readings; RedactorTests.testCustomRuleSeesPastCodeFences
    // guards it on every platform.
    func testTwoLineCustomRuleAcrossCodeFenceRedacts() throws {
        let secret = Self.assemble("b1946ac924" + Self.m + "92d2347f2a")
        let json = try JSONSerialization.data(withJSONObject: [
            ["name": "MYCREDS", "pattern": #"creds-begin\n[0-9a-f]{20}"#],
        ])
        let redactor = Redactor(customRules: try RuleFile.parse(json))
        func line(_ n: Int, _ text: String, fenced: Bool) -> RenderedLine {
            RenderedLine(n: n, text: text, bbox: .zero, confidence: 1, fenced: fenced)
        }
        // Control: with neither line fenced, the two-line rule redacts the secret.
        let plain = redactor.redact(Layout.text([line(1, "creds-begin", fenced: false),
                                                 line(2, secret, fenced: false)])).text
        XCTAssertFalse(plain.contains(secret), "control: the rule should match unfenced lines: \(plain.debugDescription)")
        let fencedText = Layout.text([line(1, "creds-begin", fenced: true), line(2, secret, fenced: false)])
        let out = redactor.redact(fencedText).text
        XCTAssertFalse(out.contains(secret), "the two-line rule should see past the fence: \(out.debugDescription)")
    }

    // Gap 5, fixed: OPENAI_KEY's validator vetoes any sk- key of short lowercase words joined
    // by hyphens, the shape it uses to spare CSS classes, so a real key of that shape survived.
    // A second OPENAI_KEY rule, after the SECRET rules, now takes the same shape with no veto
    // right after a key word ("key", "token", camelCase `openaiKey`); a bare CSS class, or one
    // in a class list, is still spared. With a separator SECRET takes it first. Golden case 64 covers it
    // on every platform.
    func testSkKeyOfShortLowercaseWordsIsRedacted() throws {
        let key = Self.assemble("sk-my-super-secret" + Self.m + "-litellm-key")
        // Control: a key of about the same length that is not lowercase words is caught by
        // OPENAI_KEY with no key word at all.
        let mixed = Self.assemble("sk-Ab3dEf6Hh9" + Self.m + "Kk2Ll5Oo8Pp1Qq")
        XCTAssertEqual(Redactor().redact("Here \(mixed)").text, "Here [OPENAI_KEY]")
        let out = Redactor().redact("Your key \(key)").text
        XCTAssertFalse(out.contains(key), "the sk- key should not survive: \(out.debugDescription)")
        XCTAssertFalse(out.contains("sk-my") || out.contains("litellm"), "no part of the sk- key should survive: \(out.debugDescription)")
        XCTAssertEqual(out, "Your key [OPENAI_KEY]")
        // Still spared with no key word: a CSS class of the same shape.
        XCTAssertEqual(Redactor().redact(".sk-cube-grid-container-wrapper { }").text, ".sk-cube-grid-container-wrapper { }")
        // The placeholder guard lists builtin names by hand. Every builtin that runs before the
        // key-context rule can leave its `[NAME]` right before a CSS class; none of them may read
        // as a key word, so a builtin added above the rule without joining the list fails here.
        let rules = Rule.builtin
        let keyContext = try XCTUnwrap(rules.firstIndex { $0.pattern.hasPrefix(#"\b(?=sk-)"#) })
        for name in Set(rules[..<keyContext].map(\.name)) {
            let line = "[\(name)] sk-cube-grid-container-wrapper"
            XCTAssertEqual(Redactor().redact(line).text, line, "[\(name)] should not read as a key word")
        }
        // A bracketed label no builtin writes is the user's text and still counts as a key word.
        XCTAssertEqual(Redactor().redact("[API_KEY] \(key)").text, "[API_KEY] [OPENAI_KEY]")
    }
}
#endif
