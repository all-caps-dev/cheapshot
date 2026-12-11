// Swift. CHE-142: `--json` `lines` win back readable lines without loosening the CHE-132 rule
// that a kept line is always a whole line of the redacted `text`.
//
// Item 1: a custom rule keyed on a fence line that only `Layout.text` inserts used to withhold
// every line, because the lines were redacted a second time without the fences. Now each line's
// text is taken from the already-redacted `text` at the slot that line had in the laid-out text,
// skipping the fence, page-marker and separator slots.
// Item 2: on a PDF, a page whose lines no longer line up withholds only that page when the page
// markers around it are still in `text` as written.
// Item 4: a custom rule that matches a page marker (`--- page N ---`) no longer withholds the
// document: the marker slot changes, the body slots do not.
//
// Every test also asserts the invariant: no kept line holds text the redacted `text` hides, and
// every kept line is a whole line of `text`.
//
// Rules come from `RuleFile.parse`, which is what `--rules` produces. Secret-shaped strings are
// joined at runtime from parts around a marker (the same marker as GoldenTests.joinMarker), so
// no whole fake secret sits in this file.
import XCTest
import CoreGraphics
@testable import CheapshotCore

final class RedactLinesFromTextTests: XCTestCase {
    static let joinMarker = "\u{27E6}\u{27E7}"
    static func assemble(_ raw: String) -> String { raw.replacingOccurrences(of: joinMarker, with: "") }

    static let hex = assemble("b1946ac924" + joinMarker + "92d2347f2a")
    static let otherHex = assemble("0123456789" + joinMarker + "abcdef0123")
    static let fakeMail = assemble("jane.doe" + joinMarker + "@example.com")

    func rules(_ list: [[String: String]]) throws -> Redactor {
        Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: list)))
    }

    /// Distinct boxes and confidences; `fenced` set per line by the caller.
    func lines(_ texts: [String], fenced: Set<Int> = []) -> [RenderedLine] {
        texts.enumerated().map { i, t in
            RenderedLine(n: i + 1, text: t,
                         bbox: CGRect(x: 2.5 + Double(i), y: 8 + 18 * Double(i), width: 110 + Double(i), height: 16),
                         confidence: i == 1 ? 0.42 : 0.9, fenced: fenced.contains(i))
        }
    }

    func page(_ n: Int, _ texts: [String], fenced: Set<Int> = []) -> PDFPageResult {
        PDFPageResult(n: n, lane: .text, lines: lines(texts, fenced: fenced), width: 10, height: 10)
    }

    func doc(_ pages: [PDFPageResult]) -> PDFDocumentResult {
        PDFDocumentResult(path: "x.pdf", sha256: "", pageCount: pages.count, pages: pages)
    }

    func assertGeometryKept(_ out: [RenderedLine], _ input: [RenderedLine], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(out.map(\.n), input.map(\.n), file: file, line: line)
        XCTAssertEqual(out.map(\.bbox), input.map(\.bbox), file: file, line: line)
        XCTAssertEqual(out.map(\.confidence), input.map(\.confidence), file: file, line: line)
        XCTAssertEqual(out.map(\.fenced), input.map(\.fenced), file: file, line: line)
    }

    /// The CHE-132 invariant: every line text is the withheld constant or a whole line of `text`.
    func assertWholeLinesOf(_ text: String, _ out: [RenderedLine], file: StaticString = #filePath, line: UInt = #line) {
        let whole = Set(text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init))
        for l in out where l.text != Pipeline.withheldLineText {
            XCTAssertTrue(whole.contains(l.text), "kept line \(l.n) is not a whole line of text: \(l.text)", file: file, line: line)
        }
    }

    // MARK: - item 1: fences

    func testImageLinesAreKeptWhenARuleKeysOnAnInsertedFence() throws {
        let r = try rules([["name": "AFTERFENCE", "pattern": #"(?<=```\n)[0-9a-f]{20}"#]])
        let input = lines(["intro", Self.hex, "mail \(Self.fakeMail)"], fenced: [1])
        let text = Pipeline.redact(Layout.text(input), with: .redact(r)).text
        XCTAssertFalse(text.contains(Self.hex), "fixture: the document text must redact the hex: \(text)")
        XCTAssertEqual(Pipeline.redact(input[1].text, with: .redact(r)).text, Self.hex,
                       "fixture: the line on its own does not redact; only the fence-keyed text does")
        let out = Pipeline.redactLines(input, matching: text, with: .redact(r))
        XCTAssertEqual(out.map(\.text), ["intro", "[AFTERFENCE]", "mail [EMAIL]"])
        XCTAssertEqual(Layout.text(out), text)
        assertWholeLinesOf(text, out)
        assertGeometryKept(out, input)
    }

    /// A rule that rewrites the fence line itself: the fence slot changes, the line slots do not.
    func testImageLinesAreKeptWhenARuleRewritesTheFenceLine() throws {
        let r = try rules([["name": "FENCE", "pattern": "```"]])
        let input = lines(["intro", "  code line", "outro"], fenced: [1])
        let text = Pipeline.redact(Layout.text(input), with: .redact(r)).text
        XCTAssertFalse(text.contains("```"), "fixture: the fence must be rewritten: \(text)")
        let out = Pipeline.redactLines(input, matching: text, with: .redact(r))
        XCTAssertEqual(out.map(\.text), ["intro", "  code line", "outro"])
        assertWholeLinesOf(text, out)
        assertGeometryKept(out, input)
    }

    /// The control: a fence rule that eats a newline. The slots no longer line up, so every line
    /// stays withheld and the hidden token reaches no line.
    func testImageLinesStayWithheldWhenAFenceRuleEatsANewline() throws {
        let r = try rules([["name": "FENCEEAT", "pattern": #"```\n[0-9a-f]{20}"#]])
        let input = lines(["intro", Self.hex, "outro"], fenced: [1])
        let text = Pipeline.redact(Layout.text(input), with: .redact(r)).text
        XCTAssertFalse(text.contains(Self.hex), "fixture: \(text)")
        let out = Pipeline.redactLines(input, matching: text, with: .redact(r))
        XCTAssertEqual(out.map(\.text), Array(repeating: Pipeline.withheldLineText, count: 3))
        assertGeometryKept(out, input)
    }

    /// A line whose own text holds a newline cannot be split back; the image stays withheld.
    func testImageLineHoldingANewlineIsStillWithheld() throws {
        let input = lines(["top", "one\ntwo", "mail \(Self.fakeMail)"])
        let text = Pipeline.redact(Layout.text(input), with: .redact(Redactor())).text
        let out = Pipeline.redactLines(input, matching: text, with: .redact(Redactor()))
        XCTAssertEqual(out.map(\.text), Array(repeating: Pipeline.withheldLineText, count: 3))
    }

    /// A text that is not this read's text (a different line count) withholds every line.
    func testImageLinesAreWithheldAgainstAForeignText() throws {
        let input = lines(["a", "b"])
        let out = Pipeline.redactLines(input, matching: "a\nb\nc", with: .redact(Redactor()))
        XCTAssertEqual(out.map(\.text), [Pipeline.withheldLineText, Pipeline.withheldLineText])
        XCTAssertEqual(Pipeline.redactLines([], matching: "", with: .redact(Redactor())), [])
    }

    func testPDFLinesAreKeptWhenARuleKeysOnAnInsertedFence() throws {
        let r = try rules([["name": "AFTERFENCE", "pattern": #"(?<=```\n)[0-9a-f]{20}"#]])
        let d = doc([page(1, ["mail \(Self.fakeMail)"]), page(2, ["intro", Self.hex], fenced: [1])])
        let text = Pipeline.redact(PDFSource.text(of: d), with: .redact(r)).text
        XCTAssertFalse(text.contains(Self.hex), "fixture: \(text)")
        let out = Pipeline.redactPages(d, matching: text, with: .redact(r))
        XCTAssertEqual(out.pages.map { $0.lines.map(\.text) }, [["mail [EMAIL]"], ["intro", "[AFTERFENCE]"]])
        XCTAssertEqual(PDFSource.text(of: out), text)
        for (o, i) in zip(out.pages, d.pages) { assertWholeLinesOf(text, o.lines); assertGeometryKept(o.lines, i.lines) }
    }

    // MARK: - item 2: per-page withhold

    /// A rule eats a newline on page 2 only. Page 1 and page 3 still line up between their
    /// markers, so only page 2 is withheld.
    func testPDFWithholdsOnlyThePageWhoseLinesDoNotLineUp() throws {
        let r = try rules([["name": "MYCREDS", "pattern": #"creds-begin\n[0-9a-f]{20}"#]])
        let d = doc([page(1, ["first page", "mail \(Self.fakeMail)"]),
                     page(2, ["creds-begin", Self.hex, "page two tail"]),
                     page(3, ["third page", Self.otherHex])])
        let text = Pipeline.redact(PDFSource.text(of: d), with: .redact(r)).text
        XCTAssertFalse(text.contains(Self.hex), "fixture: \(text)")
        let out = Pipeline.redactPages(d, matching: text, with: .redact(r))
        XCTAssertEqual(out.pages.map { $0.lines.map(\.text) },
                       [["first page", "mail [EMAIL]"],
                        Array(repeating: Pipeline.withheldLineText, count: 3),
                        ["third page", Self.otherHex]])
        let all = out.pages.flatMap(\.lines)
        XCTAssertFalse(all.contains { $0.text.contains(Self.hex) || $0.text.contains("creds-begin") }, "\(all.map(\.text))")
        for (o, i) in zip(out.pages, d.pages) { assertWholeLinesOf(text, o.lines); assertGeometryKept(o.lines, i.lines) }
    }

    /// A rule that crosses a page break eats the separator and the next marker: neither page's
    /// boundary can be trusted, so both are withheld while an untouched page is kept.
    func testPDFRuleAcrossAPageBreakWithholdsBothPagesItTouches() throws {
        let r = try rules([["name": "BLOCK", "pattern": #"(?s)creds-begin.*?creds-end"#]])
        let d = doc([page(1, ["intro", "creds-begin \(Self.hex)"]),
                     page(2, ["\(Self.otherHex) creds-end", "after"]),
                     page(3, ["third page"])])
        let text = Pipeline.redact(PDFSource.text(of: d), with: .redact(r)).text
        XCTAssertFalse(text.contains(Self.hex) || text.contains(Self.otherHex), "fixture: \(text)")
        let out = Pipeline.redactPages(d, matching: text, with: .redact(r))
        XCTAssertEqual(out.pages[0].lines.map(\.text), [Pipeline.withheldLineText, Pipeline.withheldLineText])
        XCTAssertEqual(out.pages[1].lines.map(\.text), [Pipeline.withheldLineText, Pipeline.withheldLineText])
        XCTAssertEqual(out.pages[2].lines.map(\.text), ["third page"])
        let all = out.pages.flatMap(\.lines)
        XCTAssertFalse(all.contains { $0.text.contains(Self.hex) || $0.text.contains(Self.otherHex) }, "\(all.map(\.text))")
    }

    /// A page with no lines still has its marker and an empty slot in `text`; it must not shift
    /// the pages after it.
    func testPDFEmptyPageDoesNotShiftTheNextPage() throws {
        let r = try rules([["name": "MYCREDS", "pattern": #"creds-begin\n[0-9a-f]{20}"#]])
        let d = doc([page(1, ["creds-begin", Self.hex]), page(2, []), page(3, ["mail \(Self.fakeMail)"])])
        let text = Pipeline.redact(PDFSource.text(of: d), with: .redact(r)).text
        let out = Pipeline.redactPages(d, matching: text, with: .redact(r))
        XCTAssertEqual(out.pages.map { $0.lines.map(\.text) },
                       [[Pipeline.withheldLineText, Pipeline.withheldLineText], [], ["mail [EMAIL]"]])
        // And with nothing eaten, the empty page lines up on the fast path too.
        let plain = doc([page(1, ["a"]), page(2, []), page(3, ["mail \(Self.fakeMail)"])])
        let plainText = Pipeline.redact(PDFSource.text(of: plain), with: .redact(Redactor())).text
        XCTAssertEqual(Pipeline.redactPages(plain, matching: plainText, with: .redact(Redactor())).pages.map { $0.lines.map(\.text) },
                       [["a"], [], ["mail [EMAIL]"]])
    }

    /// Body text that reads like a page marker cannot pull another page's lines into a kept
    /// page: every kept line is still a whole line of `text`, and the eaten hex stays hidden.
    func testPDFForgedMarkerInBodyLeaksNothing() throws {
        let r = try rules([["name": "MYCREDS", "pattern": #"creds-begin\n[0-9a-f]{20}"#]])
        let d = doc([page(1, ["creds-begin", Self.hex, "", "--- page 2 ---", "tail"]),
                     page(2, ["real page two", "mail \(Self.fakeMail)"])])
        let text = Pipeline.redact(PDFSource.text(of: d), with: .redact(r)).text
        let out = Pipeline.redactPages(d, matching: text, with: .redact(r))
        let all = out.pages.flatMap(\.lines)
        XCTAssertFalse(all.contains { $0.text.contains(Self.hex) || $0.text.contains(Self.fakeMail) }, "\(all.map(\.text))")
        XCTAssertEqual(out.pages[0].lines.map(\.text), Array(repeating: Pipeline.withheldLineText, count: 5))
        for (o, i) in zip(out.pages, d.pages) { assertWholeLinesOf(text, o.lines); assertGeometryKept(o.lines, i.lines) }
    }

    /// A text that does not hold the document's markers withholds every page.
    func testPDFAgainstAForeignTextWithholdsEveryPage() throws {
        let d = doc([page(1, ["a"]), page(2, ["b"])])
        let out = Pipeline.redactPages(d, matching: "something\nelse\nentirely", with: .redact(Redactor()))
        XCTAssertEqual(out.pages.flatMap(\.lines).map(\.text), [Pipeline.withheldLineText, Pipeline.withheldLineText])
    }

    // MARK: - item 4: a rule that matches a page marker

    func testPDFMarkerRuleKeepsEveryBodyLine() throws {
        let r = try rules([["name": "PAGEMARK", "pattern": #"--- page \d+ ---"#]])
        let d = doc([page(1, ["intro", "mail \(Self.fakeMail)"]), page(2, ["second", "closing"])])
        let text = Pipeline.redact(PDFSource.text(of: d), with: .redact(r)).text
        XCTAssertFalse(text.contains("--- page"), "fixture: every marker must be rewritten: \(text)")
        let out = Pipeline.redactPages(d, matching: text, with: .redact(r))
        XCTAssertEqual(out.pages.map { $0.lines.map(\.text) }, [["intro", "mail [EMAIL]"], ["second", "closing"]])
        for (o, i) in zip(out.pages, d.pages) { assertWholeLinesOf(text, o.lines); assertGeometryKept(o.lines, i.lines) }
    }
    // MARK: - Neon review (PR #149): CR before a separator, raw lines that read as markers

    /// A line ending in CR joins the LF separator after it into one Character, so the laid-out
    /// text splits into fewer lines than the slots and the count can still match by accident.
    /// Every line is withheld.
    func testImageLineEndingInCRWithholdsEveryLine() throws {
        let input = lines(["foo\r", "bar\nbaz"])
        let text = Pipeline.redact(Layout.text(input), with: .redact(Redactor())).text
        let out = Pipeline.redactLines(input, matching: text, with: .redact(Redactor()))
        XCTAssertEqual(out.map(\.text), [Pipeline.withheldLineText, Pipeline.withheldLineText])
        assertGeometryKept(out, input)
    }

    func testPDFLineEndingInCRWithholdsEveryPage() throws {
        let d = doc([page(1, ["foo\r"]), page(2, ["bar\nbaz"])])
        let text = Pipeline.redact(PDFSource.text(of: d), with: .redact(Redactor())).text
        let out = Pipeline.redactPages(d, matching: text, with: .redact(Redactor()))
        XCTAssertEqual(out.pages.flatMap(\.lines).map(\.text), [Pipeline.withheldLineText, Pipeline.withheldLineText])
    }

    /// A CRLF inside one line stays one line: a rule that ends on its CR takes the LF too
    /// (CHE-243 widens hits to Character edges), so redaction cannot add a line there.
    func testImageRuleEndingOnAnInLineCRKeepsTheLine() throws {
        let r = try rules([["name": "TOKA", "pattern": "tok1\r"]])
        let input = lines(["tok1\r\ntail", "next"])
        let text = Pipeline.redact(Layout.text(input), with: .redact(r)).text
        let out = Pipeline.redactLines(input, matching: text, with: .redact(r))
        XCTAssertFalse(out.contains { $0.text.contains("tok1") }, "\(out.map(\.text))")
        XCTAssertEqual(out[1].text, "next")
        assertWholeLinesOf(text, out); assertGeometryKept(out, input)
    }

    /// A raw body line that equals a page marker lets the fallback place a page at the wrong
    /// marker, which could keep one page's lines with another page's text. Every page is withheld.
    func testPDFRawMarkerLineWithholdsEveryPageWhenLinesDoNotLineUp() throws {
        let r = try rules([["name": "BLOCK", "pattern": "(?s)b-start.*?b-end"]])
        let d = doc([page(1, ["intro", "", "--- page 2 ---", "page-1-text"]),
                     page(2, ["b-start", "mid1", "mid2", "b-end"])])
        let text = Pipeline.redact(PDFSource.text(of: d), with: .redact(r)).text
        let out = Pipeline.redactPages(d, matching: text, with: .redact(r))
        XCTAssertFalse(out.pages[1].lines.contains { $0.text == "page-1-text" }, "\(out.pages[1].lines.map(\.text))")
        XCTAssertEqual(out.pages.flatMap(\.lines).map(\.text), Array(repeating: Pipeline.withheldLineText, count: 8))
        for (o, i) in zip(out.pages, d.pages) { assertGeometryKept(o.lines, i.lines) }
    }

    /// Same for a raw line that equals the first page's marker: the first page is only ever found
    /// at the top of `text`.
    func testPDFRawFirstMarkerLineWithholdsEveryPageWhenLinesDoNotLineUp() throws {
        let r = try rules([["name": "PAGEONE", "pattern": #"--- page 1 ---"#],
                           ["name": "BLOCK", "pattern": "(?s)b-start.*?b-end"]])
        let d = doc([page(1, ["b-start", "b-end"]), page(2, ["x", "", "--- page 1 ---", "y"]), page(3, ["z"])])
        let text = Pipeline.redact(PDFSource.text(of: d), with: .redact(r)).text
        let out = Pipeline.redactPages(d, matching: text, with: .redact(r))
        XCTAssertEqual(out.pages.flatMap(\.lines).map(\.text), Array(repeating: Pipeline.withheldLineText, count: 7))
    }

    // MARK: - CHE-816: the row pass keeps the line array whole

    /// A key and its value as two boxes on one row, in a fenced block between plain lines: the
    /// row pass hides the value, and every line keeps its number, box, confidence and fence, with
    /// its text the line of `text` at its slot.
    func testJSONLinesKeepCount() throws {
        let pw = "hunter" + "2xyz"
        func l(_ n: Int, _ t: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, fenced: Bool = false) -> RenderedLine {
            RenderedLine(n: n, text: t, bbox: CGRect(x: x, y: y, width: w, height: 16), confidence: 0.9, fenced: fenced)
        }
        let input = [l(1, "intro", 40, 60, 60), l(2, "password:", 40, 100, 100), l(3, pw, 150, 100, 120),
                     l(4, "  let a = b", 40, 140, 110, fenced: true), l(5, "outro", 40, 180, 60)]
        let (text, report) = Pipeline.redactRows(input, with: .redact(Redactor()))
        XCTAssertFalse(text.contains(pw), text)
        XCTAssertEqual(report.counts, ["SECRET": 1])
        let out = Pipeline.redactLines(input, matching: text, with: .redact(Redactor()))
        XCTAssertEqual(out.count, input.count)
        XCTAssertEqual(out.map(\.text), ["intro", "password:", "[SECRET]", "  let a = b", "outro"])
        XCTAssertEqual(Layout.text(out), text)
        assertWholeLinesOf(text, out)
        assertGeometryKept(out, input)
    }

    /// A PDF text-lane table row: the label cell and the value cell are two lines on one row. The
    /// document form joins them; the page marker and the blank between pages break every row.
    func testPDFTwoCellRow() throws {
        let pw = "hunter" + "2xyz"
        func l(_ n: Int, _ t: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat) -> RenderedLine {
            RenderedLine(n: n, text: t, bbox: CGRect(x: x, y: y, width: w, height: 16), confidence: 1, fenced: false)
        }
        let d = doc([PDFPageResult(n: 1, lane: .text, lines: [l(1, "Login", 40, 60, 60)], width: 10, height: 10),
                     PDFPageResult(n: 2, lane: .text, lines: [l(1, "password:", 40, 100, 100), l(2, pw, 300, 100, 120)],
                                   width: 10, height: 10)])
        let (text, report) = Pipeline.redactRows(document: d, with: .redact(Redactor()))
        XCTAssertEqual(text, "--- page 1 ---\nLogin\n\n--- page 2 ---\npassword:\n[SECRET]")
        XCTAssertEqual(report.counts, ["SECRET": 1])
        let out = Pipeline.redactPages(d, matching: text, with: .redact(Redactor()))
        XCTAssertEqual(out.pages.map { $0.lines.map(\.text) }, [["Login"], ["password:", "[SECRET]"]])
        // `.raw` is the document text as read.
        XCTAssertEqual(Pipeline.redactRows(document: d, with: .raw).text, PDFSource.text(of: d))
    }

    /// A custom rule's hit that takes a line break on page 1 leaves the row pass on for page 2
    /// (Fable F4): page 1 is the page pass's, page 2's two-cell row is joined.
    func testPDFCrossLineHitOnOnePage() throws {
        let pw = "hunter" + "2xyz"
        func l(_ n: Int, _ t: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat) -> RenderedLine {
            RenderedLine(n: n, text: t, bbox: CGRect(x: x, y: y, width: w, height: 16), confidence: 1, fenced: false)
        }
        let rule = try RuleFile.parse(try JSONSerialization.data(withJSONObject: [["name": "CROSS", "pattern": #"BEGIN-X\n\S+"#]]))
        let r = Redactor(customRules: rule)
        let d = doc([PDFPageResult(n: 1, lane: .text, lines: [l(1, "BEGIN-X", 40, 60, 60), l(2, "payload1234", 40, 80, 60)], width: 10, height: 10),
                     PDFPageResult(n: 2, lane: .text, lines: [l(1, "password:", 40, 100, 100), l(2, pw, 300, 100, 120)], width: 10, height: 10)])
        let (text, report) = Pipeline.redactRows(document: d, with: .redact(r))
        XCTAssertEqual(text, "--- page 1 ---\n[CROSS]\n\n--- page 2 ---\npassword:\n[SECRET]")
        XCTAssertEqual(report.counts, ["CROSS": 1, "SECRET": 1])
    }
}
