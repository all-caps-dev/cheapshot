// Swift. CHE-198: pins for two `--json` line shapes that had no test.
//
// 1. A custom rule that matches a `--- page N ---` marker. `Pipeline.redactPages` redacts the
//    document text (where the marker is a token) but rebuilds the page markers from `page.n`
//    when it checks the lines, so the rebuild never equals the redacted text and every line of
//    every page is withheld (CHE-143-followups item 4).
// 2. A custom rule named REDACTED. Its replacement is `[REDACTED]`, the same string
//    `Pipeline.withheldLineText` uses, so a kept line can be indistinguishable from a withheld
//    one in the line array (CHE-142). In the pinned fixture the plain sibling lines show the page
//    was not replaced by `Pipeline.withheld`; a page where every line redacts to `[REDACTED]`
//    would look the same either way, and no check here can tell those apart.
//
// These tests pin today's behaviour. They are not a fix: no file under Sources changes here.
// The one pin that asserts the item 4 fix rather than today's behaviour is guarded by
// CHEAPSHOT_PIN_GAPS and named in docs/analysis/withhold-page-marker-pins.md.
//
// Rules come from RuleFile.parse, which is what --rules produces. Secret-shaped strings are
// joined at runtime from parts around a marker (the same marker as GoldenTests.joinMarker), so
// no whole fake secret sits in this file.
import XCTest
import Foundation
import CoreGraphics
@testable import CheapshotCore

final class RedactLinesPageMarkerPinTests: XCTestCase {
    /// Same value as GoldenTests.joinMarker, which lives in another test target.
    static let joinMarker = "\u{27E6}\u{27E7}"
    static func assemble(_ raw: String) -> String { raw.replacingOccurrences(of: joinMarker, with: "") }

    static let hex = assemble("b1946ac924" + joinMarker + "92d2347f2a")
    static let fakeMail = assemble("jane.doe" + joinMarker + "@example.com")

    /// A custom rule that matches page 1's marker only. Redaction leaves the body lines alone;
    /// the marker becomes `[PAGEMARK]` in the document text.
    func markerRedactor() throws -> Redactor {
        Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: [
            ["name": "PAGEMARK", "pattern": "--- page 1 ---"],
        ])))
    }

    /// The control: the same rule, but its match eats the newline after the marker. The marker
    /// positions no longer line up, so the all-lines withhold must stay.
    func markerEaterRedactor() throws -> Redactor {
        Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: [
            ["name": "PAGEMARK", "pattern": #"--- page 1 ---\n"#],
        ])))
    }

    /// A rule named REDACTED, whose replacement is the withheld line constant.
    func redactedNameRedactor() throws -> Redactor {
        Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: [
            ["name": "REDACTED", "pattern": "[0-9a-f]{20}"],
        ])))
    }

    /// Distinct non-zero boxes and varied confidence, so nothing passes by default. The second
    /// line of every page is fenced, so every fixture carries one fenced line and the geometry
    /// check proves `fenced` survives a withhold.
    func lines(_ texts: [String]) -> [RenderedLine] {
        texts.enumerated().map { i, t in
            RenderedLine(n: i + 1, text: t,
                         bbox: CGRect(x: 3.5 + Double(i), y: 10 + 18 * Double(i), width: 120 + Double(i), height: 16),
                         confidence: i == 1 ? 0.42 : 0.9, fenced: i == 1)
        }
    }

    func document(_ pages: [[String]]) -> PDFDocumentResult {
        PDFDocumentResult(path: "x.pdf", sha256: "", pageCount: pages.count,
                          pages: pages.enumerated().map { i, texts in
                              PDFPageResult(n: i + 1, lane: .text, lines: lines(texts), width: 10, height: 10)
                          })
    }

    func assertGeometryKept(_ out: [RenderedLine], _ input: [RenderedLine], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(out.map(\.n), input.map(\.n), file: file, line: line)
        XCTAssertEqual(out.map(\.bbox), input.map(\.bbox), file: file, line: line)
        XCTAssertEqual(out.map(\.confidence), input.map(\.confidence), file: file, line: line)
        XCTAssertEqual(out.map(\.fenced), input.map(\.fenced), file: file, line: line)
    }

    // MARK: - a rule that matches a page marker

    func testTwoPageDocumentWithMarkerRuleWithholdsEveryLine() throws {
        let r = try markerRedactor()
        let doc = document([["intro one", "mail \(Self.fakeMail)"],
                            ["second page", "closing"]])
        let text = Pipeline.redact(PDFSource.text(of: doc), with: .redact(r))
        XCTAssertEqual(text.report.counts["PAGEMARK"], 1, "fixture: the marker rule must fire: \(text.text)")
        XCTAssertFalse(text.text.contains("--- page 1 ---"), "fixture: the redacted text must not hold the original marker")
        XCTAssertFalse(text.text.contains(Self.fakeMail), "fixture: the redacted text must hide the address")
        let out = Pipeline.redactPages(doc, matching: text.text, with: .redact(r))
        XCTAssertEqual(out.pages.count, 2)
        let all = out.pages.flatMap(\.lines)
        XCTAssertEqual(all.count, 4)
        XCTAssertEqual(all.map(\.text), Array(repeating: Pipeline.withheldLineText, count: all.count),
                       "a marker rule withholds every line of every page today")
        XCTAssertFalse(all.contains { $0.text.contains(Self.fakeMail) }, "address leaked: \(all.map(\.text))")
        XCTAssertFalse(all.contains { $0.text.contains("--- page 1 ---") }, "the marker leaked into a line")
        for (o, i) in zip(out.pages, doc.pages) { assertGeometryKept(o.lines, i.lines) }
    }

    func testThreePageDocumentWithMarkerRuleWithholdsEveryLine() throws {
        let r = try markerRedactor()
        let doc = document([["intro one", "first page body"],
                            ["mail \(Self.fakeMail)", "second page body"],
                            ["third page", "closing"]])
        let text = Pipeline.redact(PDFSource.text(of: doc), with: .redact(r))
        XCTAssertEqual(text.report.counts["PAGEMARK"], 1, "fixture: the marker rule must fire: \(text.text)")
        XCTAssertFalse(text.text.contains("--- page 1 ---"), "fixture: the redacted text must not hold the original marker")
        XCTAssertFalse(text.text.contains(Self.fakeMail), "fixture: the redacted text must hide the address")
        let out = Pipeline.redactPages(doc, matching: text.text, with: .redact(r))
        XCTAssertEqual(out.pages.count, 3)
        let all = out.pages.flatMap(\.lines)
        XCTAssertEqual(all.count, 6)
        XCTAssertEqual(all.map(\.text), Array(repeating: Pipeline.withheldLineText, count: all.count),
                       "a marker rule withholds every line of every page today")
        XCTAssertFalse(all.contains { $0.text.contains(Self.fakeMail) }, "address leaked: \(all.map(\.text))")
        XCTAssertFalse(all.contains { $0.text.contains("--- page 1 ---") }, "the marker leaked into a line")
        for (o, i) in zip(out.pages, doc.pages) { assertGeometryKept(o.lines, i.lines) }
    }

    func testMarkerRuleThatEatsTheNewlineWithholdsEveryLine() throws {
        let r = try markerEaterRedactor()
        let doc = document([["intro one", "mail \(Self.fakeMail)"],
                            ["second page", "closing"]])
        let text = Pipeline.redact(PDFSource.text(of: doc), with: .redact(r))
        XCTAssertEqual(text.report.counts["PAGEMARK"], 1, "fixture: the marker rule must fire: \(text.text)")
        XCTAssertFalse(text.text.contains("--- page 1 ---"), "fixture: the redacted text must not hold the original marker")
        let out = Pipeline.redactPages(doc, matching: text.text, with: .redact(r))
        let all = out.pages.flatMap(\.lines)
        XCTAssertEqual(all.count, 4)
        // Invariant, must hold after item 4 too: page 1, whose marker line the match merged, stays
        // fully withheld, and none of its text reaches a kept line.
        XCTAssertEqual(out.pages.first?.lines.map(\.text), Array(repeating: Pipeline.withheldLineText, count: 2),
                       "page 1 must stay fully withheld when the rule eats its marker's newline")
        XCTAssertFalse(all.contains { $0.text.contains(Self.fakeMail) || $0.text.contains("intro one") },
                       "page 1 text leaked: \(all.map(\.text))")
        // Today's behaviour, expected to change with item 4: page 2 has no hit and is withheld too.
        XCTAssertEqual(out.pages.last?.lines.map(\.text), Array(repeating: Pipeline.withheldLineText, count: 2),
                       "today page 2 is withheld as well; an item 4 fix may keep it")
        for (o, i) in zip(out.pages, doc.pages) { assertGeometryKept(o.lines, i.lines) }
    }

    /// A marker rule that also eats page 1's first body line. In the redacted `text` that line is
    /// gone, so any kept copy of it in the line array would show text the document view hides
    /// (the CHE-132 invariant). This holds today and must still hold after item 4 is fixed: the
    /// token never reaches a kept line and page 1 stays fully withheld. Not skipped, because a
    /// fix that falls back to per-page `redactLines` output, or drops the rebuild check when a
    /// rule touches a marker, would break it.
    func testMarkerRuleThatEatsABodyLineNeverKeepsThatLine() throws {
        let token = "zebra-7731"
        let r = Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: [
            ["name": "PAGEMARK", "pattern": #"--- page 1 ---\n[^\n]*"#],
        ])))
        let doc = document([["\(token) intro", "first page body"],
                            ["second page", "closing"]])
        let text = Pipeline.redact(PDFSource.text(of: doc), with: .redact(r))
        XCTAssertEqual(text.report.counts["PAGEMARK"], 1, "fixture: the marker rule must fire: \(text.text)")
        XCTAssertFalse(text.text.contains(token), "fixture: the redacted text must hide page 1's first line")
        let out = Pipeline.redactPages(doc, matching: text.text, with: .redact(r))
        let all = out.pages.flatMap(\.lines)
        XCTAssertFalse(all.contains { $0.text.contains(token) }, "a line the document text hides was kept: \(all.map(\.text))")
        XCTAssertEqual(out.pages[0].lines.map(\.text), Array(repeating: Pipeline.withheldLineText, count: 2),
                       "page 1 must stay fully withheld")
        for (o, i) in zip(out.pages, doc.pages) { assertGeometryKept(o.lines, i.lines) }
    }

    // MARK: - a custom rule named REDACTED

    func testRuleNamedRedactedCanKeepALineThatReadsAsTheWithheldMarker() throws {
        let r = try redactedNameRedactor()
        let doc = document([["intro", Self.hex, "outro"]])
        let text = Pipeline.redact(PDFSource.text(of: doc), with: .redact(r))
        XCTAssertEqual(text.report.counts["REDACTED"], 1, "fixture: the REDACTED rule must fire: \(text.text)")
        XCTAssertFalse(text.text.contains(Self.hex), "fixture: the redacted text must hide the hex")
        XCTAssertTrue(text.text.contains(Pipeline.withheldLineText), "fixture: the token must read as the withheld constant")
        let out = Pipeline.redactPages(doc, matching: text.text, with: .redact(r))
        let page = out.pages[0].lines
        // The middle line is kept and reads exactly as a withheld line. "intro" and "outro" show
        // the page was not replaced by `withheld`; the rebuild check proves the kept lines equal
        // the redacted text. If every line redacted to `[REDACTED]`, neither would tell them apart.
        XCTAssertEqual(page.map(\.text), ["intro", Pipeline.withheldLineText, "outro"])
        XCTAssertEqual(PDFSource.text(of: out), text.text, "the kept lines must rebuild the redacted text exactly")
        XCTAssertFalse(page.contains { $0.text.contains(Self.hex) }, "hex leaked: \(page.map(\.text))")
        assertGeometryKept(page, doc.pages[0].lines)
    }

    // MARK: - the item 4 gap pin

    /// This pin asserts the item 4 fix, so it fails on main and is skipped by default. Set
    /// CHEAPSHOT_PIN_GAPS=1 to run it and see the gap.
    func testMarkerRuleKeepsBodyLinesFromTheRedactedText() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CHEAPSHOT_PIN_GAPS"] == "1",
                          "item 4 is not fixed on main: a marker rule withholds every line; set CHEAPSHOT_PIN_GAPS=1 to run this pin")
        let r = try markerRedactor()
        let doc = document([["intro one", "mail \(Self.fakeMail)"],
                            ["second page", "closing"]])
        let redacted = Pipeline.redact(PDFSource.text(of: doc), with: .redact(r))
        let text = redacted.text
        XCTAssertEqual(redacted.report.counts["PAGEMARK"], 1, "fixture: the marker rule must fire: \(text)")
        XCTAssertFalse(text.contains("--- page 1 ---"), "fixture: the redacted text must not hold the original marker")
        XCTAssertFalse(text.contains(Self.fakeMail), "fixture: the redacted text must hide the address")
        let out = Pipeline.redactPages(doc, matching: text, with: .redact(r))
        XCTAssertEqual(out.pages.count, 2)
        guard out.pages.count == 2, out.pages[0].lines.count == 2, out.pages[1].lines.count == 2 else {
            return XCTFail("unexpected shape: \(out.pages.map { $0.lines.map(\.text) })")
        }
        let p1 = out.pages[0].lines.map(\.text)
        XCTAssertEqual(p1[0], "intro one", "item 4: body lines should come from the redacted text, not be withheld: \(p1)")
        XCTAssertTrue(p1[1].hasPrefix("mail ") && p1[1] != Pipeline.withheldLineText,
                      "item 4: the address line should be the redacted line, not withheld: \(p1)")
        XCTAssertEqual(out.pages[1].lines.map(\.text), ["second page", "closing"],
                       "item 4: page 2 has no hit and should be kept as is")
        let all = out.pages.flatMap(\.lines)
        XCTAssertFalse(all.contains { $0.text.contains(Self.fakeMail) }, "address leaked: \(all.map(\.text))")
        XCTAssertFalse(all.contains { $0.text.contains("--- page 1 ---") }, "the marker leaked into a line")
        for (o, i) in zip(out.pages, doc.pages) { assertGeometryKept(o.lines, i.lines) }
    }
}
