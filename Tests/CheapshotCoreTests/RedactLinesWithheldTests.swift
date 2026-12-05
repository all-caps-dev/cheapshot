// Swift. CHE-132 item 2: the `--json` `lines` array must never carry a secret that `text` hides.
//
// `Pipeline.redactLines` redacts the lines joined and splits the result back. When a custom
// rule's match eats a newline the split comes back short, and the old code then redacted each
// line on its own, which left the second half of a two-line hit (and any hit that needs the line
// above) in clear. Now every line of such a page is withheld: its number, box, confidence and
// fence stay, and its text is `Pipeline.withheldLineText`.
//
// A read's lines are taken from its redacted `text` slot by slot (CHE-142): laid out again
// (fences for an image, page markers and fences for a PDF) each line is the line of `text` at
// its slot, or every line (on a PDF, every line of the pages whose slots do not line up) is
// withheld. A rule keyed on a fence line that only the layout inserts is so kept as redacted,
// and a rule that crosses a PDF page break withholds the pages it touches.
//
// Rules come from `RuleFile.parse`, which is what `--rules` produces. Secret-shaped strings are
// joined at runtime from parts around a marker (the same marker as GoldenTests.joinMarker), so no
// whole fake secret sits in this file.
import XCTest
import CoreGraphics
import CoreText
@testable import CheapshotCore

final class RedactLinesWithheldTests: XCTestCase {
    /// Same value as GoldenTests.joinMarker, which lives in another test target.
    static let joinMarker = "\u{27E6}\u{27E7}"
    static func assemble(_ raw: String) -> String { raw.replacingOccurrences(of: joinMarker, with: "") }

    static let hex = assemble("b1946ac924" + joinMarker + "92d2347f2a")
    static let otherHex = assemble("0123456789" + joinMarker + "abcdef0123")
    static let fakeMail = assemble("jane.doe" + joinMarker + "@example.com")

    /// MYCREDS eats a newline; AFTER needs the line above to fire.
    func redactor() throws -> Redactor {
        Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: [
            ["name": "MYCREDS", "pattern": #"creds-begin\n[0-9a-f]{20}"#],
            ["name": "AFTER", "pattern": #"(?<=after-marker\n)[0-9a-f]{20}"#],
        ])))
    }

    /// Distinct non-zero boxes, varied confidence, one fenced line, so nothing passes by default.
    func lines(_ texts: [String]) -> [RenderedLine] {
        texts.enumerated().map { i, t in
            RenderedLine(n: i + 1, text: t,
                         bbox: CGRect(x: 3.5 + Double(i), y: 10 + 18 * Double(i), width: 120 + Double(i), height: 16),
                         confidence: i == 1 ? 0.42 : 0.9, fenced: i == 2)
        }
    }

    func assertGeometryKept(_ out: [RenderedLine], _ input: [RenderedLine], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(out.map(\.n), input.map(\.n), file: file, line: line)
        XCTAssertEqual(out.map(\.bbox), input.map(\.bbox), file: file, line: line)
        XCTAssertEqual(out.map(\.confidence), input.map(\.confidence), file: file, line: line)
        XCTAssertEqual(out.map(\.fenced), input.map(\.fenced), file: file, line: line)
    }

    func testTwoLineCustomRuleSecretIsNotInLines() throws {
        let r = try redactor()
        let input = lines(["intro", "creds-begin", Self.hex, "mail \(Self.fakeMail)"])
        let out = Pipeline.redactLines(input, with: .redact(r))
        XCTAssertEqual(out.count, input.count)
        XCTAssertFalse(out.contains { $0.text.contains(Self.hex) }, "hex leaked: \(out.map(\.text))")
        XCTAssertFalse(out.contains { $0.text.contains(Self.fakeMail) }, "address leaked: \(out.map(\.text))")
        XCTAssertEqual(out.map(\.text), Array(repeating: Pipeline.withheldLineText, count: input.count))
        assertGeometryKept(out, input)
        // The document text is not affected: it still carries the exact redaction.
        let joined = input.map(\.text).joined(separator: "\n")
        XCTAssertEqual(Pipeline.redact(joined, with: .redact(r)).text, "intro\n[MYCREDS]\nmail [EMAIL]")
    }

    func testNeighbourHitIsNotLostWhenAnotherRuleEatsANewline() throws {
        let input = lines(["creds-begin", Self.hex, "after-marker", Self.otherHex])
        let out = Pipeline.redactLines(input, with: .redact(try redactor()))
        XCTAssertFalse(out.contains { $0.text.contains(Self.hex) || $0.text.contains(Self.otherHex) },
                       "a hex value leaked: \(out.map(\.text))")
        XCTAssertEqual(out.map(\.text), Array(repeating: Pipeline.withheldLineText, count: input.count))
        assertGeometryKept(out, input)
    }

    func testLinesStillMatchTheDocumentWhenNoNewlineIsEaten() throws {
        let r = try redactor()
        let input = lines(["x", "after-marker", Self.otherHex, "mail \(Self.fakeMail)"])
        let out = Pipeline.redactLines(input, with: .redact(r))
        XCTAssertEqual(out.map(\.text), ["x", "after-marker", "[AFTER]", "mail [EMAIL]"])
        assertGeometryKept(out, input)
        // --raw leaves every line exactly as read, including a page a rule would have withheld.
        XCTAssertEqual(Pipeline.redactLines(input, with: .raw), input)
        let eaten = lines(["intro", "creds-begin", Self.hex, "mail \(Self.fakeMail)"])
        XCTAssertEqual(Pipeline.redactLines(eaten, with: .raw), eaten)
        XCTAssertEqual(Pipeline.redactLines([], with: .redact(r)), [])
    }

    // A PDF text line can hold "\r\n": PDFSource.textLines splits on the Character "\n", and
    // "\r\n" is one Character, so it stays inside the line. redactLines must split the same way,
    // or every page with CRLF text is withheld although nothing ate a newline (#60 review).
    func testALineHoldingCRLFIsNotWithheld() throws {
        let input = lines(["top", "left\r\nright", "mail \(Self.fakeMail)"])
        XCTAssertEqual(input[1].text.split(separator: "\n", omittingEmptySubsequences: false).count, 1)
        let out = Pipeline.redactLines(input, with: .redact(try redactor()))
        XCTAssertEqual(out.map(\.text), ["top", "left\r\nright", "mail [EMAIL]"])
        assertGeometryKept(out, input)
    }

    // CHE-202: a line holding "\n" adds a part and a line ending in CR joins the LF after it
    // ("\r\n" is one Character), so the two cancel out and the split still gives one part per
    // line, each shifted onto the wrong line. The raw lines must split back too, or none is kept.
    func testANewlineAndATrailingCRCannotCancelOut() throws {
        let input = lines(["alpha\nbeta", "gamma\r", "delta \(Self.fakeMail)"])
        let joined = input.map(\.text).joined(separator: "\n")
        XCTAssertEqual(joined.split(separator: "\n", omittingEmptySubsequences: false).count, input.count,
                       "precondition: the count alone passes")
        let out = Pipeline.redactLines(input, with: .redact(try redactor()))
        XCTAssertEqual(out.map(\.text), Array(repeating: Pipeline.withheldLineText, count: input.count))
        assertGeometryKept(out, input)
    }

    // The same cancel-out with no CR anywhere: a line holding "\n" adds a part and MYCREDS eats
    // one, so only the raw split check catches it (Neon review). Without it the lines would come
    // back as "alpha", "beta", "[MYCREDS]", each on the wrong line.
    func testANewlineAndAnEatenNewlineCannotCancelOut() throws {
        let r = try redactor()
        let input = lines(["alpha\nbeta", "creds-begin", Self.hex])
        let joined = input.map(\.text).joined(separator: "\n")
        XCTAssertEqual(Pipeline.redact(joined, with: .redact(r)).text
                           .split(separator: "\n", omittingEmptySubsequences: false).count, input.count,
                       "precondition: the redacted count alone passes")
        let out = Pipeline.redactLines(input, with: .redact(r))
        XCTAssertEqual(out.map(\.text), Array(repeating: Pipeline.withheldLineText, count: input.count))
        assertGeometryKept(out, input)
    }

    // A line ending in CR on its own: the count already comes back short and withholds; pinned
    // so the raw check cannot loosen it.
    func testALineEndingInCRIsWithheld() throws {
        let input = lines(["gamma\r", "delta"])
        let out = Pipeline.redactLines(input, with: .redact(try redactor()))
        XCTAssertEqual(out.map(\.text), Array(repeating: Pipeline.withheldLineText, count: input.count))
        assertGeometryKept(out, input)
    }

    // A CR inside a line, not at its end, joins nothing and is kept as read.
    func testACRInsideALineIsNotWithheld() throws {
        let input = lines(["left\rright", "mail \(Self.fakeMail)"])
        let out = Pipeline.redactLines(input, with: .redact(try redactor()))
        XCTAssertEqual(out.map(\.text), ["left\rright", "mail [EMAIL]"])
    }

    // MARK: - .raw

    // Pins the `.raw` early return: under .raw a line whose own text holds a newline would not
    // split back, and without the guard the page would be withheld instead of left as read.
    func testRawLeavesALineHoldingANewlineAsRead() throws {
        let input = lines(["one\ntwo", "three"])
        XCTAssertEqual(Pipeline.redactLines(input, with: .raw), input)
        XCTAssertEqual(Pipeline.redactLines(input, matching: "anything", with: .raw), input)
        let doc = PDFDocumentResult(path: "x.pdf", sha256: "", pageCount: 1,
                                    pages: [PDFPageResult(n: 1, lane: .text, lines: input, width: 10, height: 10)])
        XCTAssertEqual(Pipeline.redactPages(doc, matching: "anything", with: .raw).pages[0].lines, input)
    }

    // MARK: - lines checked against the document text

    /// A rule keyed on the fence line Layout.text inserts before a fenced run. `text` sees the
    /// fence, the joined lines do not, so only `text` would redact the hex.
    func fenceRedactor() throws -> Redactor {
        Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: [
            ["name": "AFTERFENCE", "pattern": #"(?<=```\n)[0-9a-f]{20}"#],
        ])))
    }

    func testImageLinesAreKeptWhenARuleKeysOnAnInsertedFence() throws {
        let r = try fenceRedactor()
        var input = lines(["intro", Self.hex, "outro"])
        input[1].fenced = true; input[0].fenced = false; input[2].fenced = false
        let text = Pipeline.redact(Layout.text(input), with: .redact(r)).text
        XCTAssertFalse(text.contains(Self.hex), "fixture: the document text must redact the hex: \(text)")
        let out = Pipeline.redactLines(input, matching: text, with: .redact(r))
        XCTAssertFalse(out.contains { $0.text.contains(Self.hex) }, "hex leaked: \(out.map(\.text))")
        // CHE-142 item 1: the line texts come from `text` itself, so the fence-keyed hit is kept
        // as redacted instead of withholding the image.
        XCTAssertEqual(out.map(\.text), ["intro", "[AFTERFENCE]", "outro"])
        XCTAssertEqual(Layout.text(out), text)
        assertGeometryKept(out, input)
    }

    func testImageLinesAreKeptWhenTheyRebuildTheText() throws {
        let r = try redactor()
        let input = lines(["x", "after-marker", Self.otherHex, "mail \(Self.fakeMail)"])
        let text = Pipeline.redact(Layout.text(input), with: .redact(r)).text
        let out = Pipeline.redactLines(input, matching: text, with: .redact(r))
        XCTAssertEqual(out.map(\.text), ["x", "after-marker", "[AFTER]", "mail [EMAIL]"])
        XCTAssertEqual(Layout.text(out), text)
    }

    func testPDFPageLinesAreKeptWhenARuleKeysOnAnInsertedFence() throws {
        let r = try fenceRedactor()
        var page2 = lines(["intro", Self.hex])
        page2[0].fenced = false; page2[1].fenced = true
        let doc = PDFDocumentResult(path: "x.pdf", sha256: "", pageCount: 2, pages: [
            PDFPageResult(n: 1, lane: .text, lines: lines(["mail \(Self.fakeMail)"]), width: 10, height: 10),
            PDFPageResult(n: 2, lane: .scan, lines: page2, width: 10, height: 10)])
        let text = Pipeline.redact(PDFSource.text(of: doc), with: .redact(r)).text
        XCTAssertFalse(text.contains(Self.hex), "fixture: the document text must redact the hex: \(text)")
        let out = Pipeline.redactPages(doc, matching: text, with: .redact(r))
        let all = out.pages.flatMap(\.lines)
        XCTAssertFalse(all.contains { $0.text.contains(Self.hex) || $0.text.contains(Self.fakeMail) }, "\(all.map(\.text))")
        XCTAssertEqual(all.map(\.text), ["mail [EMAIL]", "intro", "[AFTERFENCE]"], "CHE-142 item 1: lines come from text")
        XCTAssertEqual(PDFSource.text(of: out), text)
        for (o, i) in zip(out.pages, doc.pages) { assertGeometryKept(o.lines, i.lines) }
    }

    func testPDFPageLinesAreKeptWhenTheyRebuildTheText() throws {
        let r = Redactor()
        let doc = PDFDocumentResult(path: "x.pdf", sha256: "", pageCount: 2, pages: [
            PDFPageResult(n: 1, lane: .text, lines: lines(["mail \(Self.fakeMail)", "plain"]), width: 10, height: 10),
            PDFPageResult(n: 2, lane: .text, lines: lines(["second page"]), width: 10, height: 10)])
        let text = Pipeline.redact(PDFSource.text(of: doc), with: .redact(r)).text
        let out = Pipeline.redactPages(doc, matching: text, with: .redact(r))
        XCTAssertEqual(out.pages.map { $0.lines.map(\.text) }, [["mail [EMAIL]", "plain"], ["second page"]])
        XCTAssertEqual(PDFSource.text(of: out), text)
    }

    /// A real two-page PDF through Pipeline.readPDF, both lanes. The BLOCK rule starts on page 1
    /// and ends on page 2, so it only matches the document text, never one page's lines.
    func testRuleAcrossAPDFPageBreakLeavesNoSecretInAnyLine() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-withheld-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("two-page.pdf")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        let pages = [["Quarterly notes for the staging host", "creds-begin", "value one \(Self.hex)"],
                     ["value two \(Self.otherHex)", "creds-end", "closing remarks for the same report"]]
        for page in pages {
            ctx.beginPDFPage(nil)
            for (i, s) in page.enumerated() {
                let attr = NSAttributedString(string: s, attributes: [kCTFontAttributeName as NSAttributedString.Key:
                                                                        CTFontCreateWithName("Helvetica" as CFString, 14, nil)])
                ctx.textPosition = CGPoint(x: 72, y: 700 - CGFloat(i) * 24)
                CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
            }
            ctx.endPDFPage()
        }
        ctx.closePDF()
        let r = Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: [
            ["name": "BLOCK", "pattern": "(?s)creds-begin.*?creds-end"]])))
        for force in [false, true] {
            let read = try Pipeline.readPDF(url: url, pages: nil, minConfidence: 0.3, forceOCR: force, redaction: .redact(r))
            XCTAssertEqual(read.report.counts["BLOCK"], 1, "fixture (forceOCR \(force)): the rule must hit the text: \(read.text)")
            XCTAssertFalse(read.text.contains(Self.hex) || read.text.contains(Self.otherHex), read.text)
            let all = read.document.pages.flatMap(\.lines)
            XCTAssertFalse(all.isEmpty)
            XCTAssertFalse(all.contains { $0.text.contains(Self.hex) || $0.text.contains(Self.otherHex) },
                           "forceOCR \(force): a hex value is in lines: \(all.map(\.text))")
            XCTAssertTrue(all.allSatisfy { $0.text == Pipeline.withheldLineText }, "forceOCR \(force): \(all.map(\.text))")
        }
    }
}
