import XCTest
@testable import CheapshotPortable

/// CHE-350: a rule's name is printed verbatim inside its `[NAME]` placeholder. `RuleFile` has
/// always refused a name that is not a plain token, but a library caller building `Rule(name:)`
/// or `Redactor(customRules:)` directly got no check, so a newline in the name split a redacted
/// line and, with `--json` lines, the line count and the text stopped matching.
final class RuleNameTests: XCTestCase {
    /// Every character outside ASCII letters, digits, `_` and `-` becomes `_`, one per Character.
    func testInitReplacesCharactersThatAreNotPlainToken() {
        let cases: [(String, String)] = [
            ("A\nB", "A_B"),
            ("A\rB", "A_B"),
            ("A\r\nB", "A_B"),          // one Character, one `_`
            ("A\u{2028}B", "A_B"),      // LINE SEPARATOR
            ("A\u{85}B", "A_B"),        // NEXT LINE
            ("A]B", "A_B"),             // would end the placeholder early
            ("my rule", "my_rule"),
            ("über", "_ber"),
            ("", "_"),                  // `[]` is not the already-redacted shape
        ]
        for (raw, want) in cases {
            XCTAssertEqual(Rule(name: raw, pattern: "x").name, want, "name \(raw.debugDescription)")
        }
    }

    /// A plain name is left exactly as given, case included, and so is every builtin's.
    func testInitKeepsPlainNames() {
        XCTAssertEqual(Rule(name: "my_Rule-2", pattern: "x").name, "my_Rule-2")
        for rule in Rule.builtin {
            XCTAssertTrue(Rule.isPlainName(rule.name), "builtin \(rule.name) is not a plain name")
        }
    }

    /// `isPlainName` refuses the empty name and anything outside ASCII letters, digits, `_`, `-`.
    func testIsPlainNameRejectsNonTokenNames() {
        for name in ["", "A]B", "A B", "A\nB", "e\u{0301}", "\u{0662}", "über", "ﬁ"] {
            XCTAssertFalse(Rule.isPlainName(name), "name \(name.debugDescription)")
        }
        XCTAssertTrue(Rule.isPlainName("a-Z_09"))
        XCTAssertThrowsError(try RuleFile.parse(Data(#"[{"name":"","pattern":"x"}]"#.utf8)))
    }

    /// The repro from the card: a newline in a custom rule's name no longer adds a line.
    func testNewlineInNameKeepsLineCount() {
        let rule = Rule(name: "A\nB", pattern: #"secret\d+"#)
        let input = "one secret123 two\nthree"
        let out = Redactor(customRules: [rule]).redact(input).text
        XCTAssertEqual(out, "one [A_B] two\nthree")
        XCTAssertEqual(out.split(separator: "\n", omittingEmptySubsequences: false).count,
                       input.split(separator: "\n", omittingEmptySubsequences: false).count)
        XCTAssertEqual(Redactor(customRules: [rule]).redact(input).report.counts, ["A_B": 1])
    }

    /// `RuleFile` still refuses such a name outright, with the message it always gave: the check
    /// is shared, but a file author is told, not silently renamed.
    func testRuleFileStillRejectsNewlineInName() {
        let json = #"[{"name":"A\nB","pattern":"x"}]"#
        XCTAssertThrowsError(try RuleFile.parse(Data(json.utf8))) { error in
            XCTAssertTrue("\(error)".contains("must be letters, digits, _ or - only"), "\(error)")
        }
    }
}
