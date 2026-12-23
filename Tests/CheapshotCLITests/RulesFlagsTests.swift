import XCTest
import CoreGraphics
import CoreText
@testable import CheapshotCLI
import CheapshotCore

/// Rules file v2 on the command line (NOV-156, CHE-61): --preset, --all-rules, --list-rules and
/// the marks a weakened run leaves (one stderr line, a "rules" key in --json, rules_off in the
/// ledger). A run with every built-in on must show none of the three.
final class RulesFlagsTests: XCTestCase {
    var tmp: URL!
    let sample = "mail ryan@example.com password=hunter2x9q"

    override func setUpWithError() throws {
        VisionWarmUp.ensure()  // cold macOS 27 Vision outlasts the 25 s read budget (CHE-361)
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-rules-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    func run(_ args: [String], stdin: String = "") async -> (code: Int32, out: String, err: String) {
        final class Box { var out = "", err = "" }
        let box = Box()
        let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { stdin },
                       environment: ["CHEAPSHOT_HOME": tmp.path], home: tmp.path)
        let code = await CLI.run(arguments: args, io: io)
        return (code, box.out, box.err)
    }

    func file(_ name: String, _ body: String) throws -> String {
        let url = tmp.appendingPathComponent(name)
        try body.write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }

    /// The default rules.json, next to the ledger.
    func defaultFile(_ body: String) throws { _ = try file("rules.json", body) }

    func json(_ s: String) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any])
    }

    func ledgerLines() throws -> [String] {
        guard let body = try? String(contentsOf: tmp.appendingPathComponent("ledger.jsonl"), encoding: .utf8) else { return [] }
        return body.split(separator: "\n").map(String.init)
    }

    /// A one-page PDF with a text layer, so a files run takes the text lane (no OCR) and writes
    /// a ledger line.
    func textPDF() throws -> String {
        let url = tmp.appendingPathComponent("doc.pdf")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        let attr = NSAttributedString(string: "a page with plenty of readable text on it, mail ryan@example.com",
                                      attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
        ctx.textPosition = CGPoint(x: 72, y: 700)
        CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        return url.path
    }

    static let secretsOnlyOff = RuleCatalog.names.filter { RuleCatalog.entry(named: $0)?.group != .credentials }

    // MARK: - default runs stay unmarked

    func testDefaultRunHasNoMarks() async throws {
        let r = await run(["--json", "--text", "-"], stdin: sample)
        XCTAssertEqual(r.code, 0)
        XCTAssertEqual(r.err, "")
        let j = try json(r.out)
        XCTAssertNil(j["rules"])
        let text = try XCTUnwrap((j["results"] as? [[String: Any]])?.first?["text"] as? String)
        XCTAssertEqual(text, "mail [EMAIL] password=[SECRET]")
    }

    func testDefaultFilesRunLedgerHasNoRulesOff() async throws {
        let r = await run([try textPDF()])
        XCTAssertEqual(r.code, 0, r.err)
        let lines = try ledgerLines()
        XCTAssertFalse(lines.isEmpty)
        XCTAssertFalse(lines.contains { $0.contains("rules_off") }, "\(lines)")
    }

    func testOldArrayAndEmptyObjectFilesAreUnmarked() async throws {
        for body in [#"[{"name":"ticket","pattern":"\\bINT-\\d{6}\\b"}]"#, "{}", #"{"version":2,"preset":"everything"}"#] {
            let rules = try file("r.json", body)
            let r = await run(["--rules", rules, "--json", "--text", "-"], stdin: sample)
            XCTAssertEqual(r.code, 0, body)
            XCTAssertEqual(r.err, "", body)
            XCTAssertNil(try json(r.out)["rules"], body)
        }
    }

    // MARK: - weakened runs are marked three ways

    func testPresetInFileMarksStderrJSONAndLedger() async throws {
        let rules = try file("r.json", #"{"version": 2, "preset": "secrets-only"}"#)
        let n = Self.secretsOnlyOff.count

        let t = await run(["--rules", rules, "--json", "--text", "-"], stdin: sample)
        XCTAssertEqual(t.code, 0)
        XCTAssertEqual(t.err, "cheapshot: \(n) built-in rules are off (preset secrets-only)\n")
        let j = try json(t.out)
        let mark = try XCTUnwrap(j["rules"] as? [String: Any])
        XCTAssertEqual(mark["preset"] as? String, "secrets-only")
        XCTAssertEqual(mark["disabled"] as? [String], Self.secretsOnlyOff)
        let text = try XCTUnwrap((j["results"] as? [[String: Any]])?.first?["text"] as? String)
        XCTAssertEqual(text, "mail ryan@example.com password=[SECRET]")

        let f = await run(["--rules", rules, try textPDF()])
        XCTAssertEqual(f.code, 0, f.err)
        let line = try XCTUnwrap(try ledgerLines().last)
        XCTAssertEqual(try json(line)["rules_off"] as? Int, n)
    }

    /// CHE-15 done-when: a rules.json with a preset and two toggled-off rules changes CLI output
    /// accordingly. The preset alone turns EMAIL off; the two toggles then turn off SECRET and
    /// URL_CREDS, which secrets-only keeps on. OP_REF is a credential nobody switched off, so it
    /// still masks. Values are made-up and not secret-shaped.
    func testPresetAndTwoToggledOffRulesChangeOutput() async throws {
        let input = "mail ryan@example.com password=hunter2x9q db https://bob:pw4x9@db.example.com ref op://Dev/app/field"
        let presetOnly = try file("p.json", #"{"version": 2, "preset": "secrets-only"}"#)
        let toggled = try file("t.json", #"{"version": 2, "preset": "secrets-only", "disabled": ["SECRET", "URL_CREDS"]}"#)
        let n = Self.secretsOnlyOff.count

        // The preset alone: only the non-credential rules are off.
        let p = await run(["--rules", presetOnly, "--text", "-"], stdin: input)
        XCTAssertEqual(p.code, 0)
        XCTAssertEqual(p.out, "mail ryan@example.com password=[SECRET] db https://[URL_CREDS]@db.example.com ref [OP_REF]\n")

        // Preset plus two toggles: those two credentials pass through as well, the rest still mask.
        let t = await run(["--rules", toggled, "--json", "--text", "-"], stdin: input)
        XCTAssertEqual(t.code, 0)
        XCTAssertEqual(t.err, "cheapshot: \(n + 2) built-in rules are off (preset secrets-only)\n")
        let j = try json(t.out)
        let text = try XCTUnwrap((j["results"] as? [[String: Any]])?.first?["text"] as? String)
        XCTAssertEqual(text, "mail ryan@example.com password=hunter2x9q db https://bob:pw4x9@db.example.com ref [OP_REF]")
        let mark = try XCTUnwrap(j["rules"] as? [String: Any])
        XCTAssertEqual(mark["preset"] as? String, "secrets-only")
        // Exact array, catalog order: a reorder or a duplicate fails here, not only a missing name.
        let off = Set(Self.secretsOnlyOff + ["SECRET", "URL_CREDS"])
        XCTAssertEqual(mark["disabled"] as? [String], RuleCatalog.names.filter { off.contains($0) })

        // The ledger counts both toggles on top of the preset.
        let f = await run(["--rules", toggled, try textPDF()])
        XCTAssertEqual(f.code, 0, f.err)
        let line = try XCTUnwrap(try ledgerLines().last)
        XCTAssertEqual(try json(line)["rules_off"] as? Int, n + 2)
    }

    func testPresetFlagWithNoFile() async throws {
        let r = await run(["--preset", "secrets-only", "--json", "--text", "-"], stdin: sample)
        XCTAssertEqual(r.code, 0)
        XCTAssertTrue(r.err.contains("built-in rules are off (preset secrets-only)"), r.err)
        XCTAssertNotNil(try json(r.out)["rules"])
    }

    func testOneRuleOffIsSingular() async throws {
        let rules = try file("r.json", #"{"disabled": ["IPV4"]}"#)
        let r = await run(["--rules", rules, "--text", "-"], stdin: "x")
        XCTAssertEqual(r.err, "cheapshot: 1 built-in rule is off (preset everything)\n")
    }

    func testPresetFlagOverridesFilePreset() async throws {
        let rules = try file("r.json", #"{"preset": "secrets-only"}"#)
        let r = await run(["--rules", rules, "--preset", "everything", "--json", "--text", "-"], stdin: sample)
        XCTAssertEqual(r.err, "")
        XCTAssertNil(try json(r.out)["rules"])
    }

    // MARK: - --all-rules

    /// Mutation R5: --all-rules must ignore every toggle, in a named and in the default file.
    func testAllRulesIgnoresToggles() async throws {
        let rules = try file("r.json", #"{"preset": "secrets-only", "disabled": ["SECRET"]}"#)
        try defaultFile(#"{"preset": "secrets-only"}"#)
        for args in [["--rules", rules], [], ["--preset", "secrets-only"]] {
            let r = await run(args + ["--all-rules", "--json", "--text", "-"], stdin: sample)
            XCTAssertEqual(r.code, 0, "\(args)")
            XCTAssertEqual(r.err, "", "\(args)")
            let j = try json(r.out)
            XCTAssertNil(j["rules"], "\(args)")
            let text = try XCTUnwrap((j["results"] as? [[String: Any]])?.first?["text"] as? String)
            XCTAssertEqual(text, "mail [EMAIL] password=[SECRET]", "\(args)")
        }
    }

    func testAllRulesKeepsCustomRules() async throws {
        let rules = try file("r.json", #"{"preset": "secrets-only", "rules": [{"name": "TICKET", "pattern": "INT-[0-9]{6}"}]}"#)
        let r = await run(["--rules", rules, "--all-rules", "--text", "-"], stdin: "INT-123456 ryan@example.com")
        XCTAssertEqual(r.out, "[TICKET] [EMAIL]\n")
    }

    // MARK: - failure direction

    func testUnknownPresetFlagExits2() async throws {
        let r = await run(["--preset", "nope", "--text", "-"], stdin: "x")
        XCTAssertEqual(r.code, 2)
        XCTAssertTrue(r.err.contains("nope"), r.err)
        // Even with only a default file present.
        try defaultFile("{}")
        let d = await run(["--preset", "nope", "--text", "-"], stdin: "x")
        XCTAssertEqual(d.code, 2)
    }

    func testNamedFileProblemsExit2() async throws {
        for body in [#"{"preset": "nope"}"#, #"{"disabled": ["NOPE"]}"#, #"{"version": 3}"#,
                     #"{"presets": {"everything": {}}}"#, #"{"disabled": 1}"#] {
            let rules = try file("r.json", body)
            let r = await run(["--rules", rules, "--text", "-"], stdin: "x")
            XCTAssertEqual(r.code, 2, body)
            // The Read hook recognises a broken rules file by this prefix (cheapshot-read.sh, failed()).
            XCTAssertTrue(r.err.hasPrefix("cheapshot: rules file"), "\(body): \(r.err)")
        }
    }

    /// Mutation R4: a default file with a problem never switches rules off. An unknown preset
    /// warns and every rule runs.
    func testDefaultFileUnknownPresetWarnsAndKeepsEveryRule() async throws {
        let body = #"{"preset": "nope"}"#
        try defaultFile(body)
        let r = await run(["--json", "--text", "-"], stdin: sample)
        XCTAssertEqual(r.code, 0, body)
        XCTAssertTrue(r.err.contains("warning"), "\(body): \(r.err)")
        XCTAssertFalse(r.err.contains("are off"), body)
        let text = try XCTUnwrap((try json(r.out)["results"] as? [[String: Any]])?.first?["text"] as? String)
        XCTAssertEqual(text, "mail [EMAIL] password=[SECRET]", body)
    }

    /// Mutation R4, the other half: a default file that cannot be parsed stops the run. Exit 2,
    /// nothing printed, and stderr names the file and the reason, opening the way the Read hook
    /// looks for. These three used to warn and run the built-in rules alone, which kept every
    /// built-in on but dropped the file's custom rules with nothing shown to an agent.
    func testDefaultFileThatCannotBeParsedExits2AndNamesTheFile() async throws {
        let cases: [(body: String, reason: String)] = [
            (#"{"version": 3, "preset": "secrets-only"}"#, "/rules.json version 3 is newer than this cheapshot understands"),
            ("not json", "/rules.json must be a JSON array of "),
            (#"{"preset": "secrets-only", "disabled": "IPV4"}"#, "/rules.json object is malformed: "),
            (#"[{"name": "bad name", "pattern": "x"}]"#, #"/rules.json: rule name "bad name" must be letters"#),
            (#"[{"name": "open", "pattern": "("}]"#, "/rules.json: rule OPEN: invalid pattern"),
        ]
        // A file read writes a ledger line when it runs (testDefaultFilesRunLedgerHasNoRulesOff),
        // so it is the argument that shows a refused run writes none.
        let pdf = try textPDF()
        for c in cases {
            try defaultFile(c.body)
            let ledger = try ledgerLines()
            for args in [["--json", "--text", "-"], ["--all-rules", "--text", "-"], ["--list-rules"], [pdf], ["--json", pdf]] {
                let r = await run(args, stdin: sample)
                XCTAssertEqual(r.code, 2, "\(c.body) \(args)")
                XCTAssertEqual(r.out, "", "\(c.body) \(args)")
                XCTAssertTrue(r.err.hasPrefix("cheapshot: rules file /"), "\(c.body) \(args): \(r.err)")
                XCTAssertTrue(r.err.contains(c.reason), "\(c.body) \(args): \(r.err)")
                XCTAssertFalse(r.err.contains("ryan@example.com"), "the error quotes none of the input")
            }
            XCTAssertEqual(try ledgerLines(), ledger, "a refused run writes no ledger line: \(c.body)")
            // Redaction off loads no rules file.
            let raw = await run(["--raw", "--text", "-"], stdin: sample)
            XCTAssertEqual(raw.code, 0, "\(c.body): \(raw.err)")
            XCTAssertEqual(raw.out, sample + "\n", c.body)
        }
    }

    /// A default rules.json that is there but cannot be read as a file stops the run too: a
    /// link to nothing (`fileExists` follows the link and says no file, and the run used to go
    /// on with the built-in rules alone) and a folder by that name.
    func testDefaultFileThatCannotBeReadExits2AndNamesTheFile() async throws {
        let rules = tmp.appendingPathComponent("rules.json")
        let fm = FileManager.default
        try fm.createSymbolicLink(atPath: rules.path, withDestinationPath: tmp.appendingPathComponent("moved/rules.json").path)
        let pdf = try textPDF()
        for kind in ["link to nothing", "folder"] {
            if kind == "folder" {
                try fm.removeItem(at: rules)
                try fm.createDirectory(at: rules, withIntermediateDirectories: false)
            }
            let ledger = try ledgerLines()
            defer { XCTAssertEqual(try? ledgerLines(), ledger, "a refused run writes no ledger line: \(kind)") }
            for args in [["--json", "--text", "-"], ["--list-rules"], [pdf]] {
                let r = await run(args, stdin: sample)
                XCTAssertEqual(r.code, 2, "\(kind) \(args): \(r.err)")
                XCTAssertEqual(r.out, "", "\(kind) \(args)")
                XCTAssertTrue(r.err.hasPrefix("cheapshot: cannot read rules file /"), "\(kind) \(args): \(r.err)")
                XCTAssertTrue(r.err.contains("/rules.json: "), "\(kind) \(args): \(r.err)")
                XCTAssertFalse(r.err.contains("ryan@example.com"), "the error quotes none of the input")
            }
            // Redaction off loads no rules file.
            let raw = await run(["--raw", "--text", "-"], stdin: sample)
            XCTAssertEqual(raw.code, 0, "\(kind): \(raw.err)")
            XCTAssertEqual(raw.out, sample + "\n", kind)
        }
    }

    /// CHE-492: a default file whose `preset` names its own preset under a built-in name. The
    /// built-in secrets-only would leave the email in the clear; the file asked only for IPV4 off,
    /// so the run falls to everything and the email is redacted. A named file still exits 2.
    func testDefaultFileShadowedPresetNeverRunsTheBuiltIn() async throws {
        let body = #"{"version": 2, "preset": "secrets-only", "presets": {"secrets-only": {"disabled": ["IPV4"]}}}"#
        try defaultFile(body)
        let r = await run(["--json", "--text", "-"], stdin: sample)
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertTrue(r.err.contains("using everything"), r.err)
        XCTAssertFalse(r.err.contains("are off"), r.err)
        let payload = try json(r.out)
        XCTAssertNil(payload["rules"], "no built-in rule is off")
        let text = try XCTUnwrap((payload["results"] as? [[String: Any]])?.first?["text"] as? String)
        XCTAssertEqual(text, "mail [EMAIL] password=[SECRET]")

        let named = try file("r.json", body)
        let n = await run(["--rules", named, "--text", "-"], stdin: sample)
        XCTAssertEqual(n.code, 2, n.err)
        XCTAssertTrue(n.err.hasPrefix("cheapshot: rules file"), n.err)
    }

    /// CHE-492 (review of PR #309): --preset naming a built-in preset the default file also
    /// defines. The file's version is dropped, and the flag must not then pick the built-in
    /// secrets-only, which leaves the email in the clear: the run falls to everything with a
    /// warning, with or without a `preset` key in the file, and --list-rules agrees.
    func testPresetFlagNamingAShadowedPresetRunsEverything() async throws {
        for body in [#"{"version": 2, "presets": {"secrets-only": {"disabled": ["IPV4"]}}}"#,
                     #"{"version": 2, "preset": "secrets-only", "presets": {"Secrets-Only": {"disabled": ["IPV4"]}}}"#] {
            try defaultFile(body)
            for flag in ["secrets-only", "SECRETS-ONLY"] {
                let r = await run(["--json", "--preset", flag, "--text", "-"], stdin: sample)
                XCTAssertEqual(r.code, 0, "\(body) \(flag): \(r.err)")
                XCTAssertTrue(r.err.contains(#"--preset "secrets-only" names the file's own preset"#), "\(body) \(flag): \(r.err)")
                XCTAssertTrue(r.err.contains("using everything"), r.err)
                XCTAssertFalse(r.err.contains("are off"), r.err)
                let payload = try json(r.out)
                XCTAssertNil(payload["rules"], "\(body) \(flag): no built-in rule is off")
                let text = try XCTUnwrap((payload["results"] as? [[String: Any]])?.first?["text"] as? String)
                XCTAssertEqual(text, "mail [EMAIL] password=[SECRET]", "\(body) \(flag)")
            }
            let list = await run(["--list-rules", "--preset", "secrets-only"])
            XCTAssertEqual(list.code, 0, list.err)
            XCTAssertTrue(list.out.hasPrefix("preset: everything"), list.out)
        }
        // A file with no shadowing definition: --preset secrets-only is still the built-in.
        try defaultFile(#"{"version": 2, "presets": {"mine": {}}}"#)
        let plain = await run(["--preset", "secrets-only", "--text", "-"], stdin: sample)
        XCTAssertEqual(plain.code, 0, plain.err)
        XCTAssertFalse(plain.err.contains("names the file's own preset"), plain.err)
        XCTAssertTrue(plain.out.contains("ryan@example.com"), plain.out)
    }

    /// CHE-492 (review of PR #41, follow-up 3): --raw runs no rule, so --preset with it would be
    /// dropped silently. It is a usage error in either order, and --raw alone still runs.
    func testRawWithPresetExits2() async throws {
        for args in [["--raw", "--preset", "secrets-only", "--text", "-"], ["--preset", "everything", "--raw", "--text", "-"]] {
            let r = await run(args, stdin: sample)
            XCTAssertEqual(r.code, 2, "\(args)")
            XCTAssertEqual(r.out, "", "\(args)")
            XCTAssertTrue(r.err.hasPrefix("cheapshot: --preset cannot be combined with --raw"), "\(args): \(r.err)")
        }
        let raw = await run(["--raw", "--text", "-"], stdin: sample)
        XCTAssertEqual(raw.code, 0, raw.err)
        XCTAssertEqual(raw.out, sample + "\n")
    }

    func testDefaultFileUnknownNameIgnoresOnlyThatName() async throws {
        try defaultFile(#"{"disabled": ["EMAIL", "NOPE"]}"#)
        let r = await run(["--text", "-"], stdin: sample)
        XCTAssertEqual(r.code, 0)
        XCTAssertTrue(r.err.contains("NOPE"), r.err)
        XCTAssertTrue(r.err.contains("1 built-in rule is off"), r.err)
        XCTAssertEqual(r.out, "mail ryan@example.com password=[SECRET]\n")
    }

    // MARK: - an ignored top-level key in the default file (CHE-486)

    static let misspelt = #"{"version": 2, "Rules": [{"name": "acme", "pattern": "acme-[0-9]{6}"}]}"#
    /// The stderr notice for that file. It must not start "cheapshot: rules file" or "cheapshot: rule ":
    /// the Read hook reads those as a broken rules file and denies the Read.
    static let notice = "cheapshot: custom rules may be missing: rules file key \"Rules\" was ignored, so nothing under it is loaded\n"

    /// A misspelt `rules` key in the default rules.json drops every custom rule. The run still
    /// goes ahead (an unknown key is a problem the default file only warns about), but it is marked the three ways a weakened
    /// run is: one stderr line, the `rules` key in --json (with `ignored_keys`) and the ledger.
    func testMisspeltRulesKeyInDefaultFileIsMarkedThreeWays() async throws {
        try defaultFile(Self.misspelt)
        let input = "ticket acme-123456 mail ryan@example.com"

        let t = await run(["--json", "--text", "-"], stdin: input)
        XCTAssertEqual(t.code, 0, t.err)
        XCTAssertTrue(t.err.contains("unknown top-level key \"Rules\""), t.err)
        XCTAssertTrue(t.err.hasSuffix(Self.notice), t.err)
        XCTAssertFalse(t.err.contains("built-in rule"), "no built-in rule is off: \(t.err)")
        let j = try json(t.out)
        let mark = try XCTUnwrap(j["rules"] as? [String: Any], "the --json payload must carry the mark")
        XCTAssertEqual(mark["ignored_keys"] as? Int, 1, "a count: no file text in --json")
        XCTAssertEqual(mark["disabled"] as? [String], [])
        XCTAssertEqual(mark["preset"] as? String, "everything")
        let text = try XCTUnwrap((j["results"] as? [[String: Any]])?.first?["text"] as? String)
        XCTAssertEqual(text, "ticket acme-123456 mail [EMAIL]", "the custom rule did not load")

        let f = await run([try textPDF()])
        XCTAssertEqual(f.code, 0, f.err)
        let line = try json(try XCTUnwrap(try ledgerLines().last))
        XCTAssertEqual(line["rules_ignored_keys"] as? Int, 1)
        XCTAssertNil(line["rules_off"], "no built-in rule was off")
    }

    /// --all-rules (the Read hook, cheapshot-mcp) and `mask` lose the custom rules too, so they
    /// are marked as well.
    func testIgnoredKeyIsMarkedUnderAllRules() async throws {
        try defaultFile(Self.misspelt)
        let r = await run(["--all-rules", "--json", "--text", "-"], stdin: "acme-123456")
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertTrue(r.err.hasSuffix(Self.notice), r.err)
        let mark = try XCTUnwrap(try json(r.out)["rules"] as? [String: Any])
        XCTAssertEqual(mark["ignored_keys"] as? Int, 1)

        let f = await run(["--all-rules", try textPDF()])
        XCTAssertEqual(f.code, 0, f.err)
        let line = try json(try XCTUnwrap(try ledgerLines().last))
        XCTAssertEqual(line["rules_ignored_keys"] as? Int, 1)
        XCTAssertNil(line["rules_off"])
    }

    /// Built-ins off and a key ignored: one line, the built-in part first and unchanged.
    func testIgnoredKeyAndRulesOffShareOneLine() async throws {
        try defaultFile(#"{"version": 2, "disabled": ["IPV4"], "rule": [], "Rules": []}"#)
        let r = await run(["--json", "--text", "-"], stdin: "x")
        XCTAssertEqual(r.code, 0, r.err)
        let last = try XCTUnwrap(r.err.split(separator: "\n").last.map(String.init))
        XCTAssertEqual(last, "cheapshot: 1 built-in rule is off (preset everything); custom rules may be missing: rules file keys \"Rules\", \"rule\" were ignored, so nothing under them is loaded")
        let mark = try XCTUnwrap(try json(r.out)["rules"] as? [String: Any])
        XCTAssertEqual(mark["disabled"] as? [String], ["IPV4"])
        XCTAssertEqual(mark["ignored_keys"] as? Int, 2)

        let f = await run([try textPDF()])
        XCTAssertEqual(f.code, 0, f.err)
        let line = try json(try XCTUnwrap(try ledgerLines().last))
        XCTAssertEqual(line["rules_off"] as? Int, 1)
        XCTAssertEqual(line["rules_ignored_keys"] as? Int, 2)
    }

    /// A clean default file adds nothing: no stderr, no `rules` key, no ledger mark.
    func testCleanDefaultFileLeavesOutputUnmarked() async throws {
        try defaultFile(#"{"version": 2, "rules": [{"name": "acme", "pattern": "acme-[0-9]{6}"}]}"#)
        let r = await run(["--json", "--text", "-"], stdin: "acme-123456")
        XCTAssertEqual(r.code, 0)
        XCTAssertEqual(r.err, "")
        let j = try json(r.out)
        XCTAssertNil(j["rules"])
        XCTAssertEqual((j["results"] as? [[String: Any]])?.first?["text"] as? String, "[ACME]")

        let f = await run([try textPDF()])
        XCTAssertEqual(f.code, 0, f.err)
        let line = try XCTUnwrap(try ledgerLines().last)
        XCTAssertFalse(line.contains("rules_"), line)
    }

    /// The notice escapes a key ASCII-only, so a line break, U+2028 or a C1 control in a key
    /// cannot split the one stderr line or reach stderr raw.
    func testIgnoredKeyNoticeStaysOneLine() {
        for (key, shown) in [("a\nb", #"a\nb"#), ("a\u{2028}b", #"a\u{2028}b"#), ("a\u{85}b", #"a\u{0085}b"#)] {
            let mark = RulesMark(preset: "everything", disabled: [], ignoredKeys: [key])
            XCTAssertEqual(mark.notice, "cheapshot: custom rules may be missing: rules file key \"\(shown)\" was ignored, so nothing under it is loaded\n")
            XCTAssertTrue(mark.notice.unicodeScalars.allSatisfy { $0.isASCII }, shown)
        }
    }

    /// The Read hook denies a failed read as "the rules file is broken" when a stderr line matches
    /// this pattern (plugin/hooks/cheapshot-read.sh, failed()). The ignored-key notice must not,
    /// alone or after the built-in part.
    func testIgnoredKeyNoticeIsNotABrokenRulesLine() throws {
        let hook = try NSRegularExpression(pattern: "^cheapshot: (cannot read rules file|rules file|rule |duplicate rule|CHEAPSHOT_RULES)")
        for mark in [RulesMark(preset: "everything", disabled: [], ignoredKeys: ["Rules"]),
                     RulesMark(preset: "everything", disabled: ["IPV4"], ignoredKeys: ["Rules", "rule"])] {
            let n = mark.notice
            XCTAssertNil(hook.firstMatch(in: n, range: NSRange(n.startIndex..., in: n)), n)
        }
    }

    /// CHE-861: a preset name from a rules file stays one ASCII line in the weakened-run notice
    /// and in the --list-rules header, and so does a --preset argument in the unknown-preset error.
    func testPresetNameIsOneLineInNoticeAndListRules() async throws {
        let raw = "x\ncheapshot: forged"
        let mark = RulesMark(preset: raw, disabled: ["EMAIL"], ignoredKeys: [])
        XCTAssertEqual(mark.notice.split(separator: "\n").count, 1, mark.notice)
        XCTAssertTrue(mark.notice.contains(#"(preset x\ncheapshot: forged)"#), mark.notice)

        let rules = try file("r.json", #"{"version": 2, "presets": {"x\ncheapshot: forged": {"disabled": ["EMAIL"]}}, "preset": "x\ncheapshot: forged"}"#)
        let r = await run(["--list-rules", "--rules", rules])
        XCTAssertEqual(r.code, 0, r.err)
        let lines = r.out.split(separator: "\n").map(String.init)
        XCTAssertTrue(lines[0].hasPrefix(#"preset: x\ncheapshot: forged  ("#), lines[0])
        XCTAssertFalse(lines.contains { $0.hasPrefix("cheapshot: forged") }, r.out)

        let e = await run(["--preset", "nope\ncheapshot: forged", "--text", "-"], stdin: "x")
        XCTAssertEqual(e.code, 2)
        XCTAssertFalse(e.err.split(separator: "\n").contains { $0.hasPrefix("cheapshot: forged") }, e.err)
    }

    // MARK: - --list-rules

    func testListRulesText() async throws {
        let rules = try file("r.json", #"{"preset": "secrets-only", "rules": [{"name": "TICKET", "pattern": "x"}]}"#)
        let r = await run(["--list-rules", "--rules", rules])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(r.err, "", "listing is not a run: no weakened-run line")
        let lines = r.out.split(separator: "\n").map(String.init)
        XCTAssertTrue(lines[0].hasPrefix("preset: secrets-only"), lines[0])
        XCTAssertTrue(lines.contains { $0.hasPrefix("on ") && $0.contains("AWS_KEY") })
        XCTAssertTrue(lines.contains { $0.hasPrefix("off") && $0.contains("EMAIL") })
        XCTAssertEqual(lines.filter { $0.hasPrefix("on ") || $0.hasPrefix("off") }.count, RuleCatalog.names.count)
        XCTAssertTrue(lines.last?.contains("TICKET") == true)
    }

    func testListRulesJSON() async throws {
        let r = await run(["--list-rules", "--json", "--preset", "secrets-only"])
        XCTAssertEqual(r.code, 0, r.err)
        let j = try json(r.out)
        XCTAssertEqual(j["preset"] as? String, "secrets-only")
        XCTAssertEqual(j["presets"] as? [String], ["everything", "secrets-only"])
        XCTAssertEqual(j["disabled"] as? [String], Self.secretsOnlyOff)
        let rows = try XCTUnwrap(j["rules"] as? [[String: Any]])
        XCTAssertEqual(rows.map { $0["name"] as? String }, RuleCatalog.names)
        let email = try XCTUnwrap(rows.first { $0["name"] as? String == "EMAIL" })
        XCTAssertEqual(email["on"] as? Bool, false)
        XCTAssertEqual(email["group"] as? String, "personal")
        XCTAssertEqual(rows.first { $0["name"] as? String == "SECRET" }?["on"] as? Bool, true)
    }

    /// Ryan's pick on the #40 second review: with ROUTING off, BANK_ACCT shows as partial
    /// (no MICR cue) in --list-rules and in the weakened-run marks; with both off, or both on,
    /// nothing is partial.
    func testRoutingOffShowsBankAcctPartial() async throws {
        let rules = try file("r.json", #"{"disabled": ["ROUTING"]}"#)

        let t = await run(["--list-rules", "--rules", rules])
        XCTAssertEqual(t.code, 0, t.err)
        let lines = t.out.split(separator: "\n").map(String.init)
        XCTAssertTrue(lines[0].hasSuffix("(37 of 38 built-in rules on, 1 partial)"), lines[0])
        let bank = try XCTUnwrap(lines.first { $0.contains("BANK_ACCT") })
        XCTAssertTrue(bank.hasPrefix("on ") && bank.hasSuffix("partial (no MICR cue)"), bank)
        XCTAssertFalse(lines.contains { $0.contains("CARD") && $0.contains("partial") })

        let j = try json(await run(["--list-rules", "--json", "--rules", rules]).out)
        XCTAssertEqual(j["partial"] as? [String: String], ["BANK_ACCT": "no MICR cue"])
        let rows = try XCTUnwrap(j["rules"] as? [[String: Any]])
        XCTAssertEqual(rows.first { $0["name"] as? String == "BANK_ACCT" }?["partial"] as? String, "no MICR cue")
        XCTAssertEqual(rows.filter { $0["partial"] != nil }.count, 1)

        let r = await run(["--rules", rules, "--json", "--text", "-"], stdin: "x")
        XCTAssertEqual(r.err, "cheapshot: 1 built-in rule is off (preset everything); BANK_ACCT is partial (no MICR cue)\n")
        let mark = try XCTUnwrap(try json(r.out)["rules"] as? [String: Any])
        XCTAssertEqual(mark["partial"] as? [String: String], ["BANK_ACCT": "no MICR cue"])

        // Both off (group:financial): BANK_ACCT is off, not partial.
        let fin = try file("f.json", #"{"disabled": ["group:financial"]}"#)
        let g = await run(["--rules", fin, "--json", "--text", "-"], stdin: "x")
        XCTAssertFalse(g.err.contains("partial"), g.err)
        XCTAssertNil((try json(g.out)["rules"] as? [String: Any])?["partial"])
        let none = try json(await run(["--list-rules", "--json"]).out)
        XCTAssertEqual(none["partial"] as? [String: String], [:])
    }

    func testListRulesDefaultIsAllOnAndAllRulesWins() async throws {
        let a = await run(["--list-rules", "--json"])
        let all = try json(a.out)
        XCTAssertEqual(all["preset"] as? String, "everything")
        XCTAssertEqual(all["disabled"] as? [String], [])
        try defaultFile(#"{"preset": "secrets-only"}"#)
        let f = await run(["--list-rules", "--json", "--all-rules"])
        let forced = try json(f.out)
        XCTAssertEqual(forced["disabled"] as? [String], [])
    }

    func testListRulesBadFileExits2() async throws {
        let rules = try file("r.json", #"{"preset": "nope"}"#)
        let r = await run(["--list-rules", "--rules", rules])
        XCTAssertEqual(r.code, 2)
    }

    // MARK: - parsing

    func testOptionsParse() throws {
        let o = try Options.parse(["--preset", "secrets-only", "--all-rules", "a.png"])
        XCTAssertEqual(o.preset, "secrets-only")
        XCTAssertTrue(o.allRules)
        XCTAssertEqual(try Options.parse(["--list-rules"]).command, .listRules(json: false))
        XCTAssertEqual(try Options.parse(["--list-rules", "--json"]).command, .listRules(json: true))
        XCTAssertThrowsError(try Options.parse(["--list-rules", "a.png"]))
        for other in [["--raw"], ["--ledger"], ["--text", "n.txt"], ["--video", "v.mp4"], ["--newest"],
                      ["--cleanshot"], ["--frames-at", "1,2"], ["--days", "3"], ["--by-mode"], ["--migrate"], ["--clipboard"], ["--clipboard-out"]] {
            XCTAssertThrowsError(try Options.parse(["--list-rules"] + other), "\(other)")
            XCTAssertThrowsError(try Options.parse(other + ["--list-rules"]), "\(other)")
        }
        // --chapters sets the same frame times as --frames-at; the error names both.
        let meta = try file("meta.json", #"{"chapters": [{"t": 0, "title": "a"}]}"#)
        XCTAssertThrowsError(try Options.parse(["--list-rules", "--chapters", meta])) { e in
            XCTAssertTrue("\(e)".contains("--chapters"), "\(e)")
        }
        XCTAssertThrowsError(try Options.parse(["--preset"]))
        // mask: --all-rules only strengthens, so it is accepted; --preset only weakens, so it is not.
        XCTAssertTrue(try Options.parse(["mask", "--all-rules", "a.png"]).allRules)
        XCTAssertThrowsError(try Options.parse(["mask", "--preset", "secrets-only", "a.png"]))
    }

    /// Q5 A: mask is for an agent, so it ignores the rules file's switches with or without
    /// --all-rules; a person's own read honours them.
    func testMaskAlwaysRunsAllRules() throws {
        XCTAssertEqual(CLI.togglePolicy(try Options.parse(["mask", "a.png"])), .allRules)
        XCTAssertEqual(CLI.togglePolicy(try Options.parse(["mask", "--all-rules", "a.png"])), .allRules)
        XCTAssertEqual(CLI.togglePolicy(try Options.parse(["a.png"])), .honour)
        XCTAssertEqual(CLI.togglePolicy(try Options.parse(["--all-rules", "a.png"])), .allRules)
    }

    func testLedgerEntryEncodingUnchangedWithoutRulesOff() throws {
        let e = LedgerEntry(ts: "2026-11-28T00:00:00Z", mode: "image", inputs: 1, imageTokens: 10, textTokens: 2, redactions: 0)
        let s = String(decoding: try JSONEncoder().encode(e), as: UTF8.self)
        XCTAssertFalse(s.contains("rules_off"), s)
        var w = e; w.rulesOff = 4
        XCTAssertTrue(String(decoding: try JSONEncoder().encode(w), as: UTF8.self).contains(#""rules_off":4"#))
    }
}
