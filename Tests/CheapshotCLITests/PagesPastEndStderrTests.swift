// Swift. CHE-822: pins the whole stderr line the Read hook parses when a PDF read asks for pages
// past the end. plugin/hooks/cheapshot-read.sh, in failed(), matches it with
//   sed -n 's/^cheapshot: --pages [0-9]*-[0-9]* is outside 1-\([0-9][0-9]*\).*/\1/p'
// and, outside strict mode, a line that stops matching makes that read fail open again. Other
// tests only check that the output contains "--pages A-B is outside 1-N", so a change that put
// the path or another word in front would pass them. If this test fails, change that sed with it.
// The range guard runs before any page is read, so no Vision call is made.
import XCTest
import CoreGraphics
@testable import CheapshotCLI
@testable import CheapshotCore

final class PagesPastEndStderrTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pages-past-end-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    /// A three-page PDF with no text layer; the pages only need to exist.
    func makeThreePagePDF() throws -> URL {
        let url = tmp.appendingPathComponent("three.pdf")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        for _ in 0..<3 {
            ctx.beginPDFPage(nil)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return url
    }

    /// The same flags the hook's cs_read passes (--via, --all-rules, --session, then --json --stats
    /// --pages), so the line under test is the one the hook sees.
    func testPagesPastEndLineStartsWhereTheHookSedExpects() async throws {
        let pdf = try makeThreePagePDF()
        final class Box { var out = "", err = "" }
        let box = Box()
        let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { "" },
                       environment: ["CHEAPSHOT_HOME": tmp.path], home: tmp.path)
        let code = await CLI.run(arguments: ["--via", "read_hook", "--all-rules", "--session", "s1",
                                             "--json", "--stats", "--pages", "2-9", pdf.path], io: io)
        XCTAssertNotEqual(code, 0, box.err)
        // The same pattern as the hook's sed, anchored at the start of a line.
        let pattern = try NSRegularExpression(pattern: #"^cheapshot: --pages [0-9]*-[0-9]* is outside 1-([0-9]+)"#)
        let counts = box.err.split(separator: "\n").compactMap { line -> String? in
            let s = String(line)
            guard let m = pattern.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
                  let r = Range(m.range(at: 1), in: s) else { return nil }
            return String(s[r])
        }
        XCTAssertEqual(counts.first, "3", "the hook's sed would not find the page count in: \(box.err)")
    }
}
