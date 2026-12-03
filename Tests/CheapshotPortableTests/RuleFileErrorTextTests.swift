import XCTest
@testable import CheapshotPortable

/// Pins the exact error text `RuleFile` produces today, as a user sees it through `"\(error)"`
/// (``RuleFile/LoadError`` prints its message). The other RuleFile tests only check substrings or
/// that a call throws; these fix the wording so a change to it has to be deliberate.
final class RuleFileErrorTextTests: XCTestCase {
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
        for json in bothForms(rules) {
            for strict in [true, false] {
                XCTAssertEqual(contentsError(json, strict: strict), want, json)
            }
        }
    }

    func testInvalidPatternTextInArray() {
        let json = #"[{"name":"x","pattern":"("}]"#
        XCTAssertEqual(parseError(json), "rule X: invalid pattern (")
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
    }

    func testObjectVersionTooNewText() {
        for strict in [true, false] {
            XCTAssertEqual(contentsError(#"{"version":3}"#, strict: strict),
                           "rules file version 3 is newer than this cheapshot understands (2); upgrade cheapshot")
        }
    }

    func testLoadMissingFileText() {
        XCTAssertThrowsError(try RuleFile.load(URL(fileURLWithPath: "/nonexistent/rules.json"))) { error in
            let text = "\(error)"
            let prefix = "cannot read rules file /nonexistent/rules.json: "
            XCTAssertTrue(text.hasPrefix(prefix), text)
            let reason = text.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
            XCTAssertFalse(reason.isEmpty, "the read error's reason follows the prefix: \(text)")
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
        }
    }
}
