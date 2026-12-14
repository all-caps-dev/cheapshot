import XCTest
@testable import CheapshotPortable

/// CHE-350: a rule's name is printed verbatim inside its `[NAME]` placeholder. `RuleFile` has
/// always refused a name that is not a plain token, but a library caller building `Rule(name:)`
/// or `Redactor(customRules:)` directly got no check, so a newline in the name split a redacted
/// line and, with `--json` lines, the line count and the text stopped matching.
final class RuleNameTests: XCTestCase {
    /// Every character outside ASCII letters, digits, `_` and `-` becomes `_`, one per Character,
    /// and the result is then put in the already-redacted shape: upper case, `-` as `_` (CHE-483).
    func testInitReplacesCharactersThatAreNotPlainToken() {
        let cases: [(String, String)] = [
            ("A\nB", "A_B"),
            ("A\rB", "A_B"),
            ("A\r\nB", "A_B"),          // one Character, one `_`
            ("A\u{2028}B", "A_B"),      // LINE SEPARATOR
            ("A\u{85}B", "A_B"),        // NEXT LINE
            ("A]B", "A_B"),             // would end the placeholder early
            ("my rule", "MY_RULE"),
            ("über", "_BER"),
            ("", "_"),                  // `[]` is not the already-redacted shape
        ]
        for (raw, want) in cases {
            XCTAssertEqual(Rule(name: raw, pattern: "x").name, want, "name \(raw.debugDescription)")
        }
    }

    /// A plain name is kept, then put in the shape every placeholder must have: `[A-Z0-9_]`, so
    /// a later SECRET hit reads the placeholder as already redacted (CHE-483). Every builtin's
    /// name is already in the shape, so no builtin placeholder changes.
    func testInitNormalisesPlainNamesToThePlaceholderShape() {
        XCTAssertEqual(Rule(name: "my_Rule-2", pattern: "x").name, "MY_RULE_2")
        XCTAssertEqual(Rule(name: "my_rule", pattern: "x").name, "MY_RULE")
        XCTAssertEqual(Rule(name: "MY-RULE", pattern: "x").name, "MY_RULE")
        XCTAssertEqual(Rule(name: "AWS_KEY", pattern: "x").name, "AWS_KEY")
        for rule in Rule.builtin {
            XCTAssertTrue(Rule.isPlainName(rule.name), "builtin \(rule.name) is not a plain name")
            XCTAssertEqual(rule.name, Rule(name: rule.name, pattern: "x").name,
                           "builtin \(rule.name) would be renamed")
            XCTAssertTrue(Validators.referenceShapes.contains { Validators.fullMatch($0, "[\(rule.name)]") },
                          "builtin \(rule.name) placeholder is not the already-redacted shape")
        }
    }

    /// CHE-483 (a): a rule built in code with a lower-case name prints a placeholder that a later
    /// SECRET hit leaves alone. Before, `[my_rule]` was outside the already-redacted shape, so
    /// `token: [my_rule]` became `token: [SECRET]` and the placeholder stopped naming the rule.
    func testLowercaseRuleNamePlaceholderIsNotRedactedAgain() {
        let rule = Rule(name: "my_rule", pattern: #"secret\d+"#)
        let r = Redactor(customRules: [rule])
        XCTAssertEqual(r.redact("token: secret123").text, "token: [MY_RULE]")
        XCTAssertEqual(r.redact("token: secret123").report.counts, ["MY_RULE": 1])
    }

    /// CHE-483 (b): the same for a `--rules` file name with a `-`, which `RuleFile` upper-cased
    /// but left as a `-` (outside `[A-Z0-9_]`).
    func testHyphenRuleFileNamePlaceholderIsNotRedactedAgain() throws {
        let json = #"[{"name":"MY-RULE","pattern":"secret\\d+"}]"#
        let contents = try RuleFile.parseContents(Data(json.utf8), strict: true, warn: { _ in })
        XCTAssertEqual(contents.customRules.map(\.name), ["MY_RULE"])
        let r = Redactor(selection: try RuleSelection.resolve(contents))
        XCTAssertEqual(r.redact("token: secret123").text, "token: [MY_RULE]")
        XCTAssertEqual(r.redact("token: secret123").report.counts, ["MY_RULE": 1])
    }

    /// CHE-483 (c): a placeholder that was already in the shape behaves as it always has.
    func testExistingPlaceholderShapeIsUnchanged() {
        XCTAssertFalse(Validators.secretValue("[AWS_KEY]"))
        XCTAssertEqual(Redactor().redact("token: [AWS_KEY]").text, "token: [AWS_KEY]")
    }

    /// CHE-483: the fix normalises names rather than widening the shape, so a real secret in
    /// brackets is still redacted. This test fails if the shape is ever widened to lower case.
    func testBracketedSecretIsStillRedacted() {
        XCTAssertTrue(Validators.secretValue("[hunter2]"))
        XCTAssertEqual(Redactor().redact("token: [hunter2]").text, "token: [SECRET]")
    }

    /// Astra review of CHE-483: `my-rule` and `MY_RULE` loaded before CHE-483 (`MY-RULE` and
    /// `MY_RULE`), so refusing them now would drop every custom rule from the default file, which
    /// only warns. Both still load and redact, each under its own name: the one already in the
    /// shape keeps it, the other gets the first free `_2`, `_3`, and a warning says so.
    func testRuleFileKeepsNamesThatNormaliseTogether() throws {
        let json = #"[{"name":"my-rule","pattern":"alpha\\d+"},{"name":"MY_RULE","pattern":"beta\\d+"}]"#
        var warnings: [String] = []
        let contents = try RuleFile.parseContents(Data(json.utf8), strict: true) { warnings.append($0) }
        XCTAssertEqual(contents.customRules.map(\.name), ["MY_RULE_2", "MY_RULE"])
        XCTAssertEqual(try RuleFile.parse(Data(json.utf8)).map(\.name), ["MY_RULE_2", "MY_RULE"])
        XCTAssertEqual(warnings.count, 1, "\(warnings)")
        XCTAssertTrue(warnings.first?.contains("my-rule") == true && warnings.first?.contains("[MY_RULE_2]") == true, "\(warnings)")
        let out = Redactor(customRules: contents.customRules).redact("x alpha1 beta2")
        XCTAssertEqual(out.text, "x [MY_RULE_2] [MY_RULE]")
        XCTAssertEqual(out.report.counts, ["MY_RULE_2": 1, "MY_RULE": 1])
    }

    /// The suffix skips a name another entry already has, and a disabled entry still holds its
    /// name, so switching it on or off never renames the other rule.
    func testRuleFileSuffixSkipsTakenNamesAndDisabledEntries() throws {
        let three = #"[{"name":"my-rule","pattern":"a"},{"name":"MY_RULE","pattern":"b"},{"name":"my_rule_2","pattern":"c"}]"#
        XCTAssertEqual(try RuleFile.parse(Data(three.utf8)).map(\.name), ["MY_RULE_3", "MY_RULE", "MY_RULE_2"])
        let v2 = #"{"version":2,"rules":[{"name":"my-rule","pattern":"alpha\\d+"},{"name":"MY_RULE","pattern":"b","enabled":false}]}"#
        let contents = try RuleFile.parseContents(Data(v2.utf8), strict: false, warn: { _ in })
        XCTAssertEqual(contents.customRules.map(\.name), ["MY_RULE_2"])
    }

    /// Astra review of CHE-483: a custom name that prints like a built-in's (`aws-key` as
    /// `AWS_KEY`) would merge its count with the built-in's. It gets its own name instead, and
    /// one hit from each rule counts once under each.
    func testRuleFileNameTakenByABuiltinGetsItsOwnName() throws {
        let json = #"{"version":2,"rules":[{"name":"aws-key","pattern":"ticket-\\d{4}"}]}"#
        var warnings: [String] = []
        let contents = try RuleFile.parseContents(Data(json.utf8), strict: true) { warnings.append($0) }
        XCTAssertEqual(contents.customRules.map(\.name), ["AWS_KEY_2"])
        XCTAssertEqual(warnings.count, 1, "\(warnings)")
        let key = "AKIA" + "IOSFODNN7EXAMPLE"
        let out = Redactor(selection: try RuleSelection.resolve(contents)).redact("ticket-1234 \(key)")
        XCTAssertEqual(out.text, "[AWS_KEY_2] [AWS_KEY]")
        XCTAssertEqual(out.report.counts, ["AWS_KEY_2": 1, "AWS_KEY": 1])
    }

    /// A name that upper-cases to a built-in's keeps it, as before CHE-483 (the rules file always
    /// upper-cased names): only a name the shape
    /// changed into a built-in's is moved (GoldenRulesTests pins the `secrets-only` case, #38).
    func testRuleFileNameWrittenAsABuiltinKeepsIt() throws {
        let json = #"{"version":2,"rules":[{"name":"EMAIL","pattern":"staff-[0-9]{4}"},{"name":"aws_key","pattern":"x-\\d{4}"}]}"#
        let contents = try RuleFile.parseContents(Data(json.utf8), strict: true) { XCTFail("unexpected warning: \($0)") }
        XCTAssertEqual(contents.customRules.map(\.name), ["EMAIL", "AWS_KEY"])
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

    /// Pre-push review of CHE-483: a cue target names another rule by its printed name, so it is
    /// put in the same shape, and `cueRules: ["acct"]` still finds a rule named `acct`.
    func testCueRulesTakeThePlaceholderShape() {
        let lead = Rule(name: "lead", pattern: "x", cueRules: ["acct", "my-rule", "BANK_ACCT"])
        XCTAssertEqual(lead.cueRules, ["ACCT", "MY_RULE", "BANK_ACCT"])
        XCTAssertTrue(lead.cueRules.contains(Rule(name: "acct", pattern: "y").name))
    }

    /// A rules-file name is checked after upper-casing, as before CHE-483, so a name that only
    /// upper-cases to ASCII still loads, now in the placeholder shape.
    func testRuleFileNameIsCheckedUpperCased() throws {
        let rules = try RuleFile.parse(Data(#"[{"name":"\u017Fecret-x","pattern":"x"}]"#.utf8))
        XCTAssertEqual(rules.map(\.name), ["SECRET_X"])
        // A library rule and a cue target get the same name (Neon review).
        XCTAssertEqual(Rule(name: "\u{017F}ecret-x", pattern: "x").name, "SECRET_X")
        XCTAssertEqual(Rule(name: "lead", pattern: "x", cueRules: ["\u{017F}ecret-x"]).cueRules, ["SECRET_X"])
    }
}
