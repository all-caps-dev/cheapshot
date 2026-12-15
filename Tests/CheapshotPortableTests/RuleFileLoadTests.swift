import XCTest
@testable import CheapshotPortable

/// CHE-776: the file read path of ``RuleFile`` (``RuleFile/load(_:)`` and
/// ``RuleFile/loadContents(_:strict:warn:)``). RuleFileTests and RuleFileV2Tests only reach the
/// parsers through `Data` strings, so the `read(_:)` step (RuleFile.swift) never runs there.
/// Each test writes a fixture into a fresh temp folder made in setUp; tearDown removes it.
/// Fixtures are synthetic, like the `S` constants in the other redaction tests.
final class RuleFileLoadTests: XCTestCase {
    /// The temp folder for this test's fixtures, made in setUp, removed in tearDown.
    private var dir: URL!

    /// The v2 object, same shape as the strings RuleFileV2Tests' parse helper feeds
    /// `parseContents` (version, preset, disabled, presets, rules), held as one constant so the
    /// `load` rejection and the `loadContents` acceptance read the identical bytes.
    private let v2JSON = #"{"version": 2, "preset": "everything", "disabled": ["IPV4"], "presets": {"mine": {"disabled": ["EMAIL"]}}, "rules": [{"name": "ticket", "pattern": "\\bINT-\\d{6}\\b"}]}"#

    override func setUpWithError() throws {
        try super.setUpWithError()
        // A per-run folder so parallel test workers never share an index, removed in tearDown.
        dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("che776-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
        super.tearDown()
    }

    /// Writes one fixture and returns its URL.
    private func write(_ name: String, _ contents: String) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// `load` on a version 1 array file: one rule named TICKET, and it redacts the sample.
    func testLoadOnV1ArrayFile() throws {
        let json = #"[{"name":"ticket","pattern":"\\bINT-\\d{6}\\b"}]"#
        let rules = try RuleFile.load(write("v1.json", json))
        XCTAssertEqual(rules.map(\.name), ["TICKET"])
        XCTAssertEqual(rules.first?.pattern, #"\bINT-\d{6}\b"#)
        XCTAssertEqual(Redactor(customRules: rules).redact("INT-123456").text, "[TICKET]")
    }

    /// `load` keeps the version 1 contract on disk too: the v2 object throws, and the message is
    /// the array one ("rules file must be a JSON array of ...", RuleFile.swift).
    func testLoadRejectsV2ObjectFile() throws {
        let url = try write("v2.json", v2JSON)
        XCTAssertThrowsError(try RuleFile.load(url)) { error in
            XCTAssertTrue("\(error)".contains("must be a JSON array"), "error text: \(error)")
        }
    }

    /// `loadContents` reads that same file without throwing, at both strictness levels, with the
    /// values the string parser gives (the shape of RuleFileV2Tests.testFullObjectForm).
    func testLoadContentsReadsV2ObjectFile() throws {
        let url = try write("v2.json", v2JSON)
        for strict in [true, false] {
            var warnings: [String] = []
            let c = try RuleFile.loadContents(url, strict: strict) { warnings.append($0) }
            XCTAssertEqual(c.version, 2, "strict=\(strict)")
            XCTAssertEqual(c.preset, "everything", "strict=\(strict)")
            XCTAssertEqual(c.disabled, ["IPV4"], "strict=\(strict)")
            XCTAssertEqual(c.userPresets, ["mine": ["EMAIL"]], "strict=\(strict)")
            XCTAssertEqual(c.customRules.map(\.name), ["TICKET"], "strict=\(strict)")
            XCTAssertEqual(warnings, [], "strict=\(strict): a valid file is silent")
        }
    }

    // MARK: - CHE-486: an ignored top-level key is recorded, so the run can be marked

    /// The default file (not strict) records each unknown top-level key it ignored, sorted, so a
    /// misspelt `rules` ("Rules", "rule") is visible past the warning. The warning text is unchanged.
    func testLenientLoadRecordsIgnoredKeys() throws {
        let url = try write("typo.json", #"{"version": 2, "rule": [], "Rules": [{"name": "acme", "pattern": "acme-[0-9]{6}"}]}"#)
        var warnings: [String] = []
        let c = try RuleFile.loadContents(url, strict: false) { warnings.append($0) }
        XCTAssertEqual(c.ignoredKeys, ["Rules", "rule"])
        XCTAssertEqual(c.customRules.count, 0, "the custom rules under the misspelt key are not loaded")
        XCTAssertEqual(warnings.count, 2)
    }

    /// A key with a newline or U+2028 in it is escaped in the warning, so it cannot split stderr.
    func testIgnoredKeyWarningIsOneLine() throws {
        let url = try write("split.json", #"{"version": 2, "x\ncheapshot: rule y\u2028z": []}"#)
        var warnings: [String] = []
        let c = try RuleFile.loadContents(url, strict: false) { warnings.append($0) }
        XCTAssertEqual(c.ignoredKeys, ["x\ncheapshot: rule y\u{2028}z"])
        XCTAssertEqual(warnings.count, 1)
        XCTAssertFalse(warnings[0].contains("\n"), warnings[0])
        XCTAssertFalse(warnings[0].contains("\u{2028}"), warnings[0])
        XCTAssertTrue(warnings[0].contains(#"x\ncheapshot: rule y\u{2028}z"#), warnings[0])
    }

    // MARK: - CHE-840: a rule that requires a literal CR warns (LF normalisation)

    /// Writes a fixture from a JSON object or array, so escaping stays out of the test literals.
    private func json(_ value: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    /// CHE-840: a pattern that requires a literal CR (U+000D, `\r`, `\x0D`, `\u000D` or `\cM`)
    /// warns once, in both file forms and at both strictness levels, naming the rule, explaining
    /// that text and PDF text read with LF line ends, and suggesting `\n` or `\r?\n`. The pattern
    /// is not printed and is loaded unchanged.
    func testCRWarningForEachCRSpellingInV1AndV2() throws {
        let spellings: [(String, String)] = [
            ("literal CR", "creds\rBEGINPATTERN"),
            ("backslash r", #"creds\rBEGINPATTERN"#),
            ("hex escape", #"creds\x0DBEGINPATTERN"#),
            ("unicode escape", #"creds\u000DBEGINPATTERN"#),
            ("control escape", #"creds\cMBEGINPATTERN"#),
            ("escaping backslash then backslash r", #"creds\\\rBEGINPATTERN"#),
        ]
        for (label, pattern) in spellings {
            let v1 = try json([["name": "creds", "pattern": pattern]])
            let v2 = try json(["version": 2, "rules": [["name": "creds", "pattern": pattern]]])
            for (form, body) in [("v1", v1), ("v2", v2)] {
                let url = try write("cr-\(form).json", body)
                for strict in [true, false] {
                    var warnings: [String] = []
                    let c = try RuleFile.loadContents(url, strict: strict) { warnings.append($0) }
                    XCTAssertEqual(warnings.count, 1, "\(label) \(form) strict=\(strict): \(warnings)")
                    guard let w = warnings.first else { continue }
                    XCTAssertFalse(w.contains("\n") || w.contains("\r") || w.contains("\u{2028}") || w.contains("\u{85}"),
                                   "\(label) \(form) strict=\(strict): \(w)")
                    XCTAssertTrue(w.contains("creds") && w.contains("[CREDS]"), "\(label): \(w)")
                    XCTAssertTrue(w.contains("LF"), "\(label): \(w)")
                    XCTAssertTrue(w.contains(#"\n"#), "\(label): \(w)")
                    XCTAssertTrue(w.contains(#"\r?\n"#), "\(label): \(w)")
                    XCTAssertFalse(w.contains("BEGINPATTERN"), "\(label) printed the pattern: \(w)")
                    XCTAssertEqual(c.customRules.map(\.pattern), [pattern], "\(label) \(form) strict=\(strict)")
                }
            }
        }
    }

    /// CHE-840: one warning per affected rule, however many CRs the pattern asks for, and each
    /// affected rule gets its own.
    func testCRWarningIsOncePerRuleEvenWithMultipleCRs() throws {
        let multi = #"a\rb\rc\x0Dd\u000De\cMf"#
        let v1 = try json([["name": "one", "pattern": multi], ["name": "two", "pattern": #"x\ry"#]])
        let v2 = try json(["version": 2, "rules": [["name": "one", "pattern": multi], ["name": "two", "pattern": #"x\ry"#]]])
        for (form, body) in [("v1", v1), ("v2", v2)] {
            let url = try write("multi-\(form).json", body)
            for strict in [true, false] {
                var warnings: [String] = []
                _ = try RuleFile.loadContents(url, strict: strict) { warnings.append($0) }
                XCTAssertEqual(warnings.count, 2, "\(form) strict=\(strict): \(warnings)")
                XCTAssertTrue(warnings.contains { $0.contains("[ONE]") }, "\(form): \(warnings)")
                XCTAssertTrue(warnings.contains { $0.contains("[TWO]") }, "\(form): \(warnings)")
            }
        }
    }

    /// CHE-840: patterns that do not require a CR stay silent: LF alone, optional CR (`\r?\n`,
    /// `\r*`, `\x0D?`), a doubled backslash followed by `r`, and disabled version 2 entries.
    func testNoCRWarningForLFOptionalCRQuotedBackslashAndDisabled() throws {
        let safe: [(String, String)] = [
            ("lf escape", #"creds\nBEGIN"#),
            ("lf literal", "creds\nBEGIN"),
            ("optional CR then LF", #"creds\r?\nBEGIN"#),
            ("optional hex CR then LF", #"creds\x0D?\nBEGIN"#),
            ("star CR then LF", #"creds\r*\nBEGIN"#),
            ("doubled backslash then r", #"creds\\rBEGIN"#),
            ("LF escapes", #"creds\x0A\u000A\cJBEGIN"#),
        ]
        for (label, pattern) in safe {
            let v1 = try json([["name": "creds", "pattern": pattern]])
            let v2 = try json(["version": 2, "rules": [["name": "creds", "pattern": pattern]]])
            for (form, body) in [("v1", v1), ("v2", v2)] {
                let url = try write("safe-\(form).json", body)
                for strict in [true, false] {
                    let c = try RuleFile.loadContents(url, strict: strict) {
                        XCTFail("\(label) \(form) strict=\(strict) warned: \($0)")
                    }
                    XCTAssertEqual(c.customRules.map(\.pattern), [pattern], "\(label) \(form) strict=\(strict)")
                }
            }
        }
        let disabled = try json(["version": 2, "rules": [
            ["name": "on", "pattern": #"ok\d+"#],
            ["name": "off", "pattern": #"creds\rBEGIN"#, "enabled": false],
        ]])
        let url = try write("disabled.json", disabled)
        for strict in [true, false] {
            var warnings: [String] = []
            let c = try RuleFile.loadContents(url, strict: strict) { warnings.append($0) }
            XCTAssertEqual(warnings, [], "strict=\(strict)")
            XCTAssertEqual(c.customRules.map(\.name), ["ON"], "strict=\(strict)")
        }
    }

    /// CHE-840: the legacy `parse` and `load` (version 1 only, no warn hook) stay silent and keep
    /// the pattern, and a bad pattern still throws the same error text.
    func testLegacyParseStaysSilentAndErrorsAreUnchanged() throws {
        for pattern in [#"creds\rBEGIN"#, "creds\rBEGIN", #"creds\x0DBEGIN"#] {
            let body = try json([["name": "creds", "pattern": pattern]])
            XCTAssertEqual(try RuleFile.parse(Data(body.utf8)).map(\.pattern), [pattern])
            XCTAssertEqual(try RuleFile.load(write("legacy.json", body)).map(\.pattern), [pattern])
        }
        let bad = try json([["name": "creds", "pattern": #"creds\rBEGIN["#]])
        let url = try write("bad.json", bad)
        for strict in [true, false] {
            var warnings: [String] = []
            XCTAssertThrowsError(try RuleFile.loadContents(url, strict: strict) { warnings.append($0) }) { error in
                XCTAssertTrue("\(error)".contains(#"rule CREDS: invalid pattern creds\rBEGIN["#), "\(error)")
            }
            XCTAssertEqual(warnings, [], "the invalid rule throws before any warning (strict=\(strict))")
        }
    }

    /// CHE-840: patterns that can match LF-only text (negated or multi-character classes,
    /// optional groups, alternations with a CR-free branch, negative lookarounds, comments,
    /// free-spacing whitespace/comments, and `\R`) must stay silent.
    func testNoCRWarningForClassesOptionalGroupsAlternationAndComments() throws {
        let safe: [(String, String, String?)] = [
            ("negated class", #"[^\r\n]+"#, "alpha\nbeta"),
            ("multi-char class", #"[\r\n]"#, "alpha\nbeta"),
            ("optional non-capturing group", #"alpha(?:\r)?\nbeta"#, "alpha\nbeta"),
            ("optional capturing group", #"alpha(\r)?\nbeta"#, "alpha\nbeta"),
            ("optional CRLF group", #"alpha(?:\r\n)?beta"#, "alphabeta"),
            ("alternation with LF branch", #"alpha(?:\r\n|\n)beta"#, "alpha\nbeta"),
            ("top-level alternation", #"alpha\r|beta\n"#, "beta\n"),
            ("optional CR-only class", #"alpha[\r]?\nbeta"#, "alpha\nbeta"),
            ("brace quantifier 0..1", #"alpha\r{0,1}\nbeta"#, "alpha\nbeta"),
            ("brace quantifier 00..2", #"alpha\r{00,2}\nbeta"#, "alpha\nbeta"),
            ("brace quantifier exact 0", #"alpha\r{0}\nbeta"#, "alpha\nbeta"),
            ("negative lookahead", #"alpha(?!\r)\nbeta"#, "alpha\nbeta"),
            ("negative lookbehind", #"alpha\n(?<!\r)beta"#, "alpha\nbeta"),
            ("inline comment", #"alpha(?#\r)\nbeta"#, "alpha\nbeta"),
            ("free-spacing comment", "(?x)alpha # \\r comment\n\\nbeta", "alpha\nbeta"),
            ("free-spacing literal CR", "(?x)alpha\r\\nbeta", "alpha\nbeta"),
            ("free-spacing comment runs past U+2029", "(?x)alpha # note\u{2029}\\r", "alpha"),
            ("unicode line break", #"alpha\Rbeta"#, "alpha\nbeta"),
        ]
        for (label, pattern, lfSample) in safe {
            let v1 = try json([["name": "sample", "pattern": pattern]])
            let v2 = try json(["version": 2, "rules": [["name": "sample", "pattern": pattern]]])
            for (form, body) in [("v1", v1), ("v2", v2)] {
                let url = try write("cr-safe-\(form).json", body)
                for strict in [true, false] {
                    let c = try RuleFile.loadContents(url, strict: strict) {
                        XCTFail("\(label) \(form) strict=\(strict) warned: \($0)")
                    }
                    XCTAssertEqual(c.customRules.map(\.pattern), [pattern], "\(label) \(form) strict=\(strict)")
                }
            }
            if let lfSample {
                let regex = try NSRegularExpression(pattern: pattern)
                let range = NSRange(lfSample.startIndex..<lfSample.endIndex, in: lfSample)
                XCTAssertNotNil(regex.firstMatch(in: lfSample, range: range), "\(label) should match LF-only text")
            }
        }
    }

    /// CHE-840: quoted literals (`\Q...\E`) are plain text rather than escapes, including long
    /// braced hex sequences whose numeric value exceeds `UInt32.max`. Numeric conversion fails
    /// gracefully on out-of-range text instead of trapping.
    func testNoCRWarningForQuotedLiteralsAndLongBracedHex() throws {
        let quoted: [(String, String)] = [
            ("quoted backslash r", #"alpha\Q\r\Ebeta"#),
            ("quoted hex escape", #"alpha\Q\x0D\Ebeta"#),
            ("quoted unicode escape", #"alpha\Q\u000D\Ebeta"#),
            ("quoted control escape", #"alpha\Q\cM\Ebeta"#),
            ("long quoted braced hex", #"alpha\Q\x{1234567890ABCDEF1234567890}\Ebeta"#),
            ("long quoted braced unicode", #"alpha\Q\u{FFFFFFFFFFFFFFFFFFFF}\Ebeta"#),
            ("quoted CR made optional", "alpha\\Q\r\\E?beta"),
            ("quoted escape inside class", #"[\Q\r\E]"#),
        ]
        for (label, pattern) in quoted {
            let v1 = try json([["name": "quoted", "pattern": pattern]])
            let v2 = try json(["version": 2, "rules": [["name": "quoted", "pattern": pattern]]])
            for (form, body) in [("v1", v1), ("v2", v2)] {
                let url = try write("quoted-\(form).json", body)
                for strict in [true, false] {
                    let c = try RuleFile.loadContents(url, strict: strict) {
                        XCTFail("\(label) \(form) strict=\(strict) warned: \($0)")
                    }
                    XCTAssertEqual(c.customRules.map(\.pattern), [pattern], "\(label) \(form) strict=\(strict)")
                }
            }
        }
        // Direct overflow / out-of-range checks on the scanner helpers.
        XCTAssertNil(RuleFile.hexValue(Array("100000000".unicodeScalars)[...]))
        XCTAssertNil(RuleFile.hexValue(Array("FFFFFFFFFFFFFFFFFFFFFFFF".unicodeScalars)[...]))
        XCTAssertNil(RuleFile.hexValue(Array("0G".unicodeScalars)[...]))
        XCTAssertEqual(RuleFile.hexValue(Array("00000000000000000D".unicodeScalars)[...]), 0x0D)
        XCTAssertNil(RuleFile.decimalValue(Array("99999999999999999999999999".unicodeScalars)[...]))
        XCTAssertEqual(RuleFile.decimalValue(Array("000".unicodeScalars)[...]), 0)
        XCTAssertFalse(RuleFile.requiresCR(#"\x{1234567890ABCDEF1234567890}"#))
        XCTAssertFalse(RuleFile.requiresCR(#"\r{99999999999999999999999999}"#))
    }

    /// CHE-840: positive CR-only classes, alternations where every branch requires CR, required
    /// quantified groups, braced/8-digit hex CR escapes, and a required literal CR inside `\Q...\E`
    /// still emit the single-line warning.
    func testCRWarningStillFiresForRequiredGroupsClassesAndQuotedLiteralCR() throws {
        let required: [(String, String)] = [
            ("CR-only class", #"alpha[\r]beta"#),
            ("all-CR alternation", #"alpha(?:\r\n|\r)beta"#),
            ("required quantified group", #"alpha(?:\r)+beta"#),
            ("required braced group", #"alpha(?:\r){1,2}beta"#),
            ("braced hex CR", #"alpha\x{0D}beta"#),
            ("8-digit unicode CR", #"alpha\U0000000Dbeta"#),
            ("required literal CR in quote", "alpha\\Q\rbeta\\E?"),
        ]
        for (label, pattern) in required {
            let body = try json(["version": 2, "rules": [["name": "req", "pattern": pattern]]])
            let url = try write("req.json", body)
            for strict in [true, false] {
                var warnings: [String] = []
                let c = try RuleFile.loadContents(url, strict: strict) { warnings.append($0) }
                XCTAssertEqual(warnings.count, 1, "\(label) strict=\(strict): \(warnings)")
                XCTAssertEqual(c.customRules.map(\.pattern), [pattern], "\(label) strict=\(strict)")
            }
        }
    }

    /// CHE-840: zero-width trivia separating an atom from an optional quantifier, free-spacing
    /// quantifier syntax, depth-limited nesting, and ambiguous character-class delimiters must
    /// fall back conservatively without false warnings, while positive controls still warn.
    func testConservativeFallbackForTriviaFreeSpacingDepthAndAmbiguousClasses() throws {
        let silentViaLoader: [(String, String, String?)] = [
            ("comment before ?", #"alpha\r(?#note)?\nbeta"#, "alpha\nbeta"),
            ("empty quote before ?", #"alpha\r\Q\E?\nbeta"#, "alpha\nbeta"),
            ("group then comment then ?", #"alpha(?:\r)(?#note)?\nbeta"#, "alpha\nbeta"),
            ("free-spacing spaced ?", #"(?x)alpha \r ? \nbeta"#, "alpha\nbeta"),
            ("free-spacing lazy ?", #"(?x)alpha \r ? ? \nbeta"#, "alpha\nbeta"),
            ("free-spacing space between quantifier digits", #"(?x)alpha\r{0 0,1}\nbeta"#, "alpha\nbeta"),
            ("free-spacing spaced brace quantifier", #"(?x)alpha\r{ 0 , 1 }\nbeta"#, "alpha\nbeta"),
            ("free-spacing class comment hiding ]", "(?x)[a # ]\\r\n]", "a"),
            ("free-spacing class comment before alternation", "(?x)[a # ]\n]\\r|beta", "beta"),
            ("free-spacing space before ^ in class", #"(?x)[ ^\r\n]+"#, "alpha"),
            ("empty quote before ] in free-spacing class", #"(?x)[\Q\E]\r]"#, "]"),
            ("empty quote before ] in class", #"[\Q\E]\r]"#, "]"),
            ("empty quote before ^ in class", #"[\Q\E^\r]"#, "a"),
            ("one-digit hex escape before alternation", #"\r\x1|beta"#, "beta"),
            ("nested class before alternation", #"[[a]]\r|beta"#, "beta"),
            ("POSIX class with CR", #"[\r[:space:]]"#, "alpha\nbeta"),
        ]
        for (label, pattern, lfSample) in silentViaLoader {
            let body = try json(["version": 2, "rules": [["name": "boundary", "pattern": pattern]]])
            let url = try write("boundary.json", body)
            for strict in [true, false] {
                let c = try RuleFile.loadContents(url, strict: strict) {
                    XCTFail("\(label) strict=\(strict) warned: \($0)")
                }
                XCTAssertEqual(c.customRules.map(\.pattern), [pattern], "\(label) strict=\(strict)")
            }
            if let lfSample {
                let regex = try NSRegularExpression(pattern: pattern)
                let range = NSRange(lfSample.startIndex..<lfSample.endIndex, in: lfSample)
                XCTAssertNotNil(regex.firstMatch(in: lfSample, range: range), "\(label) should match LF-only text")
            }
        }

        // Direct scanner checks for boundary/depth-limit fallbacks (including syntax Foundation
        // may reject or handle differently across ICU versions).
        XCTAssertFalse(RuleFile.requiresCR(#"alpha\r(?i)?\nbeta"#))
        XCTAssertFalse(RuleFile.requiresCR(#"alpha\r(?x) ?\nbeta"#))
        XCTAssertFalse(RuleFile.requiresCR(#"(?x)alpha \r { 0 , 1 } \nbeta"#))
        XCTAssertFalse(RuleFile.requiresCR(#"[[:]\r|b:]"#))
        XCTAssertFalse(RuleFile.requiresCR(#"[a[.]]\r|b.]"#))
        let deepGroups = String(repeating: "(?:", count: 260) + "a" + String(repeating: ")", count: 260)
        XCTAssertFalse(RuleFile.requiresCR(deepGroups + #"\r"#))
        XCTAssertFalse(RuleFile.requiresCR(#"\r"# + deepGroups + "|fallback"))
        let deepClass = String(repeating: "[", count: 260) + "a" + String(repeating: "]", count: 260)
        XCTAssertFalse(RuleFile.requiresCR(deepClass + #"\r"#))

        // Positive controls: unambiguous POSIX class, free-spacing required brace quantifier,
        // and moderate nesting still warn.
        let moderateGroups = String(repeating: "(?:", count: 10) + #"\r"# + String(repeating: ")", count: 10)
        let positiveControls: [(String, String)] = [
            ("unambiguous POSIX class then CR", #"[[:digit:]]\r"#),
            ("free-spacing unambiguous class then CR", #"(?x)[a-z]\r"#),
            ("valid two-digit hex escape then CR", #"alpha\x0A\rbeta"#),
            ("free-spacing required quantifier", #"(?x)alpha \r {1,2} \nbeta"#),
            ("moderate group nesting with CR", "alpha" + moderateGroups + "beta"),
        ]
        for (label, pattern) in positiveControls {
            let body = try json(["version": 2, "rules": [["name": "ctrl", "pattern": pattern]]])
            let url = try write("ctrl.json", body)
            for strict in [true, false] {
                var warnings: [String] = []
                let c = try RuleFile.loadContents(url, strict: strict) { warnings.append($0) }
                XCTAssertEqual(warnings.count, 1, "\(label) strict=\(strict): \(warnings)")
                XCTAssertEqual(c.customRules.map(\.pattern), [pattern], "\(label) strict=\(strict)")
            }
        }
    }

    /// CHE-834: the hard errors that throw quote file text too (a custom rule's name, its pattern,
    /// and the key path of a decode error, which can hold a user preset's name). Each comes out
    /// escaped to ASCII on one line, so a newline, U+2028 or U+0085 in the file cannot add a
    /// forged `cheapshot: ` line to stderr. Both strictness levels throw these.
    func testEveryHardErrorIsOneLine() throws {
        let files: [(String, String, String)] = [
            ("name.json", #"{"version": 2, "rules": [{"name": "a\ncheapshot: x", "pattern": "a"}]}"#,
             #"rule name "a\ncheapshot: x""#),
            ("name2028.json", #"{"version": 2, "rules": [{"name": "a\u2028b\u0085c", "pattern": "a"}]}"#,
             #"rule name "a\u{2028}b\u{0085}c""#),
            ("pattern.json", #"{"version": 2, "rules": [{"name": "ok", "pattern": "(\ncheapshot: y\u2028\u0085"}]}"#,
             #"rule OK: invalid pattern (\ncheapshot: y\u{2028}\u{0085}"#),
            // Printable ASCII in a pattern, backslashes and quotes included, is shown as written.
            ("ascii.json", #"{"version": 2, "rules": [{"name": "ok", "pattern": "\\d{3\"'("}]}"#,
             #"rule OK: invalid pattern \d{3"'("#),
            ("path.json", #"{"version": 2, "presets": {"p\ncheapshot: z\u2028\u0085": {"disabled": 3}}}"#,
             #"presets.p\ncheapshot: z\u{2028}\u{0085}.disabled"#),
        ]
        for (name, body, expected) in files {
            let url = try write(name, body)
            for strict in [true, false] {
                XCTAssertThrowsError(try RuleFile.loadContents(url, strict: strict) { _ in }) { error in
                    let text = "\(error)"
                    XCTAssertFalse(text.contains("\n") || text.contains("\u{2028}") || text.contains("\u{85}"),
                                   "\(name) strict=\(strict): \(text)")
                    XCTAssertTrue(text.contains(expected), "\(name) strict=\(strict): \(text)")
                }
            }
        }
    }

    /// CHE-834: the soft problems quote file text too (the `preset` value, a `disabled` item, a user
    /// preset's name). A named file throws them and the default file warns them; both come out on
    /// one ASCII line, so a newline, U+2028 or U+0085 cannot forge a `cheapshot: ` line.
    func testEverySoftProblemIsOneLine() throws {
        let files: [(String, String, String)] = [
            ("preset.json", #"{"version": 2, "preset": "x\ncheapshot: forged\u2028\u0085"}"#,
             #"unknown preset "x\ncheapshot: forged\u{2028}\u{0085}""#),
            ("disabled.json", #"{"version": 2, "disabled": ["a\ncheapshot: x\u2028"]}"#,
             #"disabled: "a\ncheapshot: x\u{2028}""#),
            ("twice.json", #"{"version": 2, "presets": {"A\ncheapshot: x": {}, "a\ncheapshot: x": {}}}"#,
             #"is defined twice"#),
            ("context.json", #"{"version": 2, "presets": {"p\ncheapshot: x\u0085": {"disabled": ["NOPE"]}}}"#,
             #"preset p\ncheapshot: x\u{0085}: "NOPE""#),
        ]
        for (name, body, expected) in files {
            let url = try write(name, body)
            var warnings: [String] = []
            _ = try RuleFile.loadContents(url, strict: false) { warnings.append($0) }
            var texts = warnings
            XCTAssertThrowsError(try RuleFile.loadContents(url, strict: true) { _ in }) { texts.append("\($0)") }
            for text in texts {
                XCTAssertFalse(text.contains("\n") || text.contains("\u{2028}") || text.contains("\u{85}"), "\(name): \(text)")
            }
            XCTAssertTrue(texts.count == 2 && texts.allSatisfy { $0.contains(expected) }, "\(name): \(texts)")
        }
    }

    /// CHE-821: every other soft warning that quotes file text (a `disabled` item, a user preset's
    /// name and items, the `preset` value) escapes it to ASCII as the key warning does, so a line
    /// break, U+2028 or a C1 control in the file cannot split stderr.
    func testEverySoftWarningIsOneLine() throws {
        let url = try write("split.json", #"{"version": 2, "presets": {"M\u2028X": {"disabled": ["n\u2028o"]}, "m\u2028x": {}}, "preset": "u\nv", "disabled": ["d\u0085e"]}"#)
        var warnings: [String] = []
        _ = try RuleFile.loadContents(url, strict: false) { warnings.append($0) }
        XCTAssertEqual(warnings.count, 4, "\(warnings)")
        for w in warnings {
            XCTAssertFalse(w.contains("\n") || w.contains("\u{2028}") || w.contains("\u{85}"), w)
        }
        for shown in [#"preset M\u{2028}X: "n\u{2028}o""#, #"preset "m\u{2028}x" is defined twice"#,
                      #"unknown preset "u\nv""#, #"disabled: "d\u{0085}e""#] {
            XCTAssertTrue(warnings.contains { $0.contains(shown) }, "\(shown) in \(warnings)")
        }
    }

    /// A named file (strict) still throws on the same file, so it never gets as far as recording.
    func testStrictLoadStillThrowsOnUnknownKey() throws {
        let url = try write("typo.json", #"{"version": 2, "Rules": []}"#)
        XCTAssertThrowsError(try RuleFile.loadContents(url, strict: true) { _ in }) { error in
            XCTAssertTrue("\(error)".hasPrefix("rules file: unknown top-level key \"Rules\""), "\(error)")
        }
    }

    /// A version 1 array and a clean version 2 object record no ignored key.
    func testCleanFilesRecordNoIgnoredKeys() throws {
        for (name, body) in [("v1.json", #"[{"name":"ticket","pattern":"\\bINT-\\d{6}\\b"}]"#), ("v2.json", v2JSON)] {
            let c = try RuleFile.loadContents(write(name, body), strict: false) { XCTFail("\(name) warned: \($0)") }
            XCTAssertEqual(c.ignoredKeys, [], name)
        }
    }

    /// The ignored keys reach the selection under every policy: an --all-rules or `mask` run loses
    /// the custom rules under a misspelt key just as an honouring run does. `isWeakened` keeps its
    /// meaning (a built-in rule is off); `needsMark` is the either-or the CLI marks on.
    func testIgnoredKeysSurviveEveryPolicy() throws {
        let url = try write("typo.json", #"{"version": 2, "Rules": [], "preset": "secrets-only"}"#)
        let c = try RuleFile.loadContents(url, strict: false) { _ in }
        for policy: RuleTogglePolicy in [.honour, .allRules, .locked([.credentials])] {
            let s = try RuleSelection.resolve(c, policy: policy)
            XCTAssertEqual(s.ignoredKeys, ["Rules"], "\(policy)")
            XCTAssertTrue(s.needsMark, "\(policy)")
        }
        let all = try RuleSelection.resolve(c, policy: .allRules)
        XCTAssertFalse(all.isWeakened, "--all-rules still turns every built-in on")

        let clean = try RuleSelection.resolve(RuleFileContents(version: 2, customRules: []))
        XCTAssertEqual(clean.ignoredKeys, [])
        XCTAssertFalse(clean.needsMark)
        XCTAssertFalse(RuleSelection.everything.needsMark)
    }
}
