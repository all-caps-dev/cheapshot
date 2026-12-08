import XCTest
import CoreGraphics
import PDFKit
@testable import CheapshotCore

/// CHE-699: pins the two page-range edges listed in docs/analysis/test-gaps-pdf.md, G1 and G2.
/// Both are refusal paths in `PDFSource.pages` that fail closed, and no test pinned either one.
/// Tests only: no source file changes.
final class PDFPageRangeEdgeTests: XCTestCase {
    var tmp: URL!
    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pdf-range-edge-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    /// A hand-built PDF whose page tree has no kids and `/Count 0`. PDFKit will not write an
    /// empty `PDFDocument` out (`write(to:)` returns false), and a `CGContext` closed without
    /// beginning a page reads back with one page, so the bytes are built here. `onePage` builds
    /// the same file with one blank page, the control that shows the bytes themselves are valid.
    func makeHandBuiltPDF(name: String = "no-pages.pdf", onePage: Bool = false) throws -> URL {
        let url = tmp.appendingPathComponent(name)
        var data = Data("%PDF-1.4\n".utf8)
        func object(_ number: Int, _ body: String) -> Int {
            let offset = data.count
            data.append(Data("\(number) 0 obj\n\(body)\nendobj\n".utf8))
            return offset
        }
        var offsets = [object(1, "<< /Type /Catalog /Pages 2 0 R >>")]
        offsets.append(object(2, onePage ? "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"
                                         : "<< /Type /Pages /Kids [] /Count 0 >>"))
        if onePage { offsets.append(object(3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] >>")) }
        let xref = data.count
        let entries = offsets.map { String(format: "%010d 00000 n \n", $0) }.joined()
        data.append(Data("xref\n0 \(offsets.count + 1)\n0000000000 65535 f \n\(entries)".utf8))
        data.append(Data("trailer\n<< /Size \(offsets.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n".utf8))
        try data.write(to: url)
        return url
    }

    /// A three-page PDF with no text layer. The range guard runs before any page is processed,
    /// so the pages only need to exist.
    func makeThreePagePDF(name: String = "three.pdf") throws -> URL {
        let url = tmp.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        for _ in 0..<3 {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(CGColor(gray: 0.9, alpha: 1))
            ctx.fill(CGRect(x: 72, y: 72, width: 200, height: 100))
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return url
    }

    /// G1: a zero-page PDF still fails closed, naming the file. The `guard count > 0` message
    /// ("has no pages") is not reachable through `pages` on this platform: CoreGraphics refuses
    /// a zero-page document at open (`PDFDocument(url:)` returns nil), so the read stops at the
    /// open guard instead. The test accepts either message, so a platform that starts opening
    /// zero-page documents still passes while it fails closed. `guard count > 0` stays uncovered.
    func testPDFWithNoPagesThrows() throws {
        // Control: the same hand-built bytes with one page open, so the refusal below is the page
        // count, not a malformed file.
        let control = try makeHandBuiltPDF(name: "one-page.pdf", onePage: true)
        XCTAssertEqual(PDFDocument(url: control)?.pageCount, 1, "the hand-built fixture must be a valid PDF")
        let url = try makeHandBuiltPDF()
        // The safety property is "throws and names the file". Either guard meets it: the open guard
        // on this platform, or `guard count > 0` on one that opens zero-page documents.
        XCTAssertThrowsError(try PDFSource.pages(of: url, range: nil, minConfidence: 0.3)) { error in
            let message = "\(error)"
            XCTAssertTrue(message.contains("cannot open PDF") || message.contains("has no pages"), message)
            XCTAssertTrue(message.contains("no-pages.pdf"), message)
            print("zero-page PDF refused by: \(message.contains("has no pages") ? "count > 0 guard" : "open guard")")
        }
    }

    /// G2: the lower-bound half of the range guard. `range: 0...1` is a library call; the CLI
    /// refuses `0-1` while parsing, so nothing else exercises this branch.
    func testPageRangeStartingAtZeroThrows() throws {
        let url = try makeThreePagePDF()
        XCTAssertThrowsError(try PDFSource.pages(of: url, range: 0...1, minConfidence: 0.3)) { error in
            XCTAssertTrue("\(error)".contains("--pages 0-1 is outside 1-3"), "\(error)")
            XCTAssertTrue("\(error)".contains("three.pdf"), "\(error)")
        }
    }
}
