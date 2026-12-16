import XCTest
@testable import CheapshotPortable

/// Rules file version 2 (NOV-156): the object form and the failure-direction table in
/// ``RuleFile/parseContents(_:strict:warn:)``. The version 1 array keeps its own tests in
/// RuleFileTests, which this change leaves untouched.
final class RuleFileV2Tests: XCTestCase {
    private func parse(_ json: String, strict: Bool) throws -> (RuleFileContents, [String]) {
        var warnings: [String] = []
        let c = try RuleFile.parseContents(Data(json.utf8), strict: strict) { warnings.append($0) }
        return (c, warnings)
    }

    // Mutation R1: the old array read through the new path must give the same rules, no preset
    // and nothing disabled, for both a named and the default file.
    func testArrayFormReadsAsBefore() throws {
        let json = #"[{"name":"ticket","pattern":"\\bINT-\\d{6}\\b"},{"name":"HOST","pattern":"corp\\.internal","caseInsensitive":false,"enabled":false}]"#
        let old = try RuleFile.parse(Data(json.utf8))
        for strict in [true, false] {
            let (c, w) = try parse(json, strict: strict)
            XCTAssertEqual(c.version, 1)
            XCTAssertEqual(c.customRules.map(\.name), old.map(\.name), "an array ignores enabled, as it always ignored unknown keys")
            XCTAssertEqual(c.customRules.map(\.pattern), old.map(\.pattern))
            XCTAssertEqual(c.customRules.map(\.options), old.map(\.options))
            XCTAssertNil(c.preset)
            XCTAssertEqual(c.disabled, [])
            XCTAssertEqual(c.userPresets, [:])
            XCTAssertEqual(w, [])
        }
    }

    func testOldParseStillRejectsTheObjectForm() {
        XCTAssertThrowsError(try RuleFile.parse(Data(#"{"version":2}"#.utf8)))
    }

    func testFullObjectForm() throws {
        let json = #"""
        {"version": 2, "preset": "Client-Share", "disabled": ["ipv4", "group:financial"],
         "presets": {"client-share": {"disabled": ["group:network", "EMAIL"]}},
         "rules": [{"name": "EMPLOYEE_ID", "pattern": "E-[0-9]{6}", "caseInsensitive": true, "enabled": true},
                   {"name": "OFF", "pattern": "x", "enabled": false},
                   {"name": "plain", "pattern": "y"}]}
        """#
        for strict in [true, false] {
            let (c, w) = try parse(json, strict: strict)
            XCTAssertEqual(c.version, 2)
            XCTAssertEqual(c.preset, "client-share")
            XCTAssertEqual(c.disabled, ["IPV4", "IBAN", "ROUTING", "CARD", "BANK_ACCT"])
            XCTAssertEqual(c.userPresets, ["client-share": ["IPV6", "IPV4", "EMAIL"]])
            XCTAssertEqual(c.customRules.map(\.name), ["EMPLOYEE_ID", "PLAIN"], "enabled: false skips a rule; missing means on")
            XCTAssertEqual(w, [])
        }
    }

    func testEmptyObjectSetsNothing() throws {
        for strict in [true, false] {
            let (c, w) = try parse("{}", strict: strict)
            XCTAssertEqual(c.version, 2)
            XCTAssertNil(c.preset)
            XCTAssertEqual(c.disabled, [])
            XCTAssertTrue(c.customRules.isEmpty)
            XCTAssertEqual(w, [])
        }
    }

    func testBuiltinPresetNamesAreAccepted() throws {
        XCTAssertEqual(try parse(#"{"preset":"secrets-only"}"#, strict: true).0.preset, "secrets-only")
        XCTAssertEqual(try parse(#"{"preset":"Everything"}"#, strict: true).0.preset, "everything")
    }

    // MARK: - failure direction, plan table 4.4

    func testNotJSONThrowsForBoth() {
        for strict in [true, false] {
            XCTAssertThrowsError(try parse("{nope", strict: strict))
            XCTAssertThrowsError(try parse(#""a string""#, strict: strict))
            XCTAssertThrowsError(try parse(#"{"disabled": "IPV4"}"#, strict: strict), "wrong type is malformed")
        }
    }

    func testNewerVersionThrowsForBoth() {
        for strict in [true, false] {
            XCTAssertThrowsError(try parse(#"{"version": 3, "rules": []}"#, strict: strict)) { e in
                XCTAssertTrue("\(e)".contains("version 3"), "\(e)")
            }
        }
        XCTAssertThrowsError(try parse(#"{"version": 0}"#, strict: true))
    }

    // Mutation R3: an unknown preset must never pass silently for a named file.
    func testUnknownPresetThrowsWhenNamedWarnsOtherwise() throws {
        let json = #"{"preset": "nope", "disabled": ["IPV4"]}"#
        XCTAssertThrowsError(try parse(json, strict: true)) { e in XCTAssertTrue("\(e)".contains("nope"), "\(e)") }
        let (c, w) = try parse(json, strict: false)
        XCTAssertNil(c.preset, "default file falls back to everything")
        XCTAssertEqual(c.disabled, ["IPV4"], "the rest of the file still applies")
        XCTAssertEqual(w.count, 1)
        XCTAssertTrue(w[0].contains("nope"))
    }

    func testUnknownDisabledNameThrowsWhenNamedWarnsOtherwise() throws {
        for json in [#"{"disabled": ["IPV4", "NOT_A_RULE"]}"#, #"{"disabled": ["IPV4", "group:nope"]}"#] {
            XCTAssertThrowsError(try parse(json, strict: true), json)
            let (c, w) = try parse(json, strict: false)
            XCTAssertEqual(c.disabled, ["IPV4"], "only the unknown name is ignored")
            XCTAssertEqual(w.count, 1)
        }
    }

    func testCustomRuleNameInDisabledIsUnknown() throws {
        // `disabled` applies to built-ins only; a custom rule is switched off with enabled: false.
        let json = #"{"disabled": ["MINE"], "rules": [{"name": "MINE", "pattern": "x"}]}"#
        XCTAssertThrowsError(try parse(json, strict: true))
        let (c, _) = try parse(json, strict: false)
        XCTAssertEqual(c.customRules.map(\.name), ["MINE"])
        XCTAssertEqual(c.disabled, [])
    }

    func testUnknownNameInUserPreset() throws {
        let json = #"{"presets": {"mine": {"disabled": ["EMAIL", "NOPE"]}}}"#
        XCTAssertThrowsError(try parse(json, strict: true))
        let (c, w) = try parse(json, strict: false)
        XCTAssertEqual(c.userPresets, ["mine": ["EMAIL"]])
        XCTAssertEqual(w.count, 1)
    }

    func testUserPresetMayNotShadowBuiltinPreset() throws {
        // Otherwise a file could redefine "everything" to switch rules off.
        let json = #"{"preset": "everything", "presets": {"Everything": {"disabled": ["group:credentials"]}}}"#
        XCTAssertThrowsError(try parse(json, strict: true))
        let (c, w) = try parse(json, strict: false)
        XCTAssertEqual(c.userPresets, [:])
        XCTAssertEqual(c.preset, "everything")
        XCTAssertEqual(w.count, 1)
    }

    // CHE-492 (review of PR #40, risk 1): the file's `preset` names the preset it also defined
    // under a built-in name. The definition is dropped, and the name must not then resolve to the
    // built-in `secrets-only` (credentials only), which keeps fewer rules on than the file's own
    // "everything but IPV4". The default file falls to everything; a named file still throws.
    func testFilePresetNamingAShadowedPresetFallsToEverything() throws {
        for name in ["secrets-only", "Secrets-Only"] {
            let json = #"{"version": 2, "preset": "\#(name)", "presets": {"\#(name)": {"disabled": ["IPV4"]}}, "disabled": ["SSN"]}"#
            XCTAssertThrowsError(try parse(json, strict: true), json)
            let (c, w) = try parse(json, strict: false)
            XCTAssertEqual(c.userPresets, [:], json)
            XCTAssertNil(c.preset, "\(json): falls to everything, not the built-in secrets-only")
            XCTAssertEqual(c.disabled, ["SSN"], "\(json): the rest of the file still applies")
            XCTAssertEqual(w.count, 2, "\(json): \(w)")
            XCTAssertTrue(w.last?.hasSuffix("using everything") == true, "\(json): \(w)")
            let sel = try RuleSelection.resolve(c)
            XCTAssertEqual(sel.disabled, ["SSN"], "\(json): no rule beyond the file's own list is off")
        }
        // A file that names the built-in and defines no preset of that name keeps it.
        let (plain, none) = try parse(#"{"version": 2, "preset": "secrets-only", "presets": {"mine": {}}}"#, strict: false)
        XCTAssertEqual(plain.preset, "secrets-only")
        XCTAssertEqual(none, [])
    }

    // CHE-492 (review of PR #309): the dropped shadowed names are kept, so a --preset naming one
    // resolves to everything, never the built-in. Without a shadowing definition it stays built-in.
    func testPresetOverrideNamingAShadowedPresetResolvesToEverything() throws {
        let json = #"{"version": 2, "presets": {"Secrets-Only": {"disabled": ["IPV4"]}, "mine": {}}, "disabled": ["SSN"]}"#
        let (c, w) = try parse(json, strict: false)
        XCTAssertEqual(c.shadowedPresets, ["secrets-only"])
        XCTAssertEqual(w.count, 1, "\(w)")
        XCTAssertTrue(RuleSelection.overrideIsShadowed("SECRETS-ONLY", in: c))
        XCTAssertFalse(RuleSelection.overrideIsShadowed("mine", in: c))
        let sel = try RuleSelection.resolve(c, presetOverride: "secrets-only")
        XCTAssertEqual(sel.preset, "everything")
        XCTAssertEqual(sel.disabled, ["SSN"], "only the file's own list is off")
        let builtIn = try RuleSelection.resolve(nil, presetOverride: "secrets-only")
        XCTAssertEqual(builtIn.preset, "secrets-only")
        XCTAssertFalse(builtIn.disabled.isEmpty)
        // `everything` defined in the file is dropped too, but falling back from it changes nothing.
        let (e, _) = try parse(#"{"version": 2, "presets": {"everything": {"disabled": ["EMAIL"]}}}"#, strict: false)
        XCTAssertFalse(RuleSelection.overrideIsShadowed("everything", in: e))
        XCTAssertEqual(try RuleSelection.resolve(e, presetOverride: "everything").disabled, [])
    }

    // Bot review on #39/#40: an unknown key throws for a named file and warns for the default
    // file, so a misspelt "rules" never drops custom rules silently.
    func testUnknownTopLevelKeysThrowWhenStrictAndWarnOtherwise() throws {
        let json = #"{"version": 2, "colour": "blue", "disabled": ["SSN"]}"#
        XCTAssertThrowsError(try parse(json, strict: true))
        let (c, w) = try parse(json, strict: false)
        XCTAssertEqual(c.disabled, ["SSN"])
        XCTAssertEqual(w.count, 1)
        XCTAssertTrue(w[0].contains("\"colour\""), w[0])
    }

    func testMisspeltRulesKeyIsNeverSilent() throws {
        for key in ["Rules", "rule"] {
            let json = #"{"version": 2, "\#(key)": [{"name": "ACME", "pattern": "acme-[0-9]{6}"}]}"#
            XCTAssertThrowsError(try parse(json, strict: true), key)
            let (c, w) = try parse(json, strict: false)
            XCTAssertEqual(c.customRules.count, 0)
            XCTAssertEqual(w.count, 1, key)
        }
        // A case slip names the key it meant.
        let (_, w) = try parse(#"{"Rules": []}"#, strict: false)
        XCTAssertTrue(w[0].contains("did you mean \"rules\""), w[0])
    }

    // Bot review on #39: version 1 means the array, so an object saying version 1 (or 0) is an error.
    func testObjectWithVersionBelowTwoThrows() {
        for strict in [true, false] {
            XCTAssertThrowsError(try parse(#"{"version": 1, "disabled": ["group:credentials"]}"#, strict: strict))
            XCTAssertThrowsError(try parse(#"{"version": 0}"#, strict: strict))
        }
    }

    func testBadCustomRuleThrowsForBoth() {
        for strict in [true, false] {
            XCTAssertThrowsError(try parse(#"{"rules": [{"name": "BAD", "pattern": "("}]}"#, strict: strict))
            // A switched-off rule is still validated: a broken pattern is an error either way.
            XCTAssertThrowsError(try parse(#"{"rules": [{"name": "BAD", "pattern": "(", "enabled": false}]}"#, strict: strict))
            XCTAssertThrowsError(try parse(#"{"rules": [{"name": "a b", "pattern": "x"}]}"#, strict: strict))
            XCTAssertThrowsError(try parse(#"{"rules": [{"name": "A", "pattern": "x"}, {"name": "a", "pattern": "y"}]}"#, strict: strict))
        }
    }

    func testLoadContentsMissingFileThrows() {
        XCTAssertThrowsError(try RuleFile.loadContents(URL(fileURLWithPath: "/nonexistent/rules.json"), strict: false) { _ in })
    }

    // CHE-861: the card fixture, a user preset named close to a forged line, is shown escaped
    // wherever a preset name is printed for a person, while the stored name and the lookup stay
    // raw and --all-rules still resets preset and disabled.
    func testCardFixturePresetNameIsShownEscaped() throws {
        let json = #"{"version": 2, "presets": {"x\ncheapshot: forged": {"disabled": ["EMAIL"]}}, "preset": "x\ncheapshot: forged"}"#
        let (c, w) = try parse(json, strict: false)
        XCTAssertEqual(w, [])
        let raw = "x\ncheapshot: forged"
        XCTAssertEqual(c.preset, raw, "the stored preset stays raw")
        let shown = RuleSelection.shownPreset(raw)
        XCTAssertEqual(shown, #"x\ncheapshot: forged"#)
        XCTAssertTrue(shown.unicodeScalars.allSatisfy { $0.isASCII }, shown)
        XCTAssertFalse(shown.contains("\n"), shown)

        let sel = try RuleSelection.resolve(c)
        XCTAssertEqual(sel.preset, raw, "the selection keeps the stored name raw")
        XCTAssertEqual(sel.disabled, ["EMAIL"])
        XCTAssertEqual(RuleSelection.shownPreset(sel.preset), shown, "notice and list-rules header show one ASCII line")

        let all = try RuleSelection.resolve(c, policy: .allRules)
        XCTAssertEqual(all.preset, RuleCatalog.defaultPreset)
        XCTAssertEqual(all.disabled, [])

        XCTAssertThrowsError(try RuleSelection.resolve(c, presetOverride: "nope")) { error in
            let text = "\(error)"
            XCTAssertTrue(text.unicodeScalars.allSatisfy { $0.isASCII }, text)
            XCTAssertFalse(text.contains("\n") || text.contains("\u{2028}"), text)
            XCTAssertEqual(text, #"--preset: unknown preset "nope" (known: everything, secrets-only, x\ncheapshot: forged)"#)
        }
    }

    // CHE-861: U+2028, quotes and backslashes in a user preset name are escaped for display;
    // normal names print unchanged, lookup uses the raw name, and the known list escapes every
    // sorted user name.
    func testU2028QuotesAndBackslashesPresetNameIsShownEscaped() throws {
        let raw = "a\u{2028}b\"c\\d"
        let fixture: [String: Any] = [
            "version": 2,
            "presets": [raw: ["disabled": ["EMAIL"]] as [String: Any], "client-share": [String: Any]()],
            "preset": raw,
        ]
        let json = String(decoding: try JSONSerialization.data(withJSONObject: fixture), as: UTF8.self)
        let (c, w) = try parse(json, strict: true)
        XCTAssertEqual(w, [])
        XCTAssertEqual(c.preset, raw)
        let shown = RuleSelection.shownPreset(raw)
        XCTAssertEqual(shown, #"a\u{2028}b\"c\\d"#)
        XCTAssertTrue(shown.unicodeScalars.allSatisfy { $0.isASCII }, shown)
        XCTAssertFalse(shown.contains("\u{2028}"), shown)

        // Normal preset and user names print unchanged.
        XCTAssertEqual(RuleSelection.shownPreset("everything"), "everything")
        XCTAssertEqual(RuleSelection.shownPreset("client-share"), "client-share")
        XCTAssertEqual(try RuleSelection.resolve(c, presetOverride: "EVERYTHING").preset, "everything")
        XCTAssertEqual(try RuleSelection.resolve(c, presetOverride: "client-share").preset, "client-share")

        // Lookup is on the raw name, not the escaped display.
        let sel = try RuleSelection.resolve(c, presetOverride: raw)
        XCTAssertEqual(sel.preset, raw)
        XCTAssertEqual(sel.disabled, ["EMAIL"])
        let all = try RuleSelection.resolve(c, presetOverride: raw, policy: .allRules)
        XCTAssertEqual(all.preset, RuleCatalog.defaultPreset)
        XCTAssertEqual(all.disabled, [])

        // The known list escapes each sorted user name.
        XCTAssertThrowsError(try RuleSelection.resolve(c, presetOverride: "nope")) { error in
            let text = "\(error)"
            XCTAssertTrue(text.unicodeScalars.allSatisfy { $0.isASCII }, text)
            XCTAssertEqual(text, #"--preset: unknown preset "nope" (known: everything, secrets-only, a\u{2028}b\"c\\d, client-share)"#)
        }
    }
}
