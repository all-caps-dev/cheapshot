import XCTest
import CoreGraphics
import CoreText
import PDFKit
@testable import CheapshotCore

/// Pins the three `PDFSource.textLines` edges left untested by `PDFSourceTests` (CHE-701):
/// G7, the attributed string length disagreeing with the page string so nothing is fenced;
/// G8, a whitespace-only line being skipped; G9, a line the page cannot select: through real
/// PDFKit it gets an empty selection and a null box, and when `selection(for:)` returns nil the
/// box stays `.zero`. No source file changes: these are tests only.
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
    /// nil branch at `PDFSource.swift:220` is not reached this way. What comes out is a null box
    /// (infinite origin, zero width and height; `Runner.jsonBBox` folds a non-finite box to
    /// `[0, 0, 0, 0]`), and the line is still reported. Records what PDFKit returned so a
    /// behaviour change shows up as a failure, not a silent pass.
    ///
    /// Known bug, found in CHE-701: `PDFSource.swift:220-222` copies `CGRect.null` through without
    /// checking it. When that is fixed, flip the `isNull` assertion below to `== .zero`; do not
    /// revert the fix to make this test pass.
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
        // Known bug, pinned as it is: see the doc comment. Flip to `== .zero` when it is fixed.
        XCTAssertTrue(last.bbox.isNull, "the null bounds pass through as a null box: \(last.bbox)")
    }

    /// G9, the nil branch at `PDFSource.swift:220`: when the page gives no selection for a line,
    /// the line is still reported and its box stays `.zero`.
    func testTextLinesKeepsAZeroBBoxWhenThereIsNoSelection() {
        let lines = PDFSource.textLines(NoSelectionPage(), string: "def main():\nreturn 1",
                                        bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        XCTAssertEqual(lines.map(\.text), ["def main():", "return 1"])
        XCTAssertTrue(lines.allSatisfy { $0.bbox == .zero }, "\(lines.map(\.bbox))")
    }

    /// A blank page that returns no selection for any range.
    final class NoSelectionPage: PDFPage {
        override func selection(for range: NSRange) -> PDFSelection? { nil }
    }
}
