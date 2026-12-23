// Swift. CHE-816: OCR reads one text row as two or more boxes, and the built-in rules match
// inside one line only, so a key in one box and its value in the box beside it leaked
// (`export API_KEY=` | `Zq7mW2xK9pLt`). `RowRedaction` reads boxes on one row together after
// the page pass. Every box here is 16 px tall; `|` in a comment marks a line break.
//
// Secret-shaped values are joined from two halves at runtime (as in PipelineBandsGuardTests),
// so no whole fake secret sits in this file.
import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import CheapshotPortable

final class RowRedactionTests: XCTestCase {
    // Swift: the fake values, each built from two halves.
    static let apiValue = "Zq7mW2" + "xK9pLt"
    static let password = "hunter" + "2xyz"
    static let tokenValue = "Qw8rT5" + "yU3iOp"
    static let secretValue = "Mn4bV7" + "cX1zLk"
    static let bearerValue = "abcdefghijklmnop" + "qrstuvwxyz012345"
    static let shortToken = "abcdef" + "123456"

    /// One OCR box: text, left edge, top, width; 16 px tall unless `h` says otherwise.
    func L(_ t: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, h: CGFloat = 16) -> OCRLine {
        OCRLine(text: t, bbox: CGRect(x: x, y: y, width: w, height: h), confidence: 1)
    }

    /// The text path with the row pass: layout, then `RowRedaction`.
    func rows(_ boxes: [OCRLine], redactor: Redactor = Redactor()) -> (text: String, report: RedactionReport) {
        RowRedaction.redact(Layout.render(boxes), with: redactor)
    }

    /// Main's text path: layout, then one redaction of the laid-out text.
    func main(_ boxes: [OCRLine], redactor: Redactor = Redactor()) -> (text: String, report: RedactionReport) {
        redactor.redact(Layout.text(Layout.render(boxes)))
    }

    func lines(_ text: String) -> [String] { text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) }

    // MARK: - the repros

    func testKeyValueSplitOnOneRow() {
        let out = rows([L("export API_KEY=", 40, 408, 220), L(Self.apiValue + " # prod", 270, 408, 160)])
        XCTAssertEqual(lines(out.text), ["export API_KEY=", "[SECRET] # prod"])
        XCTAssertEqual(out.report.counts, ["SECRET": 1])
    }

    func testPasswordColonSplit() {
        let out = rows([L("password:", 40, 408, 100), L(Self.password, 150, 409, 120)])
        XCTAssertEqual(lines(out.text), ["password:", "[SECRET]"])
        XCTAssertEqual(out.report.counts, ["SECRET": 1])
    }

    func testTokenEqualsSplit() {
        let out = rows([L("token =", 40, 408, 100), L(Self.tokenValue, 150, 407, 120)])
        XCTAssertFalse(out.text.contains(Self.tokenValue), out.text)
        XCTAssertEqual(out.report.counts, ["SECRET": 1])
    }

    func testThreeBoxFuzzRow() {
        let out = rows([L("secret", 40, 100, 60), L("=", 110, 100, 10), L(Self.secretValue + " # dev key", 130, 100, 220)])
        XCTAssertEqual(lines(out.text), ["secret", "=", "[SECRET] # dev key"])
        XCTAssertEqual(out.report.counts, ["SECRET": 1])
    }

    /// y 407 and 409 fall in two quantized rows of `readingOrder`, so the value sorts first.
    /// The row test is shared height, not the quantized row, so the pair is still read together.
    func testRowStraddlesQuantizedRows() {
        let out = rows([L(Self.apiValue, 270, 407, 120), L("export API_KEY=", 40, 409, 220)])
        XCTAssertEqual(lines(out.text), ["[SECRET]", "export API_KEY="])
        XCTAssertEqual(out.report.counts, ["SECRET": 1])
    }

    func testTwoSecretsOneRow() {
        let out = rows([L("token:", 40, 100, 60), L(Self.shortToken, 110, 100, 100),
                        L("password:", 230, 100, 90), L(Self.password, 330, 100, 100)])
        XCTAssertEqual(lines(out.text), ["token:", "[SECRET]", "password:", "[SECRET]"])
        XCTAssertEqual(out.report.counts, ["SECRET": 2])
    }

    /// The joined hit takes the space between the boxes. No box is left empty: the token that
    /// took the space is written in each box it covers and counted once, so the line count and
    /// every slot stay and the banded-read guard can lay each line over its raw text (Fable F6).
    func testSwallowedSeparator() {
        let out = rows([L("Authorization: Bearer", 40, 100, 200), L(Self.bearerValue, 250, 100, 300)])
        XCTAssertEqual(lines(out.text), ["Authorization: [BEARER]", "[BEARER]"])
        XCTAssertEqual(out.report.counts, ["BEARER": 1])
    }

    /// Three boxes, the hit taking the second separator: the middle box starts the hit, so it
    /// prints the token, and the last box prints it again; no line is empty.
    func testSwallowedSeparatorThreeBoxes() {
        let out = rows([L("Authorization:", 40, 100, 120), L("Bearer", 170, 100, 60), L(Self.bearerValue, 240, 100, 300)])
        XCTAssertFalse(out.text.contains(Self.bearerValue), out.text)
        XCTAssertFalse(lines(out.text).contains(""), out.text)
        XCTAssertEqual(lines(out.text).count, 3)
    }

    // MARK: - no over-redaction

    func testNoOverRedaction() {
        let cases: [[OCRLine]] = [
            [L("token usage this month", 40, 100, 200), L("1234567890123456", 260, 100, 160)],
            [L("Password", 40, 100, 80), L("Remember me", 140, 100, 100)],
            [L("user: bob@example.com", 40, 100, 200), L("password: " + Self.password, 260, 100, 200)],
        ]
        for c in cases {
            let got = rows(c), want = main(c)
            XCTAssertEqual(got.text, want.text)
            XCTAssertEqual(got.report, want.report)
        }
    }

    /// Unkeyed rules (CARD, PHONE, ROUTING, BANK_ACCT cued by a `[ROUTING]` token) never fire
    /// across table cells: a row of numbers prints exactly as main prints it (Fable F2).
    func testNumericCellsPrintAsMain() {
        let cases: [[OCRLine]] = [
            [L("398", 80, 100, 24), L("612", 120, 100, 24), L("3004", 160, 100, 32)],
            [L("4111", 40, 100, 32), L("1111", 88, 100, 32), L("1111", 136, 100, 32), L("1111", 184, 100, 32)],
            [L("021000021", 40, 100, 72), L("123456789", 128, 100, 72)],
            [L("40001234", 40, 100, 64), L("12345678", 120, 100, 64)],
            [L("Qty 212", 40, 100, 56), L("555", 112, 100, 24), L("0198", 152, 100, 32)],
            [L("Mon", 40, 100, 24), L("415", 80, 100, 24), L("555", 120, 100, 24), L("2671", 160, 100, 32),
             L("Tue", 40, 120, 24), L("398", 80, 120, 24), L("612", 120, 120, 24), L("3004", 160, 120, 32),
             L("Wed", 40, 140, 24), L("402", 80, 140, 24), L("587", 120, 140, 24), L("2890", 160, 140, 32)],
        ]
        for c in cases {
            let got = rows(c), want = main(c)
            XCTAssertEqual(got.text, want.text, c.map(\.text).joined(separator: " | "))
            XCTAssertEqual(got.report, want.report, c.map(\.text).joined(separator: " | "))
        }
    }

    /// BANK_ACCT's word cue is a key: `Account number` beside the number still joins.
    func testAccountWordCueJoins() {
        let out = rows([L("Account number", 40, 100, 120), L("12345678", 170, 100, 64)])
        XCTAssertEqual(lines(out.text), ["Account number", "[BANK_ACCT]"])
        XCTAssertEqual(out.report.counts, ["BANK_ACCT": 1])
    }

    // MARK: - row geometry (Fable F5)

    /// Boxes that overlap by 2 px in x are still two boxes side by side.
    func testSmallOverlapJoins() {
        let out = rows([L("password:", 40, 100, 100), L(Self.password, 138, 100, 120)])
        XCTAssertEqual(lines(out.text), ["password:", "[SECRET]"])
    }

    /// A tilted row (tops 400, 407, 414): each box shares the row with the one before it.
    func testTiltedRowJoins() {
        let out = rows([L("user: bob", 40, 400, 90), L("password:", 140, 407, 90), L(Self.password, 240, 414, 100)])
        XCTAssertFalse(out.text.contains(Self.password), out.text)
        XCTAssertEqual(out.report.counts, ["SECRET": 1])
    }

    /// A 36 px label beside a 16 px value: the row test is against the smaller box.
    func testTallLabelJoins() {
        let out = rows([L("Password:", 40, 90, 160, h: 36), L(Self.password, 220, 102, 100)])
        XCTAssertFalse(out.text.contains(Self.password), out.text)
    }

    /// Key at y 409, value at y 407, and a box of the line above (y 393) that sorts between them
    /// in reading order: the row still finds its own neighbour, and the line above is left alone.
    func testInterleavedLineAboveJoins() {
        let c = [L("export API_KEY=", 40, 409, 220), L(Self.apiValue, 270, 407, 120), L("unrelated line above", 300, 393, 150)]
        let out = rows(c)
        XCTAssertFalse(out.text.contains(Self.apiValue), out.text)
        XCTAssertTrue(lines(out.text).contains("unrelated line above"), out.text)
        XCTAssertEqual(out.report.counts, ["SECRET": 1])
    }

    /// Two columns, keys at x 40 and values at x 400: never neighbours in reading order, so the
    /// row pass joins nothing across the gap. The reading of field names after it
    /// (RowRedaction+Labels.swift) hides each value, in the printed text only.
    func testColumnsAreReadByTheFieldNamesNotTheRowPass() {
        let c = [L("password:", 40, 100, 90), L("token:", 40, 120, 60), L("secret:", 40, 140, 70),
                 L(Self.password, 400, 100, 100), L(Self.tokenValue, 400, 120, 110), L(Self.secretValue, 400, 140, 110)]
        let got = RowRedaction.readings(Layout.render(c), with: Redactor()), want = main(c)
        XCTAssertEqual(got.plain.text, want.text)
        XCTAssertEqual(got.plain.report, want.report)
        for value in [Self.password, Self.tokenValue, Self.secretValue] { XCTAssertFalse(got.crossed.text.contains(value)) }
        XCTAssertEqual(got.crossed.report.counts, ["SECRET": 3])
    }

    /// A fenced line and an unfenced box on its row have the ``` slot between them. The crossing
    /// pass steps over it (CHE-864), and with nothing to hide the text is main's: the fences stay
    /// where the layout put them. The leak this fixes is pinned in RowRedactionFenceTests.
    func testFenceSlotKeepsLayout() {
        let c = [L("let a = b + c;", 40, 100, 140), L("let d = e + f;", 40, 120, 140), L("let g = h + i;", 40, 140, 140),
                 L("password:", 400, 140, 100)]
        let rendered = Layout.render(c)
        XCTAssertEqual(rendered.map(\.fenced), [true, true, true, false], "fixture: three fenced lines, one unfenced")
        let got = rows(c), want = main(c)
        XCTAssertEqual(got.text, want.text)
        XCTAssertEqual(lines(got.text).filter { $0 == "```" }.count, 2)
    }

    /// A custom rule that takes a line break still runs on the page pass as on main; when it
    /// eats the newline the slots no longer line up and the row pass stands aside.
    func testCustomCrossLineRuleStillHits() throws {
        let rule = try RuleFile.parse(try JSONSerialization.data(withJSONObject: [["name": "CROSS", "pattern": #"API_KEY=\n\S+"#]]))
        let r = Redactor(customRules: rule)
        let c = [L("API_KEY=", 40, 100, 80), L(Self.apiValue, 40, 120, 120)]
        let got = rows(c, redactor: r), want = main(c, redactor: r)
        XCTAssertEqual(got.text, want.text)
        XCTAssertEqual(got.report, want.report)
        XCTAssertFalse(got.text.contains(Self.apiValue))
    }

    /// A custom rule's hit that takes a line break turns the row pass off only for the stretch
    /// between nil slots it sits in (Fable F4): the row after the blank line is still joined.
    func testCrossLineRuleOnlyOffForItsStretch() throws {
        let rule = try RuleFile.parse(try JSONSerialization.data(withJSONObject: [["name": "CROSS", "pattern": #"BEGIN-X\n\S+"#]]))
        let r = Redactor(customRules: rule)
        let b = { (x: CGFloat, y: CGFloat, w: CGFloat) in CGRect(x: x, y: y, width: w, height: 16) }
        let text = "BEGIN-X\npayload1234\n\npassword:\n" + Self.password
        let out = RowRedaction.redact(text, boxes: [b(40, 40, 80), b(40, 60, 100), nil, b(40, 100, 100), b(150, 100, 120)], with: r)
        let page = r.redact(text)
        XCTAssertFalse(out.text.contains(Self.password), out.text)
        XCTAssertTrue(out.text.hasPrefix(lines(page.text).prefix(2).joined(separator: "\n")), "the custom hit's stretch is the page pass's: \(out.text)")
        XCTAssertEqual(out.report.counts["SECRET"], 1)
        XCTAssertEqual(out.report.counts["CROSS"], page.report.counts["CROSS"])
    }

    // MARK: - the document form

    /// The text-and-boxes form (what a PDF uses): nil slots (markers, blanks) break a row; a fence
    /// slot does too unless the caller names it in `fences` (RowRedactionFenceTests).
    func testNilSlotBreaksRow() {
        let b = CGRect(x: 40, y: 100, width: 100, height: 16), v = CGRect(x: 150, y: 100, width: 120, height: 16)
        let joined = RowRedaction.redact("password:\n" + Self.password, boxes: [b, v], with: Redactor())
        XCTAssertEqual(lines(joined.text), ["password:", "[SECRET]"])
        let apart = RowRedaction.redact("password:\n\n" + Self.password, boxes: [b, nil, v], with: Redactor())
        XCTAssertEqual(lines(apart.text), ["password:", "", Self.password], "a nil slot between them: no join")
    }

    // MARK: - Neon review N1 (alternates pass and stretches)

    /// The document form with alternates: `text` lines over `boxes`, plus the readings a banded
    /// read set aside.
    func alt(_ text: String, _ boxes: [CGRect?], _ alternates: [OCRLine], redactor: Redactor = Redactor()) -> (text: String, report: RedactionReport) {
        RowRedaction.redact(text, boxes: boxes, alternates: alternates, with: redactor)
    }
    func R(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, h: CGFloat = 16) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }

    /// N1-1: the alternate's redaction keeps a literal (".") that also sits inside the hidden
    /// value; the hidden run must still be found, so the page box under it is redacted.
    func testAlternateTrailingLiteralInsideValue() {
        let value = "v1." + "secret_99."
        let out = alt("export\n" + value, [R(40, 400, 60), R(180, 400, 110)], [L("API_KEY=" + value, 110, 400, 180)])
        XCTAssertFalse(out.text.contains("secret_99"), out.text)
        // Neon's other input: IPV4 keeps the trailing "." and the address holds dots too. The
        // page split the address into two boxes, so no page box alone shows a whole address.
        let ip = alt("Server 10.0\n.0.1.", [R(40, 400, 90), R(132, 400, 40)], [L("Server 10.0.0.1.", 40, 400, 132)])
        XCTAssertFalse(ip.text.contains("10.0") || ip.text.contains(".0.1"), ip.text)
        XCTAssertEqual(ip.report.counts, ["IPV4": 1])
    }

    /// N1-2: a wide alternate whose text sits unevenly across its width (wide gaps between
    /// columns): the page box that holds the hidden value as read is redacted even when the
    /// even-width estimate puts the value elsewhere (x 150 to 282 here; the box is at 425).
    /// Neon's input used `pw=`, which no rule reads as a key, so that one prints as main.
    func testWideAlternateValueFarFromEstimate() {
        let tail = "very long description text that takes many characters here"
        let text = "a\n" + Self.password + "\n" + tail, boxes = [R(40, 400, 12), R(425, 400, 75), R(520, 400, 400)]
        let out = alt(text, boxes, [L("a password=" + Self.password + " " + tail, 40, 400, 880)])
        XCTAssertFalse(out.text.contains(Self.password), out.text)
        XCTAssertEqual(out.report.counts, ["SECRET": 1])
        let neon = alt(text, boxes, [L("a pw=" + Self.password + " " + tail, 40, 400, 880)])
        XCTAssertEqual(neon.text, Redactor().redact(text).text, "no rule reads pw= as a key")
    }

    /// N1-3: a stretch the cross-line hit skipped must not be taken for a later stretch with the
    /// same text; the later same-row pair is joined in its own place.
    func testSkippedStretchNotTakenForLaterOne() throws {
        let rule = try RuleFile.parse(try JSONSerialization.data(withJSONObject: [["name": "CROSS", "pattern": #"BEGIN-X\n\S+"#]]))
        let r = Redactor(customRules: rule)
        let raw = ["```", "password:", Self.password, "BEGIN-X", "payload1234", "```", "password:", Self.password]
        let boxes: [CGRect?] = [nil, R(40, 100, 100), R(40, 120, 120), R(40, 140, 80), R(40, 160, 100), nil, R(40, 200, 100), R(150, 200, 120)]
        let out = alt(raw.joined(separator: "\n"), boxes, [], redactor: r)
        XCTAssertEqual(lines(out.text), ["```", "password:", Self.password, "[CROSS]", "```", "password:", "[SECRET]"])
    }

    /// N1-4 (1): a beside box gets the token of a hit that took the separator after the
    /// alternate; that hit is counted once, not zero times.
    func testAlternateThenBesideCountsHit() {
        let value = "abcdefghijklmnop" + "1234567890"
        let out = alt("Header\n" + value, [R(40, 400, 60), R(160, 400, 300)], [L("Header Bearer", 40, 400, 110)])
        XCTAssertEqual(lines(out.text), ["Header", "[BEARER]"])
        XCTAssertEqual(out.report.counts, ["BEARER": 1])
    }

    /// N1-4 (2): a beside box before the alternate and a page box under it both print one
    /// hit's token; it is counted once.
    func testBesideThenAlternateCountsHitOnce() {
        let value = "abcdefghijklmnop" + "1234567890"
        let out = alt("Bearer\n" + value, [R(40, 400, 60), R(110, 410, 300)], [L(value, 110, 404, 300)])
        XCTAssertFalse(out.text.contains(value), out.text)
        XCTAssertEqual(out.report.counts, ["BEARER": 1])
    }

    /// N1-5: a tall alternate beside two stacked rows joins at most one of them.
    func testTallAlternateJoinsOneStackedRow() {
        let text = "foo\n12345678", boxes = [R(160, 92, 80), R(160, 110, 80)]
        let out = alt(text, boxes, [L("Account", 40, 90, 100, h: 36)])
        XCTAssertEqual(out.text, Redactor().redact(text).text)
        XCTAssertEqual(out.report.counts, [:])
    }

    /// N1-6: a hit that took the separator right after an earlier token: each box gets the
    /// token that covers its own text.
    func testCutAfterAdjacentToken() {
        let parts = ["[TAG]Bearer", "abcdefghijklmnop" + "1234567890"]
        let got = RowRedaction.cut("[TAG][BEARER]", like: parts, names: ["TAG", "BEARER"])
        XCTAssertEqual(got.map(\.text), ["[TAG][BEARER]", "[BEARER]"])
    }

    // MARK: - the golden cases, split into word boxes

    /// Every golden line of two or more words, each word its own box on one row: the row pass
    /// must hide what the keyed rules (`RowRedaction.keyedRules`) hide in the whole line. A word
    /// of six or more characters that both the whole line and the keyed rules alone take out,
    /// and that still shows, is a leak, unless it is all letters once its end punctuation is
    /// trimmed: a keyword such as `Bearer` that a whole-line token swallowed with its value is not
    /// a secret, and the row pass may leave it beside a narrower token. Shape rules (a phone
    /// number, a MICR line, an IPv6 address split at `::`) see each word alone, as on main, so
    /// their splits are not counted here (Fable F2: numeric tables print as main).
    func testGoldenLinesSplitByWord() throws {
        let root = try XCTUnwrap(Bundle.module.url(forResource: "Golden", withExtension: nil))
        let dir = root.appendingPathComponent("cases")
        let r = Redactor()
        let keyedOnly = Redactor(rules: Rule.builtin.filter { RowRedaction.keyedRules.contains($0.name) })
        var n = 0, mainShown = 0
        var shown: [String] = []
        for name in try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() where name.hasSuffix(".txt") {
            let s = GoldenTests.assemble(try String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8))
            for raw in s.split(separator: "\n") {
                let words = raw.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
                guard words.count >= 2, words.count <= 40 else { continue }
                let line = words.joined(separator: " ")
                // What the whole line keeps, or the keyed rules alone keep: any word in neither
                // was hidden by a keyed rule.
                let kept = Set(r.redact(line).text.split(separator: " ").map(String.init))
                    .union(keyedOnly.redact(line).text.split(separator: " ").map(String.init))
                var x: CGFloat = 0
                let boxes = words.map { w -> OCRLine in
                    defer { x += CGFloat(w.count) * 8 + 8 }
                    return L(w, x, 100, CGFloat(w.count) * 8)
                }
                func leaks(_ text: String) -> Bool {
                    text.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
                        .contains { w in
                            let core = w.trimmingCharacters(in: .punctuationCharacters)
                            return words.contains(w) && !kept.contains(w) && w.count >= 6 && !core.allSatisfy(\.isLetter)
                        }
                }
                n += 1
                if leaks(main(boxes).text) { mainShown += 1 }
                if leaks(rows(boxes).text) { shown.append("\(name): \(line)") }
            }
        }
        XCTAssertGreaterThan(n, 100, "fixture: the golden cases give enough lines")
        XCTAssertGreaterThan(mainShown, 20, "fixture: main leaks many of these when split (\(mainShown) of \(n))")
        XCTAssertEqual(shown.count, 0, "lines that still show what the whole line hides:\n" + shown.joined(separator: "\n"))
    }

    /// PR #294 bot review: a custom rule named like a builtin never joins boxes.
    func testCustomRuleWithBuiltinNameDoesNotJoin() {
        let custom = Rule(name: "SECRET", pattern: #"\d{4} \d{4}"#)
        var keyed = RowRedaction.Keyed(Redactor(rules: [custom] + Rule.builtin))
        XCTAssertEqual(keyed.redact("398 3004 1182"), "398 3004 1182")
        XCTAssertNotEqual(keyed.redact("export API_KEY= Zq7mW2xK9pLt"), "export API_KEY= Zq7mW2xK9pLt")
    }
}
