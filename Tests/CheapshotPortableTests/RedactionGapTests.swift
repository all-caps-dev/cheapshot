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

    // Gap 1 side effect, fixed by the linear scanner (CHE-132). PR #32 let the chain carry on
    // past an empty first pair, and a later cookie value the rule refused (here a URL) was then
    // consumed as one pair and swallowed a nested `Cookie:` start, leaving the sid after it in
    // the clear. The scanner cuts a refused value at a nested start and reads a new chain there.
    func testCookieChainPastEmptyPairDoesNotSwallowNestedCookieStart() {
        let sid = Self.assemble("7f3a9c21d04e" + Self.m + "b85a6f31c2d9")
        // Control: the nested `Cookie:` start alone redacts the sid.
        XCTAssertFalse(Redactor().redact("next=https://x/?Cookie:sid=\(sid)").text.contains(sid))
        let out = Redactor().redact("Cookie: a=; next=https://x/?Cookie:sid=\(sid)").text
        XCTAssertFalse(out.contains(sid), "the sid value should not survive: \(out.debugDescription)")
        XCTAssertEqual(out, "Cookie: a=; next=https://x/?Cookie:sid=[SECRET]")
    }

    // Gap 1 side effect, fixed by the linear scanner (CHE-132). The Cookie rule runs before CARD,
    // and the old chain took a cookie value only up to the space, leaving
    // `card=[SECRET] 1111111111`: ten digits of the card number survived. An accepted value now
    // takes the rest of a malformed segment, so the number goes whole. It is labelled SECRET,
    // not CARD (before PR #32 it was `card=[CARD]`).
    func testCookieChainPastEmptyPairDoesNotSplitCardNumber() {
        let card = Self.assemble("411111" + Self.m + " 1111111111")
        let tail = Self.assemble("11111" + Self.m + "11111")
        // Control: outside the Cookie chain the whole number is caught by CARD.
        XCTAssertFalse(Redactor().redact("card=\(card)").text.contains(tail))
        let out = Redactor().redact("Cookie: a=; card=\(card)").text
        XCTAssertFalse(out.contains(tail), "no part of the card number should survive: \(out.debugDescription)")
        XCTAssertEqual(out, "Cookie: a=; card=[SECRET]")
    }

    // Gap 2: a key reached through a `this.` / `self.` / `config.` prefix. The keyword match
    // starts at `apiKey` and reads forward, so the prefix is transparent. This case already
    // passes today, so it stays a plain regression test over all three prefixes, on both
    // paths: a full-length key (OPENAI_KEY) and a short one OPENAI_KEY's 20-character floor
    // skips, which only the SECRET keyword assignment can catch.
    // A VALUE that starts with one of these prefixes is gap 2b below (CHE-491).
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

    // Gap 2b, fixed (CHE-491): a password VALUE that starts with `this.`, `self.`, `config.`,
    // `env.`, `settings.`, `secrets.`, `vars.` or `inputs.` was kept whole by the code-reference
    // veto in Validators.secretValue, so a `password = "this.is.my.<passphrase>"` line reached the model.
    // The veto now holds only for a digit-free identifier chain (`this.apiKey`, `env.DB_PASSWORD`),
    // the shape the code-path rule beside it already uses: a value with a digit, a `$` inside a
    // name or any other character after the prefix is a passphrase and is redacted, and so is a
    // chain after a root in another case (`Self.`, `THIS.`).
    func testPasswordValueStartingWithCodePrefixIsRedacted() {
        let tails = [Self.assemble("is.my.pass" + Self.m + "w0rd"), Self.assemble("Tr0ub4" + Self.m + "dor!3"),
                     Self.assemble("hunter" + Self.m + "2!"), Self.assemble("Pa$$" + Self.m + "word"),
                     Self.assemble("is.my.pass" + Self.m + "word!")]
        var values: [String] = []
        for prefix in ["this", "self", "config", "env", "settings", "secrets", "vars", "inputs", "Config", "Settings"] {
            values += tails.map { "\(prefix).\($0)" }
        }
        let wordsOnly = Self.assemble("Correct" + Self.m + "HorseBattery")
        values += ["Self", "This", "SELF", "Env"].map { "\($0).\(wordsOnly)" }
        for value in values {
            XCTAssertEqual(Redactor().redact("password = \"\(value)\"").text, "password = \"[SECRET]\"", value)
            XCTAssertEqual(Redactor().redact("secret: \(value)").text, "secret: [SECRET]", value)
        }
    }

    // Gap 2c, open (CHE-491): a passphrase that is a digit-free, symbol-free chain of words after
    // a code root reads exactly like code (`this.is.my.password` next to `this.config.apiKey`),
    // so the veto keeps it. Control: the same words with one digit are redacted.
    func testWordOnlyChainAfterCodeRootIsAKnownMiss() {
        let words = Self.assemble("this.is.my.pass" + Self.m + "word")
        let control = Self.assemble("this.is.my.pass" + Self.m + "w0rd")
        XCTAssertEqual(Redactor().redact("password = \(control)").text, "password = [SECRET]")
        XCTExpectFailure("CHE-491 gap 2c: a word-only chain after a code root is kept", strict: true) {
            XCTAssertEqual(Redactor().redact("password = \(words)").text, "password = [SECRET]")
        }
    }

    // CHE-491 control: a value that reads the secret from code is still kept, for every prefix,
    // with `?.` optional chaining and a name that opens with `$`.
    func testCodeReferenceValuesAreKept() {
        for value in ["this.apiKey", "self._token", "config.db.password", "env.DB_PASSWORD", "settings.SECRET_KEY",
                      "secrets.NPM_TOKEN", "vars.deployToken", "inputs.github_token", "this.config?.apiKey",
                      "this.$store.token", "Config.Password", "Settings.apiKey",
                      "process.env.API_KEY2", "os.environ.get", "env[\"DB_PASS_2\"]", "import.meta.env.KEY"] {
            XCTAssertEqual(Redactor().redact("password = \(value)").text, "password = \(value)", value)
        }
    }

    // CHE-491 review: a call with a quoted argument reaches the validator cut at the quote
    // (`config.get(`), and a keyword argument or object literal brings its closer. Both are code.
    func testCodeReferenceCallsAndClosersAreKept() {
        for line in ["password = config.get(\"db_password\")", "token = self.get_secret(\"api\")",
                     "secret: this.getToken('x')", "api_key = settings.get(\"API_KEY\")",
                     "password = env.get(\"DB_PASS\")", "db.connect(user=self.user, password=self.password)",
                     "{token: this.token}"] {
            XCTAssertEqual(Redactor().redact(line).text, line, line)
        }
        // Control: a passphrase still redacts with a closer or an open paren after it.
        let value = "this.is.my.pass" + Self.m + "w0rd"
        XCTAssertEqual(Redactor().redact("f(password=\(Self.assemble(value)))").text, "f(password=[SECRET]")
        XCTAssertEqual(Redactor().redact("password = \(Self.assemble(value))(").text, "password = [SECRET]")
        // Neon review: the same object-literal shape with a passphrase in it is redacted, and so
        // is an array value. Pinned whole (Fable review), so a partial leak fails.
        XCTAssertEqual(Redactor().redact("{token: \(Self.assemble(value))}").text, "{token: [SECRET]")
        XCTAssertEqual(Redactor().redact("secrets: [\(Self.assemble(value))]").text, "secrets: [SECRET]")
        // `secrets: [this.items]` is redacted too, as on main: the value starts with `[`, so no
        // code root opens it. Over-redaction, so it stays fail closed; pinned so a change shows.
        XCTAssertEqual(Redactor().redact("secrets: [this.items]").text, "secrets: [SECRET]")
        // Fable review: the root first and a `]` closer after it, so the chain's closer class is
        // what keeps the code reference and redacts the passphrase.
        XCTAssertEqual(Redactor().redact("x[token=this.items]").text, "x[token=this.items]")
        XCTAssertEqual(Redactor().redact("x[token=\(Self.assemble(value))]").text, "x[token=[SECRET]")
    }

    // Bot review on #317: `?.` right after the root (`this?.Word`) was redacted on main, since the
    // old prefixes were `this.` and so on and the dotted code-path rule refuses `?`. The chain must
    // not keep it either: `?.` is allowed only after the first name (`this.config?.apiKey`).
    func testOptionalChainRightAfterTheRootIsRedacted() {
        for root in ["this", "self", "config", "env", "Settings"] {
            let value = Self.assemble(root + "?.Correct" + Self.m + "HorseBattery")
            XCTAssertEqual(Redactor().redact("password = \(value)").text, "password = [SECRET]", root)
        }
        XCTAssertEqual(Redactor().redact("password = this.config?.apiKey").text, "password = this.config?.apiKey")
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

    // Gap 3b, fixed for the safe subset (CHE-131): a value named in prose with no separator
    // after the keyword ("the token is abc...", no `=`, `:` or lone tab) is now redacted, with
    // or without the period. A SECRET rule takes `<key word> is|was <value>` when the value has
    // 8 or more characters with a letter and a digit. Letters-only, digits-only and shorter
    // values after `is` are still kept (a product call, CHE-131); GoldenTests case 70 pins the
    // prose that must stay.
    func testTokenNamedInProseWithoutSeparatorIsRedacted() {
        let value = Self.assemble("abc123" + Self.m + "xyz")
        // Control: the same value after a separator is caught, with and without the period.
        XCTAssertEqual(Redactor().redact("token: \(value).").text, "token: [SECRET]")
        XCTAssertEqual(Redactor().redact("token: \(value)").text, "token: [SECRET]")
        // The prose form redacts punctuation after the value with it, as the `token:` form does: a
        // final `.` or `!` can be the value's own last character (CHE-131 second review).
        XCTAssertEqual(Redactor().redact("the token is \(value).").text, "the token is [SECRET]")
        XCTAssertEqual(Redactor().redact("the token is \(value)").text, "the token is [SECRET]")
    }

    // CHE-131 Fable round 6: a quote inside an unquoted prose value no longer ends it, so a quote
    // in the first 8 characters no longer hides the whole value from the rule, and a late quote
    // no longer shows the tail. Only a value that opens with a quote stops at a quote, so a
    // quoted value keeps its closing quote and what follows it (known limit, pinned below).
    func testProseValueWithEmbeddedQuoteIsRedactedWhole() {
        let early = Self.assemble("Tr0\"ub" + Self.m + "4dor&3xyz")
        XCTAssertEqual(Redactor().redact("the password is \(early)").text, "the password is [SECRET]")
        let apostrophe = Self.assemble("P@ss'w0" + Self.m + "rd123")
        XCTAssertEqual(Redactor().redact("The password is \(apostrophe)").text, "The password is [SECRET]")
        let late = Self.assemble("Tr0ub4" + Self.m + "dor")
        XCTAssertEqual(Redactor().redact("the password is \(late)\"xyz").text, "the password is [SECRET]")
        let wrapped = Self.assemble("abc123" + Self.m + "xyz9")
        XCTAssertEqual(Redactor().redact("the token is (\"\(wrapped)\")").text, "the token is [SECRET]")
        // Quoted: the value stops at its own quote, and a short quoted word is still too short.
        XCTAssertEqual(Redactor().redact("the password is \"\(late)\"xyz").text, "the password is \"[SECRET]\"xyz")
        XCTAssertEqual(Redactor().redact("The password is \"hunter2\"").text, "The password is \"hunter2\"")
        XCTAssertEqual(Redactor().redact("the token is \"valid\".").text, "the token is \"valid\".")
    }

    // CHE-131 Fable round 6: a key with up to three `_`/`-` suffix parts, a lowercase grouped
    // recovery code with digits in one group, and prose with an algorithm, a number and a
    // participle or wrapper punctuation.
    func testProseRoundSixShapes() {
        let value = Self.assemble("abc123" + Self.m + "xyz9")
        XCTAssertEqual(Redactor().redact("API_KEY_PROD_2 is \(value)").text, "API_KEY_PROD_2 is [SECRET]")
        XCTAssertEqual(Redactor().redact("GITHUB_TOKEN_PROD_EU is \(value)").text, "GITHUB_TOKEN_PROD_EU is [SECRET]")
        let code = Self.assemble("ux6f-zs" + Self.m + "by-hwgk")
        XCTAssertEqual(Redactor().redact("The token is \(code)").text, "The token is [SECRET]")
        for prose in ["The password is SHA-256-hashed.", "The password is AES-256-encrypted.",
                      "The token is HMAC-SHA256-signed.", "The token is UTF-8-encoded.",
                      "The token is OAuth2.0-compliant.", "The private key is RSA-2048-bit.",
                      "The token is (base64url-encoded).", "The token is **base64url**."] {
            XCTAssertEqual(Redactor().redact(prose).text, prose)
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

    // Gap 6, fixed (CHE-557, review of #212, correctness risk 6): #212 decoded `&shy;` to nothing and
    // `&fjlig;` to `fj` in the decoded views of HTML, so a key with a letter after either
    // (`AKIA&#73;OSF...EXAMPLE&shy;X`) read as one word with it, and AWS_KEY's closing `\b`
    // found nothing. Each decoded view now has an unjoined twin, soft hyphens as spaces and
    // `&fjlig;` as written, whose masks are added to it. Gated on every platform by
    // MarkupDecodeTests.testSoftHyphenOrFjligAfterAKeyStillEndsIt and its two neighbours.
    func testKeyBeforeSoftHyphenOrFjligInHTMLIsRedacted() {
        let body = Self.assemble("OSFODNN" + Self.m + "7EXAMPLE")
        // Control: `&amp;` ended the key before and after #212.
        XCTAssertEqual(Redactor().redactMarkup("<p>AKIA&#73;\(body)&amp;X</p>", format: .markup).text, "<p>[AWS_KEY]&X</p>")
        XCTAssertEqual(Redactor().redactMarkup("<p>AKIA&#73;\(body)&shy;X</p>", format: .markup).text, "<p>[AWS_KEY]X</p>")
        XCTAssertEqual(Redactor().redactMarkup("<p>AKIA&#73;\(body)&fjlig;</p>", format: .markup).text, "<p>[AWS_KEY]fj</p>")
    }

    // Gap 7, open (CHE-498 known miss): a key split by formatting inside one of Word's variant
    // header, footer or separator groups (`\headerr` and the like) and glued to the body text
    // after it is masked only when the rest of the file masks nothing. Where the old reading
    // (those words as plain groups) masks anything else, its output stands as before CHE-498,
    // and that key shows whole. CHE-498 stays open for the redesign (old reading plus the new
    // reading's extra masks).
    func testRTFVariantGroupKeyInAFileWithAnotherMask() {
        let body = Self.assemble("IOSFODNN" + Self.m + "7EXAMPLE")
        let header = "{\\headerr AK{\\b IA}\(body)}x\\par"
        // Control: alone in the file, the key is masked.
        let alone = Redactor().redactMarkup("{\\rtf1 \(header)}", format: .rtf).text
        XCTAssertFalse(alone.contains(body), alone)
        // With a Cookie line the old reading masks, the key shows.
        let mixed = Redactor().redactMarkup("{\\rtf1 \(header) Cookie: a=b\\par}", format: .rtf).text
        XCTAssertTrue(mixed.contains("a=[SECRET]"), mixed)
        XCTExpectFailure("CHE-498 known miss: the old reading's output stands", strict: true) {
            XCTAssertFalse(mixed.contains(body), mixed)
        }
    }

    // Gap 8, open (CHE-838 follow-up, part of the CHE-498 redesign): a value after one of Word's
    // variant header or footer groups that holds text. The source pass always masks the group's
    // opener (`{\\footerr`) as the value, so the old reading always masks something, its
    // output stands (gap 7's rule), and the new reading that joins the value is never reached.
    // The bare `\\footer` and empty variant groups are masked (RTFSkippedGroupJoinTests).
    // The key here is `api_key`: after a password key the old reading's text (`page 1<value>`)
    // is a value with spaces, which SECRET now takes whole, so that key no longer shows the gap.
    func testRTFValueAfterAVariantGroupWithText() {
        let value = Self.assemble("hunt" + Self.m + "er22zq")
        // Control: the bare word with the same text is masked.
        let bare = Redactor().redactMarkup("{\\rtf1 api_key:{\\footer page 1}\(value)\\par}", format: .rtf).text
        XCTAssertFalse(bare.contains(value), bare)
        let variant = Redactor().redactMarkup("{\\rtf1 api_key:{\\footerr page 1}\(value)\\par}", format: .rtf).text
        XCTExpectFailure("CHE-838 gap: variant group with text, needs the CHE-498 redesign", strict: true) {
            XCTAssertFalse(variant.contains(value), variant)
        }
    }
}
#endif
