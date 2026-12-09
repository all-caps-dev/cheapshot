import XCTest
import CoreGraphics
import CoreText
import Foundation
@testable import CheapshotCLI
@testable import CheapshotCore

/// CHE-694: two ledger paths no test pinned before. The warning a run prints when its ledger
/// line cannot be written (`Runner.record`'s catch), and `--ledger` with both `--by-mode` and
/// `--by-session` in text mode, where the two tables must both print.
final class LedgerRecordWarningTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ledger-record-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    func run(_ args: [String], cheapshotHome: String) async -> (code: Int32, out: String, err: String) {
        final class Box { var out = "", err = "" }
        let box = Box()
        let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { "" },
                       environment: ["CHEAPSHOT_HOME": cheapshotHome], home: tmp.path)
        let code = await CLI.run(arguments: args, io: io)
        return (code, box.out, box.err)
    }

    /// A one-page PDF with a real text layer: the text lane records a `pdf` ledger line and never
    /// calls Vision, so the test does not depend on the OCR budget.
    func makeTextPDF(name: String) throws -> URL {
        let url = tmp.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        let attr = NSAttributedString(string: "a page with plenty of readable text on it",
                                      attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
        ctx.textPosition = CGPoint(x: 72, y: 700)
        CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        return url
    }

    /// `CHEAPSHOT_HOME` at a regular file makes `<file>/ledger.jsonl` unopenable. The read still
    /// succeeds and exits 0; the warning goes to stderr and names the failure.
    func testRecordWarningWhenTheLedgerCannotBeWritten() async throws {
        let pdf = try makeTextPDF(name: "doc.pdf")
        let home = tmp.appendingPathComponent("not-a-directory")
        try Data("occupied".utf8).write(to: home)

        let r = await run([pdf.path], cheapshotHome: home.path)
        XCTAssertEqual(r.code, 0, "a failed ledger write must not fail the read: \(r.err)")
        XCTAssertTrue(r.out.contains("readable text"), "the read itself still prints its text: \(r.out)")
        XCTAssertTrue(r.err.contains("cheapshot: ledger not written:"), "no warning on stderr: \(r.err)")
    }

    /// `--no-ledger` opts out before the write, so the same broken home prints no warning.
    func testNoLedgerSkipsTheWarning() async throws {
        let pdf = try makeTextPDF(name: "doc.pdf")
        let home = tmp.appendingPathComponent("not-a-directory")
        try Data("occupied".utf8).write(to: home)

        let r = await run([pdf.path, "--no-ledger"], cheapshotHome: home.path)
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertFalse(r.err.contains("ledger not written"), "opted out, so no warning: \(r.err)")
    }

    /// Both split flags without `--json` print both tables, each with its own header and a TOTAL
    /// row. The ledger is seeded directly so the test does not depend on a read.
    func testLedgerByModeAndBySessionTextPrintsBothTables() async throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try ledger.append(LedgerEntry(mode: "video", inputs: 70, imageTokens: 90_000, textTokens: 8_000, redactions: 9, session: "sess-a"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 2, session: "sess-a"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 300, textTokens: 100, redactions: 0))

        let r = await run(["--ledger", "--by-mode", "--by-session"], cheapshotHome: tmp.path)
        XCTAssertEqual(r.code, 0, r.err)
        let tables = r.out.components(separatedBy: "cheapshot ledger  (").count - 1
        XCTAssertEqual(tables, 2, "expected both tables, got \(tables):\n\(r.out)")
        XCTAssertTrue(r.out.contains("by mode)"), r.out)
        XCTAssertTrue(r.out.contains("by session)"), r.out)
        XCTAssertTrue(r.out.contains("sess-a"), r.out)
        XCTAssertTrue(r.out.contains("(untagged)"), r.out)
        XCTAssertTrue(r.out.contains("video"), r.out)
        XCTAssertEqual(r.out.components(separatedBy: "TOTAL").count - 1, 2, "each table needs its TOTAL row:\n\(r.out)")
    }
}
