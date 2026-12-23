import XCTest
@testable import CheapshotPortable

/// Pins the exact error text `RuleFile` produces today, as a user sees it through `"\(error)"`
/// (``RuleFile/LoadError`` prints its message). The other RuleFile tests only check substrings or
/// that a call throws; these fix the wording so a change to it has to be deliberate.
///
/// The first words are a security contract, not only wording. The CLI prints a load error as
/// `cheapshot: \(error)` on stderr (CheapshotCLI/Runner.swift), and the Read hook
/// (plugin/hooks/cheapshot-read.sh, `failed()`) denies the Read only when that stderr matches
///
///     ^cheapshot: (cannot read rules file|rules file|rule |duplicate rule|CHEAPSHOT_RULES)
///
/// Any other message makes the hook let the Read through with a hint, so the pixels skip the
/// rules. Every message pinned here is also checked against that pattern (``assertHookDenies``),
/// and ``testHookPatternIsTheReadHooks`` fails if the hook's copy changes.
final class RuleFileErrorTextTests: XCTestCase {
    /// The Read hook's broken-rules pattern, copied exactly from plugin/hooks/cheapshot-read.sh.
    /// It is a POSIX ERE for `grep -E`; it uses nothing ICU reads differently, so
    /// NSRegularExpression gives the same answer.
    static let hookPattern = "^cheapshot: (cannot read rules file|rules file|rule |duplicate rule|CHEAPSHOT_RULES)"

    /// Asserts the hook would deny on this message. The hook greps the stderr line the CLI writes,
    /// which is "cheapshot: " followed by the message, so the prefix is added here the same way
    /// before matching. `^` without line anchoring is the start of that first line.
    private func assertHookDenies(_ message: String?, file: StaticString = #filePath, line: UInt = #line) {
        guard let message = message else { return XCTFail("no message to check", file: file, line: line) }
        let stderrLine = "cheapshot: " + message
        let re = try! NSRegularExpression(pattern: Self.hookPattern)
        let hit = re.firstMatch(in: stderrLine, range: NSRange(stderrLine.startIndex..., in: stderrLine))
        XCTAssertNotNil(hit, "the Read hook would not deny on: \(stderrLine)", file: file, line: line)
    }

    func testHookPatternIsTheReadHooks() throws {
        // Tests/CheapshotPortableTests/<this file> -> the repo root.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let hook = try String(contentsOf: root.appendingPathComponent("plugin/hooks/cheapshot-read.sh"), encoding: .utf8)
        // Match only the live `if` line in failed(), not a copy left in a `#` comment: a substring
        // search over the whole file would still pass if the real grep were narrowed and the old
        // text kept as a "was:" note.
        let want = "if /usr/bin/grep -Eq '\(Self.hookPattern)'"
        let lines = hook.split(separator: "\n", omittingEmptySubsequences: false)
        let live = lines.filter { $0.drop(while: { $0 == " " || $0 == "\t" }).hasPrefix(want) }
        XCTAssertEqual(live.count, 1,
                       "the Read hook's broken-rules pattern changed; update hookPattern and the doc comment")
        // cs_read (a run with no temp file) and the quoted line use the same pattern as `rules_re`.
        XCTAssertTrue(lines.contains { $0 == "rules_re='\(Self.hookPattern)'" },
                      "the Read hook's rules_re must be the pattern of the `if` in failed()")
    }

    /// The text of a version 1 parse failure, or nil when it parses.
    private func parseError(_ json: String) -> String? {
        do {
            _ = try RuleFile.parse(Data(json.utf8))
            return nil
        } catch {
            return "\(error)"
        }
    }

    /// The text of a contents parse failure, or nil when it parses.
    private func contentsError(_ json: String, strict: Bool) -> String? {
        do {
            _ = try RuleFile.parseContents(Data(json.utf8), strict: strict) { _ in }
            return nil
        } catch {
            return "\(error)"
        }
    }

    /// The same rules as a plain array and inside a version 2 object.
    private func bothForms(_ rules: String) -> [String] {
        [rules, #"{"version":2,"rules":"# + rules + "}"]
    }

    func testDuplicateRuleNameText() {
        let rules = #"[{"name":"host","pattern":"a"},{"name":"HOST","pattern":"b"}]"#
        XCTAssertEqual(parseError(rules), "duplicate rule name HOST")
        assertHookDenies("duplicate rule name HOST")
        for json in bothForms(rules) {
            for strict in [true, false] {
                XCTAssertEqual(contentsError(json, strict: strict), "duplicate rule name HOST", json)
            }
        }
    }

    func testBadRuleNameText() {
        let rules = #"[{"name":"a b","pattern":"x"}]"#
        let want = #"rule name "a b" must be letters, digits, _ or - only"#
        XCTAssertEqual(parseError(rules), want)
        assertHookDenies(want)
        for json in bothForms(rules) {
            for strict in [true, false] {
                XCTAssertEqual(contentsError(json, strict: strict), want, json)
            }
        }
    }

    func testInvalidPatternTextInArray() {
        let json = #"[{"name":"x","pattern":"("}]"#
        XCTAssertEqual(parseError(json), "rule X: invalid pattern (")
        assertHookDenies("rule X: invalid pattern (")
        for strict in [true, false] {
            XCTAssertEqual(contentsError(json, strict: strict), "rule X: invalid pattern (")
        }
    }

    // A disabled rule is still validated, so the broken pattern is an error either way.
    func testInvalidPatternTextInObjectEvenWhenDisabled() {
        let json = #"{"version":2,"rules":[{"name":"x","pattern":"(","enabled":false}]}"#
        for strict in [true, false] {
            XCTAssertEqual(contentsError(json, strict: strict), "rule X: invalid pattern (")
        }
    }

    func testObjectVersionOneText() {
        for strict in [true, false] {
            XCTAssertEqual(contentsError(#"{"version":1}"#, strict: strict),
                           "rules file object version 1 is not valid; the object form is version 2 (version 1 is the plain array)")
        }
        assertHookDenies(contentsError(#"{"version":1}"#, strict: true))
    }

    func testObjectVersionTooNewText() {
        for strict in [true, false] {
            XCTAssertEqual(contentsError(#"{"version":3}"#, strict: strict),
                           "rules file version 3 is newer than this cheapshot understands (2); upgrade cheapshot")
        }
        assertHookDenies(contentsError(#"{"version":3}"#, strict: true))
    }

    func testLoadMissingFileText() {
        let url = URL(fileURLWithPath: "/nonexistent/rules.json")
        XCTAssertThrowsError(try RuleFile.load(url)) { error in
            let text = "\(error)"
            // The path comes from url.path, which Windows Foundation may print with a drive
            // letter, so build it the same way; the words around it are what the hook matches.
            let prefix = "cannot read rules file \(url.path): "
            XCTAssertTrue(text.hasPrefix(prefix), text)
            let reason = text.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
            XCTAssertFalse(reason.isEmpty, "the read error's reason follows the prefix: \(text)")
            assertHookDenies(text)
        }
    }

    func testMalformedObjectText() {
        for strict in [true, false] {
            let text = contentsError(#"{"rules": 5}"#, strict: strict)
            XCTAssertNotNil(text)
            // The coding path, then ": " and the decoder's reason. The reason's wording comes from
            // Foundation and may differ by platform, so only its presence is pinned.
            let prefix = "rules file object is malformed: rules: "
            XCTAssertTrue(text?.hasPrefix(prefix) == true, text ?? "nil")
            let reason = (text ?? "").dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
            XCTAssertFalse(reason.isEmpty, text ?? "nil")
            assertHookDenies(text)
        }
    }

    // The problems `soft()` reports (RuleFile.swift): a named file (strict) throws "rules file: "
    // plus the problem, the prefix the Read hook needs; the default file (not strict) only warns
    // and loads. Each case is a valid version 2 object with exactly one such problem.
    private let softCases: [(json: String, want: String)] = [
        (#"{"version":2,"Rules":[]}"#,
         #"rules file: unknown top-level key "Rules" (did you mean "rules"?) (known keys: version, preset, disabled, presets, rules)"#),
        (#"{"version":2,"bogus":1}"#,
         #"rules file: unknown top-level key "bogus" (known keys: version, preset, disabled, presets, rules)"#),
        (#"{"version":2,"presets":{"Everything":{}}}"#,
         #"rules file: preset "Everything" has the name of a built-in preset"#),
        (#"{"version":2,"presets":{"MINE":{},"mine":{}}}"#,
         #"rules file: preset "mine" is defined twice"#),
        (#"{"version":2,"presets":{"mine":{"disabled":["NOPE"]}}}"#,
         #"rules file: preset mine: "NOPE" is not a built-in rule name or group"#),
        (#"{"version":2,"preset":"bogus"}"#,
         #"rules file: unknown preset "bogus""#),
        (#"{"version":2,"disabled":["NOPE"]}"#,
         #"rules file: disabled: "NOPE" is not a built-in rule name or group"#),
    ]

    func testStrictOnlyProblemsTextWhenStrict() {
        for c in softCases {
            XCTAssertEqual(contentsError(c.json, strict: true), c.want, c.json)
            assertHookDenies(c.want)
        }
    }

    /// The default rules file's errors carry its path (``RuleFile/LoadError/naming(file:)``),
    /// because nobody typed that path. Each family of message keeps an opening the hook denies
    /// on, names the file once, and keeps its reason word for word.
    func testNamingTheFileKeepsTheHookOpeningAndTheReason() throws {
        let path = "/Users/me/.config/cheapshot/rules.json"
        let cases: [(json: String, want: String)] = [
            ("not json",
             "rules file \(path) must be a JSON array of rules or a version 2 object"),
            (#"{"version":3}"#,
             "rules file \(path) version 3 is newer than this cheapshot understands (2); upgrade cheapshot"),
            (#"{"version":1}"#,
             "rules file \(path) object version 1 is not valid; the object form is version 2 (version 1 is the plain array)"),
            (#"[{"name":"bad name","pattern":"x"}]"#,
             "rules file \(path): rule name \"bad name\" must be letters, digits, _ or - only"),
            (#"[{"name":"a","pattern":"x"},{"name":"A","pattern":"y"}]"#,
             "rules file \(path): duplicate rule name A"),
        ]
        for c in cases {
            let plain = try XCTUnwrap(contentsError(c.json, strict: false), c.json)
            let named = RuleFile.LoadError(message: plain).naming(file: path).message
            // "not json" goes through the version 1 parser first, whose reason ends in the
            // system's own JSON error text. Its opening is fixed, and the rest is the plain
            // message's, to the last character.
            if c.json == "not json" {
                let lead = "rules file "
                XCTAssertTrue(plain.hasPrefix(lead + "must be a JSON array of "), plain)
                XCTAssertEqual(named, "\(lead)\(path) \(plain.dropFirst(lead.count))", c.json)
            } else {
                XCTAssertEqual(named, c.want, c.json)
            }
            XCTAssertEqual(named.components(separatedBy: path).count, 2, "the path appears once: \(named)")
            assertHookDenies(named)
            // Naming the same file again changes nothing.
            let once = RuleFile.LoadError(message: plain).naming(file: path)
            XCTAssertEqual(once.naming(file: path), once, c.json)
        }
        // A malformed object and a bad pattern: the reason after the path is the plain message's.
        for json in [#"{"version":2,"disabled":"IPV4"}"#, #"[{"name":"open","pattern":"("}]"#] {
            let plain = try XCTUnwrap(contentsError(json, strict: false), json)
            let named = RuleFile.LoadError(message: plain).naming(file: path).message
            let lead = "rules file "
            let want = plain.hasPrefix(lead) ? "\(lead)\(path) \(plain.dropFirst(lead.count))" : "\(lead)\(path): \(plain)"
            XCTAssertEqual(named, want, json)
            assertHookDenies(named)
        }
        // A file that cannot be read names itself already, so nothing is added.
        let unread = RuleFile.LoadError(message: "cannot read rules file \(path): no such file")
        XCTAssertEqual(unread.naming(file: path), unread)
        assertHookDenies(unread.message)
        // The strict-only opening "rules file: " (never thrown for the default file) keeps one colon.
        XCTAssertEqual(RuleFile.LoadError(message: #"rules file: unknown preset "x""#).naming(file: path).message,
                       #"rules file \#(path): unknown preset "x""#)
    }

    func testStrictOnlyProblemsDoNotThrowWhenNotStrict() {
        for c in softCases {
            var warnings: [String] = []
            XCTAssertNoThrow(try RuleFile.parseContents(Data(c.json.utf8), strict: false) { warnings.append($0) }, c.json)
            XCTAssertEqual(warnings.count, 1, "\(c.json): \(warnings)")
        }
    }
}
