import XCTest
import CoreGraphics
import CoreText
import PDFKit
@testable import CheapshotCore
#if os(macOS)
// PDFKit hands back NSFont on macOS and UIFont on iOS; PDFSource.isFixedPitch reads either (CHE-913).
private typealias TextLayerFont = NSFont
#else
import UIKit
private typealias TextLayerFont = UIFont
#endif

/// Pins the three `PDFSource.textLines` edges left untested by `PDFSourceTests` (CHE-701):
/// G7, the attributed string length disagreeing with the page string so nothing is fenced;
/// G8, a whitespace-only line being skipped; G9, a line the page cannot select: through real
/// PDFKit it gets an empty selection whose null bounds are reported as a `.zero` box (CHE-732),
/// and when `selection(for:)` returns nil the box stays `.zero`. CHE-806 adds the line breaks: a
/// CRLF or a lone CR ends a line, each line asks for its own UTF-16 range, and a page string with
/// no CR splits exactly as before.
final class PDFTextLinesEdgeTests: XCTestCase {
    var tmp: URL!
    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pdf-textlines-edge-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    /// A real PDF with a real Menlo text layer, drawn with CoreText so PDFKit reads it back.
    /// Menlo is fixed pitch, so a fence would be set if the index space agreed.
    func makeMenloPDF(_ lines: [String], name: String = "menlo.pdf") throws -> URL {
        let url = tmp.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        let font = CTFontCreateWithName("Menlo" as CFString, 12, nil)
        var y: CGFloat = 720
        for l in lines {
            let attr = NSAttributedString(string: l, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
            ctx.textPosition = CGPoint(x: 72, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
            y -= 16
        }
        ctx.endPDFPage()
        ctx.closePDF()
        return url
    }

    /// G7: the whole-page attributed string is only indexed when its length matches the page
    /// string. Handing `textLines` a longer string makes it disagree, so no line is fenced even
    /// though Menlo is fixed pitch. The page string alone is fenced first, so the change is
    /// proven to come from the disagreement and not from a missing font.
    func testTextLinesDoesNotFenceWhenTheAttributedStringLengthDisagrees() throws {
        let url = try makeMenloPDF(["def main():", "return 1", "print(main())"])
        let doc = try XCTUnwrap(PDFDocument(url: url))
        defer { withExtendedLifetime(doc) {} }
        let page = try XCTUnwrap(doc.page(at: 0))
        let string = try XCTUnwrap(page.string)
        let bounds = page.bounds(for: .mediaBox)
        let fenced = PDFSource.textLines(page, string: string, bounds: bounds)
        XCTAssertEqual(fenced.count, 3)
        XCTAssertTrue(fenced.allSatisfy(\.fenced), "Menlo is fixed pitch, so the agreeing string is fenced")
        let longer = string + "\nExtra line"
        XCTAssertNotEqual((longer as NSString).length, page.attributedString?.length,
                          "fixture check: the string must disagree with the attributed string")
        let lines = PDFSource.textLines(page, string: longer, bounds: bounds)
        XCTAssertEqual(lines.map(\.text), ["def main():", "return 1", "print(main())", "Extra line"])
        XCTAssertTrue(lines.allSatisfy { !$0.fenced }, "a length disagreement fences nothing")
    }

    /// G8: a line that is only spaces (or other whitespace) is skipped, and the numbering of the
    /// lines that remain stays consecutive.
    func testTextLinesSkipsWhitespaceOnlyLines() throws {
        let url = try makeMenloPDF(["def main():", "return 1"])
        let doc = try XCTUnwrap(PDFDocument(url: url))
        defer { withExtendedLifetime(doc) {} }
        let page = try XCTUnwrap(doc.page(at: 0))
        let lines = PDFSource.textLines(page, string: "def main():\n   \nreturn 1",
                                        bounds: page.bounds(for: .mediaBox))
        XCTAssertEqual(lines.map(\.text), ["def main():", "return 1"])
        XCTAssertEqual(lines.map(\.n), [1, 2])
    }

    /// G9: a line past the end of the page text cannot be selected. PDFKit does not return nil
    /// for such a range: it returns an empty `PDFSelection` whose bounds are non-finite, so the
    /// nil-selection branch of `PDFSource.textLines` is not reached this way. Those bounds are `CGRect.null`
    /// (infinite origin, zero width and height); `textLines` guards them (CHE-732), so the line is
    /// still reported with a `.zero` box. Records what PDFKit returned so a behaviour change shows
    /// up as a failure, not a silent pass.
    func testTextLinesKeepsAnEmptyBBoxForALineOffThePage() throws {
        let url = try makeMenloPDF(["def main():", "return 1"])
        let doc = try XCTUnwrap(PDFDocument(url: url))
        defer { withExtendedLifetime(doc) {} }
        let page = try XCTUnwrap(doc.page(at: 0))
        let string = try XCTUnwrap(page.string)
        let longer = string + "\nNot on the page"
        let lines = PDFSource.textLines(page, string: longer, bounds: page.bounds(for: .mediaBox))
        let last = try XCTUnwrap(lines.last)
        XCTAssertEqual(last.text, "Not on the page")
        let extraStart = (string as NSString).length + 1
        let selection = page.selection(for: NSRange(location: extraStart, length: 15))
        XCTAssertNotNil(selection, "PDFKit now returns nil for a range past the page text, so the .zero branch ran")
        XCTAssertTrue(selection?.bounds(for: page).isNull ?? false, "the empty selection's bounds are CGRect.null")
        // The null bounds are guarded in the source and reported as `.zero`.
        XCTAssertEqual(last.bbox, .zero, "a null selection box is reported as .zero: \(last.bbox)")
    }

    /// G9, the nil-selection branch of `PDFSource.textLines`: when the page gives no selection for a line,
    /// the line is still reported and its box stays `.zero`.
    func testTextLinesKeepsAZeroBBoxWhenThereIsNoSelection() {
        let lines = PDFSource.textLines(NoSelectionPage(), string: "def main():\nreturn 1",
                                        bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        XCTAssertEqual(lines.map(\.text), ["def main():", "return 1"])
        XCTAssertTrue(lines.allSatisfy { $0.bbox == .zero }, "\(lines.map(\.bbox))")
    }

    // MARK: - CHE-806: CR and CRLF end a line

    static let hex = "b1946ac924" + "92d2347f2a"
    /// The F7 page string: a two-line custom-rule hit and one more line, all with CRLF breaks.
    static let crlfPage = "creds-begin\r\n\(hex)\r\nnext"

    /// A page string with CRLF breaks gives one RenderedLine per real line. Before CHE-806 the
    /// split was on the Character "\n", which a "\r\n" is not, so the whole page was one line
    /// with both breaks inside it.
    func testTextLinesSplitsCRLFIntoRealLines() {
        let lines = PDFSource.textLines(NoSelectionPage(), string: Self.crlfPage,
                                        bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        XCTAssertEqual(lines.map(\.text), ["creds-begin", Self.hex, "next"])
        XCTAssertEqual(lines.map(\.n), [1, 2, 3])
        XCTAssertFalse(lines.contains { $0.text.unicodeScalars.contains { $0 == "\r" || $0 == "\n" } },
                       "no line text holds a CR or an LF: \(lines.map(\.text))")
    }

    /// A lone CR (classic Mac OS) ends a line too.
    func testTextLinesSplitsLoneCR() {
        let lines = PDFSource.textLines(NoSelectionPage(), string: "first\rsecond\r\rthird",
                                        bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        XCTAssertEqual(lines.map(\.text), ["first", "second", "third"], "the empty line between two CRs is skipped")
        XCTAssertEqual(lines.map(\.n), [1, 2, 3])
    }

    /// Each line asks the page for its own range, in UTF-16 units, with the line break left out:
    /// that range picks the box and the font. An emoji before a CRLF is two UTF-16 units, so the
    /// next line starts two units later than its Character count says.
    func testTextLinesAsksForEachRealLinesRange() {
        let page = RecordingPage()
        _ = PDFSource.textLines(page, string: Self.crlfPage, bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        XCTAssertEqual(page.asked.map { [$0.location, $0.length] }, [[0, 11], [13, 20], [35, 4]])

        let emoji = RecordingPage()
        _ = PDFSource.textLines(emoji, string: "\u{1F511} key\r\n\(Self.hex)\rend",
                                bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        XCTAssertEqual(emoji.asked.map { [$0.location, $0.length] }, [[0, 6], [8, 20], [29, 3]])
    }

    /// Trailing whitespace before a CRLF is stripped from the line's text, as it is before an LF,
    /// and the line's range keeps that whitespace but leaves the CRLF out.
    func testTextLinesStripsTrailingWhitespaceBeforeACRLF() {
        let page = RecordingPage()
        let lines = PDFSource.textLines(page, string: "key  \t\r\nnext", bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        XCTAssertEqual(lines.map(\.text), ["key", "next"])
        XCTAssertEqual(lines.map(\.n), [1, 2])
        XCTAssertEqual(page.asked.map { [$0.location, $0.length] }, [[0, 6], [8, 4]])
        let lf = PDFSource.textLines(NoSelectionPage(), string: "key  \t\nnext", bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        XCTAssertEqual(lines.map(\.text), lf.map(\.text))
    }

    /// A page string that ends in a CRLF gives no extra non-blank line: the same lines as the
    /// string ending in an LF.
    func testTextLinesPageEndingInCRLFMatchesLF() {
        let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let crlf = PDFSource.textLines(NoSelectionPage(), string: "first\r\nlast\r\n", bounds: bounds)
        let lf = PDFSource.textLines(NoSelectionPage(), string: "first\nlast\n", bounds: bounds)
        XCTAssertEqual(crlf.map(\.text), ["first", "last"])
        XCTAssertEqual(crlf.map(\.text), lf.map(\.text))
        XCTAssertEqual(crlf.map(\.n), lf.map(\.n))
    }

    /// The font lookup runs on a page string with CR breaks: each line reads its font at its own
    /// UTF-16 start, past the two units of an emoji and the two of a CRLF. Only the Menlo line
    /// is fenced; an off-by-the-break start would read the Helvetica before it.
    func testTextLinesReadsEachLinesFontAcrossCRBreaks() throws {
        // NSFont on macOS, UIFont on iOS: the type PDFKit hands back and the one isFixedPitch reads.
        let menlo = try XCTUnwrap(TextLayerFont(name: "Menlo", size: 12))
        let helvetica = try XCTUnwrap(TextLayerFont(name: "Helvetica", size: 12))
        let parts: [(String, TextLayerFont)] = [("\u{1F511} key\r\n", helvetica), (Self.hex + "\r", menlo), ("end", helvetica)]
        let attributed = NSMutableAttributedString()
        for (text, font) in parts {
            attributed.append(NSAttributedString(string: text, attributes: [.font: font]))
        }
        let page = FontPage(attributed)
        let lines = PDFSource.textLines(page, string: attributed.string,
                                        bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        XCTAssertEqual(lines.map(\.text), ["\u{1F511} key", Self.hex, "end"])
        XCTAssertEqual(lines.map(\.fenced), [false, true, false])
    }

    /// With no CR in the page string the lines are what the old split gave: same texts, boxes
    /// and fences, on a real PDF page so the boxes and fonts come from PDFKit.
    func testTextLinesWithoutCRMatchesTheOldSplit() throws {
        let url = try makeMenloPDF(["def main():", "    return 1", "print(main())"])
        let doc = try XCTUnwrap(PDFDocument(url: url))
        defer { withExtendedLifetime(doc) {} }
        let page = try XCTUnwrap(doc.page(at: 0))
        let string = try XCTUnwrap(page.string)
        XCTAssertFalse(string.unicodeScalars.contains("\r"), "fixture check: the page string holds no CR")
        let bounds = page.bounds(for: .mediaBox)
        let samples = [
            string,
            string + "\n",
            "def main():\n\n   \nreturn 1  ",
            "\n\ndef main():  \t\nlast",
            "one line only",
        ]
        for s in samples {
            let now = PDFSource.textLines(page, string: s, bounds: bounds)
            let old = Self.oldTextLines(page, string: s, bounds: bounds)
            XCTAssertEqual(now.map(\.text), old.map(\.text), s.debugDescription)
            XCTAssertEqual(now.map(\.n), old.map(\.n), s.debugDescription)
            XCTAssertEqual(now.map(\.bbox), old.map(\.bbox), s.debugDescription)
            XCTAssertEqual(now.map(\.fenced), old.map(\.fenced), s.debugDescription)
        }
    }

    /// `PDFSource.textLines` as it was before CHE-806 (split on the Character "\n"), copied so
    /// the new split can be compared with it.
    static func oldTextLines(_ page: PDFPage, string: String, bounds: CGRect) -> [RenderedLine] {
        var out: [RenderedLine] = []
        var location = 0
        let attributed = page.attributedString
        let fontsAreAddressable = attributed?.length == (string as NSString).length
        for raw in string.split(separator: "\n", omittingEmptySubsequences: false) {
            let length = (String(raw) as NSString).length
            let range = NSRange(location: location, length: length)
            location += length + 1
            let text = String(raw).replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
            if text.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            var bbox = CGRect.zero
            var mono = false
            if let sel = page.selection(for: range) {
                let b = sel.bounds(for: page)
                if !b.isNull {
                    bbox = CGRect(x: b.minX - bounds.minX, y: bounds.maxY - b.maxY, width: b.width, height: b.height)
                }
            }
            if fontsAreAddressable, let attr = attributed, range.length > 0, range.location < attr.length,
               let font = attr.attribute(.font, at: range.location, effectiveRange: nil) {
                mono = PDFSource.isFixedPitch(font)
            }
            out.append(RenderedLine(n: out.count + 1, text: text, bbox: bbox, confidence: 1.0, fenced: mono))
        }
        return out
    }

    /// A blank page that returns no selection for any range.
    final class NoSelectionPage: PDFPage {
        override func selection(for range: NSRange) -> PDFSelection? { nil }
    }

    /// A blank page whose text layer reports the given attributed string, and selects nothing.
    final class FontPage: PDFPage {
        let attributed: NSAttributedString
        init(_ attributed: NSAttributedString) { self.attributed = attributed; super.init() }
        override var attributedString: NSAttributedString? { attributed }
        override func selection(for range: NSRange) -> PDFSelection? { nil }
    }

    /// A blank page that records every range it is asked to select, and selects nothing.
    final class RecordingPage: PDFPage {
        var asked: [NSRange] = []
        override func selection(for range: NSRange) -> PDFSelection? { asked.append(range); return nil }
    }
}
