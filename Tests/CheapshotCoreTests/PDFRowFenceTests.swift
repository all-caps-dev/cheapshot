// Swift. CHE-864 on the PDF path: `Pipeline.redactRows(document:)` names each page's ``` fence
// slots, so a key in a fenced line and its value in the unfenced box beside it are read as one
// row; a page marker and the blank line between pages still end a row.
//
// The fake value is joined from two halves at runtime, so no whole fake secret sits in this file.
import XCTest
import CoreGraphics
@testable import CheapshotCore
@testable import CheapshotPortable

final class PDFRowFenceTests: XCTestCase {
    static let password = "hunter" + "2xyz"

    func line(_ n: Int, _ t: String, _ x: CGFloat, _ w: CGFloat, fenced: Bool) -> RenderedLine {
        RenderedLine(n: n, text: t, bbox: CGRect(x: x, y: 100, width: w, height: 16), confidence: 0.9, fenced: fenced)
    }

    func doc(_ pages: [[RenderedLine]]) -> PDFDocumentResult {
        PDFDocumentResult(path: "x.pdf", sha256: "", pageCount: pages.count,
                          pages: pages.enumerated().map { PDFPageResult(n: $0 + 1, lane: .text, lines: $1, width: 10, height: 10) })
    }

    /// Page 2's key is fenced and its value is not: the ``` line sits between them on one row.
    func testFenceBetweenKeyAndValueOnAPage() {
        let d = doc([[line(1, "hello", 40, 60, fenced: false)],
                     [line(1, "password:", 40, 100, fenced: true), line(2, Self.password, 150, 120, fenced: false)]])
        XCTAssertTrue(PDFSource.text(of: d).contains("```\npassword:\n```\n" + Self.password), "fixture: the fence sits between them")
        let out = Pipeline.redactRows(document: d, with: .redact(Redactor()))
        XCTAssertFalse(out.text.contains(Self.password), out.text)
        XCTAssertEqual(out.report.counts["SECRET"], 1)
        XCTAssertEqual(out.text.split(separator: "\n", omittingEmptySubsequences: false).count,
                       PDFSource.text(of: d).split(separator: "\n", omittingEmptySubsequences: false).count)
    }

    /// The key ends page 1 and a value sits at the same place on page 2: two pages, never one row.
    func testPageBreakStillEndsARow() {
        let d = doc([[line(1, "password:", 40, 100, fenced: false)], [line(1, Self.password, 150, 120, fenced: false)]])
        let out = Pipeline.redactRows(document: d, with: .redact(Redactor()))
        XCTAssertEqual(out.text, PDFSource.text(of: d))
    }

    /// Page 1 ends fenced and page 2 starts fenced: the slots between the key and the value are
    /// a fence, the blank line, the marker and a fence. Only the fences are named, so the page
    /// break still ends the row.
    func testPageBreakBetweenTwoFencedRunsStillEndsARow() {
        let d = doc([[line(1, "password:", 40, 100, fenced: true)], [line(1, Self.password, 150, 120, fenced: true)]])
        XCTAssertTrue(PDFSource.text(of: d).contains("password:\n```\n\n--- page 2 ---\n```\n"), "fixture: fence, blank, marker, fence")
        let out = Pipeline.redactRows(document: d, with: .redact(Redactor()))
        XCTAssertEqual(out.text, PDFSource.text(of: d))
    }
}
