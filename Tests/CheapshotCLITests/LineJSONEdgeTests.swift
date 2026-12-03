import XCTest
import CoreGraphics
@testable import CheapshotCLI
@testable import CheapshotCore

/// CHE-229: a non-finite or out-of-range bbox edge must not trap `--json`. `lineJSON` ran
/// `Int(_:)` on every edge unchecked, and `Int(_:)` traps on a NaN, an infinity, or a finite
/// value past the Int range. The PDF text lane reaches it with `PDFSelection.bounds(for:)`
/// boxes, which nothing filters. On main the NaN and 1e300 cases crash the process, so the
/// red run is a crash rather than a failure count.
final class LineJSONEdgeTests: XCTestCase {
    private func line(bbox: CGRect, text: String = "plain line",
                      n: Int = 7, confidence: Float = 0.5) -> RenderedLine {
        RenderedLine(n: n, text: text, bbox: bbox, confidence: confidence, fenced: false)
    }

    /// The box changed; everything else in the line is untouched.
    private func assertRestOfLineUnchanged(_ object: [String: Any], _ original: RenderedLine,
                                           file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(object["n"] as? Int, original.n, file: file, line: line)
        XCTAssertEqual(object["text"] as? String, original.text, file: file, line: line)
        XCTAssertEqual(object["confidence"] as? Double, Double(original.confidence), file: file, line: line)
    }

    /// A NaN edge becomes 0; the finite edges are unaffected.
    func testNaNBboxEdgeDoesNotTrapAndBecomesZero() throws {
        let l = line(bbox: CGRect(x: CGFloat.nan, y: 0, width: 10, height: 10))
        let out = CLI.lineJSON(alreadyRedacted: [l])
        let o = try XCTUnwrap(out.first)
        XCTAssertEqual(o["bbox"] as? [Int], [0, 0, 0, 10])
        assertRestOfLineUnchanged(o, l)
        XCTAssertNoThrow(try Output.json(CLI.payload([["lines": out]], imageTokens: 0, textTokens: 0)))
    }

    /// A finite edge past the Int range is rounded then clamped to the Int32 ends as a CGFloat
    /// before the Int conversion, so it cannot trap.
    func testHugeFiniteBboxEdgesClampToTheInt32Ends() throws {
        let l = line(bbox: CGRect(x: 1e300, y: -1e300, width: 10, height: 10))
        let out = CLI.lineJSON(alreadyRedacted: [l])
        let o = try XCTUnwrap(out.first)
        XCTAssertEqual(o["bbox"] as? [Int], [2147483647, -2147483648, 2147483647, -2147483648])
        assertRestOfLineUnchanged(o, l)
        XCTAssertNoThrow(try Output.json(CLI.payload([["lines": out]], imageTokens: 0, textTokens: 0)))
    }

    /// An infinite edge stays inside the Int32 range instead of trapping.
    func testInfiniteBboxEdgeDoesNotTrapAndStaysInsideInt32() throws {
        let l = line(bbox: CGRect(x: CGFloat.infinity, y: 0, width: 10, height: 10))
        let out = CLI.lineJSON(alreadyRedacted: [l])
        let o = try XCTUnwrap(out.first)
        let bbox = try XCTUnwrap(o["bbox"] as? [Int])
        XCTAssertEqual(bbox.count, 4)
        for edge in bbox {
            XCTAssertTrue(edge >= Int(Int32.min) && edge <= Int(Int32.max),
                          "\(edge) is outside Int32", file: #filePath, line: #line)
        }
        assertRestOfLineUnchanged(o, l)
        XCTAssertNoThrow(try Output.json(CLI.payload([["lines": out]], imageTokens: 0, textTokens: 0)))
    }

    /// The ordinary path is unchanged: rounding to the nearest pixel, top-left origin.
    func testOrdinaryBoxIsUnchanged() throws {
        let l = line(bbox: CGRect(x: 10.4, y: 20.6, width: 100, height: 16))
        let out = CLI.lineJSON(alreadyRedacted: [l])
        let o = try XCTUnwrap(out.first)
        XCTAssertEqual(o["bbox"] as? [Int], [10, 21, 110, 37])
        assertRestOfLineUnchanged(o, l)
    }
}
